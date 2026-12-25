#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT_PASSWORD="${CERT_PASSWORD:-PhotoSort-Local-2026}"
CER_OUT="${SCRIPT_DIR}/PhotoSort-LocalCert.cer"
PFX_OUT="${SCRIPT_DIR}/PhotoSort-LocalCert.pfx"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

CNF_FILE="${TMP_DIR}/openssl.cnf"
KEY_FILE="${TMP_DIR}/photosort.key"
PEM_FILE="${TMP_DIR}/photosort.pem"

cat > "$CNF_FILE" <<'EOF'
[req]
default_bits = 4096
default_md = sha256
prompt = no
distinguished_name = dn
x509_extensions = v3_codesign

[dn]
CN = PhotoSort Local Code Signing
O = PhotoSort
C = UA

[v3_codesign]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, digitalSignature, keyCertSign
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
EOF

echo "Generating 4096-bit RSA Authenticode Code Signing certificate..."
openssl req -x509 -newkey rsa:4096 -nodes \
  -keyout "$KEY_FILE" \
  -out "$PEM_FILE" \
  -days 3650 \
  -sha256 \
  -config "$CNF_FILE" \
  -extensions v3_codesign

echo "Exporting public certificate (DER): $CER_OUT"
openssl x509 -in "$PEM_FILE" -outform DER -out "$CER_OUT"

echo "Exporting PKCS#12 bundle (PFX): $PFX_OUT"
openssl pkcs12 -export \
  -inkey "$KEY_FILE" \
  -in "$PEM_FILE" \
  -out "$PFX_OUT" \
  -name "PhotoSort Local Code Signing" \
  -passout "pass:${CERT_PASSWORD}"

chmod 600 "$PFX_OUT"
chmod 644 "$CER_OUT"

echo "Done:"
ls -lh "$CER_OUT" "$PFX_OUT"
openssl x509 -inform DER -in "$CER_OUT" -noout -subject -dates -fingerprint -sha256
