# Guia Completo: Ambiente Coop Remoto com Tela Dividida Isolada (Monitor Virtual)

> [!TIP]
> **Caminho automatizado (recomendado):** rode `scripts\setup.ps1` como Administrador.
> Ele instala Tailscale, Sunshine, ViGEmBus, OBS portable, Nucleus Co-op, o driver
> VDD, as configs do Sunshine e os atalhos — de forma idempotente. Os passos
> manuais restantes (login Tailscale, assistente hdwwiz se necessario, senha do
> Sunshine e PIN do Moonlight) sao listados ao final. Para delegar tudo a um
> agente de IA, use o prompt pronto em [PROMPT_IA.md](PROMPT_IA.md).
>
> O restante deste documento descreve a instalacao manual/passo a passo, util
> como referencia ou fallback.

Este repositório documenta a infraestrutura completa para rodar jogos cooperativos à distância como se fossem locais, permitindo tanto o modo split-screen clássico quanto o modo **telas cheias independentes para cada jogador**.

> [!NOTE]
> **Instruções para Agentes de IA / Automações:**
> Este documento foi estruturado para que você (ou outro agente de IA) possa reproduzir e automatizar toda essa instalação em outro PC Windows sem intervenção manual desnecessária.

---

## 1. Arquitetura da Solução

1. **Rede Mesh P2P:** [Tailscale](https://tailscale.com/) cria uma VPN segura WireGuard direta entre as máquinas/celulares, contornando CGNAT sem abrir portas no roteador.
2. **Streaming Host:** [Sunshine](https://github.com/LizardByte/Sunshine) roda no Windows com aceleração de hardware por GPU (NVENC/AMF/QuickSync).
3. **Cliente Remoto:** [Moonlight](https://moonlight-stream.org/) roda no celular ou PC do Player 2.
4. **Controles Virtuais:** [ViGEmBus](https://github.com/nefarius/ViGEmBus) cria controles Xbox 360 virtuais para o Player 2.
5. **Monitor Virtual:** [Virtual Display Driver (VDD x64)](https://github.com/VirtualDrivers/Virtual-Display-Driver) cria um segundo monitor virtual sob demanda (enumerado como `\\.\DISPLAYn` conforme a topologia).
6. **Multi-Instâncias:** [Nucleus Co-op](https://nucleus-coop.github.io/) roda instâncias isoladas de jogos para cada jogador (Player 1 no monitor físico e Player 2 no monitor virtual).

---

## 2. Como a IA deve Instalar o Nucleus Co-op (Automação Silenciosa)

> [!WARNING]
> **NÃO utilize o `Installer.exe` do Nucleus Co-op.** Ele possui um bug conhecido que tenta baixar arquivos em segundo plano e trava infinitamente numa tela cinza.

### O procedimento correto que deve ser executado via script/CLI:
1. **Baixar o arquivo completo `NucleusApp.zip`** da release oficial no GitHub:
   ```powershell
   $url = "https://github.com/SplitScreen-Me/splitscreenme-nucleus/releases/download/v2.4.2/NucleusApp.zip"
   Invoke-WebRequest -Uri $url -OutFile "$env:TEMP\NucleusApp.zip"
   ```
2. **Atenção à senha do arquivo ZIP:** O pacote do Nucleus Co-op possui senha de descompactação:
   * Senha oficial: `nucleus`
3. **Descompactação via 7-Zip CLI (standalone):**
   * O utilitário nativo `Expand-Archive` do Windows falha por causa do método de compressão e da senha.
   * Utilize o `7za.exe` (ou o binário presente em `scripts/7z/x64/7za.exe` deste repositório) apontando para a raiz `C:\NucleusCo-op`:
   ```powershell
   & "scripts\7z\x64\7za.exe" x "$env:TEMP\NucleusApp.zip" -o"C:\NucleusCo-op" -pnucleus -y
   ```
4. **Criar atalho na Área de Trabalho do usuário:**
   * Crie o atalho apontando para `C:\NucleusCo-op\NucleusCoop.exe` no caminho real do Desktop (atentar se o usuário usa OneDrive: `OneDrive\Área de Trabalho`).

---

## 3. Instalação do Driver de Monitor Virtual (VDD x64)

> [!IMPORTANT]
> O Windows bloqueia a criação automática de nós de exibição virtuais feitos apenas com `pnputil /add-driver`. É necessário passar pelo assistente de hardware nativo do Windows:

1. **Baixar e descompactar os drivers VDD:**
   * Baixe o asset `Signed-Driver-v*-x64.zip` do repositório [VirtualDrivers/Virtual-Display-Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) (releases). O `setup.ps1` já faz isso automaticamente.
   * Extraia na pasta definitiva: `C:\VirtualDisplayDriver\VirtualDisplayDriver`.
2. **Instalar os Certificados de Teste (Como Admin):**
   ```cmd
   certutil -addstore "Root" "C:\VirtualDisplayDriver\VirtualDisplayDriver\Virtual_Display_Driver.cer"
   certutil -addstore "TrustedPublisher" "C:\VirtualDisplayDriver\VirtualDisplayDriver\Virtual_Display_Driver.cer"
   ```
3. **Instalação do Dispositivo via Assistente:**
   * Execute `hdwwiz` (Assistente de Hardware do Windows).
   * Avançar ➔ "Instalar o hardware que eu selecionar manualmente em uma lista (Avançado)".
   * Selecione **Adaptadores de vídeo** (Display adapters).
   * Clique em **Com disco... (Have Disk)** e aponte para:
     ```text
     C:\VirtualDisplayDriver\VirtualDisplayDriver\MttVDD.inf
     ```
   * Conclua o assistente. O Windows criará o nó de vídeo virtual.

---

## 4. Como o Sunshine sabe qual tela transmitir (`output_name`)

O Sunshine não escolhe a tela pelo `apps.json` — quem manda é a diretiva
`output_name` em `C:\Program Files\Sunshine\config\sunshine.conf`, que recebe o
`device_id` (GUID) do display desejado.

O `scripts\control_service.ps1` automatiza isso: ao ativar um modo, ele
reinicia o serviço, lê a enumeração de displays no `sunshine.log` e grava o
GUID correto do monitor virtual (o GUID muda conforme a topologia de telas,
por isso é detectado em runtime — nunca hardcode).

O `configs\sunshine_apps.json` define apenas os apps que aparecem no Moonlight
(`Desktop` e `Nucleus Co-op`). Para adicionar um jogo, inclua uma entrada com
`"cmd"` apontando para o executável.

---

## 5. Como Jogar na Prática

Tudo se resume a abrir o atalho **Central Coop** na área de trabalho:

1. **Modo Normal (Monitor Físico Único):**
   * Usado em jogos como *A Way Out*, *It Takes Two*, etc.
   * O Sunshine transmite o monitor físico. O Player 2 conecta no Moonlight e escolhe **`Desktop`**.
2. **Modo 2 Telas Cheias (Nucleus Co-op):**
   * Usado em jogos compatíveis com o Nucleus Co-op (*Borderlands*, *Left 4 Dead 2*, *Resident Evil*, etc.).
   * O Host abre o **Nucleus Co-op** (botão no painel), posiciona o Player 1 na Tela 1 e o Player 2 na Tela 2.
   * O Sunshine passa a transmitir o monitor virtual. O Player 2 conecta no Moonlight, escolhe **`Desktop`** e recebe **apenas a tela dele em tela cheia** no celular ou monitor remoto.
3. **Modo Espelho Split-Screen:**
   * Funciona com qualquer jogo local de tela dividida (corrida, tiro, coop).
   * O OBS portable recorta a metade do jogador no monitor físico e projeta em tela cheia no monitor virtual.
   * O Player 2 escolhe no painel o formato desejado (metade de baixo/cima, horizontal/vertical) antes de iniciar.

---

## 6. Transferência de Arquivos entre os PCs

O painel **Central Coop** tem dois botões na parte inferior:

* **Enviar Arquivo pro Player 2** — escolhe o arquivo, sobe um servidor HTTP temporário (30 min) escutando **somente no IP Tailscale** (`100.x.x.x:18777`) e copia o link para a área de transferência.
* **Receber Arquivos** — descobre quem está enviando na rede Tailscale, baixa via BITS direto para `Downloads\Coop-Recebidos` com progresso e abre a pasta ao final.

Funciona **entre contas Tailscale diferentes** (o Taildrop não funciona nesse caso) e até no celular: quem envia pode mandar o link por qualquer canal e o outro abre no navegador.

> Na primeira vez, o Windows Firewall pode pedir permissão para o PowerShell — clique em "Permitir". O `setup.ps1` já cria a regra automaticamente na porta 18777.
