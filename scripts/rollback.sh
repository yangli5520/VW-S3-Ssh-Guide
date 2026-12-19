/bin/sh
# rollback.sh —— 三条路径，任何一条成立都能把车救回来
# 用法： sh /data/lge/wlan/rollback.sh
set +e
VENDOR=/lge/app_rw/wlan/wlan_startup.sh
TMP=/data/lge/wlan/.rb.$$

echo "== 1) 还原 wlan_startup.sh =="
if [ -s /data/lge/wlan_startup.sh.bak ]; then
    cp -a /data/lge/wlan_startup.sh.bak "$TMP" && mv -f "$TMP" "$VENDOR" && echo "  从 /data 备份还原"
elif [ -s /lge/app_rw/wlan/wlan_startup.sh.orig ]; then
    cp -a /lge/app_rw/wlan/wlan_startup.sh.orig "$TMP" && mv -f "$TMP" "$VENDOR" && echo "  从同分区备份还原"
else
    echo "  没有备份，按模式删除注入行（原子）"
    grep -v 'lge/wlan/hook.sh' "$VENDOR" > "$TMP" && mv -f "$TMP" "$VENDOR"
fi

echo "== 2) 语法校验 =="
if sh -n "$VENDOR"; then echo "  OK"; else echo "  !! 语法错误：请用 USB 键盘，从 /lge/app_rw/wlan/wlan_startup.sh.orig 覆盖"; fi

echo "== 3) 解除布防并停服务 =="
rm -f /data/lge/wlan/armed /data/lge/wlan/boot_count
systemctl stop sshd-persistent.service 2>/dev/null
systemctl reset-failed sshd-persistent.service 2>/dev/null
systemctl unmask --runtime sshd.socket 2>/dev/null
systemctl start sshd.socket 2>/dev/null

echo "== 4) 复核 =="
head -3 "$VENDOR"
echo
echo "然后 reboot。若仍在循环：USB 键盘 -> Alt+F3 -> root（空密码）-> 再跑一次本脚本。"
