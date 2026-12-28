# streamforge-k8s

## Monitorización con Helm

El chart `helm/streamforge-monitoring` instala Prometheus, Grafana, Loki y Alloy en
el namespace `monitoring`. Prometheus obtiene las métricas cAdvisor desde kubelet
con RBAC; no se ejecuta un cAdvisor independiente ni se montan sockets Docker.
El dashboard incluye CPU/memoria por Pod, alertas activas y logs.

Validación e instalación:

```sh
make validate-monitoring-chart
make deploy-monitoring-dev
make deploy-monitoring-pro
```

Cada clúster mantiene su Release `streamforge-monitoring`. Las credenciales locales
están en `k8s/dev/secrets.env` y `k8s/pro/secrets.env`, ambos ignorados por Git y
protegidos con permisos `600`. Define `grafana_admin_user` (por ejemplo, `admin`)
y `grafana_admin_password` en ambos archivos. Las contraseñas se sincronizan al
Secret `streamforge-grafana-admin` en `monitoring`; las claves de Grafana y
Telegram se excluyen del Secret de la aplicación. `make deploy-monitoring-dev` y
`make deploy-monitoring-pro` sincronizan las credenciales antes de desplegar.
También puedes sincronizar Grafana manualmente con
`make sync-monitoring-grafana-secret-dev` y
`make sync-monitoring-grafana-secret-pro`. En PRO, las claves
`telegram_bot_token` y `telegram_chat_id` del mismo `secrets.env` se sincronizan
al Secret `streamforge-telegram`.

Para recuperar la contraseña almacenada en el Secret:

```sh
kubectl --context k3d-dev get secret streamforge-grafana-admin -n monitoring \
  -o jsonpath='{.data.grafana_admin_password}' | base64 -d
```

Para comprobar el scrape, consulta `up{job="kubernetes-cadvisor"}` en Prometheus
y comprueba las series `container_cpu_usage_seconds_total` y
`container_memory_working_set_bytes` filtradas por el namespace y Pods
`streamforge-*`. En Grafana abre **StreamForge Infrastructure Dashboard**. La
alerta `PrometheusTargetDown` comprueba el scrape de kubelet y
`StreamForgePodsMissing` detecta la ausencia de métricas de StreamForge.

Alloy descubre Pods únicamente en el namespace del entorno y los envía a Loki.
Las métricas de buckets siguen apuntando al endpoint MinIO de Silo; la serie no
estará disponible mientras Silo no esté listo. Las alertas de salud basadas en
Docker no se trasladan: cAdvisor no informa del estado de probes/readiness de
Kubernetes. Se conservan las alertas CPU/memoria, recalculadas respecto a los
límites del contenedor, y las alertas de indisponibilidad de métricas compatibles.

## Silo y carga de vídeos

La imagen de Silo no incluye `media/video`: en Kubernetes, `/media` es el PVC
`silo-media`. Si `/media/video` aún no existe, Silo inicializa los buckets y su
versionado, omite la carga opcional y permanece activo. Los vídeos del host se
cargan después con `make upload-media-dev` o `make upload-media-pro`.

Para reconstruir y desplegar Silo sin reaplicar MySQL, Redis ni la aplicación:

```sh
make build-storage
make deploy-silo-dev
make deploy-silo-pro
```

Cada target de despliegue importa la imagen en su clúster, aplica el manifiesto
de Silo, reinicia el Deployment, espera el rollout y carga los vídeos del host.
