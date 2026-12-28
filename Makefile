
# ==========================================
# StreamForge - Práctica 3 Kubernetes
# ==========================================

APP_NAME := streamforge
APP_VERSION := 1.0
IMAGE := $(APP_NAME):$(APP_VERSION)
DOCKERFILE := app/Dockerfile

STORAGE_NAME := streamforge-silo
STORAGE_VERSION := 1.0
STORAGE_IMAGE := $(STORAGE_NAME):$(STORAGE_VERSION)
STORAGE_DOCKERFILE := storage/Dockerfile

INGRESS_PROXY_NAME := streamforge-ingress-proxy
INGRESS_PROXY_IMAGE := nginx:alpine

.PHONY: help build build-app build-storage clean import-dev import-pro import-silo-dev import-silo-pro create-dev create-pro create-clusters delete-dev delete-pro delete-clusters setup deploy-infra deploy-infra-dev deploy-infra-pro deploy-silo-dev deploy-silo-pro upload-media upload-media-dev upload-media-pro upload-media-env validate-infra validate-infra-dev validate-infra-pro init-db-dev init-db-pro init-db deploy-app deploy-app-dev deploy-app-pro deploy-ingress deploy-ingress-dev deploy-ingress-pro start-ingress-proxy validate-ingress validate-app validate-app-dev validate-app-pro silo-dev silo-pro test validate-monitoring-chart deploy-monitoring deploy-monitoring-dev deploy-monitoring-pro sync-monitoring-grafana-secret-dev sync-monitoring-grafana-secret-pro sync-monitoring-telegram-secret-pro

help:
	@echo "Comandos disponibles:"
	@echo "  make build          Construir imágenes de App y Silo"
	@echo "  make build-app      Construir imagen de StreamForge"
	@echo "  make build-storage  Construir imagen de Silo"
	@echo "  make deploy-silo-dev Importar/desplegar Silo y subir vídeos en DEV"
	@echo "  make deploy-silo-pro Importar/desplegar Silo y subir vídeos en PRO"
	@echo "  make import-dev     Importar imágenes al cluster DEV"
	@echo "  make import-pro     Importar imágenes al cluster PRO"
	@echo "  make create-dev     Crear cluster DEV"
	@echo "  make create-pro     Crear cluster PRO"
	@echo "  make create-clusters Crear ambos clusters"
	@echo "  make delete-dev     Eliminar cluster DEV"
	@echo "  make delete-pro     Eliminar cluster PRO"
	@echo "  make delete-clusters Eliminar ambos clusters"
	@echo "  make setup          Preparar clusters, namespaces y Secrets"
	@echo "  make deploy-infra   Desplegar infraestructura y cargar media en DEV y PRO"
	@echo "  make upload-media   Volver a cargar media en Silo DEV y PRO"
	@echo "  make deploy-app     Construir, importar y desplegar StreamForge en DEV y PRO"
	@echo "  make deploy-ingress Publicar DEV y PRO en app.dev.localhost y app.pro.localhost"
	@echo "  make validate-ingress Comprobar acceso HTTP a ambas aplicaciones"
	@echo "  make init-db        Inicializar/verificar el esquema MySQL en DEV y PRO"
	@echo "  make validate-app   Validar rollouts, endpoints, probes y dependencias de StreamForge"
	@echo "  make validate-monitoring-chart Validar el Helm Chart de monitorización"
	@echo "  make deploy-monitoring Desplegar monitorización en DEV y PRO con Helm"
	@echo "  make deploy-monitoring-dev Desplegar monitorización en DEV"
	@echo "  make sync-monitoring-grafana-secret-dev Crear/actualizar credenciales Grafana en DEV"
	@echo "  make sync-monitoring-grafana-secret-pro Crear/actualizar credenciales Grafana en PRO"
	@echo "  make sync-monitoring-telegram-secret-pro Sincronizar el Secret Telegram de PRO desde archivo local"
	@echo "  make deploy-monitoring-pro Desplegar monitorización en PRO con Helm"
	@echo "  make clean          Eliminar imágenes Docker locales"

# Construir ambas imágenes
build: build-app build-storage

# Construir aplicación
build-app:
	docker build -t $(IMAGE) -f $(DOCKERFILE) ./app

# Construir almacenamiento Silo
build-storage:
	docker build -t $(STORAGE_IMAGE) -f $(STORAGE_DOCKERFILE) ./storage

# Importar imágenes en Kubernetes DEV
import-dev:
	k3d image import $(IMAGE) $(STORAGE_IMAGE) -c dev

# Importar imágenes en Kubernetes PRO
import-pro:
	k3d image import $(IMAGE) $(STORAGE_IMAGE) -c pro

import-silo-dev:
	k3d image import $(STORAGE_IMAGE) -c dev

import-silo-pro:
	k3d image import $(STORAGE_IMAGE) -c pro

# Eliminar imágenes locales
clean:
	docker rmi $(IMAGE) $(STORAGE_IMAGE)

# Crear cluster DEV si no existe
create-dev:
	@if ! k3d cluster list -o json | grep -q '"name":"dev"'; then \
		k3d cluster create dev --servers 1 --agents 1 -p "8081:80@loadbalancer"; \
	else \
		echo "El cluster DEV ya existe"; \
	fi

# Crear cluster PRO si no existe
create-pro:
	@if ! k3d cluster list -o json | grep -q '"name":"pro"'; then \
		k3d cluster create pro --servers 1 --agents 1 -p "8080:80@loadbalancer"; \
	else \
		echo "El cluster PRO ya existe"; \
	fi

# Crear ambos clusters
create-clusters: create-dev create-pro

# Eliminar cluster DEV
delete-dev:
	k3d cluster delete dev

# Eliminar cluster PRO
delete-pro:
	k3d cluster delete pro

# Eliminar ambos clusters
delete-clusters: delete-dev delete-pro

# Preparar infraestructura inicial
setup: create-clusters
	@echo "Creando namespaces..."
	kubectl --context k3d-dev create namespace dev --dry-run=client -o yaml | kubectl --context k3d-dev apply -f -
	kubectl --context k3d-dev create namespace monitoring --dry-run=client -o yaml | kubectl --context k3d-dev apply -f -
	kubectl --context k3d-pro create namespace pro --dry-run=client -o yaml | kubectl --context k3d-pro apply -f -
	kubectl --context k3d-pro create namespace monitoring --dry-run=client -o yaml | kubectl --context k3d-pro apply -f -

	@echo "Creando Secret DEV..."
	@test -f k8s/dev/secrets.env || (echo "ERROR: falta k8s/dev/secrets.env" && exit 1)
	@set -eu; \
	tmp=$$(mktemp); \
	trap 'rm -f "$$tmp"' EXIT; \
	chmod 600 "$$tmp"; \
	awk -F= '$$1 != "grafana_admin_user" && $$1 != "grafana_admin_password" { print }' k8s/dev/secrets.env > "$$tmp"; \
	kubectl --context k3d-dev create secret generic streamforge-secrets \
		-n dev \
		--from-env-file="$$tmp" \
		--dry-run=client -o yaml | kubectl --context k3d-dev apply -f -

	@echo "Creando Secret PRO..."
	@test -f k8s/pro/secrets.env || (echo "ERROR: falta k8s/pro/secrets.env" && exit 1)
	@set -eu; \
	tmp=$$(mktemp); \
	trap 'rm -f "$$tmp"' EXIT; \
	chmod 600 "$$tmp"; \
	awk -F= '$$1 != "telegram_bot_token" && $$1 != "telegram_chat_id" && $$1 != "grafana_admin_user" && $$1 != "grafana_admin_password" { print }' k8s/pro/secrets.env > "$$tmp"; \
	kubectl --context k3d-pro create secret generic streamforge-secrets \
		-n pro \
		--from-env-file="$$tmp" \
		--dry-run=client -o yaml | kubectl --context k3d-pro apply -f -

# Desplegar la infraestructura de ambos entornos
# Construir una sola vez; desplegar ambos entornos y cargar el vídeo en cada Silo.
deploy-infra: build deploy-infra-dev deploy-infra-pro

deploy-infra-dev: import-dev
	kubectl --context k3d-dev get secret streamforge-secrets -n dev -o name >/dev/null
	kubectl --context k3d-dev apply -f k8s/dev/configmap.yaml -f k8s/dev/mysql.yaml -f k8s/dev/silo.yaml
	kubectl --context k3d-dev rollout status deployment/silo -n dev --timeout=10m
	$(MAKE) upload-media-dev

deploy-infra-pro: import-pro
	kubectl --context k3d-pro get secret streamforge-secrets -n pro -o name >/dev/null
	kubectl --context k3d-pro apply -f k8s/pro/configmap.yaml -f k8s/pro/mysql.yaml -f k8s/pro/silo.yaml -f k8s/pro/redis.yaml
	kubectl --context k3d-pro rollout status deployment/silo -n pro --timeout=10m
	$(MAKE) upload-media-pro

# Desplegar Silo sin reaplicar los demás componentes de infraestructura.
deploy-silo-dev: import-silo-dev
	kubectl --context k3d-dev apply -f k8s/dev/silo.yaml
	kubectl --context k3d-dev rollout restart deployment/silo -n dev
	kubectl --context k3d-dev rollout status deployment/silo -n dev --timeout=10m
	$(MAKE) upload-media-dev

deploy-silo-pro: import-silo-pro
	kubectl --context k3d-pro apply -f k8s/pro/silo.yaml
	kubectl --context k3d-pro rollout restart deployment/silo -n pro
	kubectl --context k3d-pro rollout status deployment/silo -n pro --timeout=10m
	$(MAKE) upload-media-pro

# Subir MPD/M4S directamente desde la máquina local usando mc pipe.
# No requiere tar, find ni copiar directorios dentro de la imagen minimalista de Silo.
upload-media: upload-media-dev upload-media-pro

upload-media-dev: CONTEXT = k3d-dev
upload-media-dev: NAMESPACE = dev
upload-media-dev: LABEL = DEV
upload-media-dev: upload-media-env

upload-media-pro: CONTEXT = k3d-pro
upload-media-pro: NAMESPACE = pro
upload-media-pro: LABEL = PRO
upload-media-pro: upload-media-env

upload-media-env:
	@test -d media/video || (echo "ERROR: no existe media/video" && exit 1)
	@set -eu; \
	 POD=$$(kubectl --context $(CONTEXT) get pods -n $(NAMESPACE) -l app=silo -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{" "}{.status.containerStatuses[0].ready}{"\n"}{end}' | awk '$$2 == "Running" && $$3 == "true" { print $$1; exit }'); \
	 test -n "$$POD" || { echo "ERROR: no hay un Pod de Silo $(LABEL) Running y Ready" >&2; exit 1; }; \
	 echo "Subiendo archivos MPD/M4S desde media/video a Silo $(LABEL) ($$POD)..."; \
	 mpd_count=$$(find media/video -type f -name '*.mpd' | wc -l); \
	 m4s_count=$$(find media/video -type f -name '*.m4s' | wc -l); \
	 test "$$mpd_count" -gt 0 || (echo "ERROR: no hay archivos .mpd en media/video" && exit 1); \
	 test "$$m4s_count" -gt 0 || (echo "ERROR: no hay archivos .m4s en media/video" && exit 1); \
	 find media/video -type f -name '*.mpd' | while IFS= read -r file; do \
	   relative=$${file#media/video/}; \
	   echo "Subiendo manifiesto: $$relative"; \
	   cat "$$file" | kubectl --context $(CONTEXT) exec -i -n $(NAMESPACE) "$$POD" -- sh -c "MC_CONFIG_DIR=/tmp/.mc mc pipe 'streamforge/streamforge-manifests/video/$$relative'" || exit 1; \
	 done; \
	 find media/video -type f -name '*.m4s' | while IFS= read -r file; do \
	   relative=$${file#media/video/}; \
	   echo "Subiendo segmento: $$relative"; \
	   cat "$$file" | kubectl --context $(CONTEXT) exec -i -n $(NAMESPACE) "$$POD" -- sh -c "MC_CONFIG_DIR=/tmp/.mc mc pipe 'streamforge/streamforge-chunks/video/$$relative'" || exit 1; \
	 done
# Esperar a que los servicios de infraestructura estén preparados
validate-infra: validate-infra-dev validate-infra-pro

validate-infra-dev:
	@if kubectl --context k3d-dev get nodes -o jsonpath='{range .items[*]}{range .spec.taints[*]}{.key}{"\n"}{end}{end}' | grep -q '^node.kubernetes.io/disk-pressure$$'; then \
		echo "ERROR: DiskPressure taint blocks scheduling in k3d-dev"; \
		kubectl --context k3d-dev get nodes -o wide; \
		kubectl --context k3d-dev get pods,pvc -n dev -o wide; \
		kubectl --context k3d-dev get events -n dev --sort-by=.lastTimestamp | tail -n 15; \
		exit 1; \
	fi
	kubectl --context k3d-dev rollout status statefulset/mysql -n dev --timeout=5m || { kubectl --context k3d-dev get pods,pvc -n dev -o wide; kubectl --context k3d-dev get events -n dev --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-dev rollout status deployment/silo -n dev --timeout=10m || { kubectl --context k3d-dev get pods,pvc -n dev -o wide; kubectl --context k3d-dev get events -n dev --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-dev get pods,services,pvc -n dev -o wide

validate-infra-pro:
	@if kubectl --context k3d-pro get nodes -o jsonpath='{range .items[*]}{range .spec.taints[*]}{.key}{"\n"}{end}{end}' | grep -q '^node.kubernetes.io/disk-pressure$$'; then \
		echo "ERROR: DiskPressure taint blocks scheduling in k3d-pro"; \
		kubectl --context k3d-pro get nodes -o wide; \
		kubectl --context k3d-pro get pods,pvc -n pro -o wide; \
		kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 15; \
		exit 1; \
	fi
	kubectl --context k3d-pro rollout status statefulset/mysql -n pro --timeout=5m || { kubectl --context k3d-pro get pods,pvc -n pro -o wide; kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-pro rollout status deployment/silo -n pro --timeout=10m || { kubectl --context k3d-pro get pods,pvc -n pro -o wide; kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-pro rollout status deployment/redis -n pro --timeout=5m || { kubectl --context k3d-pro get pods,pvc -n pro -o wide; kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-pro get pods,services,pvc -n pro -o wide

# Inicializar el esquema en cada base existente. El Job se recrea en cada ejecución;
# el SQL usa DDL/semillas no destructivas y los PVC no se modifican.
init-db: init-db-dev init-db-pro

init-db-dev:
	kubectl --context k3d-dev get secret streamforge-secrets -n dev -o name >/dev/null
	kubectl --context k3d-dev get configmap streamforge-config -n dev -o name >/dev/null
	@if kubectl --context k3d-dev get deployment streamforge -n dev -o name >/dev/null 2>&1; then \
		kubectl --context k3d-dev scale deployment/streamforge --replicas=0 -n dev; \
		kubectl --context k3d-dev rollout status deployment/streamforge -n dev --timeout=2m || exit 1; \
	fi
	kubectl --context k3d-dev create configmap streamforge-schema -n dev --from-file=init.sql=db/init.sql --dry-run=client -o yaml | kubectl --context k3d-dev apply -f -
	kubectl --context k3d-dev delete job streamforge-schema -n dev --ignore-not-found=true
	kubectl --context k3d-dev apply -f k8s/dev/init-schema.yaml
	kubectl --context k3d-dev wait --for=condition=complete job/streamforge-schema -n dev --timeout=15m || { kubectl --context k3d-dev describe job/streamforge-schema -n dev; kubectl --context k3d-dev logs job/streamforge-schema -n dev --all-containers=true; exit 1; }
	kubectl --context k3d-dev logs job/streamforge-schema -n dev
	@if kubectl --context k3d-dev get deployment streamforge -n dev -o name >/dev/null 2>&1; then \
		k3d image import $(IMAGE) -c dev; \
		kubectl --context k3d-dev apply -f k8s/dev/app.yaml; \
		kubectl --context k3d-dev rollout status deployment/streamforge -n dev --timeout=3m || exit 1; \
	fi

init-db-pro:
	kubectl --context k3d-pro get secret streamforge-secrets -n pro -o name >/dev/null
	kubectl --context k3d-pro get configmap streamforge-config -n pro -o name >/dev/null
	@if kubectl --context k3d-pro get deployment streamforge -n pro -o name >/dev/null 2>&1; then \
		kubectl --context k3d-pro scale deployment/streamforge --replicas=0 -n pro; \
		kubectl --context k3d-pro rollout status deployment/streamforge -n pro --timeout=2m || exit 1; \
	fi
	kubectl --context k3d-pro create configmap streamforge-schema -n pro --from-file=init.sql=db/init.sql --dry-run=client -o yaml | kubectl --context k3d-pro apply -f -
	kubectl --context k3d-pro delete job streamforge-schema -n pro --ignore-not-found=true
	kubectl --context k3d-pro apply -f k8s/pro/init-schema.yaml
	kubectl --context k3d-pro wait --for=condition=complete job/streamforge-schema -n pro --timeout=15m || { kubectl --context k3d-pro describe job/streamforge-schema -n pro; kubectl --context k3d-pro logs job/streamforge-schema -n pro --all-containers=true; exit 1; }
	kubectl --context k3d-pro logs job/streamforge-schema -n pro
	@if kubectl --context k3d-pro get deployment streamforge -n pro -o name >/dev/null 2>&1; then \
		k3d image import $(IMAGE) -c pro; \
		kubectl --context k3d-pro apply -f k8s/pro/app.yaml; \
		kubectl --context k3d-pro rollout status deployment/streamforge -n pro --timeout=3m || exit 1; \
	fi

# Desplegar StreamForge solo después de inicializar/verificar el esquema.
# Si ya está desplegada, se retira temporalmente del Service mientras corre el Job.
deploy-app: deploy-app-dev deploy-app-pro

deploy-app-dev: build-app
	kubectl --context k3d-dev get secret streamforge-secrets -n dev -o name >/dev/null
	kubectl --context k3d-dev get configmap streamforge-config -n dev -o name >/dev/null
	$(MAKE) init-db-dev
	k3d image import $(IMAGE) -c dev
	kubectl --context k3d-dev apply -f k8s/dev/app.yaml

deploy-app-pro: build-app
	kubectl --context k3d-pro get secret streamforge-secrets -n pro -o name >/dev/null
	kubectl --context k3d-pro get configmap streamforge-config -n pro -o name >/dev/null
	$(MAKE) init-db-pro
	k3d image import $(IMAGE) -c pro
	kubectl --context k3d-pro apply -f k8s/pro/app.yaml

# Publicar DEV y PRO mediante sus controladores Traefik existentes.
deploy-ingress: deploy-ingress-dev deploy-ingress-pro start-ingress-proxy

deploy-ingress-dev:
	kubectl --context k3d-dev apply -f k8s/dev/ingress.yaml

deploy-ingress-pro:
	kubectl --context k3d-pro apply -f k8s/pro/ingress.yaml

# Un único puerto 80 del host enruta por dominio a los puertos publicados por k3d.
start-ingress-proxy:
	@if docker container inspect $(INGRESS_PROXY_NAME) >/dev/null 2>&1; then \
		if [ "$$(docker inspect -f '{{.State.Running}}' $(INGRESS_PROXY_NAME))" = "true" ]; then \
			docker exec $(INGRESS_PROXY_NAME) nginx -t && docker exec $(INGRESS_PROXY_NAME) nginx -s reload; \
		else \
			docker start $(INGRESS_PROXY_NAME) >/dev/null && docker exec $(INGRESS_PROXY_NAME) nginx -t; \
		fi; \
	else \
		docker run -d --name $(INGRESS_PROXY_NAME) --restart unless-stopped \
			-p 80:80 --add-host=host.docker.internal:host-gateway \
			-v "$(CURDIR)/k8s/ingress-proxy.conf:/etc/nginx/conf.d/default.conf:ro" \
			$(INGRESS_PROXY_IMAGE); \
	fi

validate-ingress:
	kubectl --context k3d-dev get ingress streamforge -n dev
	kubectl --context k3d-pro get ingress streamforge -n pro
	curl --retry 10 --retry-connrefused --retry-delay 2 --retry-max-time 30 --fail --silent --show-error -o /dev/null http://app.dev.localhost/
	curl --retry 10 --retry-connrefused --retry-delay 2 --retry-max-time 30 --fail --silent --show-error -o /dev/null http://app.pro.localhost/
	@dev_response=$$(curl --retry 10 --retry-connrefused --retry-delay 2 --retry-max-time 30 --fail --silent --show-error http://app.dev.localhost/health) || exit 1; \
		echo "DEV: $$dev_response"; \
		printf '%s' "$$dev_response" | grep -q '"cache":"disabled"' || { echo "ERROR: app.dev.localhost no parece llegar a DEV"; exit 1; }; \
		pro_response=$$(curl --retry 10 --retry-connrefused --retry-delay 2 --retry-max-time 30 --fail --silent --show-error http://app.pro.localhost/health) || exit 1; \
		echo "PRO: $$pro_response"; \
		printf '%s' "$$pro_response" | grep -q '"cache":"connected"' || { echo "ERROR: app.pro.localhost no parece llegar a PRO"; exit 1; }

# Validar el rollout y probar endpoints/dependencias desde cada réplica
validate-app: validate-app-dev validate-app-pro

validate-app-dev:
	kubectl --context k3d-dev wait --for=condition=complete job/streamforge-schema -n dev --timeout=15m
	kubectl --context k3d-dev rollout status deployment/streamforge -n dev --timeout=3m || { kubectl --context k3d-dev get pods,services,endpoints -n dev -o wide; kubectl --context k3d-dev get events -n dev --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-dev get deployment/streamforge service/streamforge endpoints/streamforge -n dev -o wide
	@for pod in $$(kubectl --context k3d-dev get pods -n dev -l app=streamforge -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.metadata.name}{" "}{end}'); do \
		echo "Validando $$pod"; \
		kubectl --context k3d-dev exec -n dev "$$pod" -- node -e '(async()=>{for(const path of ["/live","/ready","/health"]){const r=await fetch("http://127.0.0.1:3000"+path);console.log(path,r.status);if(!r.ok)process.exitCode=1}const r=await fetch(process.env.MINIO_ENDPOINT+"/minio/health/ready");console.log("silo",r.status);if(!r.ok)process.exitCode=1;if(process.env.REDIS_HOST){console.error("REDIS_HOST must be unset in DEV");process.exitCode=1}else console.log("Redis disabled in DEV")})().catch(e=>{console.error(e.message);process.exit(1)})' || exit 1; \
	done

validate-app-pro:
	kubectl --context k3d-pro wait --for=condition=complete job/streamforge-schema -n pro --timeout=15m
	kubectl --context k3d-pro rollout status deployment/streamforge -n pro --timeout=3m || { kubectl --context k3d-pro get pods,services,endpoints -n pro -o wide; kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-pro get deployment/streamforge service/streamforge endpoints/streamforge -n pro -o wide
	@for pod in $$(kubectl --context k3d-pro get pods -n pro -l app=streamforge -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.metadata.name}{" "}{end}'); do \
		echo "Validando $$pod"; \
		kubectl --context k3d-pro exec -n pro "$$pod" -- node -e '(async()=>{for(const path of ["/live","/ready","/health"]){const r=await fetch("http://127.0.0.1:3000"+path);console.log(path,r.status);if(!r.ok)process.exitCode=1}const r=await fetch(process.env.MINIO_ENDPOINT+"/minio/health/ready");console.log("silo",r.status);if(!r.ok)process.exitCode=1;if(!process.env.REDIS_HOST||!process.env.REDIS_PORT){console.error("Redis env missing in PRO");process.exitCode=1}else console.log("Redis env configured")})().catch(e=>{console.error(e.message);process.exit(1)})' || exit 1; \
	done

test:
	node --test tests/kubernetes-dependencies.test.js
	$(MAKE) validate-app
	$(MAKE) validate-ingress

# Abrir la consola web de Silo en DEV/PRO; port-forward permanece en primer plano.
silo-dev:
	kubectl --context k3d-dev port-forward -n dev service/silo 9001:9001

silo-pro:
	kubectl --context k3d-pro port-forward -n pro service/silo 9001:9001

# Validar chart y manifiestos sin crear ni modificar recursos.
validate-monitoring-chart:
	helm lint helm/streamforge-monitoring -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-dev.yaml
	helm lint helm/streamforge-monitoring -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-pro.yaml
	helm template streamforge-monitoring helm/streamforge-monitoring --namespace monitoring --dry-run=server --kube-context k3d-dev -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-dev.yaml >/dev/null
	helm template streamforge-monitoring helm/streamforge-monitoring --namespace monitoring --dry-run=server --kube-context k3d-pro -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-pro.yaml >/dev/null

# Cada contexto mantiene su propia Release; PRO necesita las credenciales Telegram en un Secret previo.
deploy-monitoring: deploy-monitoring-dev deploy-monitoring-pro

deploy-monitoring-dev:
	@if kubectl --context k3d-dev get nodes -o jsonpath='{range .items[*]}{range .status.conditions[?(@.type=="DiskPressure")]}{.status}{"\n"}{end}{end}' | grep -q '^True$$'; then echo "ERROR: k3d-dev has DiskPressure; monitoring deployment stopped"; kubectl --context k3d-dev get nodes; exit 1; fi
	$(MAKE) sync-monitoring-grafana-secret-dev
	helm upgrade --install streamforge-monitoring helm/streamforge-monitoring --kube-context k3d-dev --namespace monitoring -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-dev.yaml

deploy-monitoring-pro:
	@if kubectl --context k3d-pro get nodes -o jsonpath='{range .items[*]}{range .status.conditions[?(@.type=="DiskPressure")]}{.status}{"\n"}{end}{end}' | grep -q '^True$$'; then echo "ERROR: k3d-pro has DiskPressure; monitoring deployment stopped"; kubectl --context k3d-pro get nodes; exit 1; fi
	$(MAKE) sync-monitoring-grafana-secret-pro
	$(MAKE) sync-monitoring-telegram-secret-pro
	helm upgrade --install streamforge-monitoring helm/streamforge-monitoring --kube-context k3d-pro --namespace monitoring -f helm/streamforge-monitoring/values.yaml -f helm/streamforge-monitoring/values-pro.yaml

sync-monitoring-grafana-secret-dev:
	@test -f k8s/dev/secrets.env || (echo "ERROR: falta k8s/dev/secrets.env" && exit 1)
	@set -eu; \
	tmp=$$(mktemp); \
	trap 'rm -f "$$tmp"' EXIT; \
	chmod 600 "$$tmp"; \
	awk -F= '\
		$$1 == "grafana_admin_user" || $$1 == "grafana_admin_password" { \
			value = substr($$0, index($$0, "=") + 1); \
			if (value == "") bad = 1; \
			count[$$1]++; \
			print; \
		} \
		END { \
			if (bad || count["grafana_admin_user"] != 1 || count["grafana_admin_password"] != 1) exit 1; \
		}' k8s/dev/secrets.env > "$$tmp" || { echo "ERROR: Grafana keys missing, empty, or duplicated in k8s/dev/secrets.env" >&2; exit 1; }; \
	kubectl --context k3d-dev create secret generic streamforge-grafana-admin \
		-n monitoring \
		--from-env-file="$$tmp" \
		--dry-run=client -o yaml | kubectl --context k3d-dev apply -f -

sync-monitoring-grafana-secret-pro:
	@test -f k8s/pro/secrets.env || (echo "ERROR: falta k8s/pro/secrets.env" && exit 1)
	@set -eu; \
	tmp=$$(mktemp); \
	trap 'rm -f "$$tmp"' EXIT; \
	chmod 600 "$$tmp"; \
	awk -F= '\
		$$1 == "grafana_admin_user" || $$1 == "grafana_admin_password" { \
			value = substr($$0, index($$0, "=") + 1); \
			if (value == "") bad = 1; \
			count[$$1]++; \
			print; \
		} \
		END { \
			if (bad || count["grafana_admin_user"] != 1 || count["grafana_admin_password"] != 1) exit 1; \
		}' k8s/pro/secrets.env > "$$tmp" || { echo "ERROR: Grafana keys missing, empty, or duplicated in k8s/pro/secrets.env" >&2; exit 1; }; \
	kubectl --context k3d-pro create secret generic streamforge-grafana-admin \
		-n monitoring \
		--from-env-file="$$tmp" \
		--dry-run=client -o yaml | kubectl --context k3d-pro apply -f -

sync-monitoring-telegram-secret-pro:
	@test -f k8s/pro/secrets.env || (echo "ERROR: falta k8s/pro/secrets.env" && exit 1)
	@set -eu; \
	tmp=$$(mktemp); \
	trap 'rm -f "$$tmp"' EXIT; \
	chmod 600 "$$tmp"; \
	awk -F= '\
		$$1 == "telegram_bot_token" || $$1 == "telegram_chat_id" { \
			value = substr($$0, index($$0, "=") + 1); \
			if (value == "") bad = 1; \
			count[$$1]++; \
			print; \
		} \
		END { \
			if (bad || count["telegram_bot_token"] != 1 || count["telegram_chat_id"] != 1) exit 1; \
		}' k8s/pro/secrets.env > "$$tmp" || { echo "ERROR: Telegram keys missing, empty, or duplicated in k8s/pro/secrets.env" >&2; exit 1; }; \
	kubectl --context k3d-pro create secret generic streamforge-telegram \
		-n monitoring \
		--from-env-file="$$tmp" \
		--dry-run=client -o yaml | kubectl --context k3d-pro apply -f -