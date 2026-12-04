{{/* TCP 专有：只需要 target，没有凭据和长连接探测。 */}}
{{- define "probe.validate" -}}
{{- if not .Values.target }}{{ fail "需要 target（host:port）" }}{{ end -}}
{{- end }}

{{- define "probe.env" -}}
- name: ENGINE
  value: tcp
- name: TARGET
  value: {{ .Values.target | quote }}
{{- end }}
