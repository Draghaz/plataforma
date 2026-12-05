# Laboratorio (plano de control)

```bash
make pki        # material criptográfico en infra/pki/out/ (no se versiona)
make lab-up     # RabbitMQ 4.3.8 (solo TLS 1.3, mTLS, EXTERNAL) + PostgreSQL 17.12
make lab-down   # detiene; los datos quedan en los volúmenes
make lab-reset  # detiene y borra los volúmenes
```

`make pki` se niega a sobrescribir una CA existente: regenerarla invalida todos los
certificados emitidos, incluidos los de los agentes. Para hacerlo a propósito:
`make pki FORCE=1` (y después `make lab-down lab-up` para que RabbitMQ cargue los nuevos).

## Comprobación de TLS mutuo (S0-2)

```bash
P=infra/pki/out
# Con el certificado del panel: "Protocol: TLSv1.3" y "Verify return code: 0 (ok)"
openssl s_client -connect localhost:5671 -CAfile $P/ca.pem \
  -cert $P/panel/client.pem -key $P/panel/client.key -verify_return_error </dev/null

# Sin certificado: "tlsv13 alert certificate required"
(sleep 1; echo) | openssl s_client -connect localhost:5671 -CAfile $P/ca.pem
```

## Concesiones que solo valen en el laboratorio

| Concesión | Motivo | En producción |
|---|---|---|
| Clave de la CA en claro en `infra/pki/out/ca.key` | Simplicidad | Archivo cifrado en el servidor del panel (§5) |
| `rabbitmq/server.key` con permisos 0644 | En Linux el contenedor corre como `rabbitmq` (uid 999) y no puede leer un 0600 de otro usuario | 0600 con el propietario del proceso |
| Contraseña de PostgreSQL `panel-lab` en el compose | Solo local | Secreto del entorno |

## Topología

`rabbitmq/definitions.json` declara el vhost `/plataforma`, los intercambiadores
`ops.commands`, `ops.results`, `ops.heartbeats` y `ops.dlx`, las colas `panel.results`,
`panel.heartbeats` y `ops.rejected`, y el usuario `panel` (sin contraseña: entra por
EXTERNAL con `CN=panel`). Las colas de cada agente las crea el panel al enrolarlo (S1-2).
