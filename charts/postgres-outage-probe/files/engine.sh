# PostgreSQL：连接串 postgres://user:pass@host:port/db?sslmode=... 直接交给 psql 解析；
# 不用连接串时，psql 读 PGHOST / PGPORT / PGUSER / PGPASSWORD / PGDATABASE / PGSSLMODE。
export PGCONNECT_TIMEOUT=2
DSN="${DSN:-}"
if [ -n "$DSN" ]; then
  target=$(printf '%s' "$DSN" | sed -E 's#^[a-z]+://([^@]*@)?([^/?]*).*#\2#')
else
  target="$PGHOST:${PGPORT:-5432}"
fi

new_check()  { RESULT=$(timeout "$TIMEOUT" psql ${DSN:+"$DSN"} -XAtqc 'SELECT 1' 2>&1); }
keep_start() { exec psql ${DSN:+"$DSN"} -XAtq 2>&1; }
KEEP_Q='SELECT 1;'
KEEP_OK=1
