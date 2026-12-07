<p align="center">
  <img src="design/logo-512.png" width="112" alt="Clei Server">
</p>

<h1 align="center">Clei Server</h1>

<p align="center">Seu home-lab no bolso: um app Android para gerenciar servidores pela sua rede Tailscale.<br>
<em>Your home lab in your pocket: an Android app to manage servers over your Tailscale network.</em></p>

<p align="center"><a href="#português">Português</a> · <a href="#english">English</a> ·
<a href="https://github.com/Clei-95/clei-server-mobile/releases/latest">Download (APK)</a></p>

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="240" alt="Painel / Dashboard">
  <img src="docs/screenshots/tools.png" width="240" alt="Ferramentas e serviços / Tools and services">
  <img src="docs/screenshots/docker.png" width="240" alt="Docker">
</p>

---

## Português

O Clei Server junta num app só o que normalmente exige várias ferramentas: terminal SSH, gerenciador de arquivos,
Docker, serviços do sistema, alertas e as páginas web do seu servidor. O celular entra na sua **tailnet** com uma rede
Tailscale própria embutida no app (tsnet), então **não precisa do app do Tailscale** nem de VPN ligada no aparelho, e
nada fica exposto na internet. **Não usa Tailscale?** O app também funciona só na rede de casa, conectando direto
no servidor pelo Wi-Fi.

### Recursos

- **Painel**: CPU, memória, temperatura, discos, rede e containers do servidor, com vários servidores.
- **Terminal SSH** no estilo Termius: abas, sessões persistentes com tmux, reconexão automática, temas, fontes,
  teclas extras configuráveis, snippets com variáveis, busca e links clicáveis.
- **Arquivos (SFTP)**: explorador com abas, aba do celular, copiar/colar entre os dois, editor de texto, compactados,
  miniaturas, busca e fila de transferências com progresso.
- **Docker**: containers por stack, iniciar/parar/reiniciar, logs ao vivo, estatísticas e terminal dentro do container.
- **Sistema**: serviços do systemd e **logs do sistema** (journalctl) com filtros, busca e modo ao vivo.
- **Discos**: o que ocupa espaço pasta por pasta, limpeza do Docker e **saúde SMART** (temperatura, setores ruins,
  vida útil do SSD).
- **Túneis SSH** para acessar portas do servidor pelo celular.
- **Alertas** no celular (disco cheio, memória, container parado, servidor fora do ar) com um ntfy no próprio servidor.
- **Serviços web** (Portainer, Jellyfin…) abertos dentro do app, com ícones da biblioteca
  [Dashboard Icons](https://github.com/homarr-labs/dashboard-icons) e descoberta automática pelos containers.
  Dá para baixar e enviar arquivos pelas páginas.
- **Segurança**: bloqueio por biometria, senhas e chaves cifradas no cofre do Android (Keystore), geração de chave SSH.
- **Atualização pelo próprio app**: pelas releases do GitHub. O app baixa a versão nova, confere o sha256 e a
  assinatura e instala.
- **Idiomas**: português e inglês, seguindo o idioma do celular (ou escolhido nas Configurações).
- **Rede local**: cada servidor conecta pelo Tailscale, direto pela rede de casa ou no automático (em casa direto,
  fora de casa pela tailnet), com busca de máquinas na rede do Wi-Fi.
- **Backup das configurações** num arquivo cifrado com a sua senha, para trocar de celular.
- **Demonstração**: um servidor de mentira para conhecer o app antes de configurar.

O que vem por aí: [ROADMAP.md](ROADMAP.md) · o que mudou: [CHANGELOG.md](CHANGELOG.md).

### Instalar

Baixe o `clei-server-x.xx.xx.apk` da [última release](https://github.com/Clei-95/clei-server-mobile/releases/latest)
e instale no Android (8.0 ou mais novo). Na primeira abertura, um assistente
ajuda a conectar (pelo Tailscale ou só pela rede de casa), testa o SSH e, se você quiser, cria a chave. Para só conhecer
o app, toque em **Ver demonstração**. Depois, as versões novas chegam pelo próprio app.

### Como funciona

```
app/      App Flutter (Android)
core/     Núcleo em Go (tsnet + SSH/SFTP + proxy web), compilado com gomobile como .aar
scripts/  build-core.ps1 (compila o núcleo) e release.ps1 (compila, assina e publica)
design/   Logo e estudos visuais
docs/     Prints do app
```

O Flutter conversa com o núcleo Go por um `MethodChannel` (Kotlin em `app/android/.../CoreBridge.kt`). Toda conexão
(SSH, SFTP, HTTP dos serviços web, alertas) sai pela tailnet do próprio app, ou direto pela rede de casa nos
servidores em modo rede local.

### Compilar

Requisitos: Flutter (canal stable), Android SDK/NDK, Go e [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile).

```powershell
# 1. Núcleo Go -> app/android/app/libs/core.aar
.\scripts\build-core.ps1

# 2. App
cd app
flutter build apk --release --target-platform android-arm64
```

O `release.ps1` assina o APK com uma chave própria guardada **fora do projeto** (`%USERPROFILE%\.clei-signing`),
cria a release no GitHub (de onde o app se atualiza) e guarda uma cópia numa pasta do servidor como backup. Adapte o
alias SSH e a pasta ao seu ambiente (ou use `-NoUpload` / `-NoGitHub`).

### Traduções

Os textos ficam em português no próprio código, dentro de `tr('...')`, e servem de chave (`python scripts/check_i18n.py` mostra o que falta traduzir). As traduções ficam em
`app/assets/i18n/<idioma>.json` (`{"texto em português": "tradução"}`); o que não estiver traduzido aparece em
português. Para um idioma novo, crie o JSON (copie o `en.json`) e adicione o idioma em `I18n.languages`
(`app/lib/i18n.dart`).

---

## English

Clei Server puts in a single app what usually takes several tools: SSH terminal, file manager, Docker, system
services, alerts and your server's web pages. The phone joins your **tailnet** through its own Tailscale node embedded
in the app (tsnet), so you **don't need the Tailscale app** or a VPN running on the device, and nothing is exposed to
the internet. **Don't use Tailscale?** The app also works on your home network only, connecting straight to the
server over Wi-Fi.

### Features

- **Dashboard**: the server's CPU, memory, temperature, disks, network and containers, with multiple servers.
- **Termius-style SSH terminal**: tabs, persistent tmux sessions, automatic reconnection, themes, fonts, configurable
  extra keys, snippets with variables, search and clickable links.
- **Files (SFTP)**: tabbed explorer, a phone tab, copy/paste between both, text editor, archives, thumbnails, search
  and a transfer queue with progress.
- **Docker**: containers grouped by stack, start/stop/restart, live logs, stats and a terminal inside the container.
- **System**: systemd services and **system logs** (journalctl) with filters, search and live mode.
- **Disks**: what takes space folder by folder, Docker cleanup and **SMART health** (temperature, bad sectors, SSD
  lifespan).
- **SSH tunnels** to reach server ports from the phone.
- **Phone alerts** (full disk, memory, stopped container, server down) through an ntfy instance on the server itself.
- **Web services** (Portainer, Jellyfin…) opened inside the app, with icons from
  [Dashboard Icons](https://github.com/homarr-labs/dashboard-icons) and automatic discovery from containers.
  File downloads and uploads work from the pages.
- **Security**: biometric lock, passwords and keys encrypted in the Android Keystore, SSH key generation.
- **In-app updates**: from GitHub releases. The app downloads the new version, checks its sha256 and signature, and
  installs it.
- **Languages**: Portuguese and English, following the phone's language (or chosen in Settings).
- **Local network**: each server connects over Tailscale, directly over your home network, or automatically (direct
  at home, tailnet when away), with a scan for machines on the Wi-Fi network.
- **Settings backup** in a file encrypted with your password, for moving to a new phone.
- **Demo**: a fake server to get to know the app before setting anything up.

What's next: [ROADMAP.md](ROADMAP.md) · what changed: [CHANGELOG.md](CHANGELOG.md).

### Install

Download `clei-server-x.xx.xx.apk` from the [latest release](https://github.com/Clei-95/clei-server-mobile/releases/latest)
and install it on Android (8.0 or newer). On first launch, a wizard helps you
connect (over Tailscale or your home network only), tests SSH and can create a key for you. Just looking around? Tap
**Try the demo**. After that, new versions arrive through the app itself.

### How it works

```
app/      Flutter app (Android)
core/     Go core (tsnet + SSH/SFTP + web proxy), built with gomobile as an .aar
scripts/  build-core.ps1 (builds the core) and release.ps1 (builds, signs and publishes)
design/   Logo and visual studies
docs/     App screenshots
```

Flutter talks to the Go core through a `MethodChannel` (Kotlin in `app/android/.../CoreBridge.kt`). Every connection
(SSH, SFTP, web services' HTTP, alerts) goes through the app's own tailnet node, or straight over the home network
for servers in local network mode.

### Build

Requirements: Flutter (stable channel), Android SDK/NDK, Go and [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile).

```powershell
# 1. Go core -> app/android/app/libs/core.aar
.\scripts\build-core.ps1

# 2. App
cd app
flutter build apk --release --target-platform android-arm64
```

`release.ps1` signs the APK with a dedicated key kept **outside the project** (`%USERPROFILE%\.clei-signing`),
creates the GitHub release (where the app updates from) and keeps a backup copy in a folder on the server. Adapt the
SSH alias and folder to your setup (or use `-NoUpload` / `-NoGitHub`).

### Translations

UI text is written in Portuguese in the code, inside `tr('...')`, and that text is the key (`python scripts/check_i18n.py` lists what is missing). Translations live in
`app/assets/i18n/<language>.json` (`{"Portuguese text": "translation"}`); anything untranslated shows in Portuguese.
To add a language, create the JSON (copy `en.json`) and add the language to `I18n.languages` (`app/lib/i18n.dart`).

## Licença / License

[GPL-3.0](LICENSE). As fontes em `app/assets/fonts` têm as próprias licenças / the fonts in `app/assets/fonts` have
their own licenses (`app/assets/fonts/licenses`).
