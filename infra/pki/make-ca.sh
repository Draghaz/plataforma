#!/usr/bin/env bash
# PKI del laboratorio (guía §5). Genera en infra/pki/out/:
#
#   ca.pem / ca.key                  CA raíz ECDSA P-256, 10 años
#   rabbitmq/server.{pem,key}        certificado de servidor (SAN rabbit-lab, localhost)
#   rabbitmq/ca.pem                  copia de la CA para el contenedor
#   panel/client.{pem,key}           certificado de cliente CN=panel
#   panel/order-signing.{key,pub}    clave Ed25519 para firmar órdenes (se usa en S2)
#
# SOLO LABORATORIO: en producción la clave de la CA no se deja en claro en disco.
set -euo pipefail

OUT="${OUT:-infra/pki/out}"

# macOS trae LibreSSL como /usr/bin/openssl; no sirve para Ed25519 ni para
# algunas opciones de x509. Exigimos OpenSSL 3 o superior.
if ! openssl version | grep -Eq '^OpenSSL ([3-9]|[1-9][0-9])\.'; then
  echo "Se necesita OpenSSL >= 3 (encontrado: $(openssl version)). En macOS: brew install openssl" >&2
  exit 1
fi

# Regenerar la CA invalida TODOS los certificados emitidos (incluidos los de los
# agentes enrolados). Por eso no se sobrescribe sin pedirlo explícitamente.
if [[ -f "$OUT/ca.pem" && "${FORCE:-0}" != "1" ]]; then
  echo "Ya existe $OUT/ca.pem. Para regenerar TODO el material: make pki FORCE=1" >&2
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT/rabbitmq" "$OUT/panel"
umask 077                       # todo lo que se cree a partir de aquí: solo el dueño
TMP="$(mktemp -d)"              # las CSR son temporales; no se dejan en /tmp compartido
trap 'rm -rf "$TMP"' EXIT

# Firma un certificado hoja con la CA.
#   $1 = CSR   $2 = salida   $3 = extensiones X.509 (una por línea)
sign() {
  printf '%s\n' "basicConstraints=critical,CA:FALSE" \
                "keyUsage=critical,digitalSignature" "$3" > "$TMP/ext.cnf"
  openssl x509 -req -in "$1" -CA "$OUT/ca.pem" -CAkey "$OUT/ca.key" \
    -CAcreateserial -CAserial "$OUT/ca.srl" -days 825 -sha256 \
    -extfile "$TMP/ext.cnf" -out "$2" 2>/dev/null
}

echo "→ CA raíz (ECDSA P-256)"
openssl ecparam -name prime256v1 -genkey -noout -out "$OUT/ca.key"
openssl req -x509 -new -key "$OUT/ca.key" -sha256 -days 3650 \
  -subj "/CN=Plataforma Lab CA" -out "$OUT/ca.pem"

echo "→ Servidor RabbitMQ (CN=rabbit-lab)"
openssl ecparam -name prime256v1 -genkey -noout -out "$OUT/rabbitmq/server.key"
openssl req -new -key "$OUT/rabbitmq/server.key" -subj "/CN=rabbit-lab" -out "$TMP/rmq.csr"
sign "$TMP/rmq.csr" "$OUT/rabbitmq/server.pem" \
  "$(printf 'subjectAltName=DNS:rabbit-lab,DNS:localhost\nextendedKeyUsage=serverAuth')"
cp "$OUT/ca.pem" "$OUT/rabbitmq/ca.pem"

echo "→ Cliente del panel (CN=panel)"
openssl ecparam -name prime256v1 -genkey -noout -out "$OUT/panel/client.key"
openssl req -new -key "$OUT/panel/client.key" -subj "/CN=panel" -out "$TMP/panel.csr"
sign "$TMP/panel.csr" "$OUT/panel/client.pem" "extendedKeyUsage=clientAuth"

echo "→ Clave Ed25519 de firma de órdenes"
openssl genpkey -algorithm ed25519 -out "$OUT/panel/order-signing.key"
openssl pkey -in "$OUT/panel/order-signing.key" -pubout -out "$OUT/panel/order-signing.pub"

# Los certificados y claves públicas no son secretos: lectura para todos.
# El contenedor de RabbitMQ corre con otro usuario y necesita leer su clave;
# en el laboratorio se acepta 0644 para server.key (ver infra/README.md).
chmod 0755 "$OUT" "$OUT/rabbitmq" "$OUT/panel"
chmod 0644 "$OUT"/ca.pem "$OUT"/rabbitmq/*.pem "$OUT"/panel/*.pem "$OUT"/panel/*.pub \
           "$OUT/rabbitmq/server.key"

echo "→ Comprobación de la cadena"
openssl verify -CAfile "$OUT/ca.pem" "$OUT/rabbitmq/server.pem" "$OUT/panel/client.pem"
echo "Material generado en $OUT/"
