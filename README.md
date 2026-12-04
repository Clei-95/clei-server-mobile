<p align="center">
  <img src="design/logo-512.png" width="112" alt="Clei Server">
</p>

<h1 align="center">Clei Server</h1>

<p align="center">Seu home-lab no bolso: um app Android para gerenciar servidores pela sua rede Tailscale.</p>

---

O Clei Server junta num app só o que normalmente exige várias ferramentas: terminal SSH, gerenciador de arquivos,
Docker, serviços do sistema, alertas e as páginas web do seu servidor. O celular entra na sua **tailnet** com uma rede
Tailscale própria embutida no app (tsnet), então **não precisa do app do Tailscale** nem de VPN ligada no aparelho, e
nada fica exposto na internet.

## Recursos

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
- **Segurança**: bloqueio por biometria, senhas e chaves cifradas no cofre do Android (Keystore), geração de chave SSH.
- **Atualização pelo próprio app**: o app confere o servidor, baixa a versão nova, valida o sha256 e a assinatura e instala.

## Como funciona

```
app/      App Flutter (Android)
core/     Núcleo em Go (tsnet + SSH/SFTP + proxy web), compilado com gomobile como .aar
scripts/  build-core.ps1 (compila o núcleo) e release.ps1 (compila, assina e publica)
design/   Logo e estudos visuais
```

O Flutter conversa com o núcleo Go por um `MethodChannel` (Kotlin em `app/android/.../CoreBridge.kt`). Toda conexão
(SSH, SFTP, HTTP dos serviços web, alertas) sai pela tailnet do próprio app.

## Compilar

Requisitos: Flutter (canal stable), Android SDK/NDK, Go e [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile).

```powershell
# 1. Núcleo Go -> app/android/app/libs/core.aar
.\scripts\build-core.ps1

# 2. App
cd app
flutter build apk --release --target-platform android-arm64
```

O `release.ps1` assina o APK com uma chave própria guardada **fora do projeto** (`%USERPROFILE%\.clei-signing`) e
publica o APK e um `latest.json` numa pasta do servidor, de onde o app se atualiza sozinho. Adapte o alias SSH e a
pasta ao seu ambiente.

## Licença

[GPL-3.0](LICENSE). As fontes em `app/assets/fonts` têm as próprias licenças (em `app/assets/fonts/licenses`).
