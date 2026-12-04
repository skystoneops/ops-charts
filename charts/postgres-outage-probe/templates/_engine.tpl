{{/* PostgreSQL 专有：连接参数校验与环境变量。方式二直接用 psql 认的 PG* 环境变量。 */}}
{{- define "probe.validate" -}}
{{- $dsn := and .Values.dsnSecret.name .Values.dsnSecret.key -}}
{{- $c := .Values.connection -}}
{{- if and $dsn $c.host }}{{ fail "dsnSecret 和 connection 只能二选一" }}{{ end -}}
{{- if not (or $dsn $c.host) }}{{ fail "需要 dsnSecret.name 和 dsnSecret.key，或者 connection.host" }}{{ end -}}
{{- if and $c.host (not (and $c.user $c.passwordSecret.name $c.passwordSecret.key)) }}{{ fail "用 connection 时需要 connection.user 和 connection.passwordSecret.name/key" }}{{ end -}}
{{- end }}

{{- define "probe.env" -}}
- name: ENGINE
  value: postgres
- name: KEEPALIVE
  value: {{ .Values.keepalive | quote }}
{{- if .Values.connection.host }}
- name: PGHOST
  value: {{ .Values.connection.host | quote }}
- name: PGPORT
  value: {{ .Values.connection.port | quote }}
- name: PGUSER
  value: {{ .Values.connection.user | quote }}
- name: PGDATABASE
  value: {{ .Values.connection.database | quote }}
- name: PGSSLMODE
  value: {{ .Values.connection.sslmode | quote }}
- name: PGPASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.connection.passwordSecret.name }}
      key: {{ .Values.connection.passwordSecret.key }}
{{- else }}
- name: DSN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.dsnSecret.name }}
      key: {{ .Values.dsnSecret.key }}
{{- end }}
{{- end }}
