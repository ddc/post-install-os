#!/usr/bin/env bash

set -euo pipefail

#########################################################
# Fallback values, replaced by VARS_FILE (group_vars/all/certs.yml) when it exists
CA_DAYS=3650
SERVER_DAYS=825
CA_KEY_BITS=4096
SERVER_KEY_BITS=3072
SUBJECT_BASE="/C=BR/ST=SP/L=SaoPaulo/O=Local/OU=IT"
CA_COMMON_NAME="Local CA"
SERVER_COMMON_NAME="localhost"
CA_FILENAME="local_ca"
SERVER_FILENAME="local_server"
### Separate multiple values with spaces
DNS_NAMES="localhost rpi"
IP_ADDRESSES="127.0.0.1 192.168.1.100"
#########################################################
#########################################################
#########################################################
CERT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VARS_DIR="${CERT_DIR}/../group_vars/all"
VARS_FILE="${VARS_DIR}/certs.yml"
#########################################################
RED='\033[1;91m'
GREEN='\033[1;92m'
BLUE='\033[1;94m'
NC='\033[0m'
#########################################################

fail() {
    echo -e "${RED}Error: $1${NC}" >&2
    exit 1
}

clean_value() {
    sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^"(.*)"$/\1/; s/^'\''(.*)'\''$/\1/'
}

resolve_variables() {
    local line match name value pattern='\{\{ *([A-Za-z0-9_]+) *\}\}'
    while IFS= read -r line; do
        while [[ "${line}" =~ ${pattern} ]]; do
            match="${BASH_REMATCH[0]}"
            name="${BASH_REMATCH[1]}"
            value=$(cat "${VARS_DIR}"/*.yml | sed -nE "s/^${name}:[[:space:]]*//p" | clean_value)
            [[ -n "${value}" && "${value}" != *"{{"* ]] || fail "could not resolve ${name} from ${VARS_DIR}"
            line=${line/"${match}"/${value}}
        done
        echo "${line}"
    done
}

get_value() {
    local value
    value=$(sed -nE "s/^$1:[[:space:]]*//p" "${VARS_FILE}" | clean_value | resolve_variables)
    [[ -n "${value}" ]] || fail "$1 is not set in ${VARS_FILE}"
    echo "${value}"
}

get_list() {
    local values
    values=$(awk -v key="$1:" '
        $1 == key { inside = 1; next }
        inside && /^[[:space:]]*-[[:space:]]+/ { sub(/^[[:space:]]*-[[:space:]]+/, ""); print; next }
        inside && /^[^[:space:]#]/ { exit }
    ' "${VARS_FILE}" | clean_value | resolve_variables)
    [[ -n "${values}" ]] || fail "$1 has no items in ${VARS_FILE}"
    echo "${values}"
}

expiry() {
    openssl x509 -in "$1" -noout -enddate | cut -d= -f2
}

NEW_CA=false
case "${1:-}" in
    "") ;;
    --new-ca) NEW_CA=true ;;
    *) fail "unknown argument '$1' (only --new-ca is supported)" ;;
esac

SETTINGS_SOURCE="script defaults"
if [[ -f "${VARS_FILE}" ]]; then
    SETTINGS_SOURCE="${VARS_FILE}"
    CA_DAYS=$(get_value certs_ca_days)
    SERVER_DAYS=$(get_value certs_server_days)
    CA_KEY_BITS=$(get_value certs_ca_key_bits)
    SERVER_KEY_BITS=$(get_value certs_server_key_bits)
    SUBJECT_BASE=$(get_value certs_subject_base)
    CA_COMMON_NAME=$(get_value certs_ca_common_name)
    SERVER_COMMON_NAME=$(get_value certs_server_common_name)
    CA_FILENAME=$(get_value certs_ca_filename)
    SERVER_FILENAME=$(get_value certs_server_filename)
    DNS_NAMES=$(get_list certs_dns_names)
    IP_ADDRESSES=$(get_list certs_ip_addresses)
fi

CA_CRT="${CERT_DIR}/${CA_FILENAME}.crt"
CA_KEY="${CERT_DIR}/${CA_FILENAME}.key"

umask 077
WORK_DIR=$(mktemp -d)
trap 'rm -rf "${WORK_DIR}"' EXIT

echo ""
echo -e "${BLUE}TLS Certificate Generator${NC}"
echo "Settings: ${SETTINGS_SOURCE}"
echo ""

if [[ "${NEW_CA}" == false && ( -f "${CA_CRT}" || -f "${CA_KEY}" ) ]]; then
    [[ -f "${CA_CRT}" && -f "${CA_KEY}" ]] \
        || fail "only one of ${CA_FILENAME}.crt and ${CA_FILENAME}.key exists. Restore the other or use --new-ca"
    openssl x509 -in "${CA_CRT}" -noout -checkend "$((SERVER_DAYS * 86400))" >/dev/null \
        || fail "the CA expires on $(expiry "${CA_CRT}"), before a ${SERVER_DAYS}-day server certificate. Lower SERVER_DAYS (certs_server_days) or use --new-ca"
    echo -e "---> ${GREEN}Reusing the existing CA${NC}"
    cp "${CA_CRT}" "${CA_KEY}" "${WORK_DIR}/"
else
    ((CA_DAYS >= SERVER_DAYS)) || fail "CA_DAYS (certs_ca_days) must not be lower than SERVER_DAYS (certs_server_days)"
    echo "---> Creating CA"
    NEW_CA=true
    openssl genpkey -algorithm RSA -pkeyopt "rsa_keygen_bits:${CA_KEY_BITS}" \
        -out "${WORK_DIR}/${CA_FILENAME}.key" 2>/dev/null \
        || fail "could not create the CA key. Check CA_KEY_BITS (certs_ca_key_bits)"
    cat > "${WORK_DIR}/ca.cnf" <<CNF
[ req ]
distinguished_name = req_distinguished_name
x509_extensions = v3_ca

[ req_distinguished_name ]

[ v3_ca ]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
CNF
    openssl req -new -x509 -sha256 -days "${CA_DAYS}" \
        -key "${WORK_DIR}/${CA_FILENAME}.key" \
        -out "${WORK_DIR}/${CA_FILENAME}.crt" \
        -subj "${SUBJECT_BASE}/CN=${CA_COMMON_NAME}" \
        -config "${WORK_DIR}/ca.cnf"
fi

echo "---> Creating server certificate"
{
    echo "[v3_req]"
    echo "authorityKeyIdentifier = keyid,issuer"
    echo "subjectKeyIdentifier = hash"
    echo "basicConstraints = CA:FALSE"
    echo "keyUsage = digitalSignature, keyEncipherment"
    echo "extendedKeyUsage = serverAuth"
    echo "subjectAltName = @alt_names"
    echo ""
    echo "[alt_names]"
    awk '{ for (i = 1; i <= NF; i++) print "DNS." ++n " = " $i }' <<< "${DNS_NAMES}"
    awk '{ for (i = 1; i <= NF; i++) print "IP." ++n " = " $i }' <<< "${IP_ADDRESSES}"
} > "${WORK_DIR}/server.ext"

openssl genpkey -algorithm RSA -pkeyopt "rsa_keygen_bits:${SERVER_KEY_BITS}" \
    -out "${WORK_DIR}/${SERVER_FILENAME}.key" 2>/dev/null \
    || fail "could not create the server key. Check SERVER_KEY_BITS (certs_server_key_bits)"
openssl req -new -key "${WORK_DIR}/${SERVER_FILENAME}.key" -out "${WORK_DIR}/server.csr" \
    -subj "/CN=${SERVER_COMMON_NAME}"
openssl x509 -req -sha256 -days "${SERVER_DAYS}" \
    -in "${WORK_DIR}/server.csr" \
    -CA "${WORK_DIR}/${CA_FILENAME}.crt" \
    -CAkey "${WORK_DIR}/${CA_FILENAME}.key" \
    -CAcreateserial \
    -extfile "${WORK_DIR}/server.ext" \
    -extensions v3_req \
    -out "${WORK_DIR}/${SERVER_FILENAME}.crt" 2>/dev/null \
    || fail "could not sign the server certificate. Check DNS_NAMES (certs_dns_names) and IP_ADDRESSES (certs_ip_addresses)"
cat "${WORK_DIR}/${SERVER_FILENAME}.key" "${WORK_DIR}/${SERVER_FILENAME}.crt" > "${WORK_DIR}/${SERVER_FILENAME}.pem"

openssl verify -CAfile "${WORK_DIR}/${CA_FILENAME}.crt" "${WORK_DIR}/${SERVER_FILENAME}.crt" >/dev/null \
    || fail "the new certificate does not verify against the CA"

if [[ "${NEW_CA}" == true ]]; then
    install -m 600 "${WORK_DIR}/${CA_FILENAME}.key" "${CA_KEY}"
    install -m 644 "${WORK_DIR}/${CA_FILENAME}.crt" "${CA_CRT}"
fi
install -m 600 "${WORK_DIR}/${SERVER_FILENAME}.key" "${WORK_DIR}/${SERVER_FILENAME}.pem" "${CERT_DIR}/"
install -m 644 "${WORK_DIR}/${SERVER_FILENAME}.crt" "${CERT_DIR}/"

echo ""
echo -e "${GREEN}Files are in ${CERT_DIR}${NC}"
echo "  ${CA_FILENAME}.crt      import this one in the browser, expires $(expiry "${CA_CRT}")"
echo "  ${CA_FILENAME}.key      CA private key, keep it on this machine"
echo "  ${SERVER_FILENAME}.crt  expires $(expiry "${CERT_DIR}/${SERVER_FILENAME}.crt")"
echo "  ${SERVER_FILENAME}.key"
echo "  ${SERVER_FILENAME}.pem"
echo ""
if [[ "${NEW_CA}" == true ]]; then
    echo -e "${GREEN}---> Import ${CA_FILENAME}.crt as a trusted authority:${NC}"
    echo "  Chrome:  Settings > Privacy and security > Security > Manage certificates"
    echo "  Firefox: Settings > Privacy & Security > View Certificates > Authorities > Import"
    echo "  macOS:   open it in Keychain Access and set Always Trust"
    echo ""
fi
