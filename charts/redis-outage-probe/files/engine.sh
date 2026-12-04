# Redis：连接串 redis://:pass@host:port/0；rediss:// 走 TLS（不校验证书）。
target=$(printf '%s' "$DSN" | sed -E 's#^[a-z]+://([^@]*@)?([^/?]*).*#\2#')
tls=""
[ "${DSN#rediss://}" != "$DSN" ] && tls="--tls --insecure"

new_check()  { RESULT=$(timeout "$TIMEOUT" redis-cli $tls --no-auth-warning -u "$DSN" PING 2>&1); [ "$RESULT" = PONG ] && RESULT=1; }
keep_start() { exec redis-cli $tls --no-auth-warning -u "$DSN" 2>&1; }
KEEP_Q='PING'
KEEP_OK=PONG
