/bin/sh
# hook.sh（加固版）—— 由 wlan_startup.sh 调用
# 设计目标：1) 任何情况下都在 1 秒内返回，绝不影响厂商脚本退出码；
#           2) 连续失败 N 次自动熔断，把厂商脚本原子还原（无需键盘即可自愈）；
#           3) 单元残留状态先清，避免 systemd-run "already exists" 死锁。
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

W=/data/lge/wlan
U=sshd-persistent.service
MAX_FAIL=${MAX_FAIL:-3}

echo | /bin/busybox.suid su root -c "
  mkdir -p $W
  L=$W/hook.log
  if [ -f \$L ] && [ \"\$(wc -c < \$L)\" -ge 65536 ]; then mv -f \$L \$L.1; fi
  n=\$(cat $W/boot_count 2>/dev/null || echo 0)
  n=\$((n+1))
  echo \$n > $W/boot_count
  echo \"\$(date -u +%FT%TZ) boot #\$n\" >> \$L

  if [ ! -f $W/armed ]; then
    echo '  disarmed, skip' >> \$L
    exit 0
  fi

  # 熔断：连续 MAX_FAIL 次没能把服务拉起来 -> 原子还原厂商脚本并解除布防
  if [ \$n -gt $MAX_FAIL ]; then
    echo \"  CIRCUIT BREAKER after \$n boots: restoring vendor script\" >> \$L
    if [ -s /data/lge/wlan_startup.sh.bak ]; then
      cp -a /data/lge/wlan_startup.sh.bak $W/.restore.$$ && \
        mv -f $W/.restore.$$ /lge/app_rw/wlan/wlan_startup.sh
    else
      grep -v 'hook.sh' /lge/app_rw/wlan/wlan_startup.sh > $W/.restore.$$ && \
        mv -f $W/.restore.$$ /lge/app_rw/wlan/wlan_startup.sh
    fi
    rm -f $W/armed
    echo '  disarmed -> next boot is clean' >> \$L
    exit 0
  fi

  /bin/systemctl reset-failed $U >/dev/null 2>>\$L

  if ! /bin/systemctl is-active --quiet $U; then
    /usr/bin/systemd-run --no-block --collect --unit=$U \
      --property=Restart=on-failure --property=RestartSec=5s \
      --property=KillMode=mixed --property=TimeoutStartSec=30 \
      /bin/sh $W/serve.sh >>\$L 2>&1
  fi
"
