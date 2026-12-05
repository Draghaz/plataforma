# Punto de entrada único para las tareas del proyecto (sección 4 de la guía).
# CI y desarrolladores usan los mismos objetivos: si `make test` pasa en local,
# debería pasar en CI.
#
# Los objetivos marcados como "pendiente" existen desde ya para que la interfaz
# sea estable; su implementación llega en la historia indicada.

.DEFAULT_GOAL := help
SHELL := /bin/bash

LAB_COMPOSE := infra/docker-compose.lab.yml

.PHONY: help pki lab-up lab-down lab-reset panel-dev panel-workers agent-build vm-up \
        sample-images test test-agent test-panel contracts-check eval

help: ## Muestra esta ayuda
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
	  awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

# ---------------------------------------------------------------- laboratorio

pki: ## Genera CA, certificados y clave de firma en infra/pki/out/ (FORCE=1 para regenerar)
	FORCE=$(FORCE) bash infra/pki/make-ca.sh

lab-up: ## Arranca RabbitMQ (solo TLS) y PostgreSQL y espera a que estén sanos
	@test -f infra/pki/out/rabbitmq/server.pem || { echo "Falta el material criptográfico: ejecuta 'make pki' primero"; exit 1; }
	docker compose -f $(LAB_COMPOSE) up -d --wait

lab-down: ## Detiene el laboratorio (los datos se conservan en los volúmenes)
	docker compose -f $(LAB_COMPOSE) down

lab-reset: ## Detiene el laboratorio y BORRA sus volúmenes (colas y base de datos)
	docker compose -f $(LAB_COMPOSE) down -v

vm-up: ## Crea las VM node-1 y node-2 (pendiente: S0-7)
	@echo "pendiente: S0-7"; exit 1

sample-images: ## Construye y publica v1, v2 y v2-rota (pendiente: S0-7)
	@echo "pendiente: S0-7"; exit 1

# ---------------------------------------------------------------------- panel

panel-dev: ## Instala dependencias, migra, siembra y arranca el panel
	cd panel && composer install
	cd panel && test -f .env || { cp .env.example .env && php artisan key:generate; }
	cd panel && php artisan migrate --seed
	cd panel && php artisan serve

panel-workers: ## Publicador de la bandeja de salida y consumidores (pendiente: S2/S3)
	@echo "pendiente: S2-4 y S3-1"; exit 1

# --------------------------------------------------------------------- agente

agent-build: ## Compila el agente en modo release
	cd agent && cargo build --release
# Nota: el destino final es x86_64-unknown-linux-gnu (sección 3). La compilación
# cruzada se configura en S0-7, cuando existan las VM donde ejecutarlo.

# --------------------------------------------------------------------- pruebas

test: test-agent test-panel contracts-check ## Todas las pruebas (agente, panel y contratos)

test-agent: ## Formato, análisis estático y pruebas del agente
	cd agent && cargo fmt --check
	cd agent && cargo clippy --all-targets -- -D warnings
	cd agent && cargo test

test-panel: ## Formato, análisis estático y pruebas del panel
	cd panel && composer validate --strict
	cd panel && ./vendor/bin/pint --test
	cd panel && ./vendor/bin/phpstan analyse --no-progress --memory-limit=1G
	cd panel && ./vendor/bin/pest

contracts-check: ## Valida los JSON Schema de contracts/schemas contra su metaesquema
	@schemas=$$(find contracts/schemas -name '*.json'); \
	if [ -z "$$schemas" ]; then \
	  echo "contracts/schemas está vacío: nada que validar (los esquemas llegan en S0-6)"; \
	else \
	  check-jsonschema --check-metaschema $$schemas; \
	fi

eval: ## Ejecuta un escenario: make eval SCENARIO=E4 (pendiente: S6-1)
	@echo "pendiente: S6-1"; exit 1
