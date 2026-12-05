//! Spike S0-3: lapin 4.x con certificado de cliente y mecanismo EXTERNAL.
//!
//! Responde a una sola pregunta: cómo se conecta lapin a RabbitMQ identificándose
//! con un certificado (sin contraseña). La respuesta queda en docs/adr/0011.
//! Esto NO es código del agente; S1-4 reutilizará solo el patrón.
//!
//! Preparación (desde la raíz del repositorio, con `make lab-up`):
//!   infra/pki/issue-client.sh test-agent
//!   y el usuario test-agent sin contraseña (ver docs/adr/0011).
//!
//! Uso (desde agent/):
//!   cargo run --example tls_spike             # publica y consume un mensaje y termina
//!   cargo run --example tls_spike -- loop     # bucle con reconexión (reinicia RabbitMQ)
//!
//! Variables opcionales:
//!   AMQP_URL  (por defecto amqps://localhost:5671/%2Fplataforma?auth_mechanism=external)
//!   TLS_DIR   (por defecto ../infra/pki/out/clients/test-agent)

use std::{
    env, fs,
    path::Path,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use futures_lite::StreamExt;
use lapin::{
    BasicProperties, Confirmation, Connection, ConnectionProperties,
    options::{
        BasicAckOptions, BasicConsumeOptions, BasicPublishOptions, ConfirmSelectOptions,
        QueueDeclareOptions,
    },
    tcp::{OwnedIdentity, OwnedTLSConfig},
    types::FieldTable,
};

type Res<T> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

const DEFAULT_URL: &str = "amqps://localhost:5671/%2Fplataforma?auth_mechanism=external";
const DEFAULT_TLS_DIR: &str = "../infra/pki/out/clients/test-agent";

/// Identidad TLS del cliente. Lo que se comprueba en el spike:
/// - `OwnedIdentity::PKCS8` acepta el certificado y la clave en PEM tal cual los
///   genera OpenSSL. Pese al nombre, la clave puede estar en SEC1
///   (`BEGIN EC PRIVATE KEY`): lapin la lee con `PrivateKeyDer::from_pem_slice`.
/// - `cert_chain` es la CA en la que confiamos para verificar al SERVIDOR.
fn tls_config(dir: &Path) -> Res<OwnedTLSConfig> {
    Ok(OwnedTLSConfig {
        identity: Some(OwnedIdentity::PKCS8 {
            pem: fs::read(dir.join("client.pem"))?,
            key: fs::read(dir.join("client.key"))?,
        }),
        cert_chain: Some(fs::read_to_string(dir.join("ca.pem"))?),
    })
}

/// El mecanismo EXTERNAL se pide en la URL (`?auth_mechanism=external`): el
/// usuario no va en la URL, RabbitMQ lo toma del CN del certificado.
async fn connect() -> Res<Connection> {
    let url = env::var("AMQP_URL").unwrap_or_else(|_| DEFAULT_URL.into());
    let dir = env::var("TLS_DIR").unwrap_or_else(|_| DEFAULT_TLS_DIR.into());
    let conn = Connection::connect_with_config(
        &url,
        ConnectionProperties::default(),
        tls_config(Path::new(&dir))?,
        lapin::runtime::default_runtime()?,
    )
    .await?;
    Ok(conn)
}

/// Modo `once`: el criterio de aceptación.
async fn once() -> Res<()> {
    let conn = connect().await?;
    println!("✔ conectado (TLS mutuo + EXTERNAL)");

    let ch = conn.create_channel().await?;
    // Confirmaciones del intermediario: cada publicación recibe un ack/nack.
    ch.confirm_select(ConfirmSelectOptions::default()).await?;

    // Cola temporal: exclusiva de esta conexión y se borra al cerrarla.
    let queue = format!("spike.{}", std::process::id());
    let temp = QueueDeclareOptions {
        exclusive: true,
        auto_delete: true,
        ..Default::default()
    };
    ch.queue_declare(queue.as_str().into(), temp, FieldTable::default())
        .await?;
    println!("✔ cola temporal {queue} declarada");

    let mut consumer = ch
        .basic_consume(
            queue.as_str().into(),
            "spike".into(),
            BasicConsumeOptions::default(),
            FieldTable::default(),
        )
        .await?;

    let confirm = ch
        .basic_publish(
            "".into(), // intercambiador por defecto: enruta por nombre de cola
            queue.as_str().into(),
            BasicPublishOptions::default(),
            b"hola desde test-agent",
            BasicProperties::default().with_delivery_mode(2),
        )
        .await? // la publicación salió hacia el intermediario
        .await?; // el intermediario la confirmó
    match confirm {
        Confirmation::Ack(_) => println!("✔ publicación confirmada (ack)"),
        other => return Err(format!("publicación no confirmada: {other:?}").into()),
    }

    let delivery = tokio::time::timeout(Duration::from_secs(5), consumer.next())
        .await
        .map_err(|_| "no llegó ningún mensaje en 5 s")?
        .ok_or("el consumidor se cerró")??;
    println!(
        "✔ mensaje consumido: {:?}",
        String::from_utf8_lossy(&delivery.data)
    );
    delivery.ack(BasicAckOptions::default()).await?;

    conn.close(200, "fin del spike".into()).await?;
    Ok(())
}

/// Modo `loop`: bucle de reconexión de la guía §8. Reintenta SIEMPRE, con espera
/// min(2^n s, 60 s) + jitter, y en cada conexión vuelve a declarar la cola y a
/// registrar el consumidor.
async fn reconnect_loop() -> ! {
    let mut attempt: u32 = 0;
    loop {
        match session(&mut attempt).await {
            Ok(()) => eprintln!("✖ la conexión se cerró"),
            Err(e) => eprintln!("✖ sesión terminada: {e}"),
        }
        let wait = backoff(attempt);
        eprintln!("… reintento {} en {:.1} s", attempt + 1, wait.as_secs_f32());
        tokio::time::sleep(wait).await;
        attempt = attempt.saturating_add(1);
    }
}

fn backoff(attempt: u32) -> Duration {
    let base = 2u64.saturating_pow(attempt).min(60);
    // Jitter: evita que todos los agentes reconecten a la vez tras una caída.
    // En el spike basta con los nanosegundos del reloj; el agente usará `rand`.
    let jitter_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| u64::from(d.subsec_nanos()) % 1000)
        .unwrap_or(0);
    Duration::from_secs(base) + Duration::from_millis(jitter_ms)
}

async fn session(attempt: &mut u32) -> Res<()> {
    let conn = connect().await?;
    *attempt = 0; // conexión lograda: la espera vuelve a empezar desde 1 s
    println!("✔ conectado");

    let ch = conn.create_channel().await?;
    ch.confirm_select(ConfirmSelectOptions::default()).await?;
    let queue = "spike.loop";
    let temp = QueueDeclareOptions {
        exclusive: true,
        auto_delete: true,
        ..Default::default()
    };
    ch.queue_declare(queue.into(), temp, FieldTable::default())
        .await?;
    let mut consumer = ch
        .basic_consume(
            queue.into(),
            "spike".into(),
            BasicConsumeOptions::default(),
            FieldTable::default(),
        )
        .await?;
    println!("✔ consumidor registrado en {queue}");

    let mut tick = tokio::time::interval(Duration::from_secs(3));
    let mut n = 0u32;
    loop {
        tokio::select! {
            _ = tick.tick() => {
                n += 1;
                let body = format!("mensaje {n}");
                ch.basic_publish(
                    "".into(),
                    queue.into(),
                    BasicPublishOptions::default(),
                    body.as_bytes(),
                    BasicProperties::default(),
                )
                .await?
                .await?;
                println!("→ publicado: {body}");
            }
            delivery = consumer.next() => {
                let delivery = delivery.ok_or("el consumidor se cerró")??;
                println!("← consumido: {}", String::from_utf8_lossy(&delivery.data));
                delivery.ack(BasicAckOptions::default()).await?;
            }
        }
    }
}

#[tokio::main]
async fn main() -> Res<()> {
    match env::args().nth(1).as_deref() {
        None | Some("once") => once().await,
        Some("loop") => tokio::select! {
            _ = reconnect_loop() => unreachable!(),
            _ = tokio::signal::ctrl_c() => { println!("\nfin"); Ok(()) }
        },
        Some(other) => Err(format!("modo desconocido: {other} (once | loop)").into()),
    }
}
