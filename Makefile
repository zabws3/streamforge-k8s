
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

.PHONY: help build build-app build-storage clean import-dev import-pro create-dev create-pro create-clusters delete-dev delete-pro delete-clusters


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

# Crear cluster DEV
create-dev:
	k3d cluster create dev \
		--servers 1 \
		--agents 1 \
		-p "8081:80@loadbalancer"

# Crear cluster PRO
create-pro:
	k3d cluster create pro \
		--servers 1 \
		--agents 1 \
		-p "8080:80@loadbalancer"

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
