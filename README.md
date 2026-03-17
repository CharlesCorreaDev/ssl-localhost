# ssl-dev — Local SSL Certificate Generator

Automated scripts to generate wildcard SSL certificates for local development environments. Covers `*.test`, `*.local`, `*.localhost`, `localhost`, and `127.0.0.1` — no more browser security warnings when working with Apache, Nginx, or IIS locally.

Three scripts, same result, pick your platform:

| Platform | Script | How to run |
|---|---|---|
| Windows (CMD) | `windows/Install-ssl-win-dev.bat` | Run as Administrator |
| Windows (PowerShell) | `windows/setup-ssl-win-dev.ps1` | Run as Administrator |
| Linux / macOS | `linux-mac/Install-ssl-linux-dev.sh` | `sudo ./Install-ssl-linux-dev.sh` |

---

## What it does

Each script runs the same pipeline:

1. **Detects OpenSSL** — uses the local installation, system PATH, or downloads and installs automatically (Windows only).
2. **Creates a local CA** — generates a private Certificate Authority (`Dev Local CA`) and registers it in the system trust store. On re-runs, the old CA is removed before a new one is created, keeping the store clean.
3. **Generates a wildcard certificate** — signed by the local CA, valid for 15 years (~5475 days), with SAN entries covering all common local TLDs.
4. **Exports a PFX bundle** — packages key + certificate + CA into a single PKCS#12 file for IIS, Azure, and other systems that prefer a bundle.
5. **Shows covered domains** — reads the generated `.crt` and lists the actual SAN entries registered in the file, confirming what was written.
6. **Writes a full log** — every command, output, and error goes to `ssl-log.txt`.

---

## Requirements

### Windows
- Windows 10 or 11
- Administrator privileges
- OpenSSL 3.x (auto-downloaded if not found)

### Linux
- `openssl` installed (`sudo apt install openssl` / `sudo dnf install openssl` / `sudo pacman -S openssl`)
- `sudo` / root access
- `update-ca-certificates` (Debian/Ubuntu) or `update-ca-trust` (Fedora/RHEL/Arch)

### macOS
- `openssl` installed (system or `brew install openssl`)
- `sudo` access
- Keychain write permission

---

## Generated file structure

```
~/ssl-dev/          (Linux/macOS)
C:\ssl-dev\         (Windows)
├── _CA/
│   ├── devCA.pem   ← CA certificate
│   └── devCA.key   ← CA private key
├── _Certificado/
│   ├── wildcard.crt  ← certificate  (SSLCertificateFile)
│   ├── wildcard.key  ← private key  (SSLCertificateKeyFile)
│   ├── wildcard.csr  ← signing request (can be discarded)
│   └── wildcard.pfx  ← PKCS#12 bundle (password: 1234)
├── openssl/          ← local OpenSSL install (Windows only)
├── wildcard.conf     ← SAN configuration (generation only)
└── ssl-log.txt       ← full execution log
```

---

## Usage

### Windows — CMD

```bat
REM Right-click > Run as administrator
Install-ssl-win-dev.bat
```

### Windows — PowerShell

```powershell
# Open PowerShell as Administrator, then:
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\setup-ssl-win-dev.ps1
```

### Linux / macOS

```bash
chmod +x Install-ssl-linux-dev.sh
sudo ./Install-ssl-linux-dev.sh
```

---

## Apache configuration

```apache
SSLEngine on
SSLCertificateFile    /path/to/_Certificado/wildcard.crt
SSLCertificateKeyFile /path/to/_Certificado/wildcard.key
```

## Nginx configuration

```nginx
ssl_certificate     /path/to/_Certificado/wildcard.crt;
ssl_certificate_key /path/to/_Certificado/wildcard.key;
```

---

## Browser trust

| Browser | Windows | Linux | macOS |
|---|---|---|---|
| Chrome / Edge | ✅ Auto (certutil) | ⚠️ Manual (NSS) | ✅ Auto (Keychain) |
| Firefox | ⚠️ Manual | ⚠️ Manual | ⚠️ Manual |
| Safari | — | — | ✅ Auto (Keychain) |

**Firefox (all platforms):** go to `about:preferences#privacy` → Certificates → View Certificates → Import → select `devCA.pem`.

**Chrome on Linux** uses NSS independently from the system store. To register manually (requires `libnss3-tools`):

```bash
sudo apt install libnss3-tools
certutil -d sql:$HOME/.pki/nssdb -A -t "CT,," \
         -n "Dev Local CA" -i ~/ssl-dev/_CA/devCA.pem
```

---

## Covered domains

| Entry | Covers |
|---|---|
| `DNS: *.test` | `myapp.test`, `api.test`, etc. |
| `DNS: *.local` | `myapp.local`, `db.local`, etc. |
| `DNS: *.localhost` | `myapp.localhost`, etc. |
| `DNS: localhost` | `localhost` directly |
| `IP: 127.0.0.1` | direct IP access |

To add more domains, edit the `[alt_names]` section in the script before running and increment the `DNS.N` / `IP.N` entries.

---

## Customization

All scripts share the same configurable variables at the top:

| Variable | Default | Description |
|---|---|---|
| `BASE_DIR` | `C:\ssl-dev` / `~/ssl-dev` | Root output directory |
| `CA_NAME` | `Dev Local CA` | CA display name in the trust store |
| PFX password | `1234` | Change in `-passout pass:YOURPASSWORD` |
| Certificate validity | `5475` days | ~15 years; adjust the `-days` parameter |

---

## Notes

- The `.csr` file is only needed during generation — it can be deleted after the `.crt` is created.
- The `wildcard.conf` at the root is a generation config file, not a certificate — it stays there for reference and re-generation.
- On Windows, the BAT version downloads OpenSSL automatically if not found. The `.sh` script does not — install OpenSSL manually before running.
- PFX default password is `1234`. Change it before using in any shared or non-trivial environment.

---

## Author

**Charles Corrêa** — [charles.dev](https://charlescorrea.com.br)

---

# ssl-dev — Gerador de Certificados SSL Local

Scripts automatizados para gerar certificados SSL wildcard em ambientes de desenvolvimento local. Cobre `*.test`, `*.local`, `*.localhost`, `localhost` e `127.0.0.1` — sem mais avisos de segurança no browser ao trabalhar com Apache, Nginx ou IIS localmente.

Três scripts, mesmo resultado, escolha sua plataforma:

| Plataforma | Script | Como executar |
|---|---|---|
| Windows (CMD) | `windows/Install-ssl-win-dev.bat` | Executar como Administrador |
| Windows (PowerShell) | `windows/setup-ssl-win-dev.ps1` | Executar como Administrador |
| Linux / macOS | `linux-mac/Install-ssl-linux-dev.sh` | `sudo ./Install-ssl-linux-dev.sh` |

---

## O que faz

Cada script executa o mesmo fluxo:

1. **Detecta o OpenSSL** — usa a instalação local, o PATH do sistema ou baixa e instala automaticamente (somente Windows).
2. **Cria uma CA local** — gera uma Autoridade Certificadora privada (`Dev Local CA`) e a registra no repositório de confiança do sistema. Em reexecuções, a CA antiga é removida antes de criar a nova, mantendo o repositório limpo.
3. **Gera um certificado wildcard** — assinado pela CA local, válido por 15 anos (~5475 dias), com entradas SAN cobrindo os TLDs locais mais comuns.
4. **Exporta um bundle PFX** — empacota chave + certificado + CA em um único arquivo PKCS#12 para IIS, Azure e outros sistemas que preferem bundle único.
5. **Exibe os domínios cobertos** — lê o `.crt` gerado e lista as entradas SAN realmente gravadas no arquivo, confirmando o que foi escrito.
6. **Grava um log completo** — todos os comandos, saídas e erros vão para `ssl-log.txt`.

---

## Requisitos

### Windows
- Windows 10 ou 11
- Privilégios de Administrador
- OpenSSL 3.x (baixado automaticamente se não encontrado)

### Linux
- `openssl` instalado (`sudo apt install openssl` / `sudo dnf install openssl` / `sudo pacman -S openssl`)
- Acesso `sudo` / root
- `update-ca-certificates` (Debian/Ubuntu) ou `update-ca-trust` (Fedora/RHEL/Arch)

### macOS
- `openssl` instalado (nativo ou `brew install openssl`)
- Acesso `sudo`
- Permissão de escrita na Keychain

---

## Estrutura de arquivos gerada

```
~/ssl-dev/          (Linux/macOS)
C:\ssl-dev\         (Windows)
├── _CA/
│   ├── devCA.pem   ← certificado da CA
│   └── devCA.key   ← chave privada da CA
├── _Certificado/
│   ├── wildcard.crt  ← certificado  (SSLCertificateFile)
│   ├── wildcard.key  ← chave privada  (SSLCertificateKeyFile)
│   ├── wildcard.csr  ← pedido de assinatura (pode descartar)
│   └── wildcard.pfx  ← bundle PKCS#12 (senha: 1234)
├── openssl/          ← instalação local do OpenSSL (somente Windows)
├── wildcard.conf     ← configuração SAN (apenas para geração)
└── ssl-log.txt       ← log completo de execução
```

---

## Uso

### Windows — CMD

```bat
REM Clique direito > Executar como administrador
Install-ssl-win-dev.bat
```

### Windows — PowerShell

```powershell
# Abra o PowerShell como Administrador e execute:
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\setup-ssl-win-dev.ps1
```

### Linux / macOS

```bash
chmod +x Install-ssl-linux-dev.sh
sudo ./Install-ssl-linux-dev.sh
```

---

## Configuração Apache

```apache
SSLEngine on
SSLCertificateFile    /caminho/para/_Certificado/wildcard.crt
SSLCertificateKeyFile /caminho/para/_Certificado/wildcard.key
```

## Configuração Nginx

```nginx
ssl_certificate     /caminho/para/_Certificado/wildcard.crt;
ssl_certificate_key /caminho/para/_Certificado/wildcard.key;
```

---

## Confiança nos browsers

| Browser | Windows | Linux | macOS |
|---|---|---|---|
| Chrome / Edge | ✅ Automático (certutil) | ⚠️ Manual (NSS) | ✅ Automático (Keychain) |
| Firefox | ⚠️ Manual | ⚠️ Manual | ⚠️ Manual |
| Safari | — | — | ✅ Automático (Keychain) |

**Firefox (todas as plataformas):** acesse `about:preferences#privacy` → Certificados → Ver Certificados → Importar → selecione `devCA.pem`.

**Chrome no Linux** usa NSS de forma independente do repositório do sistema. Para registrar manualmente (requer `libnss3-tools`):

```bash
sudo apt install libnss3-tools
certutil -d sql:$HOME/.pki/nssdb -A -t "CT,," \
         -n "Dev Local CA" -i ~/ssl-dev/_CA/devCA.pem
```

---

## Domínios cobertos

| Entrada | Cobre |
|---|---|
| `DNS: *.test` | `meuapp.test`, `api.test`, etc. |
| `DNS: *.local` | `meuapp.local`, `db.local`, etc. |
| `DNS: *.localhost` | `meuapp.localhost`, etc. |
| `DNS: localhost` | `localhost` diretamente |
| `IP: 127.0.0.1` | acesso direto por IP |

Para adicionar mais domínios, edite a seção `[alt_names]` no script antes de executar e incremente as entradas `DNS.N` / `IP.N`.

---

## Personalização

Todos os scripts compartilham as mesmas variáveis configuráveis no topo:

| Variável | Padrão | Descrição |
|---|---|---|
| `BASE_DIR` | `C:\ssl-dev` / `~/ssl-dev` | Diretório raiz de saída |
| `CA_NAME` | `Dev Local CA` | Nome de exibição da CA no repositório |
| Senha do PFX | `1234` | Altere em `-passout pass:SUASENHA` |
| Validade do certificado | `5475` dias | ~15 anos; ajuste o parâmetro `-days` |

---

## Observações

- O arquivo `.csr` só é necessário durante a geração — pode ser descartado após a criação do `.crt`.
- O `wildcard.conf` na raiz é um arquivo de configuração de geração, não um certificado — permanece para referência e regeação futura.
- No Windows, a versão BAT baixa o OpenSSL automaticamente se não encontrado. O script `.sh` não faz isso — instale o OpenSSL manualmente antes de executar.
- A senha padrão do PFX é `1234`. Altere antes de usar em qualquer ambiente compartilhado ou não trivial.

---

## Autor

**Charles Corrêa** — [charles.dev](https://charlescorrea.com.br)
