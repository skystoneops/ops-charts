# PostgreSQL：连接串 postgres://user:pass@host:port/db?sslmode=... 直接交给 psql 解析。
export PGCONNECT_TIMEOUT=2
target=$(printf '%s' "$DSN" | sed -E 's#^[a-z]+://([^@]*@)?([^/?]*).*#\2#')

new_check()  { RESULT=$(timeout "$TIMEOUT" psql "$DSN" -XAtqc 'SELECT 1' 2>&1); }
keep_start() { exec psql "$DSN" -XAtq 2>&1; }
KEEP_Q='SELECT 1;'
KEEP_OK=1
