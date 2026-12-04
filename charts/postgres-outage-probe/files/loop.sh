#!/bin/bash
# 在探测 Pod 内运行。先加载同目录的 engine.sh，再跑两路探测：
#   new   每次新建连接并执行最小查询，测「新连接能否连上」
#   keep  保持一条连接，在同一条连接上反复执行最小查询，测「已有连接是否被断开」
# 两路各自独立循环（一路卡在超时不影响另一路），主进程每分钟把两路的统计合成一行 SUMMARY，退出时再打一行。
# 每段中断按探测分别打 OUTAGE_START / OUTAGE_END。
#
# engine.sh 定义：
#   target       日志里显示的目标（host:port）
#   new_check    新建连接探测一次，成功时 RESULT=1，失败时 RESULT=报错
#   keep_start   （可选）启动一个从 stdin 读命令、往 stdout 写结果的长连接客户端，用 exec 替换当前进程
#   KEEP_Q       （可选）长连接上每次发送的命令
#   KEEP_OK      （可选）KEEP_Q 成功时返回的那一行
# 不支持长连接的 engine 在 engine.sh 里设 KEEPALIVE=false。
#
# 时间取自 bash 5 的 EPOCHREALTIME，不起子进程，日志时间就是测量时刻。
set -u
umask 077
trap '' PIPE
export TZ=UTC
INTERVAL="${INTERVAL:-0.2}"; TIMEOUT="${TIMEOUT:-3}"; KEEPALIVE="${KEEPALIVE:-true}"; LOG_EACH="${LOG_EACH:-false}"

if [ -z "${EPOCHREALTIME:-}" ]; then echo "probe error: 需要 bash 5 以上（镜像里的 bash 没有 EPOCHREALTIME）"; exit 1; fi
# now 把当前毫秒数写进 NOW；fmt 把毫秒数格式化成 ISO 时间写进 FMT；secs 把毫秒数写成秒（3 位小数）写进 SECS。
now()  { NOW=${EPOCHREALTIME/[.,]/}; NOW=$(( NOW / 1000 )); }
fmt()  { printf -v FMT '%(%Y-%m-%dT%H:%M:%S)T.%03dZ' $(( $1 / 1000 )) $(( $1 % 1000 )); }
secs() { printf -v SECS '%d.%03d' $(( $1 / 1000 )) $(( $1 % 1000 )); }
ts()   { now; fmt "$NOW"; printf '%s' "$FMT"; }   # 只给 engine.sh 报错用，热路径里直接用 now / fmt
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

# 主进程每分钟把 /tmp/epoch 加 1；探测循环看到它变了就清零本分钟的计数。
# 每次探测后把统计写进 /tmp/stat.<name>：
#   down 本分钟次数 本分钟失败 本分钟耗时合计 本分钟最大耗时 累计次数 累计失败 累计中断段数 累计中断时长(ms)
echo 0 > /tmp/epoch
run_loop() {
  local name="$1" fn="$2"
  local n=0 nf=0 outages=0 downms=0 down=0 cur=0 f1=0 ok0=0 ok1=0
  local wn=0 wf=0 wsum=0 wmax=0 epoch=0 e t0=0 t1=0 ms out d up
  # 累计中断时长包含正在进行的那段，中断期间的 SUMMARY 也能看到已经断了多久。
  write_stat() { printf '%s %s %s %s %s %s %s %s %s\n' "$down" "$wn" "$wf" "$wsum" "$wmax" "$n" "$nf" "$outages" "$(( downms + (down ? t1 - f1 : 0) ))" > "/tmp/stat.$name"; }
  trap 'write_stat; [ "$name" = keep ] && keep_close; exit 0' TERM
  write_stat
  while true; do
    read -r e < /tmp/epoch
    if [ -n "$e" ] && [ "$e" != "$epoch" ]; then epoch=$e; wn=0; wf=0; wsum=0; wmax=0; fi
    now; t0=$NOW
    RESULT=""; $fn; out="${RESULT//$'\n'/ }"
    now; t1=$NOW
    ms=$((t1 - t0)); n=$((n + 1)); wn=$((wn + 1)); wsum=$((wsum + ms))
    [ "$ms" -gt "$wmax" ] && wmax=$ms
    [ -z "$out" ] && out="no response (timeout)"
    fmt "$t1"
    if [ "$out" = 1 ]; then
      [ "$LOG_EACH" = true ] && echo "$FMT $name OK ${ms}ms"
      if [ "$down" = 1 ]; then
        down=0
        d=$((t1 - f1)); downms=$((downms + d)); secs "$d"; local dur=$SECS
        if [ "$ok0" -gt 0 ]; then secs $((t1 - ok0)); up=$SECS; else up="$dur"; fi
        echo "$FMT $name OUTAGE_END fails=$cur duration=${dur}s max=${up}s"
      fi
      ok0=$t0; ok1=$t1
    else
      nf=$((nf + 1)); wf=$((wf + 1))
      if [ "$down" = 0 ]; then
        down=1; f1=$t1; cur=0; outages=$((outages + 1))
        local last="none"; if [ "$ok1" -gt 0 ]; then local keepfmt=$FMT; fmt "$ok1"; last=$FMT; FMT=$keepfmt; fi
        echo "$FMT $name OUTAGE_START last_ok=$last ${out:0:160}"
      fi
      cur=$((cur + 1))
      echo "$FMT $name FAIL ${ms}ms ${out:0:160}"
    fi
    write_stat
    sleep "$INTERVAL"
  done
}

# 读一路的统计，拼出 SUMMARY 的片段。片段写进 WIN / TOT，这一路是否中断写进 DOWN。
NAMES="new"; [ "$KEEPALIVE" = true ] && NAMES="new keep"
declare -A LAST
summary_part() {
  local name="$1" line down wn wf wsum wmax n nf outages downms
  line=""; read -r line 2>/dev/null < "/tmp/stat.$name"
  [ -n "$line" ] && LAST[$name]="$line"
  read -r down wn wf wsum wmax n nf outages downms <<< "${LAST[$name]:-0 0 0 0 0 0 0 0 0}"
  secs "$downms"
  WIN="$name probes=$wn fail=$wf avg=$(( wn > 0 ? wsum / wn : 0 ))ms max=${wmax}ms"
  TOT="$name probes=$n fail=$nf outages=$outages down=${SECS}s"
  DOWN=$down
}
summary() {
  local state="" win="" tot="" name el
  for name in $NAMES; do
    summary_part "$name"
    win="$win $WIN"; tot="$tot $TOT"
    [ "$DOWN" = 1 ] && state="${state:+$state,}$name"
  done
  if [ -n "$state" ]; then state="DOWN($state)"; else state=UP; fi
  now; fmt "$NOW"; el=$(( (NOW - WIN_START + 500) / 1000 )); WIN_START=$NOW
  echo "$FMT SUMMARY state=$state uptime=$(( (NOW - START + 500) / 1000 ))s | last ${el}s:$win | total:$tot"
}

now; START=$NOW; WIN_START=$NOW; fmt "$NOW"
echo "$FMT probe start version=${PROBE_VERSION:-unknown} engine=$ENGINE target=$target interval=${INTERVAL}s timeout=${TIMEOUT}s keepalive=$KEEPALIVE"
pids=""
run_loop new new_check & pids="$pids $!"
if [ "$KEEPALIVE" = true ]; then run_loop keep keep_check & pids="$pids $!"; fi
trap 'kill -TERM $pids 2>/dev/null; wait $pids 2>/dev/null; summary; exit 0' TERM
epoch=0
while true; do
  sleep 60 & wait $!
  summary
  epoch=$((epoch + 1)); echo "$epoch" > /tmp/epoch
done
