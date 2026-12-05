#!/usr/bin/env bash
# Emite un certificado de cliente firmado por la CA del laboratorio.
#   uso: infra/pki/issue-client.sh <CN>
#   salida: $OUT/clients/<CN>/{client.key, client.pem, ca.pem}
#
# Sirve para pruebas (S0-3, escenarios de eval/). Los agentes reales NO usan esto:
# generan su clave en el nodo y el panel firma su CSR en el enrolamiento (S1-2),
# de modo que la clave privada nunca sale del servidor gestionado.
set -euo pipefail

CN="${1:?uso: $0 <CN>}"
OUT="${OUT:-infra/pki/out}"
[[ -f "$OUT/ca.key" ]] || { echo "No existe $OUT/ca.key: ejecuta 'make pki' primero" >&2; exit 1; }

DIR="$OUT/clients/$CN"
mkdir -p "$DIR"
umask 077
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

openssl ecparam -name prime256v1 -genkey -noout -out "$DIR/client.key"
openssl req -new -key "$DIR/client.key" -subj "/CN=$CN" -out "$TMP/client.csr"
printf '%s\n' "basicConstraints=critical,CA:FALSE" "keyUsage=critical,digitalSignature" \
              "extendedKeyUsage=clientAuth" > "$TMP/ext.cnf"
openssl x509 -req -in "$TMP/client.csr" -CA "$OUT/ca.pem" -CAkey "$OUT/ca.key" \
  -CAserial "$OUT/ca.srl" -days 825 -sha256 -extfile "$TMP/ext.cnf" -out "$DIR/client.pem" 2>/dev/null
cp "$OUT/ca.pem" "$DIR/ca.pem"
chmod 0644 "$DIR/client.pem" "$DIR/ca.pem"

openssl verify -CAfile "$OUT/ca.pem" "$DIR/client.pem"
