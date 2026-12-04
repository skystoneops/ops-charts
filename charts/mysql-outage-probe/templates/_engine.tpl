{{/* MySQL 专有：只接受 dsnSecret 里的 mysql:// 连接串。 */}}
{{- define "probe.validate" -}}
{{- if not (and .Values.dsnSecret.name .Values.dsnSecret.key) }}{{ fail "需要 dsnSecret.name 和 dsnSecret.key" }}{{ end -}}
{{- end }}

{{- define "probe.env" -}}
- name: ENGINE
  value: mysql
- name: KEEPALIVE
  value: {{ .Values.keepalive | quote }}
- name: DSN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.dsnSecret.name }}
      key: {{ .Values.dsnSecret.key }}
{{- end }}
