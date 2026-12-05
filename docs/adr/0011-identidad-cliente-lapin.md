# 0011 · Identidad de cliente TLS en lapin: PEM (variante `PKCS8`)

- Estado: aceptada
- Fecha: 2026-12-05
- Historia: S0-3 (spike)
- Requisitos relacionados: RS-01, RNF-02
- Relacionada con: ADR 0001 (el agente inicia la conexión), ADR 0005 (TLS mutuo y EXTERNAL)

## Contexto

El agente se autentica ante RabbitMQ con TLS 1.3 mutuo y el mecanismo SASL `EXTERNAL`:
el nombre de usuario es el CN de su certificado y no hay contraseña (ADR 0005). La guía
(§3, §12) dejaba abierto cómo carga lapin 4.x la identidad de cliente, PEM o PKCS#12, y
lo señalaba como el principal riesgo del hito H1.

Versiones probadas: lapin 4.13.0 (tcp-stream 0.34.19, rustls 0.23.48), RabbitMQ 4.3.8 sobre
Erlang/OTP 27.

## Decisión

El agente carga su identidad en **PEM** con `OwnedIdentity::PKCS8 { pem, key }` y pide
EXTERNAL en la URL con `?auth_mechanism=external`. No se usa PKCS#12.

Fragmento mínimo que funciona (completo en `agent/examples/tls_spike.rs`):

```rust
use lapin::{Connection, ConnectionProperties, tcp::{OwnedIdentity, OwnedTLSConfig}};

let tls = OwnedTLSConfig {
    identity: Some(OwnedIdentity::PKCS8 {
        pem: std::fs::read("client.pem")?, // certificado del agente (hoja primero)
        key: std::fs::read("client.key")?, // clave privada, sin cifrar
    }),
    cert_chain: Some(std::fs::read_to_string("ca.pem")?), // CA para verificar al servidor
};
let conn = Connection::connect_with_config(
    "amqps://rabbit-lab:5671/%2Fplataforma?auth_mechanism=external",
    ConnectionProperties::default(),
    tls,
    lapin::runtime::default_runtime()?,
).await?;
```

Hallazgos del spike:

1. **La variante `PKCS8` acepta claves SEC1.** Pese a su nombre, lapin lee la clave con
   `rustls_pki_types::PrivateKeyDer::from_pem_slice`, que admite PKCS#8 (`BEGIN PRIVATE KEY`),
   SEC1 (`BEGIN EC PRIVATE KEY`) y PKCS#1. La clave ECDSA P-256 que genera `openssl ecparam`
   (y la que generará `rcgen` en el enrolamiento) sirve tal cual, sin convertirla.
2. **`cert_chain` es la confianza en el servidor**, no parte de la identidad del cliente:
   contiene la CA de la plataforma, con la que se verifica el certificado de RabbitMQ.
3. **El usuario no va en la URL.** Con `auth_mechanism=external` RabbitMQ toma el usuario
   del CN (`ssl_cert_login_from = common_name`).
4. **La reconexión automática de lapin no se usa.** `ConnectionProperties::enable_auto_recover()`
   existe, pero se rinde tras 16 intentos y vuelve a declarar la topología por su cuenta.
   El agente necesita reintentar sin límite (escenario E2) y reconciliar su diario en cada
   reconexión (§8). Se usa un bucle propio con espera `min(2^n s, 60 s)` + jitter, que vuelve
   a crear canal, cola y consumidor. Probado reiniciando RabbitMQ.

## Comprobación (cómo repetirla)

Desde la raíz del repositorio, con `make lab-up`:

```bash
infra/pki/issue-client.sh test-agent
rmq() { docker compose -f infra/docker-compose.lab.yml exec -T rabbitmq rabbitmqctl -q "$@"; }
rmq add_user test-agent "$(openssl rand -hex 16)" && rmq clear_password test-agent
rmq set_permissions -p /plataforma test-agent '^spike\.' '^(spike\..*|amq\.default)$' '^spike\.'

cd agent
cargo run --example tls_spike              # publica con confirmación y consume
cargo run --example tls_spike -- loop      # y en otra terminal:
#   docker compose -f infra/docker-compose.lab.yml restart rabbitmq
rmq list_connections user auth_mechanism ssl_protocol peer_cert_subject
```

| Prueba | Resultado |
|---|---|
| Publicar con confirmación y consumir como `test-agent` | `ack` del intermediario y mensaje recibido |
| Vista del servidor | `test-agent  EXTERNAL  tlsv1.3  CN=test-agent  /plataforma` |
| Reinicio de RabbitMQ con el bucle activo | Reintentos 1 s → 2 s → 4 s; reconecta, vuelve a registrar el consumidor y los mensajes siguen |
| Certificado `CN=test-agent` de otra CA, incluso con el mismo nombre de CA | El servidor responde `unknown_ca` y la conexión falla |
| Contraseña para `test-agent` | `invalid credentials`: el usuario no tiene contraseña |

## Alternativas descartadas

- **PKCS#12 (`OwnedIdentity::PKCS12`).** También está soportado, pero obliga a generar un
  `.p12` en el enrolamiento y a guardar su contraseña en otro sitio, que sería un secreto más
  sin ningún beneficio. Queda como plan B si una versión futura de lapin dejara de aceptar PEM.
- **Backend TLS `openssl` o cliente `amqprs`.** No hacen falta, porque rustls funciona.

## Consecuencias

- El enrolamiento (S1-3) guarda `client.pem`, `client.key` (0600) y `ca.pem` en
  `/var/lib/agent/tls/` y no necesita convertir formatos.
- La clave privada del agente queda sin cifrar en disco. Su protección son los permisos del
  sistema de archivos y el usuario `agent`, como ya asumía la guía (§8).
- rustls usa por defecto el proveedor criptográfico `aws-lc-rs`, cuyo crate `aws-lc-sys`
  compila código C. La compilación cruzada a `x86_64-unknown-linux-gnu` (S0-7) tendrá que
  contar con ello. La alternativa es la característica `rustls--ring` de lapin.
- `lapin`, `tokio` y `futures-lite` son por ahora dependencias de desarrollo y solo las usa
  el ejemplo. Pasan a `[dependencies]` en S1-4.
- El usuario `test-agent` y su certificado son solo de prueba y no están en
  `definitions.json`. Con `make lab-reset` desaparecen.
