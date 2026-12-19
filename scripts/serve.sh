/bin/sh
# serve.sh（加固版）
# 与原版的关键差异：
#   1) 先做 canary 自检（2222 端口起一个实例），确认密钥/配置可用之后才动 22；
#   2) 显式覆盖固件 sshd_config 里的 PermitRootLogin / StrictModes 等；
#   3) authorized_keys 不存在时直接拒绝，绝不拆掉厂商 sshd；
#   4) 成功启动后把熔断计数器清零。
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -u

D=/data/lge/ssh
W=/data/lge/wlan
KEY=$D/ssh_host_ed25519_key
LOG=$D/boot-hook.log
PORT=${PORT:-22}
ALLOW_SUBNET=${ALLOW_SUBNET:-10.173.189.0/24}

mkdir -p "$D" "$W" 2>/dev/null; chmod 700 "$D" 2>/dev/null
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -ge 262144 ]; then mv -f "$LOG" "$LOG.1"; fi
exec >> "$LOG" 2>&1

STAGE=entry
trap 'rc=$?; if [ "$rc" -ne 0 ]; then echo "hook exit=$rc stage=$STAGE"; fi' 0
echo "=== serve start $(date -u +%FT%TZ) port=$PORT ==="

STAGE=precheck
if [ ! -s "$D/authorized_keys" ]; then
    echo "authorized_keys missing/empty -> refuse to touch vendor sshd"
    exit 2
fi

STAGE=host-key
mkdir -p /var/run/sshd; chmod 755 /var/run/sshd
if [ ! -s "$KEY" ]; then
    if [ -s /run/sshkey ]; then cp /run/sshkey "$KEY"
    else /usr/bin/ssh-keygen -q -t ed25519 -N '' -f "$KEY"; fi
fi
chmod 600 "$KEY"

SSHD_OPTS="-o PermitRootLogin=prohibit-password -o PubkeyAuthentication=yes \
-o PasswordAuthentication=no -o StrictModes=no -o UsePAM=no \
-o AuthorizedKeysFile=$D/authorized_keys"

/usr/sbin/sshd -t -h "$KEY" -p "$PORT" $SSHD_OPTS || { echo "config self-test failed"; exit 1; }

STAGE=canary
/usr/sbin/sshd -D -h "$KEY" -p 2222 $SSHD_OPTS &
CANARY=$!
sleep 1
if kill -0 "$CANARY" 2>/dev/null; then
    kill "$CANARY" 2>/dev/null; wait "$CANARY" 2>/dev/null
else
    echo "canary on 2222 exited -> abort, vendor sshd untouched"
    exit 3
fi

STAGE=free-port
if [ "$PORT" = "22" ]; then
    systemctl mask --runtime --now sshd.socket
    systemctl stop sshd.service
fi

STAGE=firewall
/usr/sbin/iptables -C INPUT -s "$ALLOW_SUBNET" -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null || \
    /usr/sbin/iptables -I INPUT -s "$ALLOW_SUBNET" -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null

STAGE=check-port
if /bin/netstat -lnt 2>/dev/null | /usr/bin/awk -v p=":$PORT" '$4 ~ p"$" {f=1} END{exit !f}'; then
    echo "port $PORT busy, abort"; exit 1
fi

STAGE=start-sshd
echo 0 > "$W/boot_count"
echo "starting sshd on $PORT"
exec /usr/sbin/sshd -D -e -h "$KEY" -p "$PORT" -o PidFile=/run/sshd-persistent.pid $SSHD_OPTS
