# Histórico de versões / Changelog

Versões no formato `x.xx.xx` até a 1.0.0 (depois, semver). Cada versão tem o APK nas
[releases do GitHub](https://github.com/Clei-95/clei-server-mobile/releases).
*Versions use `x.xx.xx` until 1.0.0 (semver afterwards). APKs are in the GitHub releases.*

## 0.03.01

- **Páginas web**: download de arquivos (vão para Downloads/CleiServer, com progresso e cancelar) e envio de arquivos
  do celular. *Web pages: file downloads (to Downloads/CleiServer, with progress and cancel) and uploads.*

## 0.03.00

- **Assistente de primeiro uso**: Tailscale ou rede de casa, escolha da máquina, teste do SSH, chave SSH, serviços e
  alertas. *First-run wizard.*
- **Demonstração**: um servidor de mentira para conhecer o app sem configurar nada. *Demo mode with a fake server.*
- **Backup das configurações** num arquivo cifrado com a sua senha (Argon2id + XChaCha20-Poly1305), com ou sem as
  senhas e chaves SSH; na importação dá para juntar ou substituir. *Encrypted settings export/import.*
- **Corrigido**: com "Proteger senhas e chaves com a biometria" ligado, as senhas e chaves SSH se perdiam ao fechar o
  app. Quem usava a opção pode precisar cadastrá-las de novo.
  *Fixed: with biometric protection of passwords and keys on, they were lost when the app closed; you may need to enter
  them again.*
- **Corrigido**: depois de trocar o endereço de um servidor, os arquivos continuavam na máquina antiga.
  *Fixed: after changing a server's address, files kept using the old machine.*

## 0.02.01

- O app se atualiza **só pelo GitHub**; saiu a opção de atualizar por uma pasta do servidor.
  *Updates come from GitHub only; the "update from a server folder" option is gone.*
- CI no GitHub: testes do núcleo Go, análise e testes do app, checagem de traduções e build do APK.
  *GitHub CI: Go core tests, app analysis and tests, translation check, APK build.*
- Testes do app (versões, `latest.json`, leitura do hardware e do `docker system df`, configuração de servidor,
  snippets, tradução). *App tests.*
- `scripts/check_i18n.py` confere se todo texto da interface tem tradução. *Translation check script.*
- Explorador e terminal divididos em arquivos menores. *Explorer and terminal split into smaller files.*

## 0.02.00

- **Modo rede local**: cada servidor conecta pelo Tailscale, direto pela rede de casa ou no automático (em casa
  direto, fora pela tailnet). O app funciona sem Tailscale. Busca de máquinas na rede do Wi-Fi.
  *Local network mode, app usable without Tailscale, LAN scan.*

## 0.01.19

- Inglês e português, seguindo o idioma do celular ou escolhido nas Configurações. *English and Portuguese.*

## 0.01.18

- Atualização pelas releases do GitHub. *Updates from GitHub releases.*

## 0.01.17 — primeira versão pública / first public release

- Atualização pelo próprio app, uso de disco pasta por pasta, limpeza do Docker, saúde SMART dos discos e logs do
  sistema (journalctl).

## Antes do GitHub / Before GitHub

- **0.01.16** Identidade visual: logo, ícone adaptativo, tela de abertura e ícone de notificação.
- **0.01.15** Ícones dos serviços (Dashboard Icons), escolha de ícone e descoberta de serviços pelas portas.
- **0.01.14** Corrige o travamento ao abrir da 0.01.13 (alertas com JobScheduler no lugar do WorkManager).
- **0.01.13** Chave de assinatura própria, cofre com biometria, novas fontes, serviços do systemd, túneis SSH e
  alertas do servidor (ntfy).
- **0.01.12** Terminal: tmux em tela alternativa, alças de seleção, teclado pelo botão da barra; faixa de tarefas e
  notificação de progresso no explorador.
- **0.01.11** Terminal: sessões tmux, serviço em primeiro plano, reconexão, geração de chave SSH, barra de teclas
  editável, busca, links, snippets com variáveis, escolha de fonte.
- **0.01.10** Temas do terminal e zoom com pinça.
- **0.01.09** Tela do Docker (por stack, ações, logs, estatísticas, terminal no container).
- **0.01.08** Cartão de hardware no painel (CPU, RAM, temperatura, discos, rede, Docker).
- **0.01.07** Novo explorador com abas (aba do celular, tarefas, editor, compactados, busca, propriedades).
- **0.01.06** Tema claro/escuro, terminal no estilo Termius, copiar/recortar/colar e miniaturas.
- **0.01.05** Pasta pública de downloads, botões de fechar, modo desktop nas páginas web.
- **0.01.04** Vários servidores, com escolha da máquina da tailnet.
- **0.01.03** Servidor padrão, opção de bloquear prints, logs de erro do proxy e do ping.
- **0.01.02** Corrige o travamento do tsnet no Android.
- **0.01.01** Biometria opcional e diagnóstico.
- **0.01.00** Primeira compilação.
