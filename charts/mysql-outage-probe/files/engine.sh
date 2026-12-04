# MySQL：连接串 mysql://user:pass@host[:port][/db]。端口默认 3306；db 可省略，写了就连到这个库。
# 密码原样写，不做 URL 解码。密码写进 0600 的选项文件后从环境变量里清掉，不出现在命令行和日志里。
rest="${DSN#mysql://}"
if [ "$rest" = "$DSN" ] || [ "${rest%@*}" = "$rest" ]; then
  echo "$(ts) probe error: 连接串格式应为 mysql://user:pass@host[:port][/db]"
  exit 1
fi
cred="${rest%@*}"; addr="${rest##*@}"; addr="${addr%%\?*}"
hp="${addr%%/*}"; db=""
[ "$hp" != "$addr" ] && db="${addr#*/}"
user="${cred%%:*}"; pass="${cred#*:}"; host="${hp%:*}"; port="${hp##*:}"
[ "$port" = "$host" ] && port=3306
pass="${pass//\\/\\\\}"; pass="${pass//\"/\\\"}"
printf '[client]\nuser="%s"\npassword="%s"\nhost=%s\nport=%s\n' "$user" "$pass" "$host" "$port" > /tmp/my.cnf
[ -n "$db" ] && printf 'database=%s\n' "$db" >> /tmp/my.cnf
unset DSN pass cred rest
target="$host:$port${db:+/$db}"

new_check()  { RESULT=$(timeout "$TIMEOUT" mysql --defaults-extra-file=/tmp/my.cnf --connect-timeout=2 -N -e 'SELECT 1' 2>&1 | grep -v 'Using a password'); }
keep_start() { exec mysql --defaults-extra-file=/tmp/my.cnf --connect-timeout=2 -N -n --unbuffered 2>&1; }
KEEP_Q='SELECT 1;'
KEEP_OK=1
