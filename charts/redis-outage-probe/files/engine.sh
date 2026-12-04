# Redis：连接串 redis://[user]:pass@host:port/0；rediss:// 走 TLS（不校验证书）。
# 不用连接串时，给 REDIS_HOST / REDIS_PORT / REDIS_DB / REDIS_USER / REDIS_TLS，密码放 REDISCLI_AUTH（redis-cli 自己读，不进命令行）。
DSN="${DSN:-}"
if [ -n "$DSN" ]; then
  target=$(printf '%s' "$DSN" | sed -E 's#^[a-z]+://([^@]*@)?([^/?]*).*#\2#')
  args=""
  [ "${DSN#rediss://}" != "$DSN" ] && args="--tls --insecure"
else
  target="$REDIS_HOST:${REDIS_PORT:-6379}"
  args="-h $REDIS_HOST -p ${REDIS_PORT:-6379} -n ${REDIS_DB:-0}"
  [ -n "${REDIS_USER:-}" ] && args="$args --user $REDIS_USER"
  [ "${REDIS_TLS:-false}" = true ] && args="$args --tls --insecure"
fi

new_check()  { RESULT=$(timeout "$TIMEOUT" redis-cli $args --no-auth-warning ${DSN:+-u "$DSN"} PING 2>&1); [ "$RESULT" = PONG ] && RESULT=1; }
keep_start() { exec redis-cli $args --no-auth-warning ${DSN:+-u "$DSN"} 2>&1; }
KEEP_Q='PING'
KEEP_OK=PONG
