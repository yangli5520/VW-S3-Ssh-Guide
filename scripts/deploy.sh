/bin/sh
# deploy.sh —— 在 AGL 上执行（root）。原子的、可校验、可回滚的注入。
# 用法： sh /data/lge/wlan/deploy.sh
set -u

VENDOR=/lge/app_rw/wlan/wlan_startup.sh
BAK=/data/lge/wlan_startup.sh.bak
BAK2=/lge/app_rw/wlan/wlan_startup.sh.orig
LINE='/data/lge/wlan/hook.sh >/dev/null 2>&1 &'
W=/data/lge/wlan

die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "must run as root"
[ -f "$VENDOR" ] || die "vendor script not found: $VENDOR"
[ -x "$W/hook.sh" ] || die "hook.sh not deployed"
[ -x "$W/serve.sh" ] || die "serve.sh not deployed"
[ -s /data/lge/ssh/authorized_keys ] || die "authorized_keys 为空，先放公钥再部署"

# 语法自检：脚本本身必须是合法 sh
for f in "$W/hook.sh" "$W/serve.sh"; do
    sh -n "$f" || die "syntax error in $f"
done

# 磁盘余量（<4MB 不干）
free_kb=$(df -k /data 2>/dev/null | awk 'NR==2{print $4}')
[ -n "${free_kb:-}" ] && [ "$free_kb" -lt 4096 ] && die "/data 剩余空间不足 (${free_kb}KB)"

# 双份备份 + 校验和
if [ ! -s "$BAK" ]; then cp -a "$VENDOR" "$BAK" || die "backup failed"; fi
cp -a "$VENDOR" "$BAK2" 2>/dev/null
sha256sum "$VENDOR" > "$W/vendor.sha256" 2>/dev/null

# 幂等：已经注入过就不重复
if grep -q 'lge/wlan/hook.sh' "$VENDOR"; then
    echo "已注入过，跳过插入（幂等）"
else
    # 先用 awk 生成新文件，sh -n 校验通过后才原子替换
    awk -v line="$LINE" 'NR==1{print; print line; next}{print}' "$VENDOR" > "$W/.vendor.new" \
        || die "awk failed"
    sh -n "$W/.vendor.new" || { rm -f "$W/.vendor.new"; die "注入后语法检查失败，厂商脚本未改动"; }
    chmod --reference="$VENDOR" "$W/.vendor.new" 2>/dev/null || chmod 755 "$W/.vendor.new"
    mv -f "$W/.vendor.new" "$VENDOR" || die "atomic replace failed"
fi

# 复核
sed -n '2p' "$VENDOR" | grep -q 'lge/wlan/hook.sh' || die "第 2 行不是注入行，请检查"
echo "--- wlan_startup.sh 前 3 行 ---"
head -3 "$VENDOR"

touch "$W/armed"
echo "$(date -u +%FT%TZ) deployed" >> "$W/hook.log"
echo
echo "已在 /data/lge/wlan/armed 布防。熔断阈值 3 次连续失败开机。"
echo "下一步（不要跳）："
echo "  1) sh $W/hook.sh ; sleep 5"
echo "  2) netstat -lnt | grep ':22 '"
echo "  3) 笔电 ssh -p 22 -i <KEY> root@<AGL_IP> id     <-- 这一步过了才算成功"
echo "  4) 只有第 3 步成功后，才允许 reboot 验证冷启动"
