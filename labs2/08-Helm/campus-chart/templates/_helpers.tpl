{{/*
Étiquettes communes à tous les objets du chart.
Utilisation : {{- include "campus.labels" . | nindent 4 }}
*/}}
{{- define "campus.labels" -}}
app.kubernetes.io/part-of: campus-summer-portal
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
environment: {{ .Values.environment }}
{{- end }}
