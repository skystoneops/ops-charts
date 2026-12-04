#!/bin/bash
# 在探测 Pod 内运行。先加载同目录的 engine.sh，再跑两路探测：
#   new   每次新建连接并执行最小查询，测「新连接能否连上」
#   keep  保持一条连接，在同一条连接上反复执行最小查询，测「已有连接是否被断开」
# 输出：失败行、OUTAGE_START / OUTAGE_END（含时长）、每分钟一行 SUMMARY；退出时再打一行 SUMMARY。
#
# engine.sh 定义：
#   target       日志里显示的目标（host:port）
#   new_check    新建连接探测一次，成功时 RESULT=1，失败时 RESULT=报错
#   keep_start   （可选）启动一个从 stdin 读命令、往 stdout 写结果的长连接客户端，用 exec 替换当前进程
#   KEEP_Q       （可选）长连接上每次发送的命令
#   KEEP_OK      （可选）KEEP_Q 成功时返回的那一行
# 不支持长连接的 engine 在 engine.sh 里设 KEEPALIVE=false。
set -u
umask 077
trap '' PIPE
INTERVAL="${INTERVAL:-0.2}"; TIMEOUT="${TIMEOUT:-3}"; KEEPALIVE="${KEEPALIVE:-true}"; LOG_EACH="${LOG_EACH:-false}"
ts() { date -u +%FT%T.%3NZ; }
now_ms() { date +%s%3N; }
RESULT=""

. /probe/engine.sh

# 长连接：后台客户端进程 + 两个 fifo。读超时或进程退出就关掉重连，下一次探测即是重连。
# 探测函数把结果写进全局 RESULT（不能用 $(...) 调用，否则长连接状态留在子 shell 里，每次都会重建连接）。
KEEP_PID=""
keep_open() {
  rm -f /tmp/kin /tmp/kout; mkfifo /tmp/kin /tmp/kout
  keep_start </tmp/kin >/tmp/kout &
  KEEP_PID=$!
  exec 7>/tmp/kin 8</tmp/kout
}
keep_close() {
  exec 7>&- 8<&- 2>/dev/null
  [ -n "$KEEP_PID" ] && kill "$KEEP_PID" 2>/dev/null
  KEEP_PID=""
}
keep_check() {
  if [ -z "$KEEP_PID" ] || ! kill -0 "$KEEP_PID" 2>/dev/null; then keep_close; keep_open; fi
  local line
  if ! printf '%s\n' "$KEEP_Q" >&7 2>/dev/null; then keep_close; RESULT="connection closed (write failed)"; return; fi
  if ! read -t "$TIMEOUT" -r line <&8; then keep_close; RESULT="no response within ${TIMEOUT}s (connection closed or hung)"; return; fi
  if [ "$line" = "$KEEP_OK" ]; then RESULT=1; else keep_close; RESULT="$line"; fi
}

run_loop() {
  local name="$1" fn="$2" n=0 nf=0 outages=0 maxms=0 down=0 since=0 last_sum t0 t1 ms out
  last_sum=$(now_ms)
  summary() { echo "$(ts) $name SUMMARY probes=$n fail=$nf outages=$outages max_latency=${maxms}ms state=$([ $down = 1 ] && echo DOWN || echo UP)"; }
  trap 'summary; [ "$name" = keep ] && keep_close; exit 0' TERM
  while true; do
    t0=$(now_ms); RESULT=""; $fn; out="${RESULT//$'\n'/ } "; t1=$(now_ms); ms=$((t1 - t0)); n=$((n + 1))
    [ "$out" = " " ] && out="no response (timeout) "
    [ "$ms" -gt "$maxms" ] && maxms=$ms
    if [ "$out" = "1 " ]; then
      [ "$LOG_EACH" = true ] && echo "$(ts) $name OK ${ms}ms"
      if [ "$down" = 1 ]; then down=0; echo "$(ts) $name OUTAGE_END duration=$(( (t1 - since) / 1000 )).$(printf '%03d' $(( (t1 - since) % 1000 )))s"; fi
    else
      nf=$((nf + 1))
      if [ "$down" = 0 ]; then down=1; since=$t0; outages=$((outages + 1)); echo "$(ts) $name OUTAGE_START ${out:0:160}"; fi
      echo "$(ts) $name FAIL ${ms}ms ${out:0:160}"
    fi
    if [ $((t1 - last_sum)) -ge 60000 ]; then summary; last_sum=$t1; fi
    sleep "$INTERVAL"
  done
}

echo "$(ts) probe start engine=$ENGINE target=$target interval=${INTERVAL}s keepalive=$KEEPALIVE"
pids=""
run_loop new new_check & pids="$pids $!"
if [ "$KEEPALIVE" = true ]; then run_loop keep keep_check & pids="$pids $!"; fi
trap 'kill -TERM $pids 2>/dev/null; wait' TERM
wait
