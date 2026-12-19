/bin/sh
# id4_ssh_fixed_port22.sh
# 基于当前 ID4-S3-Tool 板卡内嵌 /tmp/id4_ssh.sh 的安全改进版参考脚本：
# 1) 仅写内存 /tmp/id4_ssh 与运行时 iptables，绝不修改 /lge 或 /data（重启即复原）；
# 2) 启动前先尝试临时释放原厂 sshd.socket / sshd.service（--runtime，重启自动恢复）；
# 3) 若 22 端口等待 5 秒后仍被占用，自动回退到 2222 端口，避免启动失败；
# 4) 输出实际监听端口 ===ID4_SSH_READY PORT=...===，便于一眼确认。
D=/tmp/id4_ssh
C=$D/sshd.cfg
PORT=${PORT:-22}

mkdir -p "$D" /var/empty /run/sshd 2>/dev/null || true
chmod 755 /var/empty /run/sshd 2>/dev/null || true
[ -f "$D/pid" ] && kill "$(cat "$D/pid" 2>/dev/null)" 2>/dev/null || true
sleep 1

S=$(command -v sshd 2>/dev/null || true)
[ -x "$S" ] || [ ! -x /usr/sbin/sshd ] || S=/usr/sbin/sshd
[ -x "$S" ] || [ ! -x /sbin/sshd ] || S=/sbin/sshd
K=$(command -v ssh-keygen 2>/dev/null || true)
[ -x "$K" ] || [ ! -x /usr/bin/ssh-keygen ] || K=/usr/bin/ssh-keygen
[ -x "$K" ] || [ ! -x /usr/sbin/ssh-keygen ] || K=/usr/sbin/ssh-keygen
[ -x "$S" ] || { echo "===ERR_NO_SSHD==="; exit 1; }

if [ ! -f "$D/hk" ]; then
  if [ -x "$K" ]; then
    "$K" -t ed25519 -f "$D/hk" -N "" >/dev/null 2>&1 || \
      "$K" -t rsa -b 2048 -f "$D/hk" -N "" >/dev/null 2>&1
  else
    for k in /etc/ssh/ssh_host_ed25519_key /etc/ssh/ssh_host_rsa_key; do
      [ -f "$k" ] && cp "$k" "$D/hk" && break
    done
  fi
fi
chmod 600 "$D/hk" 2>/dev/null || true

# 若目标为 22 端口且已被原厂 sshd 占用，先做运行时 mask/stop（不动磁盘，重启自动复原）
port_busy() {
  /bin/netstat -lnt 2>/dev/null | grep -q ":$1 "
}

if [ "$PORT" = "22" ] && port_busy 22; then
  systemctl mask --runtime --now sshd.socket 2>/dev/null || true
  systemctl stop sshd.service 2>/dev/null || true
  w=0
  while [ "$w" -lt 5 ]; do
    port_busy 22 || break
    sleep 1
    w=$((w + 1))
  done
  if port_busy 22; then
    echo "===WARN_PORT_22_STILL_BUSY_FALLBACK_2222==="
    PORT=2222
  fi
fi

cat >"$C" <<__CFG__
Port $PORT
HostKey /tmp/id4_ssh/hk
PidFile /tmp/id4_ssh/pid
StrictModes no
Subsystem sftp internal-sftp
PermitRootLogin yes
PasswordAuthentication yes
PermitEmptyPasswords yes
__CFG__
echo "UsePAM no" >>"$C"
if "$S" -t -f "$C" 2>&1 | grep -qi usepam; then
  sed -i '/UsePAM/d' "$C"
fi

N=$(ip -4 route 2>/dev/null | grep -oE '10\.173\.[0-9]+\.0/24' | head -n 1)
N=${N:-10.173.189.0/24}
IP=$(command -v iptables 2>/dev/null || true)
[ -x "$IP" ] || [ ! -x /usr/sbin/iptables ] || IP=/usr/sbin/iptables
[ -x "$IP" ] || [ ! -x /sbin/iptables ] || IP=/sbin/iptables
[ -x "$IP" ] && {
  "$IP" -C INPUT -s "$N" -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null || \
    "$IP" -I INPUT 1 -s "$N" -p tcp --dport "$PORT" -j ACCEPT
}

"$S" -D -e -f "$C" </dev/null >"$D/log" 2>&1 &
sleep 1
P=$(cat "$D/pid" 2>/dev/null || true)
if [ -n "$P" ] && kill -0 "$P" 2>/dev/null; then
  echo "===ID4_SSH_READY PORT=$PORT SUBNET=$N==="
else
  echo "===ID4_SSH_FAILED PORT=$PORT==="
  cat "$D/log" 2>/dev/null || true
fi
