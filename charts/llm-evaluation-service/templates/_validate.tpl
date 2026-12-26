{{/*
Checks that stop an unsafe or broken install before anything reaches the
cluster. Every check outside local use depends on config.environment, so a
local demo stays easy and a shared environment stays strict.
*/}}
{{- define "llm-evaluation-service.validate" -}}
{{- $local := eq .Values.config.environment "local" -}}
{{- if and .Values.secrets.create .Values.secrets.existingSecretName -}}
{{- fail "secrets.create=true and secrets.existingSecretName are both set. Use one: the chart must not overwrite a Secret that it does not own." -}}
{{- end -}}
{{- if and .Values.migrations.enabled .Values.migrations.useHelmHooks .Values.secrets.create -}}
{{- fail "migrations.useHelmHooks=true cannot be used with secrets.create=true: the pre-install hook runs before Helm creates the Secret. Set secrets.existingSecretName, or set migrations.useHelmHooks=false." -}}
{{- end -}}
{{- if not $local -}}
{{- if .Values.postgresDemo.enabled -}}
{{- fail "postgresDemo.enabled=true is only allowed when config.environment=local. The demo database has no persistent storage and its password is in the values." -}}
{{- end -}}
{{- if not .Values.config.authEnabled -}}
{{- fail "config.authEnabled=false is only allowed when config.environment=local. Without auth the API trusts the tenant id in the request." -}}
{{- end -}}
{{- if and (not .Values.image.digest) (eq .Values.image.tag "latest") -}}
{{- fail "image.tag=latest is only allowed when config.environment=local. Set image.tag to a full commit SHA, or set image.digest." -}}
{{- end -}}
{{- if and .Values.console.enabled (not .Values.console.image.digest) (eq .Values.console.image.tag "latest") -}}
{{- fail "console.image.tag=latest is only allowed when config.environment=local. Set console.image.tag to a full commit SHA, or set console.image.digest." -}}
{{- end -}}
{{- if and .Values.secrets.create .Values.config.authEnabled (lt (len .Values.secrets.authDemoSecret) 32) -}}
{{- fail "secrets.authDemoSecret must have 32 characters or more when config.environment is not local. Tokens are signed with this value." -}}
{{- end -}}
{{- end -}}
{{- end -}}
