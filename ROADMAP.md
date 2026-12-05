# Roteiro até a 1.0.0 / Roadmap to 1.0.0

O app já tem recursos de sobra; até a 1.0.0 o foco é ficar **confiável, fácil de começar e fácil de achar**.
*The app already has plenty of features; until 1.0.0 the focus is on being **reliable, easy to start with and easy to find**.*

## 0.02 · Base e rede local / Foundation and local network

- [x] **Modo rede local**: cada servidor conecta pelo Tailscale, direto pela rede de casa ou no automático
  (em casa direto, fora pela tailnet). Dá para usar o app sem Tailscale. Busca de máquinas na rede do Wi-Fi.
  *Local network mode: per-server Tailscale / local / automatic, app usable without Tailscale, LAN scan.*
- [x] Testes do núcleo Go (rotas) / *Go core tests (routing)*
- [x] CI no GitHub: análise, testes, build do APK e checagem de textos sem tradução
  *GitHub CI: analyze, tests, APK build and missing-translation check*
- [x] Testes das partes que mais quebram (leitura do hardware e do `docker`; versões; tradução)
  *Tests for the fragile parts (parsers, versions, translation)*
- [x] Dividir os arquivos grandes (explorador, terminal) / *Split the big files (explorer, terminal)*
- [x] [`CHANGELOG.md`](CHANGELOG.md)
- [x] Atualização só pelo GitHub (o servidor fica só com uma cópia de cada versão, como backup)
  *Updates from GitHub only (the server just keeps a backup copy of each version)*

## 0.03 · Primeira experiência / First run

- [ ] Assistente de primeiro uso: Tailscale ou rede local → máquina → teste do SSH → chave → serviços e alertas
  *First-run wizard*
- [ ] Modo demonstração (servidor de mentira) para conhecer o app e para prints de loja
  *Demo mode*
- [ ] Exportar/importar configurações (cifrado) / *Encrypted settings export/import*

## 0.04 · Recursos que faltam / Missing features

- [ ] Gráficos com histórico (CPU, RAM, rede) / *History charts*
- [ ] Processos (top, encerrar) / *Processes*
- [ ] Widget na tela inicial e bloco nas Configurações rápidas / *Home-screen widget and Quick Settings tile*
- [ ] Wake-on-LAN, desligar e reiniciar o servidor / *Wake-on-LAN, shutdown, reboot*
- [ ] Layout para paisagem e tablet / *Landscape and tablet layout*

## 0.05 · Distribuição / Distribution

- [ ] F-Droid / IzzyOnDroid (build reproduzível / *reproducible build*)
- [ ] Play Store: variante sem o atualizador próprio (regra da loja), política de privacidade, prints
  *Play Store: flavor without the self-updater (store policy), privacy policy, screenshots*

## 0.9x · Versões candidatas / Release candidates

- [ ] Testes em 2–3 aparelhos e versões do Android (mínimo 8.0) / *Test on 2–3 devices and Android versions*
- [ ] Revisão de segurança (cofre, chave do servidor, sudo, túneis, rede local) / *Security review*
- [ ] Bateria (job de alertas, serviço do terminal) / *Battery*
- [ ] Revisão de traduções e acessibilidade / *Translation and accessibility review*

## 1.0.0

Nenhum travamento conhecido, instalação do zero sem ajuda, documentação em dia e disponível em pelo menos um lugar
além do GitHub. A partir daí as versões seguem o padrão semver (`1.0.0`, `1.1.0`…); o código de versão do Android
passa a ser `maior×10000 + menor×100 + correção`.
*No known crashes, unassisted fresh install, up-to-date docs, available somewhere besides GitHub. From then on,
semver versions; Android versionCode = major×10000 + minor×100 + patch.*
