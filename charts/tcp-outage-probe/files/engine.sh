# TCP：只测能否建立连接，不需要凭据，不支持长连接探测。
target="$TARGET"
thost="${TARGET%:*}"
tport="${TARGET##*:}"

new_check() { RESULT=$(timeout "$TIMEOUT" bash -c "</dev/tcp/$thost/$tport" 2>&1 && echo 1)
  # 失败时 bash 把同一个原因打两遍，只留最后一段（如 Connection refused）。
  [ -n "$RESULT" ] && [ "$RESULT" != 1 ] && RESULT="connect: ${RESULT##*: }"
}
KEEPALIVE=false
