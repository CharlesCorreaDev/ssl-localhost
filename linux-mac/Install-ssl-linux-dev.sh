#!/usr/bin/env bash
# ================================================================
#  SSL-SETUP.SH
#  Gera certificados SSL wildcard para uso local (Apache, Nginx, etc)
#  Domínios cobertos: *.test, *.local, *.localhost, localhost
#  Autor: Charles Corrêa
#  Versão: 1.0 — Linux e macOS
#
#  Execução:
#    chmod +x ssl-setup.sh
#    sudo ./ssl-setup.sh
#
#  Compatibilidade:
#    Linux : Ubuntu, Debian, Fedora, Arch — registra CA via update-ca-certificates
#    macOS : registra CA via security add-trusted-cert (Keychain)
# ================================================================

set -euo pipefail

# ================================================================
#  PASSO 1 — CONFIGURAÇÕES GERAIS
#
#  Estrutura de diretórios gerada:
#    ~/ssl-dev/
#    ├── _CA/            → chave e certificado da Autoridade Certificadora
#    ├── _Certificado/   → wildcard.key, .csr, .crt e .pfx
#    └── ssl-log.txt     → log de execução
#
#  Nota: no Linux/macOS o OpenSSL já vem instalado nativamente.
#  O script detecta e usa o do sistema — sem download automático.
# ================================================================

BASE_DIR="$HOME/ssl-dev"
DIR_CA="$BASE_DIR/_CA"
DIR_CERT="$BASE_DIR/_Certificado"
LOG_FILE="$BASE_DIR/ssl-log.txt"
CA_NAME="Dev Local CA"
WILDCARD_CONF="$BASE_DIR/wildcard.conf"
TMP_SAN="$BASE_DIR/san-tmp.txt"

CA_PEM="$DIR_CA/devCA.pem"
CA_KEY="$DIR_CA/devCA.key"
CA_SRL="$DIR_CA/devCA.srl"

CERT_KEY="$DIR_CERT/wildcard.key"
CERT_CSR="$DIR_CERT/wildcard.csr"
CERT_CRT="$DIR_CERT/wildcard.crt"
CERT_PFX="$DIR_CERT/wildcard.pfx"

# Detecta o sistema operacional uma vez
OS_TYPE="$(uname -s)"

# Cria os diretórios necessários
mkdir -p "$BASE_DIR" "$DIR_CA" "$DIR_CERT"

# Inicia o log
{
    echo "==============================="
    echo "SSL SETUP LOG - $(date)"
    echo "==============================="
} > "$LOG_FILE"

# ================================================================
#  SUB-FUNÇÕES: LOG e RUN
# ================================================================

log() {
    local level="$1"
    local message="$2"
    local line="[$level] $message"
    echo "$line"
    echo "$line" >> "$LOG_FILE"
}

# Executa um comando, loga e captura saída.
# Encerra o script em caso de falha (set -e já faz isso,
# mas o log explícito ajuda no diagnóstico).
run() {
    log "CMD" "$*"
    if ! "$@" >> "$LOG_FILE" 2>&1; then
        log "ERROR" "Falha ao executar: $*"
        exit 1
    fi
}

# ================================================================
#  PASSO 2 — VERIFICAÇÃO DE PRIVILÉGIO ADMINISTRATIVO
#  Necessário para registrar a CA no sistema e escrever
#  nos diretórios de certificados confiáveis.
# ================================================================

if [[ $EUID -ne 0 ]]; then
    log "ERROR" "Execute com sudo: sudo ./ssl-setup.sh"
    exit 1
fi

log "INFO" "Admin OK (root)"

# ================================================================
#  PASSO 3 — DETECÇÃO DO OPENSSL
#  No Linux/macOS o OpenSSL geralmente já está disponível.
#  Verifica a versão e alerta se for inferior a 1.1.x.
# ================================================================

log "INFO" "Detectando OpenSSL"

if ! command -v openssl &>/dev/null; then
    log "ERROR" "OpenSSL nao encontrado. Instale com:"
    log "ERROR" "  Ubuntu/Debian : sudo apt install openssl"
    log "ERROR" "  Fedora/RHEL   : sudo dnf install openssl"
    log "ERROR" "  Arch          : sudo pacman -S openssl"
    log "ERROR" "  macOS         : brew install openssl"
    exit 1
fi

OPENSSL_EXE="$(command -v openssl)"
OPENSSL_VER="$($OPENSSL_EXE version)"

log "INFO" "OpenSSL valido: $OPENSSL_EXE"
log "INFO" "Versao: $OPENSSL_VER"

# ================================================================
#  PASSO 4 — CONFIGURAÇÃO DO AMBIENTE OPENSSL
#  Garante que OPENSSL_CONF aponta para um .cnf válido.
#  Detecta automaticamente o caminho do cnf padrão do sistema
#  em vez de criar um do zero — no Linux/macOS o cnf já existe
#  e costuma ter os providers configurados corretamente.
# ================================================================

log "INFO" "Configurando ambiente OPENSSL_CONF"

# Tenta detectar o cnf padrão da instalação atual
SYSTEM_CNF="$($OPENSSL_EXE version -d 2>/dev/null | grep -o '".*"' | tr -d '"')/openssl.cnf"

if [[ -f "$SYSTEM_CNF" ]]; then
    export OPENSSL_CONF="$SYSTEM_CNF"
    log "INFO" "OPENSSL_CONF detectado: $OPENSSL_CONF"
else
    # Fallback: cria um cnf mínimo local se o do sistema não for encontrado
    LOCAL_CNF="$BASE_DIR/openssl.cnf"
    log "WARN" "cnf do sistema nao encontrado. Criando local em $LOCAL_CNF"
    cat > "$LOCAL_CNF" <<'EOF'
HOME                    = .
oid_section             = new_oids

[ new_oids ]

[ ca ]
default_ca              = CA_default

[ CA_default ]
default_days            = 365
default_md              = sha256
policy                  = policy_match

[ policy_match ]
countryName             = match
stateOrProvinceName     = match
organizationName        = match
organizationalUnitName  = optional
commonName              = supplied
emailAddress            = optional

[ req ]
default_bits            = 2048
default_md              = sha256
distinguished_name      = req_distinguished_name
x509_extensions         = v3_ca
string_mask             = utf8only
prompt                  = no

[ req_distinguished_name ]

[ v3_ca ]
subjectKeyIdentifier    = hash
authorityKeyIdentifier  = keyid:always,issuer
basicConstraints        = critical, CA:true
keyUsage                = critical, digitalSignature, cRLSign, keyCertSign

[ v3_req ]
basicConstraints        = CA:FALSE
keyUsage                = nonRepudiation, digitalSignature, keyEncipherment

[ usr_cert ]
basicConstraints        = CA:FALSE

[ crl_ext ]
authorityKeyIdentifier  = keyid:always

[ ocsp ]
basicConstraints        = CA:FALSE
keyUsage                = nonRepudiation, digitalSignature, keyEncipherment
extendedKeyUsage        = OCSPSigning
EOF
    export OPENSSL_CONF="$LOCAL_CNF"
    log "INFO" "OPENSSL_CONF local criado: $OPENSSL_CONF"
fi

run openssl version

# ================================================================
#  PASSO 5 — CRIAÇÃO DA CA LOCAL
#  Arquivos gerados em: ~/ssl-dev/_CA/
#
#  Verifica integridade da CA existente antes de reutilizar.
#  Se ausente ou corrompida: remove do sistema, apaga arquivos
#  locais e recria do zero.
# ================================================================

CA_OK=0
if [[ -f "$CA_PEM" && -f "$CA_KEY" ]]; then
    if openssl verify -CAfile "$CA_PEM" "$CA_PEM" &>/dev/null; then
        CA_OK=1
    fi
fi

if [[ $CA_OK -eq 0 ]]; then
    log "INFO" "Criando CA local"

    # ============================================================
    #  PASSO 5.1 — LIMPEZA DA CA ANTIGA NO SISTEMA
    #  Linux: remove o .pem do diretório de CAs locais confiáveis
    #         e roda update-ca-certificates para atualizar o bundle.
    #  macOS: remove da Keychain via security delete-certificate.
    #
    #  Browsers como Chrome no Linux usam o NSS (certutil da libnss)
    #  — veja o comentário no passo 5.2 para detalhes.
    # ============================================================
    log "INFO" "Removendo CA antiga do sistema (se existir)"

    if [[ "$OS_TYPE" == "Darwin" ]]; then
        # macOS: remove da Keychain pelo nome comum
        security delete-certificate -c "$CA_NAME" /Library/Keychains/System.keychain 2>>"$LOG_FILE" && \
            log "INFO" "CA anterior removida da Keychain" || \
            log "WARN" "Nenhuma CA anterior encontrada na Keychain. Seguindo."

    else
        # Linux: remove o arquivo do diretório de CAs locais
        # O caminho varia por distro — tenta os mais comuns
        for CA_SYSTEM_DIR in \
            /usr/local/share/ca-certificates \
            /etc/pki/ca-trust/source/anchors \
            /usr/share/ca-certificates/extra; do
            if [[ -d "$CA_SYSTEM_DIR" ]]; then
                rm -f "$CA_SYSTEM_DIR/dev-local-ca.crt" 2>>"$LOG_FILE"
                log "INFO" "Arquivo removido de $CA_SYSTEM_DIR (se existia)"
                break
            fi
        done

        # Atualiza o bundle do sistema após remoção
        if command -v update-ca-certificates &>/dev/null; then
            update-ca-certificates --fresh >> "$LOG_FILE" 2>&1
        elif command -v update-ca-trust &>/dev/null; then
            update-ca-trust extract >> "$LOG_FILE" 2>&1
        fi
    fi

    # Remove arquivos locais antigos
    rm -f "$CA_PEM" "$CA_KEY" "$CA_SRL"

    # Gera a chave privada da CA (RSA 2048 bits)
    run openssl genrsa -out "$CA_KEY" 2048

    if [[ ! -f "$CA_KEY" ]]; then
        log "ERROR" "devCA.key nao foi gerado"
        exit 1
    fi

    # Gera o certificado autoassinado da CA
    # -x509       = saída direta como certificado
    # -new -nodes = novo, sem criptografia na chave
    # -subj       = subject inline, sem input interativo
    run openssl req -x509 -new -nodes \
        -key "$CA_KEY" \
        -sha256 -days 5475 \
        -out "$CA_PEM" \
        -subj "/C=BR/ST=RS/L=Gravatai/O=Dev Local/OU=Charles/CN=$CA_NAME"

    if [[ ! -f "$CA_PEM" ]]; then
        log "ERROR" "devCA.pem nao foi gerado"
        exit 1
    fi

    # ============================================================
    #  PASSO 5.2 — REGISTRO DA NOVA CA NO SISTEMA
    #
    #  macOS: adiciona na Keychain do sistema com confiança total.
    #
    #  Linux: copia o .pem para o diretório de CAs locais e roda
    #  update-ca-certificates (Debian/Ubuntu) ou update-ca-trust
    #  (Fedora/RHEL/Arch). Isso cobre curl, wget e maioria dos apps.
    #
    #  Chrome/Chromium no Linux usa NSS independente do sistema.
    #  Para registrar no Chrome manualmente:
    #    certutil -d sql:$HOME/.pki/nssdb -A -t "CT,," \
    #             -n "Dev Local CA" -i ~/ssl-dev/_CA/devCA.pem
    #  (requer libnss3-tools: sudo apt install libnss3-tools)
    #
    #  Firefox usa loja própria — importe manualmente em:
    #    about:preferences#privacy > Certificados > Importar
    # ============================================================
    log "INFO" "Registrando nova CA no sistema"

    if [[ "$OS_TYPE" == "Darwin" ]]; then
        if security add-trusted-cert \
            -d -r trustRoot \
            -k /Library/Keychains/System.keychain \
            "$CA_PEM" >> "$LOG_FILE" 2>&1; then
            log "INFO" "CA registrada na Keychain do sistema"
        else
            log "WARN" "Falha ao registrar na Keychain. Adicione manualmente via Keychain Access."
        fi

    else
        # Detecta o diretório correto por distro
        CA_REGISTERED=0
        for CA_SYSTEM_DIR in \
            /usr/local/share/ca-certificates \
            /etc/pki/ca-trust/source/anchors \
            /usr/share/ca-certificates/extra; do
            if [[ -d "$CA_SYSTEM_DIR" ]]; then
                cp "$CA_PEM" "$CA_SYSTEM_DIR/dev-local-ca.crt"
                log "INFO" "CA copiada para $CA_SYSTEM_DIR/dev-local-ca.crt"
                CA_REGISTERED=1
                break
            fi
        done

        if [[ $CA_REGISTERED -eq 0 ]]; then
            log "WARN" "Diretorio de CAs do sistema nao encontrado. Adicione devCA.pem manualmente."
        fi

        # Atualiza o bundle do sistema
        if command -v update-ca-certificates &>/dev/null; then
            update-ca-certificates >> "$LOG_FILE" 2>&1
            log "INFO" "Bundle atualizado via update-ca-certificates"
        elif command -v update-ca-trust &>/dev/null; then
            update-ca-trust extract >> "$LOG_FILE" 2>&1
            log "INFO" "Bundle atualizado via update-ca-trust"
        else
            log "WARN" "update-ca-certificates/update-ca-trust nao encontrado. Atualize manualmente."
        fi
    fi

else
    log "INFO" "CA existente valida. Reutilizando."
fi

# ================================================================
#  PASSO 6 — GERAÇÃO DO ARQUIVO DE CONFIGURAÇÃO SAN
#  SAN = Subject Alternative Names
#  Necessário desde 2017 — sem SAN, browsers modernos rejeitam
#  o certificado mesmo que o CN esteja correto.
#
#  O wildcard.conf fica na raiz do BASE_DIR (arquivo de configuração,
#  não é um certificado final).
# ================================================================
log "INFO" "Gerando configuracao SAN (wildcard.conf)"

cat > "$WILDCARD_CONF" <<'EOF'
[req]
default_bits = 2048
default_md = sha256
distinguished_name = dn
req_extensions = req_ext
prompt = no

[dn]
C=BR
ST=RS
L=Gravatai
O=Dev Local
OU=Charles
CN=*.test

[req_ext]
subjectAltName = @alt_names

[alt_names]
DNS.1 = *.test
DNS.2 = *.local
DNS.3 = *.localhost
DNS.4 = localhost
IP.1 = 127.0.0.1
EOF

# ================================================================
#  PASSO 7 — GERAÇÃO DA CHAVE E CSR DO CERTIFICADO WILDCARD
#  Arquivos gerados em: ~/ssl-dev/_Certificado/
#
#  wildcard.key → Apache/Nginx: SSLCertificateKeyFile / ssl_certificate_key
#  wildcard.csr → pedido de assinatura (pode descartar depois)
# ================================================================
log "INFO" "Gerando chave e CSR do certificado wildcard"

run openssl genrsa -out "$CERT_KEY" 2048

if [[ ! -f "$CERT_KEY" ]]; then
    log "ERROR" "wildcard.key nao foi gerado"
    exit 1
fi

run openssl req -new \
    -key "$CERT_KEY" \
    -out "$CERT_CSR" \
    -config "$WILDCARD_CONF"

if [[ ! -f "$CERT_CSR" ]]; then
    log "ERROR" "wildcard.csr nao foi gerado"
    exit 1
fi

# ================================================================
#  PASSO 8 — ASSINATURA DO CERTIFICADO PELA CA LOCAL
#  -CAcreateserial = cria/atualiza o serial da CA
#  -extensions     = aplica as extensões SAN do .conf
#  wildcard.crt → Apache: SSLCertificateFile
#               → Nginx:  ssl_certificate
# ================================================================
log "INFO" "Assinando certificado com a CA local"

run openssl x509 -req \
    -in "$CERT_CSR" \
    -CA "$CA_PEM" \
    -CAkey "$CA_KEY" \
    -CAcreateserial \
    -out "$CERT_CRT" \
    -days 5475 \
    -sha256 \
    -extensions req_ext \
    -extfile "$WILDCARD_CONF"

if [[ ! -f "$CERT_CRT" ]]; then
    log "ERROR" "wildcard.crt nao foi gerado"
    exit 1
fi

# ================================================================
#  PASSO 9 — GERAÇÃO DO PFX (PKCS#12)
#  Bundle com chave + certificado + CA em arquivo único.
#  Útil para sistemas que preferem bundle único.
#  Senha padrão: 1234 — altere em -passout pass:SUASENHA
# ================================================================
log "INFO" "Gerando bundle PFX (PKCS#12)"

run openssl pkcs12 -export \
    -out "$CERT_PFX" \
    -inkey "$CERT_KEY" \
    -in "$CERT_CRT" \
    -certfile "$CA_PEM" \
    -passout pass:1234

# ================================================================
#  CONCLUÍDO
# ================================================================
log "INFO" "SSL PRONTO em $BASE_DIR"

# ================================================================
#  PASSO 10 — LEITURA DOS SANs DO CERTIFICADO GERADO
#  Extrai e exibe os domínios registrados no certificado gerado.
# ================================================================
log "INFO" "Dominios cobertos pelo certificado:"

openssl x509 -in "$CERT_CRT" -noout -text > "$TMP_SAN" 2>&1

# Extrai a linha de SANs e loga cada entrada
SAN_LINE=$(grep -i "DNS:" "$TMP_SAN" || true)
if [[ -n "$SAN_LINE" ]]; then
    IFS=',' read -ra SAN_ENTRIES <<< "$SAN_LINE"
    for entry in "${SAN_ENTRIES[@]}"; do
        log "SAN" "$(echo "$entry" | xargs)"
    done
fi

# ----------------------------------------------------------------
echo ""
echo "================================================================"
echo "  ARQUIVOS GERADOS"
echo "================================================================"
echo ""
echo "  CA (Autoridade Certificadora):"
echo "    Cert: $CA_PEM"
echo "    Key:  $CA_KEY"
echo ""
echo "  Certificado Wildcard:"
echo "    Cert: $CERT_CRT   (SSLCertificateFile)"
echo "    Key:  $CERT_KEY   (SSLCertificateKeyFile)"
echo "    CSR:  $CERT_CSR   (pode descartar)"
echo "    PFX:  $CERT_PFX   (senha: 1234)"
echo ""
echo "================================================================"
echo "  DOMINIOS COBERTOS PELO CERTIFICADO"
echo "================================================================"
echo ""

if [[ -n "$SAN_LINE" ]]; then
    IFS=',' read -ra ENTRIES <<< "$SAN_LINE"
    for e in "${ENTRIES[@]}"; do
        echo "    $(echo "$e" | xargs)"
    done
fi

IP_LINE=$(grep -i "IP Address:" "$TMP_SAN" || true)
if [[ -n "$IP_LINE" ]]; then
    IFS=',' read -ra IP_ENTRIES <<< "$IP_LINE"
    for ip in "${IP_ENTRIES[@]}"; do
        echo "    $(echo "$ip" | xargs)"
    done
fi

rm -f "$TMP_SAN"

echo ""
echo "================================================================"
if [[ "$OS_TYPE" == "Darwin" ]]; then
echo "  CONFIGURACAO APACHE (macOS — exemplo)"
echo "================================================================"
echo ""
echo "    SSLEngine on"
echo "    SSLCertificateFile    $CERT_CRT"
echo "    SSLCertificateKeyFile $CERT_KEY"
echo ""
echo "  Configuracao Nginx (macOS — exemplo)"
echo "    ssl_certificate     $CERT_CRT;"
echo "    ssl_certificate_key $CERT_KEY;"
else
echo "  CONFIGURACAO APACHE (Linux — exemplo)"
echo "================================================================"
echo ""
echo "    SSLEngine on"
echo "    SSLCertificateFile    $CERT_CRT"
echo "    SSLCertificateKeyFile $CERT_KEY"
echo ""
echo "  Configuracao Nginx (Linux — exemplo)"
echo "    ssl_certificate     $CERT_CRT;"
echo "    ssl_certificate_key $CERT_KEY;"
echo ""
echo "  Chrome no Linux — registrar CA manualmente (requer libnss3-tools):"
echo "    certutil -d sql:\$HOME/.pki/nssdb -A -t \"CT,,\" \\"
echo "             -n \"$CA_NAME\" -i $CA_PEM"
fi
echo ""
echo "  Firefox: importe devCA.pem manualmente em"
echo "    about:preferences#privacy > Certificados > Importar"
echo ""
echo "================================================================"
echo "  Log completo: $LOG_FILE"
echo "================================================================"
echo ""