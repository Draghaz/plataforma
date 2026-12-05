# Plataforma de despliegue con agentes

Prototipo (MVP) de una plataforma que despliega aplicaciones Laravel en servidores
remotos mediante agentes. El **panel** (Laravel) decide y firma órdenes, **RabbitMQ**
las conserva y entrega, y el **agente** (Rust) las valida, ejecuta y verifica.

La referencia técnica es la *Guía de desarrollo* del proyecto.

## Estructura

| Carpeta | Contenido |
|---|---|
| `agent/` | Agente en Rust (binario único) |
| `panel/` | Panel en Laravel 13 |
| `contracts/` | Fuente única de los mensajes: `schemas/` (JSON Schema) y `vectors/` (vectores de firma) |
| `infra/` | Laboratorio: RabbitMQ, PostgreSQL, PKI y aprovisionamiento de VM |
| `sample-app/` | App Laravel de prueba (v1, v2 y v2-rota) |
| `eval/` | Scripts de los escenarios E1–E12 |
| `docs/adr/` | Decisiones de arquitectura (`NNNN-titulo.md`, ver `0000-plantilla.md`) |

## Requisitos

- Rust (con `rustup`; la versión la fija `agent/rust-toolchain.toml`)
- PHP ≥ 8.4 con `sodium`, `openssl`, `pgsql`, `pdo_pgsql`, y Composer
- Docker con el plugin Compose v2
- GNU Make

## Arrancar el laboratorio

```bash
make help          # lista todos los objetivos

make pki           # genera CA, certificados y clave de firma (infra/pki/out/)
make lab-up        # arranca RabbitMQ (solo TLS 1.3, mTLS) y PostgreSQL
make panel-dev     # composer install, migraciones, seeders y php artisan serve
make agent-build   # compila el agente en modo release
make lab-down      # detiene el laboratorio (detalles en infra/README.md)
```

Los objetivos marcados con una historia todavía no están implementados y lo indican
al ejecutarlos.

## Pruebas

```bash
make test          # agente + panel + contratos: lo mismo que ejecuta CI
```

## Cómo se trabaja

- `main` está protegida: todo entra por PR, sin push directo, y solo con
  el CI en verde (`agent`, `panel`, `contracts`, `gitleaks`).
- Una rama corta por historia: `feat/S3-2-diario`, `fix/E5-reconcile`.
- Commits con Conventional Commits y ámbito: `feat(agent): …`, `fix(panel): …`,
  `docs(adr): …`.
- Nunca se versionan claves, certificados ni `.env` (`.gitignore` + gitleaks en CI).
