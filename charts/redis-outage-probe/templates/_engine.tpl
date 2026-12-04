{{/* Redis 专有：连接参数校验与环境变量。密码可选（没开 AUTH 的实例）。 */}}
{{- define "probe.validate" -}}
{{- $dsn := and .Values.dsnSecret.name .Values.dsnSecret.key -}}
{{- $c := .Values.connection -}}
{{- if and $dsn $c.host }}{{ fail "dsnSecret 和 connection 只能二选一" }}{{ end -}}
{{- if not (or $dsn $c.host) }}{{ fail "需要 dsnSecret.name 和 dsnSecret.key，或者 connection.host" }}{{ end -}}
{{- if and $c.host (ne (empty $c.passwordSecret.name) (empty $c.passwordSecret.key)) }}{{ fail "connection.passwordSecret.name 和 key 要么都填，要么都不填" }}{{ end -}}
{{- end }}

{{- define "probe.env" -}}
- name: ENGINE
  value: redis
- name: KEEPALIVE
  value: {{ .Values.keepalive | quote }}
{{- if .Values.connection.host }}
- name: REDIS_HOST
  value: {{ .Values.connection.host | quote }}
- name: REDIS_PORT
  value: {{ .Values.connection.port | quote }}
- name: REDIS_DB
  value: {{ .Values.connection.db | quote }}
- name: REDIS_USER
  value: {{ .Values.connection.user | quote }}
- name: REDIS_TLS
  value: {{ .Values.connection.tls | quote }}
{{- with .Values.connection.passwordSecret }}
{{- if .name }}
- name: REDISCLI_AUTH
  valueFrom:
    secretKeyRef:
      name: {{ .name }}
      key: {{ .key }}
{{- end }}
{{- end }}
{{- else }}
- name: DSN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.dsnSecret.name }}
      key: {{ .Values.dsnSecret.key }}
{{- end }}
{{- end }}
