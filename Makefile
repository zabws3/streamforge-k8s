```makefile
# ==========================================
# StreamForge - Práctica 3 Kubernetes
# ==========================================

APP_NAME := streamforge
APP_VERSION := 1.0
IMAGE := $(APP_NAME):$(APP_VERSION)
DOCKERFILE := app/Dockerfile

.PHONY: help build clean import-dev import-pro

help:
	@echo "Comandos disponibles:"
	@echo "  make build       Construir imagen Docker"
	@echo "  make import-dev  Importar imagen al cluster DEV"
	@echo "  make import-pro  Importar imagen al cluster PRO"
	@echo "  make clean       Eliminar imagen Docker local"

# Construir imagen
build:
	docker build -t $(IMAGE) -f $(DOCKERFILE) ./app

# Importar imagen en Kubernetes DEV
import-dev:
	k3d image import $(IMAGE) -c dev

# Importar imagen en Kubernetes PRO
import-pro:
	k3d image import $(IMAGE) -c pro

# Eliminar imagen local
clean:
	docker rmi $(IMAGE)
```