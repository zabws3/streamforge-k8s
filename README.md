# streamforge-k8s

## Monitorización con Helm

El chart `helm/streamforge-monitoring` instala en `monitoring` Prometheus,
Grafana, Loki, Alloy y kube-state-metrics. Prometheus consulta cAdvisor a través
del kubelet para métricas de contenedores y kube-state-metrics, limitado al
namespace de la aplicación, para el estado de los Pods. Alloy descubre Pods
únicamente en el namespace del entorno y envía sus logs a Loki. No se ejecuta
un cAdvisor independiente ni se montan sockets Docker.

El dashboard **StreamForge Infrastructure Dashboard** se provisiona
automáticamente e incluye CPU, memoria y fase actual de cada Pod `streamforge-*`,
alertas activas y logs del entorno.

Validación e instalación:

```sh
make validate-monitoring-chart
make deploy-monitoring-dev
make deploy-monitoring-pro
# O ambos, en secuencia:
make deploy-monitoring
```

Las releases se llaman `streamforge-monitoring` en ambos contextos (`k3d-dev` y
`k3d-pro`). Deben existir los namespaces `monitoring`, `dev` y `pro` antes del
despliegue. La validación del chart es offline; la instalación necesita que los
contextos estén disponibles en kubeconfig.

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

Grafana se publica como `ClusterIP`. Para abrirlo localmente, ejecuta en una
terminal:

```sh
kubectl --context k3d-dev -n monitoring port-forward svc/streamforge-monitoring-grafana 3000:3000
# En PRO, usa --context k3d-pro.
```

Accede a <http://localhost:3000> con las credenciales de
`streamforge-grafana-admin`. En Grafana abre el dashboard
**StreamForge Infrastructure Dashboard**.

Para recuperar la contraseña almacenada en el Secret:

```sh
kubectl --context k3d-dev get secret streamforge-grafana-admin -n monitoring \
  -o jsonpath='{.data.grafana_admin_password}' | base64 -d
```

Las consultas PromQL principales (sustituye `dev` por `pro` en PRO) son:

```promql
up{job="kubernetes-cadvisor"}
sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="dev",container="streamforge",pod=~"streamforge-.*",cpu="total"}[5m]))
max by (pod) (container_memory_working_set_bytes{namespace="dev",container="streamforge",pod=~"streamforge-.*"})
kube_pod_status_phase{namespace="dev",pod=~"streamforge-.*"} == 1
```

Las reglas de Prometheus incluyen `PrometheusTargetDown`,
`KubeStateMetricsDown`, `StreamForgePodsMissing`, `StreamForgePodNotRunning` y
alertas de CPU/memoria altas o críticas. En PRO, Alertmanager entrega las alertas
al receptor Telegram existente. En DEV las reglas se evalúan en Prometheus, pero
Alertmanager está desactivado; no se configura ni modifica un receptor de
notificaciones de DEV.

Los PVC de Prometheus, Grafana, Loki y Alloy son persistentes; Alertmanager tiene
PVC cuando está habilitado (actualmente PRO). Sus tamaños se configuran en
`helm/streamforge-monitoring/values.yaml`; confirma el estado y espacio libre en
cada clúster antes de desplegar:

```sh
kubectl --context k3d-dev -n monitoring get pvc
kubectl --context k3d-pro -n monitoring get pvc
```

El scrape de métricas de buckets de MinIO/Silo queda desactivado por defecto:
el endpoint devuelve `403` con la autenticación actual. No se expone un endpoint
sin autenticación; habilita `prometheus.minioMetrics` solo después de configurar
un método de autenticación adecuado. cAdvisor no informa del estado de
probes/readiness de Kubernetes; el estado de fase de Pods se obtiene de
kube-state-metrics.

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
