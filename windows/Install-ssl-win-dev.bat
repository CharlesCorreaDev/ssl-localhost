@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM ================================================================
REM  SSL-SETUP.BAT
REM  Gera certificados SSL wildcard para uso local (Apache, IIS, etc)
REM  Domínios cobertos: *.test, *.local, *.localhost, localhost
REM  Autor: Charles Corrêa
REM  Versão: 2.2 — organização em subdiretórios _CA e _Certificado
REM ================================================================

REM ================================================================
REM  PASSO 1 — CONFIGURAÇÕES GERAIS
REM  Defina aqui os caminhos e URLs antes de rodar o script.
REM
REM  Estrutura de diretórios gerada:
REM    C:\ssl-dev\
REM    ├── _CA\            → chave e certificado da Autoridade Certificadora
REM    ├── _Certificado\   → wildcard.key, .csr, .crt e .pfx
REM    ├── openssl\        → instalação local do OpenSSL
REM    └── ssl-log.txt     → log de execução
REM ================================================================

set "BASE_DIR=C:\ssl-dev"
set "DIR_CA=%BASE_DIR%\_CA"
set "DIR_CERT=%BASE_DIR%\_Certificado"
set "OPENSSL_DIR=%BASE_DIR%\openssl"
set "OPENSSL_EXE_LOCAL=%OPENSSL_DIR%\bin\openssl.exe"
set "LOG_FILE=%BASE_DIR%\ssl-log.txt"
set "CA_NAME=Dev Local CA"

REM URL do instalador Win64 OpenSSL Light (atualizar se versão mudar)
set "OPENSSL_URL=https://slproweb.com/download/Win64OpenSSL_Light-3_6_1.exe"
set "OPENSSL_INSTALLER=%BASE_DIR%\openssl-installer.exe"

REM Cria os diretórios necessários se não existirem
if not exist "%BASE_DIR%"  mkdir "%BASE_DIR%"
if not exist "%DIR_CA%"    mkdir "%DIR_CA%"
if not exist "%DIR_CERT%"  mkdir "%DIR_CERT%"

REM Inicia o log
echo =============================== > "%LOG_FILE%"
echo SSL SETUP LOG - %date% %time% >> "%LOG_FILE%"
echo =============================== >> "%LOG_FILE%"

call :log INFO "Iniciando script"
goto :start

REM ================================================================
REM  SUB-ROTINA: LOG
REM  Exibe mensagem no console e grava no arquivo de log.
REM  Uso: call :log NIVEL "mensagem"
REM ================================================================
:log
echo [%~1] %~2
echo [%~1] %~2 >> "%LOG_FILE%"
exit /b 0

REM ================================================================
REM  SUB-ROTINA: RUN
REM  Executa um comando, loga o que foi executado e captura erros.
REM  Se o comando retornar errorlevel 1, loga o erro e retorna 1.
REM ================================================================
:run
call :log CMD "%*"
%* >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
    call :log ERROR "Falha ao executar: %*"
    exit /b 1
)
exit /b 0

REM ================================================================
REM  PASSO 2 — VERIFICAÇÃO DE PRIVILÉGIO ADMINISTRATIVO
REM  O script precisa de admin para registrar a CA no Windows
REM  via certutil e para gravar em diretórios do sistema se necessário.
REM ================================================================
:start
net session >nul 2>&1
if errorlevel 1 (
    call :log ERROR "Execute como administrador"
    pause
    exit
)
call :log INFO "Admin OK"

REM ================================================================
REM  PASSO 3 — DETECÇÃO DO OPENSSL
REM  Tenta localizar o OpenSSL na seguinte ordem de prioridade:
REM    1. Instalação local em C:\ssl-dev\openssl (preferencial)
REM    2. OpenSSL no PATH do sistema (excluindo o do Git, que é instável)
REM    3. Instalação padrão em C:\Program Files\OpenSSL-Win64
REM  Se nenhum for encontrado, baixa e instala automaticamente.
REM ================================================================
call :detect_openssl

if not defined OPENSSL_EXE (
    call :log WARN "OpenSSL nao encontrado. Instalando localmente..."
    call :download_openssl || goto :fatal
    call :install_openssl  || goto :fatal
    call :detect_openssl
)

if not defined OPENSSL_EXE (
    call :log ERROR "OpenSSL invalido mesmo apos instalacao"
    goto :fatal
)

call :log INFO "OpenSSL selecionado: %OPENSSL_EXE%"

REM ================================================================
REM  PASSO 4 — CONFIGURAÇÃO DO AMBIENTE OPENSSL
REM  O OpenSSL 3.x exige a variável OPENSSL_CONF apontando para um
REM  arquivo .cnf válido. Sem ele, até comandos simples como genrsa
REM  falham com erro de provider/RNG.
REM
REM  CORREÇÃO CRÍTICA: removida a linha "RANDFILE = $ENV::HOME/.rnd"
REM  que causava erro "Can't load ./.rnd into RNG" no OpenSSL 3.x.
REM  Nesta versão o RNG usa o CSPRNG do sistema operacional
REM  automaticamente, sem necessidade de arquivo seed externo.
REM ================================================================
call :log INFO "Configurando ambiente OpenSSL"

set "OPENSSL_SSL_DIR=%OPENSSL_DIR%\ssl"
set "OPENSSL_CONF=%OPENSSL_SSL_DIR%\openssl.cnf"
set "OPENSSL_MODULES=%OPENSSL_DIR%\lib\ossl-modules"

REM Cria o subdiretório ssl\ se não existir
if not exist "%OPENSSL_SSL_DIR%" mkdir "%OPENSSL_SSL_DIR%"

REM Gera o openssl.cnf mínimo apenas se ainda não existir.
REM Para recriar do zero, apague o arquivo manualmente antes de rodar.
if not exist "%OPENSSL_CONF%" (
    call :log WARN "openssl.cnf ausente. Criando configuracao minima..."
    (
        echo HOME                    = .
        echo oid_section             = new_oids
        echo.
        echo [ new_oids ]
        echo.
        echo [ ca ]
        echo default_ca              = CA_default
        echo.
        echo [ CA_default ]
        echo default_days            = 365
        echo default_md              = sha256
        echo policy                  = policy_match
        echo.
        echo [ policy_match ]
        echo countryName             = match
        echo stateOrProvinceName     = match
        echo organizationName        = match
        echo organizationalUnitName  = optional
        echo commonName              = supplied
        echo emailAddress            = optional
        echo.
        echo [ req ]
        echo default_bits            = 2048
        echo default_md              = sha256
        echo distinguished_name      = req_distinguished_name
        echo x509_extensions         = v3_ca
        echo string_mask             = utf8only
        echo prompt                  = no
        echo.
        echo [ req_distinguished_name ]
        echo.
        echo [ v3_ca ]
        echo subjectKeyIdentifier    = hash
        echo authorityKeyIdentifier  = keyid:always,issuer
        echo basicConstraints        = critical, CA:true
        echo keyUsage                = critical, digitalSignature, cRLSign, keyCertSign
        echo.
        echo [ v3_req ]
        echo basicConstraints        = CA:FALSE
        echo keyUsage                = nonRepudiation, digitalSignature, keyEncipherment
        echo.
        echo [ usr_cert ]
        echo basicConstraints        = CA:FALSE
        echo.
        echo [ crl_ext ]
        echo authorityKeyIdentifier  = keyid:always
        echo.
        echo [ ocsp ]
        echo basicConstraints        = CA:FALSE
        echo keyUsage                = nonRepudiation, digitalSignature, keyEncipherment
        echo extendedKeyUsage        = OCSPSigning
    ) > "%OPENSSL_CONF%"
    call :log INFO "openssl.cnf criado em %OPENSSL_CONF%"
)

REM Confirma que o OpenSSL está operacional com o cnf correto
call :run "%OPENSSL_EXE%" version

REM ================================================================
REM  PASSO 5 — CRIAÇÃO DA CA LOCAL (Autoridade Certificadora)
REM  Arquivos gerados em: C:\ssl-dev\_CA\
REM
REM  Antes de criar, verifica se já existe uma CA válida e íntegra.
REM  Se existir e estiver ok, reutiliza sem recriar.
REM  Se estiver ausente ou corrompida, recria do zero —
REM  removendo primeiro qualquer entrada antiga do certmgr do Windows
REM  para não acumular CAs duplicadas com o mesmo CN.
REM
REM  Validade: 5475 dias (~15 anos). Ajuste se necessário.
REM ================================================================
set "CA_PEM=%DIR_CA%\devCA.pem"
set "CA_KEY=%DIR_CA%\devCA.key"
set "CA_SRL=%DIR_CA%\devCA.srl"

set "CA_OK=0"
if exist "%CA_PEM%" (
    if exist "%CA_KEY%" (
        "%OPENSSL_EXE%" verify -CAfile "%CA_PEM%" "%CA_PEM%" >nul 2>&1
        if not errorlevel 1 set "CA_OK=1"
    )
)

if "%CA_OK%"=="0" (
    call :log INFO "Criando CA local"

    REM ============================================================
    REM  PASSO 5.1 — LIMPEZA DA CA ANTIGA NO WINDOWS
    REM  Remove qualquer entrada anterior com o mesmo CN da loja
    REM  "Root" do Windows antes de registrar a nova CA.
    REM  Sem isso, execuções repetidas acumulam entradas no certmgr
    REM  e o browser pode se confundir ao validar a cadeia de confiança.
    REM
    REM  certutil -delstore não falha se o certificado não existir,
    REM  então é seguro rodar sempre — mesmo na primeira execução.
    REM ============================================================
    call :log INFO "Removendo CA antiga do Windows (se existir)"
    certutil -delstore Root "%CA_NAME%" >> "%LOG_FILE%" 2>&1
    if errorlevel 1 (
        call :log WARN "Nenhuma CA anterior encontrada no certmgr. Seguindo."
    ) else (
        call :log INFO "CA anterior removida com sucesso"
    )

    REM Remove arquivos locais antigos antes de recriar
    if exist "%CA_PEM%" del /f /q "%CA_PEM%"
    if exist "%CA_KEY%" del /f /q "%CA_KEY%"
    if exist "%CA_SRL%" del /f /q "%CA_SRL%"

    REM Gera a chave privada da CA (RSA 2048 bits)
    call :run "%OPENSSL_EXE%" genrsa -out "%CA_KEY%" 2048
    if errorlevel 1 goto :fatal

    if not exist "%CA_KEY%" (
        call :log ERROR "devCA.key nao foi gerado"
        goto :fatal
    )

    REM Gera o certificado autoassinado da CA
    REM -x509        = saída direta como certificado (sem CSR intermediário)
    REM -new -nodes  = novo, sem criptografia na chave
    REM -subj        = subject inline para não precisar de input interativo
    call :run "%OPENSSL_EXE%" req -x509 -new -nodes ^
        -key "%CA_KEY%" ^
        -sha256 -days 5475 ^
        -out "%CA_PEM%" ^
        -subj "/C=BR/ST=RS/L=Gravatai/O=Dev Local/OU=Charles/CN=%CA_NAME%"
    if errorlevel 1 goto :fatal

    if not exist "%CA_PEM%" (
        call :log ERROR "devCA.pem nao foi gerado"
        goto :fatal
    )

    REM ============================================================
    REM  PASSO 5.2 — REGISTRO DA NOVA CA NO WINDOWS
    REM  Adiciona a CA nova nas "Autoridades de Certificação Raiz
    REM  Confiáveis" do Windows. Chrome, Edge e IE passam a confiar
    REM  nos certificados assinados por ela sem exibir aviso.
    REM
    REM  Firefox usa loja própria — configure manualmente em:
    REM  about:preferences#privacy > Certificados > Importar
    REM
    REM  Falha aqui não é fatal: os arquivos ainda são gerados.
    REM  Adicione manualmente via certmgr.msc se necessário.
    REM ============================================================
    call :log INFO "Registrando nova CA no Windows (certutil)"
    call :run certutil -addstore Root "%CA_PEM%"
    if errorlevel 1 (
        call :log WARN "certutil falhou. Adicione devCA.pem manualmente via certmgr.msc"
    )
) else (
    call :log INFO "CA existente valida. Reutilizando."
)

REM ================================================================
REM  PASSO 6 — GERAÇÃO DO ARQUIVO DE CONFIGURAÇÃO SAN
REM  SAN = Subject Alternative Names
REM  Necessário desde 2017 — sem SAN, browsers modernos rejeitam
REM  o certificado mesmo que o CN esteja correto.
REM
REM  Cobre: *.test, *.local, *.localhost, localhost e 127.0.0.1
REM  Para adicionar domínios, incremente DNS.N e IP.N conforme necessário.
REM
REM  O wildcard.conf fica na raiz do BASE_DIR — é arquivo de
REM  configuração de geração, não um arquivo de certificado final.
REM ================================================================
call :log INFO "Gerando configuracao SAN (wildcard.conf)"

(
    echo [req]
    echo default_bits = 2048
    echo default_md = sha256
    echo distinguished_name = dn
    echo req_extensions = req_ext
    echo prompt = no
    echo.
    echo [dn]
    echo C=BR
    echo ST=RS
    echo L=Gravatai
    echo O=Dev Local
    echo OU=Charles
    echo CN=*.test
    echo.
    echo [req_ext]
    echo subjectAltName = @alt_names
    echo.
    echo [alt_names]
    echo DNS.1 = *.test
    echo DNS.2 = *.local
    echo DNS.3 = *.localhost
    echo DNS.4 = localhost
    echo IP.1 = 127.0.0.1
) > "%BASE_DIR%\wildcard.conf"

REM ================================================================
REM  PASSO 7 — GERAÇÃO DA CHAVE E CSR DO CERTIFICADO WILDCARD
REM  Arquivos gerados em: C:\ssl-dev\_Certificado\
REM
REM  CSR = Certificate Signing Request
REM  A chave wildcard.key é o que vai para o Apache (SSLCertificateKeyFile).
REM  O CSR é o pedido de assinatura — não precisa guardar depois.
REM ================================================================
set "CERT_KEY=%DIR_CERT%\wildcard.key"
set "CERT_CSR=%DIR_CERT%\wildcard.csr"
set "CERT_CRT=%DIR_CERT%\wildcard.crt"
set "CERT_PFX=%DIR_CERT%\wildcard.pfx"

call :log INFO "Gerando chave e CSR do certificado wildcard"

call :run "%OPENSSL_EXE%" genrsa -out "%CERT_KEY%" 2048
if errorlevel 1 goto :fatal

if not exist "%CERT_KEY%" (
    call :log ERROR "wildcard.key nao foi gerado"
    goto :fatal
)

call :run "%OPENSSL_EXE%" req -new ^
    -key "%CERT_KEY%" ^
    -out "%CERT_CSR%" ^
    -config "%BASE_DIR%\wildcard.conf"
if errorlevel 1 goto :fatal

if not exist "%CERT_CSR%" (
    call :log ERROR "wildcard.csr nao foi gerado"
    goto :fatal
)

REM ================================================================
REM  PASSO 8 — ASSINATURA DO CERTIFICADO PELA CA LOCAL
REM  A CA assina o CSR e gera o certificado final (.crt).
REM  -CAcreateserial  = cria/atualiza o arquivo de serial da CA
REM  -extensions      = aplica as extensões SAN definidas no .conf
REM  wildcard.crt é o que vai para o Apache (SSLCertificateFile).
REM ================================================================
call :log INFO "Assinando certificado com a CA local"

call :run "%OPENSSL_EXE%" x509 -req ^
    -in "%CERT_CSR%" ^
    -CA "%CA_PEM%" ^
    -CAkey "%CA_KEY%" ^
    -CAcreateserial ^
    -out "%CERT_CRT%" ^
    -days 5475 ^
    -sha256 ^
    -extensions req_ext ^
    -extfile "%BASE_DIR%\wildcard.conf"
if errorlevel 1 goto :fatal

if not exist "%CERT_CRT%" (
    call :log ERROR "wildcard.crt nao foi gerado"
    goto :fatal
)

REM ================================================================
REM  PASSO 9 — GERAÇÃO DO PFX (PKCS#12)
REM  Formato que empacota chave + certificado + CA em um único arquivo.
REM  Útil para IIS, Azure, importação no Windows e outros sistemas
REM  que preferem um bundle único em vez de arquivos separados.
REM  Senha padrão: 1234 — mude o valor em -passout pass:SUASENHA
REM ================================================================
call :log INFO "Gerando bundle PFX (PKCS#12)"

call :run "%OPENSSL_EXE%" pkcs12 -export ^
    -out "%CERT_PFX%" ^
    -inkey "%CERT_KEY%" ^
    -in "%CERT_CRT%" ^
    -certfile "%CA_PEM%" ^
    -passout pass:1234
if errorlevel 1 goto :fatal

REM ================================================================
REM  CONCLUÍDO
REM ================================================================
call :log INFO "SSL PRONTO em %BASE_DIR%"

REM ================================================================
REM  PASSO 10 — LEITURA DOS SANs DO CERTIFICADO GERADO
REM  Lê o wildcard.crt recém-criado e extrai os Subject Alternative
REM  Names registrados, exibindo no console e gravando no log.
REM  Usa o próprio OpenSSL para garantir que o que está no arquivo
REM  é exatamente o que foi gravado — sem depender do .conf.
REM
REM  IMPORTANTE: não usamos pipe direto no for /f com DelayedExpansion
REM  ativo — o CMD tem comportamento instável nessa combinação.
REM  Solução: redirecionar saída do OpenSSL para arquivo temporário
REM  e ler de lá, evitando o problema completamente.
REM ================================================================
call :log INFO "Dominios cobertos pelo certificado:"

set "TMP_SAN=%BASE_DIR%\san-tmp.txt"

REM Despeja o texto completo do certificado no arquivo temporário
"%OPENSSL_EXE%" x509 -in "%CERT_CRT%" -noout -text > "%TMP_SAN%" 2>&1

REM Extrai apenas a linha que contém os SANs e grava no log
for /f "tokens=*" %%L in ('findstr /i "DNS:" "%TMP_SAN%"') do (
    set "SAN_RAW=%%L"
    set "SAN_RAW=!SAN_RAW:                                =!"
    set "SAN_RAW=!SAN_RAW:                =!"
    call :log SAN "!SAN_RAW!"
)

echo.
echo ================================================================
echo  ARQUIVOS GERADOS
echo ================================================================
echo.
echo  CA (Autoridade Certificadora):
echo    Cert: %CA_PEM%
echo    Key:  %CA_KEY%
echo.
echo  Certificado Wildcard:
echo    Cert: %CERT_CRT%   (SSLCertificateFile)
echo    Key:  %CERT_KEY%   (SSLCertificateKeyFile)
echo    CSR:  %CERT_CSR%   (pode descartar)
echo    PFX:  %CERT_PFX%   (senha: 1234)
echo.
echo ================================================================
echo  DOMINIOS COBERTOS PELO CERTIFICADO
echo ================================================================
echo.

REM Lê do arquivo temporário e quebra por vírgula para exibir
REM cada entrada DNS em linha separada no console
for /f "tokens=*" %%L in ('findstr /i "DNS:" "%TMP_SAN%"') do (
    set "SAN_RAW=%%L"
    set "SAN_RAW=!SAN_RAW:                                =!"
    set "SAN_RAW=!SAN_RAW:                =!"
    for /f "tokens=1-9 delims=," %%A in ("!SAN_RAW!") do (
        if not "%%A"=="" echo    %%A
        if not "%%B"=="" echo    %%B
        if not "%%C"=="" echo    %%C
        if not "%%D"=="" echo    %%D
        if not "%%E"=="" echo    %%E
        if not "%%F"=="" echo    %%F
        if not "%%G"=="" echo    %%G
        if not "%%H"=="" echo    %%H
        if not "%%I"=="" echo    %%I
    )
)

REM Exibe também os IPs (ficam em linha separada dos DNS no texto do OpenSSL)
for /f "tokens=*" %%L in ('findstr /i "IP Address:" "%TMP_SAN%"') do (
    set "IP_RAW=%%L"
    set "IP_RAW=!IP_RAW:                                =!"
    set "IP_RAW=!IP_RAW:                =!"
    for /f "tokens=1-9 delims=," %%A in ("!IP_RAW!") do (
        if not "%%A"=="" echo    %%A
        if not "%%B"=="" echo    %%B
        if not "%%C"=="" echo    %%C
    )
)

REM Remove o arquivo temporário
if exist "%TMP_SAN%" del /f /q "%TMP_SAN%"

echo.
echo ================================================================
echo  CONFIGURACAO APACHE (exemplo)
echo ================================================================
echo.
echo    SSLEngine on
echo    SSLCertificateFile    %CERT_CRT%
echo    SSLCertificateKeyFile %CERT_KEY%
echo.
echo  Firefox: importe devCA.pem manualmente em
echo    about:preferences#privacy ^> Certificados ^> Importar
echo.
echo ================================================================
echo  Log completo: %LOG_FILE%
echo ================================================================
echo.
pause
exit

REM ================================================================
REM  FATAL — Encerra o script em caso de erro crítico irrecuperável
REM ================================================================
:fatal
call :log ERROR "Execucao interrompida. Verifique %LOG_FILE%"
echo.
echo  Verifique o log em: %LOG_FILE%
echo.
pause
exit /b 1

REM ================================================================
REM  SUB-ROTINA: DETECT_OPENSSL
REM  Busca o OpenSSL em três locais, nesta ordem:
REM    1. Instalação local no BASE_DIR (preferencial e isolada)
REM    2. PATH do sistema (excluindo Git para evitar versão antiga)
REM    3. Instalação padrão do Win64 OpenSSL
REM ================================================================
:detect_openssl
set "OPENSSL_EXE="
call :log INFO "Detectando OpenSSL"

REM Tenta primeiro o caminho local gerenciado pelo próprio script
call :validate_openssl "%OPENSSL_EXE_LOCAL%"
if defined OPENSSL_EXE exit /b 0

REM Varre o PATH, ignorando o openssl.exe que vem junto com o Git
REM (versão desatualizada e sem suporte adequado a providers do 3.x)
for /f "delims=" %%i in ('where openssl 2^>nul') do (
    if not defined OPENSSL_EXE (
        echo %%i | findstr /i "git" >nul
        if errorlevel 1 call :validate_openssl "%%i"
    )
)
if defined OPENSSL_EXE exit /b 0

REM Último recurso: instalação padrão do Win64 OpenSSL
call :validate_openssl "C:\Program Files\OpenSSL-Win64\bin\openssl.exe"
exit /b 0

REM ================================================================
REM  SUB-ROTINA: VALIDATE_OPENSSL
REM  Verifica se o arquivo existe e se executa sem erros.
REM  Define OPENSSL_EXE apenas se a validação passar.
REM ================================================================
:validate_openssl
if not defined OPENSSL_EXE (
    if exist "%~1" (
        "%~1" version >nul 2>&1
        if not errorlevel 1 (
            set "OPENSSL_EXE=%~1"
            call :log INFO "OpenSSL valido: %~1"
        ) else (
            call :log WARN "Invalido ou com erro: %~1"
        )
    )
)
exit /b 0

REM ================================================================
REM  SUB-ROTINA: DOWNLOAD_OPENSSL
REM  Usa o PowerShell para baixar o instalador Win64 OpenSSL Light.
REM  Se o download falhar, o script é interrompido em :fatal.
REM ================================================================
:download_openssl
call :log INFO "Baixando OpenSSL de %OPENSSL_URL%"
powershell -Command "try { Invoke-WebRequest -Uri '%OPENSSL_URL%' -OutFile '%OPENSSL_INSTALLER%' } catch { exit 1 }"
if not exist "%OPENSSL_INSTALLER%" (
    call :log ERROR "Download falhou. Verifique a URL ou baixe manualmente."
    exit /b 1
)
exit /b 0

REM ================================================================
REM  SUB-ROTINA: INSTALL_OPENSSL
REM  Instala silenciosamente no diretório local do script.
REM  /verysilent       = sem janelas de progresso
REM  /sp-              = sem painel de confirmação
REM  /suppressmsgboxes = sem popups de erro
REM  /DIR              = destino da instalação (isolado do sistema)
REM ================================================================
:install_openssl
call :log INFO "Instalando OpenSSL em %OPENSSL_DIR%"
call :run "%OPENSSL_INSTALLER%" /verysilent /sp- /suppressmsgboxes /DIR="%OPENSSL_DIR%"
timeout /t 3 >nul
exit /b 0