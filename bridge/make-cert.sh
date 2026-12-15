#!/bin/zsh
set -euo pipefail
HERE="${0:A:h}"
LAN_IP="${LAN_IP:-192.168.1.100}"
FRP_HOST="${FRP_HOST:-}"
SAN="IP:127.0.0.1, IP:${LAN_IP}, DNS:localhost"
if [[ -n "$FRP_HOST" ]]; then
  SAN="${SAN}, IP:${FRP_HOST}"
fi
mkdir -p "$HERE/tls"
cat > "$HERE/tls/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no

[dn]
CN = claude-bridge

[v3]
basicConstraints = critical, CA:TRUE
keyUsage = critical, digitalSignature, keyEncipherment, keyCertSign
extendedKeyUsage = serverAuth
subjectAltName = ${SAN}
EOF
openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
  -keyout "$HERE/tls/bridge-key.pem" \
  -out "$HERE/tls/bridge-cert.pem" \
  -config "$HERE/tls/openssl.cnf"
chmod 600 "$HERE/tls/bridge-key.pem"
chmod 644 "$HERE/tls/bridge-cert.pem"
echo "certificate: $HERE/tls/bridge-cert.pem"
openssl x509 -in "$HERE/tls/bridge-cert.pem" -noout -subject -ext subjectAltName
