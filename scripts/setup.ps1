#Requires -Version 5.1
<#
.SYNOPSIS
    Instalador automatico do ambiente Coop Games (Sunshine + Moonlight + Tailscale + Nucleus + VDD + OBS portable).

.DESCRIPTION
    Idempotente: pode rodar varias vezes, cada etapa verifica se ja esta concluida.
    Execute como Administrador (o script tenta se auto-elevar).
    Ao final, imprime a checklist dos poucos passos que exigem acao humana.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
#>
param(
    [string]$RepoRoot,
    [switch]$SkipWinget,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Continue'

# --- Auto-elevacao para Administrador ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Elevando para Administrador..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($RepoRoot) { $argList += " -RepoRoot `"$RepoRoot`"" }
    if ($SkipWinget) { $argList += " -SkipWinget" }
    # Processos elevados via RunAs nao herdam variaveis de ambiente, entao propaga via flag
    if ($NonInteractive -or $env:COOP_SETUP_NONINTERACTIVE) { $argList += " -NonInteractive" }
    # -Wait: o processo que chamou so termina quando a janela elevada fechar.
    # O log completo fica em setup.log na raiz do repo.
    $p = Start-Process powershell -Verb RunAs -ArgumentList $argList -Wait -PassThru
    exit $p.ExitCode
}

if (-not $RepoRoot) { $RepoRoot = Split-Path $PSScriptRoot -Parent }
$RepoRoot = (Resolve-Path $RepoRoot).Path
$scriptsDir = Join-Path $RepoRoot 'scripts'
$toolsDir = Join-Path $RepoRoot 'tools'
$pendingManual = New-Object System.Collections.Generic.List[string]

# Transcript: agentes de IA e usuarios conseguem ler o log mesmo quando
# a janela elevada nao compartilha stdout com o terminal original.
$script:SetupLog = Join-Path $RepoRoot 'setup.log'
try { Start-Transcript -Path $script:SetupLog -Force | Out-Null } catch {}

function Write-Step($n, $total, $msg) {
    Write-Host ""
    Write-Host "[$n/$total] $msg" -ForegroundColor Cyan
}
function Write-Ok($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-Skip($msg) { Write-Host "  [--] $msg (ja instalado)" -ForegroundColor DarkGray }
function Write-Warn2($msg){ Write-Host "  [!!] $msg" -ForegroundColor Yellow }
function Add-Pending($msg){ $script:pendingManual.Add($msg); Write-Warn2 "PENDENTE (manual): $msg" }

function Install-WingetApp {
    param([string]$Id)
    $existing = winget list --id $Id --exact --accept-source-agreements 2>$null
    if ($LASTEXITCODE -eq 0 -and $existing -match $Id) { Write-Skip $Id; return $true }
    Write-Host "  Instalando $Id via winget..."
    winget install -e --id $Id --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -eq 0) { Write-Ok $Id; return $true }
    Write-Warn2 "winget falhou para $Id (codigo $LASTEXITCODE)"
    return $false
}

function Get-GitHubLatestAssetUrl {
    param([string]$Repo, [string]$AssetPattern)
    $rel = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ 'User-Agent' = 'coop-games-setup' }
    $asset = $rel.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
    if (-not $asset) { return $null }
    return $asset.browser_download_url
}

function Download-File {
    param([string]$Url, [string]$OutFile)
    Write-Host "  Baixando $Url"
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
}

# Extrai um zip para $TmpDir e localiza a pasta raiz do conteudo procurando
# por um arquivo marcador relativo (ex: 'bin\64bit\obs64.exe' ou 'MttVDD.inf').
# Funciona tanto se o zip tiver pasta raiz propria quanto se extrair "flat".
function Resolve-ExtractRoot {
    param([string]$TmpDir, [string]$RelativeMarker)
    $candidates = @((Get-Item $TmpDir)) + @(Get-ChildItem $TmpDir -Directory -ErrorAction SilentlyContinue)
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c.FullName $RelativeMarker)) { return $c.FullName }
    }
    return $null
}

function Install-ZipToDir {
    param([string]$Zip, [string]$DestDir, [string]$RelativeMarker)
    $tmp = Join-Path $env:TEMP ("coop-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    Expand-Archive -Path $Zip -DestinationPath $tmp -Force
    $root = Resolve-ExtractRoot -TmpDir $tmp -RelativeMarker $RelativeMarker
    if (-not $root) { throw "Marcador '$RelativeMarker' nao encontrado dentro do zip" }
    New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    Copy-Item -Path (Join-Path $root '*') -Destination $DestDir -Recurse -Force
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

$totalSteps = 8
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host "  Coop Games - Instalador Automatico" -ForegroundColor Magenta
Write-Host "  Repo: $RepoRoot" -ForegroundColor Magenta
Write-Host "============================================================" -ForegroundColor Magenta

# ------------------------------------------------------------------
Write-Step 1 $totalSteps "Verificando pre-requisitos (winget)"
# ------------------------------------------------------------------
$hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
if (-not $hasWinget) {
    Add-Pending "winget nao encontrado. Instale o 'App Installer' na Microsoft Store e rode o setup de novo."
}

# ------------------------------------------------------------------
Write-Step 2 $totalSteps "Aplicativos via winget (Tailscale, Sunshine, ViGEmBus)"
# ------------------------------------------------------------------
if ($SkipWinget -or -not $hasWinget) {
    Write-Skip "Instalacao via winget (pulada)"
} else {
    $okTailscale = Install-WingetApp 'Tailscale.Tailscale'
    $okSunshine  = Install-WingetApp 'LizardByte.Sunshine'
    $okVigem     = Install-WingetApp 'ViGEm.ViGEmBus'
    if (-not ($okTailscale -and $okSunshine)) {
        Add-Pending "Falha na instalacao de Tailscale/Sunshine via winget. Instale manualmente em https://tailscale.com/download e https://github.com/LizardByte/Sunshine"
    }
    if (-not $okVigem) { Add-Pending "ViGEmBus falhou. Necessario para controle virtual do Player 2." }
}

# ------------------------------------------------------------------
Write-Step 3 $totalSteps "OBS Studio portable (para o modo Espelho Split)"
# ------------------------------------------------------------------
$obsExe = Join-Path $toolsDir 'obs-studio\bin\64bit\obs64.exe'
if (Test-Path $obsExe) {
    Write-Skip "OBS portable"
} else {
    try {
        $url = Get-GitHubLatestAssetUrl -Repo 'obsproject/obs-studio' -AssetPattern '^OBS-Studio-\d+\.\d+\.\d+-Windows-x64\.zip$'
        if (-not $url) { throw "Asset portable nao encontrado na release" }
        $zip = Join-Path $env:TEMP 'obs-portable.zip'
        Download-File -Url $url -OutFile $zip
        $obsDest = Join-Path $toolsDir 'obs-studio'
        Install-ZipToDir -Zip $zip -DestDir $obsDest -RelativeMarker 'bin\64bit\obs64.exe'
        Remove-Item $zip -Force

        # Copiar a configuracao pre-pronta do repo (perfil CoopSplit, global.ini,
        # cenas base e marcador obs_portable_mode) para o portable recem-extraido
        $obsCfgSrc = Join-Path $RepoRoot 'configs\obs-studio'
        if (Test-Path $obsCfgSrc) {
            Copy-Item -Path (Join-Path $obsCfgSrc '*') -Destination $obsDest -Recurse -Force
        }
        # Garantir marcador de modo portable e config dir
        New-Item -ItemType File -Path (Join-Path $obsDest 'obs_portable_mode') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $obsDest 'config\obs-studio') -Force | Out-Null

        if (Test-Path $obsExe) { Write-Ok "OBS portable instalado em $obsDest" }
        else { throw "obs64.exe nao encontrado apos extracao" }
    } catch {
        Add-Pending "OBS portable falhou: $($_.Exception.Message). Baixe manualmente de https://obsproject.com e extraia em $toolsDir\obs-studio"
    }
}

# ------------------------------------------------------------------
Write-Step 4 $totalSteps "Nucleus Co-op (jogos em telas cheias separadas)"
# ------------------------------------------------------------------
$nucleusExe = 'C:\NucleusCo-op\NucleusCoop.exe'
if (Test-Path $nucleusExe) {
    Write-Skip "Nucleus Co-op"
} else {
    try {
        $url = 'https://github.com/SplitScreen-Me/splitscreenme-nucleus/releases/download/v2.4.2/NucleusApp.zip'
        $zip = Join-Path $env:TEMP 'NucleusApp.zip'
        Download-File -Url $url -OutFile $zip
        $sevenZip = Join-Path $scriptsDir '7z\x64\7za.exe'
        if (-not (Test-Path $sevenZip)) { $sevenZip = Join-Path $scriptsDir '7zr.exe' }
        New-Item -ItemType Directory -Path 'C:\NucleusCo-op' -Force | Out-Null
        # O zip tem senha oficial: nucleus
        & $sevenZip x $zip '-oC:\NucleusCo-op' '-pnucleus' '-y' | Out-Null
        Remove-Item $zip -Force
        if (Test-Path $nucleusExe) { Write-Ok "Nucleus Co-op instalado em C:\NucleusCo-op" }
        else { throw "NucleusCoop.exe nao encontrado apos extracao" }
    } catch {
        Add-Pending "Nucleus Co-op falhou: $($_.Exception.Message)"
    }
}

# ------------------------------------------------------------------
Write-Step 5 $totalSteps "Driver de Monitor Virtual (VDD x64)"
# ------------------------------------------------------------------
$vddDir = 'C:\VirtualDisplayDriver\VirtualDisplayDriver'
$vddInf = Join-Path $vddDir 'MttVDD.inf'
$vddDevice = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
    $_.FriendlyName -match 'Virtual Display' -or $_.InstanceId -match '^ROOT\\DISPLAY\\\d+$'
} | Select-Object -First 1

if ((Test-Path $vddInf) -and $vddDevice) {
    Write-Skip "Driver VDD"
} else {
    try {
        if (-not (Test-Path $vddInf)) {
            # Release 25.5.2 e a mais recente com driver x64 assinado em zip
            $url = 'https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/25.5.2/Signed-Driver-v24.12.24-x64.zip'
            $zip = Join-Path $env:TEMP 'vdd.zip'
            Download-File -Url $url -OutFile $zip
            Install-ZipToDir -Zip $zip -DestDir 'C:\VirtualDisplayDriver\VirtualDisplayDriver' -RelativeMarker 'MttVDD.inf'
            Remove-Item $zip -Force
        }
        if (-not (Test-Path $vddInf)) {
            # Tenta localizar o .inf em subpastas, caso o zip tenha estrutura diferente
            $found = Get-ChildItem 'C:\VirtualDisplayDriver' -Recurse -Filter 'MttVDD.inf' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $script:vddDir = $found.DirectoryName; $vddInf = $found.FullName }
        }
        if (-not (Test-Path $vddInf)) { throw "MttVDD.inf nao encontrado em C:\VirtualDisplayDriver" }

        # Certificados de teste
        $cer = Join-Path $script:vddDir 'Virtual_Display_Driver.cer'
        if (Test-Path $cer) {
            certutil -addstore 'Root' $cer | Out-Null
            certutil -addstore 'TrustedPublisher' $cer | Out-Null
            Write-Ok "Certificados instalados"
        }

        # Tenta instalacao direta via pnputil
        pnputil /add-driver $vddInf /install | Out-Null
        Start-Sleep -Seconds 2
        $vddDevice = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
            $_.FriendlyName -match 'Virtual Display' -or $_.InstanceId -match '^ROOT\\DISPLAY\\\d+$'
        } | Select-Object -First 1
        if ($vddDevice) {
            Write-Ok "Driver VDD instalado via pnputil"
        } else {
            Add-Pending "Driver VDD instalado mas o dispositivo nao foi criado. Abrir 'hdwwiz' > Avancado > Adaptadores de video > Com disco > apontar para: $vddInf"
        }
    } catch {
        Add-Pending "Driver VDD falhou: $($_.Exception.Message). Instalar manualmente via hdwwiz apontando para o .inf em C:\VirtualDisplayDriver"
    }
}

# ------------------------------------------------------------------
Write-Step 6 $totalSteps "Configuracao do Sunshine (apps.json)"
# ------------------------------------------------------------------
$sunshineConfigDir = 'C:\Program Files\Sunshine\config'
$sunshineApps = Join-Path $sunshineConfigDir 'apps.json'
if (Test-Path $sunshineConfigDir) {
    try {
        Copy-Item (Join-Path $RepoRoot 'configs\sunshine_apps.json') $sunshineApps -Force
        Restart-Service SunshineService -ErrorAction SilentlyContinue
        Write-Ok "apps.json configurado"
    } catch {
        Add-Pending "Nao foi possivel copiar apps.json para $sunshineApps (precisa de admin): $($_.Exception.Message)"
    }
} else {
    Add-Pending "Sunshine nao encontrado em C:\Program Files\Sunshine. Instale via winget LizardByte.Sunshine."
}

# ------------------------------------------------------------------
Write-Step 7 $totalSteps "Atalhos na Area de Trabalho"
# ------------------------------------------------------------------
try {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $wsh = New-Object -ComObject WScript.Shell

    $lnk = $wsh.CreateShortcut((Join-Path $desktop 'Central Coop.lnk'))
    $lnk.TargetPath = "$env:SystemRoot\System32\wscript.exe"
    $lnk.Arguments = "`"$(Join-Path $scriptsDir 'abrir_painel.vbs')`""
    $lnk.WorkingDirectory = $scriptsDir
    $lnk.IconLocation = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe,0"
    $lnk.Description = 'Central Coop - Gerenciador de Streaming e Telas'
    $lnk.Save()
    Write-Ok "Atalho 'Central Coop' criado"

    if (Test-Path $nucleusExe) {
        $lnk2 = $wsh.CreateShortcut((Join-Path $desktop 'Nucleus Co-op.lnk'))
        $lnk2.TargetPath = $nucleusExe
        $lnk2.WorkingDirectory = 'C:\NucleusCo-op'
        $lnk2.Save()
        Write-Ok "Atalho 'Nucleus Co-op' criado"
    }
} catch {
    Add-Pending "Falha ao criar atalhos: $($_.Exception.Message)"
}

# Firewall: liberar transferencia de arquivos Coop (porta 18777 TCP somente na sub-rede Tailscale 100.64.0.0/10)
try {
    netsh advfirewall firewall delete rule name="Coop Transfer 18777" 2>$null | Out-Null
    netsh advfirewall firewall add rule name="Coop Transfer 18777" dir=in action=allow protocol=TCP localport=18777 remoteip=100.64.0.0/10 profile=any | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Ok "Regra de firewall criada (porta 18777 somente Tailscale 100.64.0.0/10)"
    } else {
        Add-Pending "Falha ao criar regra de firewall (codigo $LASTEXITCODE)."
    }
} catch {
    Add-Pending "Falha ao criar regra de firewall: $($_.Exception.Message)"
}

# ------------------------------------------------------------------
Write-Step 8 $totalSteps "Tailscale (rede segura entre os PCs)"
# ------------------------------------------------------------------
$tsExe = 'C:\Program Files\Tailscale\tailscale.exe'
if (-not (Test-Path $tsExe)) { $tsExe = (Get-Command tailscale -ErrorAction SilentlyContinue).Source }
if ($tsExe) {
    $tsState = $null
    try { $tsState = (& $tsExe status --json 2>$null | ConvertFrom-Json).BackendState } catch {}
    if ($tsState -eq 'Running') {
        Write-Skip "Tailscale (ja conectado)"
    } else {
        Write-Host "  Tailscale instalado mas nao autenticado. Abrindo login..."
        Write-Host "  >>> Faca login no navegador que vai abrir (conta Google/email). <<<" -ForegroundColor Yellow
        Write-Host "  Se o navegador nao abrir, copie a URL que aparece na janela do Tailscale." -ForegroundColor Yellow
        Start-Process $tsExe -ArgumentList 'up'
        $deadline = (Get-Date).AddMinutes(3)
        $connected = $false
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 5
            try { $tsState = (& $tsExe status --json 2>$null | ConvertFrom-Json).BackendState } catch { $tsState = $null }
            if ($tsState -eq 'Running') { $connected = $true; break }
        }
        if ($connected) { Write-Ok "Tailscale conectado" }
        else { Add-Pending "Tailscale nao autenticou em 3min. Rode 'tailscale up' no terminal e faca login." }
    }
} else {
    Add-Pending "Tailscale nao encontrado. Instale via winget Tailscale.Tailscale."
}

# ------------------------------------------------------------------
Write-Host ""
Write-Host "============================================================" -ForegroundColor Magenta
Write-Host "  INSTALACAO CONCLUIDA" -ForegroundColor Magenta
Write-Host "============================================================" -ForegroundColor Magenta

if ($pendingManual.Count -gt 0) {
    Write-Host "`nPASSOS MANUAIS RESTANTES ($($pendingManual.Count)):`n" -ForegroundColor Yellow
    $i = 1
    foreach ($p in $pendingManual) { Write-Host "  $i. $p" -ForegroundColor Yellow; $i++ }
}

Write-Host "`nCHECKLIST FINAL (fora do alcance da automacao):`n" -ForegroundColor Cyan
Write-Host "  1. Se o Windows pediu reinicializacao (Sunshine/ViGEmBus), reinicie o PC." -ForegroundColor White
Write-Host "  2. Abra https://localhost:47990 e crie usuario/senha de admin do Sunshine (1a vez)." -ForegroundColor White
Write-Host "  3. No SEU dispositivo, instale o Moonlight (moonlight-stream.org), adicione o PC" -ForegroundColor White
Write-Host "     pelo IP da rede Tailscale e digite o PIN que o Sunshine mostrar." -ForegroundColor White
Write-Host "  4. Teste: no Moonlight escolha 'Desktop' (tela principal) ou os modos do painel 'Central Coop'." -ForegroundColor White
Write-Host "`nSe algo falhar, rode este script de novo: ele pula o que ja esta pronto.`n" -ForegroundColor DarkGray

try { Stop-Transcript | Out-Null } catch {}
# Mantem a janela aberta se executado com duplo-clique
if ($Host.Name -eq 'ConsoleHost' -and -not ($NonInteractive -or $env:COOP_SETUP_NONINTERACTIVE)) {
    Write-Host "Pressione ENTER para fechar..."
    Read-Host | Out-Null
}
