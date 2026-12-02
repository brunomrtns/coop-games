# Coop Games Remote Setup 🎮

Ambiente completo de cooperação remota de alta performance via **Tailscale**, **Sunshine**, **Moonlight** e **Nucleus Co-op**.

Permite que dois jogadores joguem games de PC e emuladores à distância, cada um com sua própria tela cheia (sem split-screen), ou no modo clássico compartilhado.

## Instalação automatizada

```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
```

O `setup.ps1` instala tudo que é automatizável (Tailscale, Sunshine, ViGEmBus, OBS portable, Nucleus Co-op, driver de monitor virtual, configs e atalhos) e é idempotente — pode rodar de novo se algo falhar. Ao final ele lista os poucos passos manuais restantes.

Para delegar a instalação a um agente de IA, use o prompt pronto em [docs/PROMPT_IA.md](docs/PROMPT_IA.md).

## Estrutura do Repositório

* `docs/`: Manuais e arquitetura do ambiente (`SETUP.md`, `PROMPT_IA.md`).
* `scripts/`:
  * `setup.ps1`: Instalador automático completo.
  * `painel_coop.ps1` + `abrir_painel.vbs`: Painel "Central Coop" (atalho da área de trabalho) com status em tempo real, alternância de modos e botão de privacidade (liga/desliga Tailscale).
  * `control_service.ps1`: Liga/desativa monitor virtual e aponta o Sunshine para ele.
  * `install_driver.bat`: Script para registrar certificados e instalar o driver de display virtual x64.
  * `toggle_virtual_monitor.ps1`: Script que liga e desliga o monitor virtual sob demanda no Windows.
* `configs/`:
  * `sunshine_apps.json`: Configuração dos aplicativos e perfis de exibição do Sunshine.

## Como Usar

Consulte o guia completo em [docs/SETUP.md](docs/SETUP.md).
