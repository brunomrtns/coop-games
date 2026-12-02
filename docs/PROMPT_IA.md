# Prompt pronto para o agente de IA (Antigravity / Devin / etc.)

Copie o bloco abaixo e cole no agente de IA do PC que vai receber o setup.
Ele foi escrito para minimizar intervenção humana: a IA roda o instalador,
resolve erros e só chama o humano nos pontos que realmente exigem clique/login.

---

```text
Voce vai instalar o ambiente "Coop Games" neste PC Windows: streaming de jogos
por Sunshine + Moonlight via Tailscale, com Nucleus Co-op, driver de monitor
virtual (VDD) e OBS portable para modo espelho split-screen.

Repo: https://github.com/brunomrtns/coop-games
Documentacao completa: docs/SETUP.md dentro do repo.

PASSO 1 - Clone o repo e rode o instalador:
  git clone https://github.com/brunomrtns/coop-games.git
  cd coop-games
  powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 -NonInteractive

O setup.ps1 e idempotente e tenta instalar TUDO automaticamente (winget, OBS
portable, Nucleus, driver VDD, configs do Sunshine, atalhos, Tailscale).
Ele se auto-eleva para Administrador (aceite o UAC se aparecer). Se a janela
elevada fechar sem output no seu terminal, leia o log completo em
setup.log na raiz do repo — todo o progresso e os passos PENDENTE estao la.
A flag -NonInteractive e propagada na elevacao UAC e evita que o script trave
esperando ENTER.

PASSO 2 - Sua funcao como agente:
- Se o setup falhar em alguma etapa, leia a mensagem de PENDENTE e resolva:
  tente alternativas (baixar manualmente, outra versao, outra fonte) antes de
  pedir ajuda ao humano.
- Se o setup pedir login do Tailscale no navegador, avise o humano para fazer
  login na conta dele.
- Se o driver VDD precisar do assistente hdwwiz, guie o humano clique a clique
  (Avancado > Adaptadores de video > Com disco > MttVDD.inf em
  C:\VirtualDisplayDriver\VirtualDisplayDriver).
- Se o Windows pedir reinicializacao, peca ao humano para reiniciar e rode o
  setup.ps1 de novo depois (ele continua de onde parou).

PASSO 3 - Validacao final (faça voce mesmo, sem humano):
- Verifique se o servico SunshineService esta rodando.
- Verifique se o atalho "Central Coop" existe na Area de Trabalho e se o
  painel abre (scripts\painel_coop.ps1).
- Rode scripts\control_service.ps1 disable e depois enable como admin e
  confira que o sunshine.log lista o monitor virtual (resolucao 1920x1080 ou
  1080x1920).

O que o HUMANO ainda precisara fazer no final (avise ele, nao tente contornar):
1. Criar usuario/senha de admin do Sunshine em https://localhost:47990 (1a vez).
2. No dispositivo dele (celular/outro PC), instalar o Moonlight e parear via PIN.
3. Aceitar prompts de UAC e fazer login do Tailscale.

NUNCA exponha o PC: o painel "Central Coop" tem botao de privacidade
(tailscale up/down). Deixe o Tailscale em modo privado (tailscale down) quando
o humano nao estiver usando.
```

---

## Notas para quem for usar este fluxo

- O `setup.ps1` detecta usuario, desktop (inclusive OneDrive), resolucao do
  monitor e IDs de dispositivo automaticamente. Nao ha mais paths fixos de
  usuario no repo.
- Se o PC nao tiver GPU NVIDIA, o Sunshine ainda funciona com encoding por
  software ou QuickSync/AMF — apenas avise que a latencia pode ser maior.
- O modo "Espelho Split" usa o OBS portable em `tools/obs-studio` (baixado
  pelo setup; a pasta esta no .gitignore para nao inflar o clone).
