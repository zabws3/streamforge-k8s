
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

.PHONY: help build build-app build-storage clean import-dev import-pro create-dev create-pro create-clusters delete-dev delete-pro delete-clusters setup deploy-infra deploy-infra-dev deploy-infra-pro validate-infra validate-infra-dev validate-infra-pro deploy-app deploy-app-dev deploy-app-pro validate-app validate-app-dev validate-app-pro

help:
	@echo "Comandos disponibles:"
	@echo "  make build          Construir imágenes de App y Silo"
	@echo "  make build-app      Construir imagen de StreamForge"
	@echo "  make build-storage  Construir imagen de Silo"
	@echo "  make import-dev     Importar imágenes al cluster DEV"
	@echo "  make import-pro     Importar imágenes al cluster PRO"
	@echo "  make create-dev     Crear cluster DEV"
	@echo "  make create-pro     Crear cluster PRO"
	@echo "  make create-clusters Crear ambos clusters"
	@echo "  make delete-dev     Eliminar cluster DEV"
	@echo "  make delete-pro     Eliminar cluster PRO"
	@echo "  make delete-clusters Eliminar ambos clusters"
	@echo "  make setup          Preparar clusters, namespaces y Secrets"
	@echo "  make deploy-app     Construir, importar y desplegar StreamForge en DEV y PRO"
	@echo "  make validate-app   Validar rollouts, endpoints, probes y dependencias de StreamForge"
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
	kubectl --context k3d-dev create secret generic streamforge-secrets \
		-n dev \
		--from-env-file=k8s/dev/secrets.env \
		--dry-run=client -o yaml | kubectl --context k3d-dev apply -f -

	@echo "Creando Secret PRO..."
	@test -f k8s/pro/secrets.env || (echo "ERROR: falta k8s/pro/secrets.env" && exit 1)
	kubectl --context k3d-pro create secret generic streamforge-secrets \
		-n pro \
		--from-env-file=k8s/pro/secrets.env \
		--dry-run=client -o yaml | kubectl --context k3d-pro apply -f -

# Desplegar la infraestructura de ambos entornos
deploy-infra: deploy-infra-dev deploy-infra-pro

deploy-infra-dev: build import-dev
	kubectl --context k3d-dev get secret streamforge-secrets -n dev -o name >/dev/null
	kubectl --context k3d-dev apply -f k8s/dev/configmap.yaml -f k8s/dev/mysql.yaml -f k8s/dev/silo.yaml

deploy-infra-pro: build import-pro
	kubectl --context k3d-pro get secret streamforge-secrets -n pro -o name >/dev/null
	kubectl --context k3d-pro apply -f k8s/pro/configmap.yaml -f k8s/pro/mysql.yaml -f k8s/pro/silo.yaml -f k8s/pro/redis.yaml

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

# Desplegar StreamForge (infraestructura y Secrets existentes se reutilizan)
deploy-app: deploy-app-dev deploy-app-pro

deploy-app-dev: build-app
	kubectl --context k3d-dev get secret streamforge-secrets -n dev -o name >/dev/null
	kubectl --context k3d-dev get configmap streamforge-config -n dev -o name >/dev/null
	k3d image import $(IMAGE) -c dev
	kubectl --context k3d-dev apply -f k8s/dev/app.yaml

deploy-app-pro: build-app
	kubectl --context k3d-pro get secret streamforge-secrets -n pro -o name >/dev/null
	kubectl --context k3d-pro get configmap streamforge-config -n pro -o name >/dev/null
	k3d image import $(IMAGE) -c pro
	kubectl --context k3d-pro apply -f k8s/pro/app.yaml

# Validar el rollout y probar endpoints/dependencias desde cada réplica
validate-app: validate-app-dev validate-app-pro

validate-app-dev:
	kubectl --context k3d-dev rollout status deployment/streamforge -n dev --timeout=3m || { kubectl --context k3d-dev get pods,services,endpoints -n dev -o wide; kubectl --context k3d-dev get events -n dev --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-dev get deployment/streamforge service/streamforge endpoints/streamforge -n dev -o wide
	@for pod in $$(kubectl --context k3d-dev get pods -n dev -l app=streamforge -o jsonpath='{.items[*].metadata.name}'); do \
		echo "Validando $$pod"; \
		kubectl --context k3d-dev exec -n dev "$$pod" -- node -e '(async()=>{for(const path of ["/live","/ready","/health"]){const r=await fetch("http://127.0.0.1:3000"+path);console.log(path,r.status);if(!r.ok)process.exitCode=1}const r=await fetch(process.env.MINIO_ENDPOINT+"/minio/health/ready");console.log("silo",r.status);if(!r.ok)process.exitCode=1;if(process.env.REDIS_HOST){console.error("REDIS_HOST must be unset in DEV");process.exitCode=1}else console.log("Redis disabled in DEV")})().catch(e=>{console.error(e.message);process.exit(1)})' || exit 1; \
	done

validate-app-pro:
	kubectl --context k3d-pro rollout status deployment/streamforge -n pro --timeout=3m || { kubectl --context k3d-pro get pods,services,endpoints -n pro -o wide; kubectl --context k3d-pro get events -n pro --sort-by=.lastTimestamp | tail -n 20; exit 1; }
	kubectl --context k3d-pro get deployment/streamforge service/streamforge endpoints/streamforge -n pro -o wide
	@for pod in $$(kubectl --context k3d-pro get pods -n pro -l app=streamforge -o jsonpath='{.items[*].metadata.name}'); do \
		echo "Validando $$pod"; \
		kubectl --context k3d-pro exec -n pro "$$pod" -- node -e '(async()=>{for(const path of ["/live","/ready","/health"]){const r=await fetch("http://127.0.0.1:3000"+path);console.log(path,r.status);if(!r.ok)process.exitCode=1}const r=await fetch(process.env.MINIO_ENDPOINT+"/minio/health/ready");console.log("silo",r.status);if(!r.ok)process.exitCode=1;if(!process.env.REDIS_HOST||!process.env.REDIS_PORT){console.error("Redis env missing in PRO");process.exitCode=1}else console.log("Redis env configured")})().catch(e=>{console.error(e.message);process.exit(1)})' || exit 1; \
	done
