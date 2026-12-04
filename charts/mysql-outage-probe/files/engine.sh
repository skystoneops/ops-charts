# MySQL：连接串支持 Go 驱动格式 user:pass@tcp(host:port)/db 和 mysql://user:pass@host:port/db；
# 也可以不用连接串，分别给 DB_HOST / DB_PORT / DB_USER / DB_PASSWORD。
# 密码写进 0600 的选项文件后从环境变量里清掉，不出现在命令行和日志里。
if [ -n "${DSN:-}" ]; then
  if [ "${DSN#mysql://}" != "$DSN" ]; then
    rest="${DSN#mysql://}"; cred="${rest%@*}"; hp="${rest##*@}"; hp="${hp%%/*}"; hp="${hp%%\?*}"
  else
    cred="${DSN%@*}"; hp="${DSN##*@}"; hp="${hp#*(}"; hp="${hp%%)*}"
  fi
  user="${cred%%:*}"; pass="${cred#*:}"; host="${hp%:*}"; port="${hp##*:}"
  [ "$port" = "$host" ] && port=3306
else
  user="$DB_USER"; pass="${DB_PASSWORD:-}"; host="$DB_HOST"; port="${DB_PORT:-3306}"
fi
pass="${pass//\\/\\\\}"; pass="${pass//\"/\\\"}"
printf '[client]\nuser="%s"\npassword="%s"\nhost=%s\nport=%s\n' "$user" "$pass" "$host" "$port" > /tmp/my.cnf
unset DSN DB_PASSWORD pass cred rest
target="$host:$port"

new_check()  { RESULT=$(timeout "$TIMEOUT" mysql --defaults-extra-file=/tmp/my.cnf --connect-timeout=2 -N -e 'SELECT 1' 2>&1 | grep -v 'Using a password'); }
keep_start() { exec mysql --defaults-extra-file=/tmp/my.cnf --connect-timeout=2 -N -n --unbuffered 2>&1; }
KEEP_Q='SELECT 1;'
KEEP_OK=1
