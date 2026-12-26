{{- define "llm-evaluation-service.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "llm-evaluation-service.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "llm-evaluation-service.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "llm-evaluation-service.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "llm-evaluation-service.baseSelectorLabels" -}}
app.kubernetes.io/name: {{ include "llm-evaluation-service.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "llm-evaluation-service.selectorLabels" -}}
{{- include "llm-evaluation-service.baseSelectorLabels" . }}
app.kubernetes.io/component: service
{{- end -}}

{{- define "llm-evaluation-service.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "llm-evaluation-service.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "llm-evaluation-service.secretName" -}}
{{- if .Values.secrets.existingSecretName -}}
{{- .Values.secrets.existingSecretName -}}
{{- else -}}
{{- printf "%s-secrets" (include "llm-evaluation-service.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "llm-evaluation-service.postgresName" -}}
{{- printf "%s-postgres" (include "llm-evaluation-service.fullname" .) -}}
{{- end -}}

{{- define "llm-evaluation-service.postgresSelectorLabels" -}}
app.kubernetes.io/component: postgres
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "llm-evaluation-service.consoleName" -}}
{{- printf "%s-console" (include "llm-evaluation-service.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "llm-evaluation-service.consoleSelectorLabels" -}}
app.kubernetes.io/name: {{ include "llm-evaluation-service.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: console
{{- end -}}

{{- define "llm-evaluation-service.workerName" -}}
{{- printf "%s-worker" (include "llm-evaluation-service.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "llm-evaluation-service.workerSelectorLabels" -}}
app.kubernetes.io/name: {{ include "llm-evaluation-service.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: worker
{{- end -}}

{{- define "llm-evaluation-service.serviceUrl" -}}
{{- printf "http://%s:%d" (include "llm-evaluation-service.fullname" .) (.Values.service.port | int) -}}
{{- end -}}

{{/*
Image reference. A digest wins over a tag, because a digest cannot be moved to
other content. Call with the image map: (include "..image" .Values.image).
*/}}
{{- define "llm-evaluation-service.image" -}}
{{- if .digest -}}
{{- printf "%s@%s" .repository .digest -}}
{{- else -}}
{{- printf "%s:%s" .repository .tag -}}
{{- end -}}
{{- end -}}

{{/*
Non-secret settings. The ConfigMap and the migration Job both use this map.
The migration Job gets the values inline, because a pre-install hook runs
before Helm creates the ConfigMap.
*/}}
{{- define "llm-evaluation-service.configData" -}}
APP_ENVIRONMENT: {{ .Values.config.environment | quote }}
APP_LOG_LEVEL: {{ .Values.config.logLevel | quote }}
APP_OTEL_ENABLED: {{ .Values.config.otelEnabled | quote }}
APP_OTEL_EXPORTER: {{ .Values.config.otelExporter | quote }}
APP_OTEL_OTLP_ENDPOINT: {{ .Values.config.otelOtlpEndpoint | quote }}
APP_WORKER_STALE_JOB_SECONDS: {{ .Values.config.workerStaleJobSeconds | quote }}
APP_STORAGE_BACKEND: {{ .Values.config.storageBackend | quote }}
APP_AUTO_CREATE_SCHEMA: {{ .Values.config.autoCreateSchema | quote }}
APP_AUTH_ENABLED: {{ .Values.config.authEnabled | quote }}
APP_AUTH_ISSUER: {{ .Values.config.authIssuer | quote }}
APP_AUTH_AUDIENCE: {{ .Values.config.authAudience | quote }}
{{- end -}}

{{/*
Secret settings, one explicit key at a time. The service has built-in demo
defaults for the database URL and the token signing secret. A key that is
missing from the Secret must stop the pod, not fall back to a public default.
*/}}
{{- define "llm-evaluation-service.databaseUrlEnv" -}}
- name: APP_DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "llm-evaluation-service.secretName" . }}
      key: APP_DATABASE_URL
{{- end -}}

{{- define "llm-evaluation-service.secretEnv" -}}
{{ include "llm-evaluation-service.databaseUrlEnv" . }}
{{- if .Values.config.authEnabled }}
- name: APP_AUTH_DEMO_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "llm-evaluation-service.secretName" . }}
      key: APP_AUTH_DEMO_SECRET
{{- end }}
{{- end -}}

{{/*
Writable /tmp for containers that run with a read-only root filesystem.
*/}}
{{- define "llm-evaluation-service.tmpVolume" -}}
- name: tmp
  emptyDir:
    sizeLimit: 64Mi
{{- end -}}

{{- define "llm-evaluation-service.tmpVolumeMount" -}}
- name: tmp
  mountPath: /tmp
{{- end -}}

{{/*
Ask the scheduler to put replicas of one component on different nodes when it
can, so that one node failure does not stop every replica. Call with a dict:
(dict "labels" (include "..selectorLabels" .)).
*/}}
{{- define "llm-evaluation-service.spreadAffinity" -}}
podAntiAffinity:
  preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 100
      podAffinityTerm:
        topologyKey: kubernetes.io/hostname
        labelSelector:
          matchLabels:
            {{- .labels | nindent 12 }}
{{- end -}}
