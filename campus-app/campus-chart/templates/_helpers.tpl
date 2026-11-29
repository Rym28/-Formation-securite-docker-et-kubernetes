{{/*
Expand the name of the chart.
*/}}
{{- define "campus.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create common labels.
*/}}
{{- define "campus.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/part-of: {{ .Values.global.partOf | default "campus-summer-portal" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
owner: {{ .Values.global.owner | default "equipe-plateforme" }}
environment: {{ .Values.global.environment | default "production" }}
{{- end }}
