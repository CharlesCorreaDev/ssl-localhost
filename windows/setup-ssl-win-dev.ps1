# ================================================================
#  SSL-SETUP.PS1
#  Gera certificados SSL wildcard para uso local (Apache, IIS, etc)
#  Domínios cobertos: *.test, *.local, *.localhost, localhost
#  Autor: Charles Corrêa
#  Versão: 1.0 — PowerShell, compatível com Windows 10/11
#
#  Execução:
#    Abra o PowerShell como Administrador e rode:
#    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#    .\ssl-setup.ps1
# ================================================================

#Requires -RunAsAdministrator

# ================================================================
#  PASSO 1 — CONFIGURAÇÕES GERAIS
#
#  Estrutura de diretórios gerada:
#    C:\ssl-dev\
#    ├── _CA\            → chave e certificado da Autoridade Certificadora
#    ├── _Certificado\   → wildcard.key, .csr, .crt e .pfx
#    ├── openssl\        → instalação local do OpenSSL
#    └── ssl-log.txt     → log de execução
# ================================================================

$BASE_DIR    = "C:\ssl-dev"
$DIR_CA      = "$BASE_DIR\_CA"
$DIR_CERT    = "$BASE_DIR\_Certificado"
$OPENSSL_DIR = "$BASE_DIR\openssl"
$LOG_FILE    = "$BASE_DIR\ssl-log.txt"
$CA_NAME     = "Dev Local CA"

$OPENSSL_EXE_LOCAL = "$OPENSSL_DIR\bin\openssl.exe"
$OPENSSL_URL       = "https://slproweb.com/download/Win64OpenSSL_Light-3_6_1.exe"
$OPENSSL_INSTALLER = "$BASE_DIR\openssl-installer.exe"

$CA_PEM  = "$DIR_CA\devCA.pem"
$CA_KEY  = "$DIR_CA\devCA.key"
$CA_SRL  = "$DIR_CA\devCA.srl"

$CERT_KEY = "$DIR_CERT\wildcard.key"
$CERT_CSR = "$DIR_CERT\wildcard.csr"
$CERT_CRT = "$DIR_CERT\wildcard.crt"
$CERT_PFX = "$DIR_CERT\wildcard.pfx"

$WILDCARD_CONF = "$BASE_DIR\wildcard.conf"
$TMP_SAN       = "$BASE_DIR\san-tmp.txt"

# Cria os diretórios necessários
foreach ($dir in @($BASE_DIR, $DIR_CA, $DIR_CERT)) {
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
}

# Inicia o log
"==============================="  | Set-Content $LOG_FILE
"SSL SETUP LOG - $(Get-Date)"      | Add-Content $LOG_FILE
"==============================="  | Add-Content $LOG_FILE

# ================================================================
#  SUB-FUNÇÕES: LOG e RUN
# ================================================================

function Write-Log {
    param([string]$Level, [string]$Message)
    $line = "[$Level] $Message"
    Write-Host $line
    Add-Content -Path $LOG_FILE -Value $line
}

function Invoke-OpenSSL {
    param([string[]]$Args)
    $cmd = "`"$OPENSSL_EXE`" $($Args -join ' ')"
    Write-Log "CMD" $cmd
    $output = & $OPENSSL_EXE @Args 2>&1
    Add-Content -Path $LOG_FILE -Value ($output | Out-String)
    if ($LASTEXITCODE -ne 0) {
        Write-Log "ERROR" "Falha ao executar: $cmd"
        return $false
    }
    return $true
}

# ================================================================
#  PASSO 2 — VERIFICAÇÃO DE PRIVILÉGIO ADMINISTRATIVO
#  O #Requires -RunAsAdministrator no topo já bloqueia execução
#  sem admin. Esta checagem é uma camada extra para log.
# ================================================================

$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]$identity
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Log "ERROR" "Execute como Administrador"
    exit 1
}
Write-Log "INFO" "Admin OK"

# ================================================================
#  PASSO 3 — DETECÇÃO DO OPENSSL
#  Ordem de prioridade:
#    1. Instalação local em C:\ssl-dev\openssl
#    2. PATH do sistema (excluindo Git)
#    3. C:\Program Files\OpenSSL-Win64
#  Se nenhum encontrado, baixa e instala automaticamente.
# ================================================================

function Find-OpenSSL {
    $candidates = @(
        $OPENSSL_EXE_LOCAL,
        "C:\Program Files\OpenSSL-Win64\bin\openssl.exe"
    )

    # Adiciona os do PATH excluindo os do Git
    $fromPath = Get-Command openssl -ErrorAction SilentlyContinue -All |
        Where-Object { $_.Source -notmatch "git" } |
        Select-Object -ExpandProperty Source

    $candidates = @($OPENSSL_EXE_LOCAL) + @($fromPath) + @("C:\Program Files\OpenSSL-Win64\bin\openssl.exe")

    foreach ($path in $candidates) {
        if ($path -and (Test-Path $path)) {
            $ver = & $path version 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "INFO" "OpenSSL valido: $path"
                return $path
            } else {
                Write-Log "WARN" "Invalido ou com erro: $path"
            }
        }
    }
    return $null
}

Write-Log "INFO" "Detectando OpenSSL"
$OPENSSL_EXE = Find-OpenSSL

if (-not $OPENSSL_EXE) {
    Write-Log "WARN" "OpenSSL nao encontrado. Instalando localmente..."

    # ============================================================
    #  DOWNLOAD
    # ============================================================
    Write-Log "INFO" "Baixando OpenSSL de $OPENSSL_URL"
    try {
        Invoke-WebRequest -Uri $OPENSSL_URL -OutFile $OPENSSL_INSTALLER -UseBasicParsing
    } catch {
        Write-Log "ERROR" "Download falhou: $_"
        exit 1
    }

    if (-not (Test-Path $OPENSSL_INSTALLER)) {
        Write-Log "ERROR" "Instalador nao encontrado apos download"
        exit 1
    }

    # ============================================================
    #  INSTALAÇÃO SILENCIOSA
    #  /verysilent       = sem janelas de progresso
    #  /sp-              = sem painel de confirmação
    #  /suppressmsgboxes = sem popups de erro
    #  /DIR              = destino isolado do sistema
    # ============================================================
    Write-Log "INFO" "Instalando OpenSSL em $OPENSSL_DIR"
    Start-Process -FilePath $OPENSSL_INSTALLER `
        -ArgumentList "/verysilent /sp- /suppressmsgboxes /DIR=`"$OPENSSL_DIR`"" `
        -Wait -NoNewWindow

    Start-Sleep -Seconds 3

    $OPENSSL_EXE = Find-OpenSSL
}

if (-not $OPENSSL_EXE) {
    Write-Log "ERROR" "OpenSSL invalido mesmo apos instalacao"
    exit 1
}

Write-Log "INFO" "OpenSSL selecionado: $OPENSSL_EXE"

# ================================================================
#  PASSO 4 — CONFIGURAÇÃO DO AMBIENTE OPENSSL
#  O OpenSSL 3.x exige OPENSSL_CONF apontando para um .cnf válido.
#
#  CORREÇÃO CRÍTICA: sem a linha RANDFILE — causa erro de RNG no 3.x.
#  O RNG usa o CSPRNG do sistema operacional automaticamente.
# ================================================================

Write-Log "INFO" "Configurando ambiente OpenSSL"

$OPENSSL_SSL_DIR = "$OPENSSL_DIR\ssl"
$OPENSSL_CONF    = "$OPENSSL_SSL_DIR\openssl.cnf"
$env:OPENSSL_CONF    = $OPENSSL_CONF
$env:OPENSSL_MODULES = "$OPENSSL_DIR\lib\ossl-modules"

if (-not (Test-Path $OPENSSL_SSL_DIR)) {
    New-Item -ItemType Directory -Path $OPENSSL_SSL_DIR | Out-Null
}

if (-not (Test-Path $OPENSSL_CONF)) {
    Write-Log "WARN" "openssl.cnf ausente. Criando configuracao minima..."

    @"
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
"@ | Set-Content -Path $OPENSSL_CONF -Encoding ASCII

    Write-Log "INFO" "openssl.cnf criado em $OPENSSL_CONF"
}

$verOutput = & $OPENSSL_EXE version 2>&1
Write-Log "CMD" "$OPENSSL_EXE version"
Add-Content -Path $LOG_FILE -Value $verOutput

# ================================================================
#  PASSO 5 — CRIAÇÃO DA CA LOCAL
#  Arquivos gerados em: C:\ssl-dev\_CA\
#
#  Verifica integridade antes de reutilizar.
#  Se ausente ou corrompida: remove entrada antiga do certmgr,
#  apaga arquivos locais e recria do zero.
# ================================================================

$CA_OK = $false
if ((Test-Path $CA_PEM) -and (Test-Path $CA_KEY)) {
    $verify = & $OPENSSL_EXE verify -CAfile $CA_PEM $CA_PEM 2>&1
    if ($LASTEXITCODE -eq 0) { $CA_OK = $true }
}

if (-not $CA_OK) {
    Write-Log "INFO" "Criando CA local"

    # ============================================================
    #  PASSO 5.1 — LIMPEZA DA CA ANTIGA NO WINDOWS
    #  Remove entradas anteriores com o mesmo CN do certmgr
    #  para não acumular CAs duplicadas na loja Root.
    # ============================================================
    Write-Log "INFO" "Removendo CA antiga do Windows (se existir)"
    $del = certutil -delstore Root $CA_NAME 2>&1
    Add-Content -Path $LOG_FILE -Value ($del | Out-String)
    if ($LASTEXITCODE -eq 0) {
        Write-Log "INFO" "CA anterior removida com sucesso"
    } else {
        Write-Log "WARN" "Nenhuma CA anterior encontrada no certmgr. Seguindo."
    }

    # Remove arquivos locais antigos
    foreach ($f in @($CA_PEM, $CA_KEY, $CA_SRL)) {
        if (Test-Path $f) { Remove-Item $f -Force }
    }

    # Gera a chave privada da CA (RSA 2048 bits)
    if (-not (Invoke-OpenSSL @("genrsa", "-out", $CA_KEY, "2048"))) { exit 1 }
    if (-not (Test-Path $CA_KEY)) { Write-Log "ERROR" "devCA.key nao foi gerado"; exit 1 }

    # Gera o certificado autoassinado da CA
    # -x509       = saída direta como certificado (sem CSR intermediário)
    # -new -nodes = novo, sem criptografia na chave
    # -subj       = subject inline, sem input interativo
    if (-not (Invoke-OpenSSL @(
        "req", "-x509", "-new", "-nodes",
        "-key", $CA_KEY,
        "-sha256", "-days", "5475",
        "-out", $CA_PEM,
        "-subj", "/C=BR/ST=RS/L=Gravatai/O=Dev Local/OU=Charles/CN=$CA_NAME"
    ))) { exit 1 }

    if (-not (Test-Path $CA_PEM)) { Write-Log "ERROR" "devCA.pem nao foi gerado"; exit 1 }

    # ============================================================
    #  PASSO 5.2 — REGISTRO DA NOVA CA NO WINDOWS
    #  Adiciona nas "Autoridades de Certificação Raiz Confiáveis".
    #  Chrome, Edge e IE passam a confiar nos certificados gerados.
    #
    #  Firefox usa loja própria — importe manualmente em:
    #  about:preferences#privacy > Certificados > Importar
    # ============================================================
    Write-Log "INFO" "Registrando nova CA no Windows (certutil)"
    $add = certutil -addstore Root $CA_PEM 2>&1
    Add-Content -Path $LOG_FILE -Value ($add | Out-String)
    if ($LASTEXITCODE -ne 0) {
        Write-Log "WARN" "certutil falhou. Adicione devCA.pem manualmente via certmgr.msc"
    }

} else {
    Write-Log "INFO" "CA existente valida. Reutilizando."
}

# ================================================================
#  PASSO 6 — GERAÇÃO DO ARQUIVO DE CONFIGURAÇÃO SAN
#  SAN = Subject Alternative Names
#  Necessário desde 2017 — sem SAN, browsers modernos rejeitam
#  o certificado mesmo que o CN esteja correto.
#
#  O wildcard.conf fica na raiz do BASE_DIR (arquivo de configuração,
#  não é um certificado final).
# ================================================================
Write-Log "INFO" "Gerando configuracao SAN (wildcard.conf)"

@"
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
"@ | Set-Content -Path $WILDCARD_CONF -Encoding ASCII

# ================================================================
#  PASSO 7 — GERAÇÃO DA CHAVE E CSR DO CERTIFICADO WILDCARD
#  Arquivos gerados em: C:\ssl-dev\_Certificado\
#
#  wildcard.key → Apache: SSLCertificateKeyFile
#  wildcard.csr → pedido de assinatura (pode descartar depois)
# ================================================================
Write-Log "INFO" "Gerando chave e CSR do certificado wildcard"

if (-not (Invoke-OpenSSL @("genrsa", "-out", $CERT_KEY, "2048"))) { exit 1 }
if (-not (Test-Path $CERT_KEY)) { Write-Log "ERROR" "wildcard.key nao foi gerado"; exit 1 }

if (-not (Invoke-OpenSSL @(
    "req", "-new",
    "-key", $CERT_KEY,
    "-out", $CERT_CSR,
    "-config", $WILDCARD_CONF
))) { exit 1 }

if (-not (Test-Path $CERT_CSR)) { Write-Log "ERROR" "wildcard.csr nao foi gerado"; exit 1 }

# ================================================================
#  PASSO 8 — ASSINATURA DO CERTIFICADO PELA CA LOCAL
#  -CAcreateserial = cria/atualiza o serial da CA
#  -extensions     = aplica as extensões SAN do .conf
#  wildcard.crt → Apache: SSLCertificateFile
# ================================================================
Write-Log "INFO" "Assinando certificado com a CA local"

if (-not (Invoke-OpenSSL @(
    "x509", "-req",
    "-in", $CERT_CSR,
    "-CA", $CA_PEM,
    "-CAkey", $CA_KEY,
    "-CAcreateserial",
    "-out", $CERT_CRT,
    "-days", "5475",
    "-sha256",
    "-extensions", "req_ext",
    "-extfile", $WILDCARD_CONF
))) { exit 1 }

if (-not (Test-Path $CERT_CRT)) { Write-Log "ERROR" "wildcard.crt nao foi gerado"; exit 1 }

# ================================================================
#  PASSO 9 — GERAÇÃO DO PFX (PKCS#12)
#  Bundle com chave + certificado + CA em arquivo único.
#  Útil para IIS, Azure e sistemas que preferem bundle único.
#  Senha padrão: 1234 — altere em -passout pass:SUASENHA
# ================================================================
Write-Log "INFO" "Gerando bundle PFX (PKCS#12)"

if (-not (Invoke-OpenSSL @(
    "pkcs12", "-export",
    "-out", $CERT_PFX,
    "-inkey", $CERT_KEY,
    "-in", $CERT_CRT,
    "-certfile", $CA_PEM,
    "-passout", "pass:1234"
))) { exit 1 }

# ================================================================
#  CONCLUÍDO
# ================================================================
Write-Log "INFO" "SSL PRONTO em $BASE_DIR"

# ================================================================
#  PASSO 10 — LEITURA DOS SANs DO CERTIFICADO GERADO
#  Lê o wildcard.crt e extrai os SANs registrados para exibir
#  no console e gravar no log — confirmando o que foi gravado
#  no arquivo, sem depender do .conf.
# ================================================================
Write-Log "INFO" "Dominios cobertos pelo certificado:"

$certText = & $OPENSSL_EXE x509 -in $CERT_CRT -noout -text 2>&1
$certText | Set-Content $TMP_SAN

$sanLine = $certText | Where-Object { $_ -match "DNS:" }
if ($sanLine) {
    $sanLine = $sanLine.Trim()
    $sanEntries = $sanLine -split ",\s*"
    foreach ($entry in $sanEntries) {
        Write-Log "SAN" $entry.Trim()
    }
}

# Saída formatada no console
Write-Host ""
Write-Host "================================================================"
Write-Host "  ARQUIVOS GERADOS"
Write-Host "================================================================"
Write-Host ""
Write-Host "  CA (Autoridade Certificadora):"
Write-Host "    Cert: $CA_PEM"
Write-Host "    Key:  $CA_KEY"
Write-Host ""
Write-Host "  Certificado Wildcard:"
Write-Host "    Cert: $CERT_CRT   (SSLCertificateFile)"
Write-Host "    Key:  $CERT_KEY   (SSLCertificateKeyFile)"
Write-Host "    CSR:  $CERT_CSR   (pode descartar)"
Write-Host "    PFX:  $CERT_PFX   (senha: 1234)"
Write-Host ""
Write-Host "================================================================"
Write-Host "  DOMINIOS COBERTOS PELO CERTIFICADO"
Write-Host "================================================================"
Write-Host ""

if ($sanLine) {
    $entries = $sanLine -split ",\s*"
    foreach ($e in $entries) { Write-Host "    $($e.Trim())" }
}

$ipLine = $certText | Where-Object { $_ -match "IP Address:" }
if ($ipLine) {
    $ipEntries = $ipLine.Trim() -split ",\s*"
    foreach ($ip in $ipEntries) { Write-Host "    $($ip.Trim())" }
}

# Remove arquivo temporário
if (Test-Path $TMP_SAN) { Remove-Item $TMP_SAN -Force }

Write-Host ""
Write-Host "================================================================"
Write-Host "  CONFIGURACAO APACHE (exemplo)"
Write-Host "================================================================"
Write-Host ""
Write-Host "    SSLEngine on"
Write-Host "    SSLCertificateFile    $CERT_CRT"
Write-Host "    SSLCertificateKeyFile $CERT_KEY"
Write-Host ""
Write-Host "  Firefox: importe devCA.pem manualmente em"
Write-Host "    about:preferences#privacy > Certificados > Importar"
Write-Host ""
Write-Host "================================================================"
Write-Host "  Log completo: $LOG_FILE"
Write-Host "================================================================"
Write-Host ""
Read-Host "Pressione Enter para sair"