param(
    [ValidateSet(
        "Horizontal_Bottom_Full",
        "Horizontal_Top_Full",
        "Horizontal_Bottom_Wide",
        "Horizontal_Top_Wide",
        "Vertical_Right_Full",
        "Vertical_Left_Full",
        "Custom_Manual"
    )]
    [string]$Mode = "Horizontal_Bottom_Full"
)

$root = Split-Path $PSScriptRoot -Parent
$obsDir = Join-Path $root 'tools\obs-studio'
$sceneDir = "$obsDir\config\obs-studio\basic\scenes"
New-Item -ItemType Directory -Path $sceneDir -Force | Out-Null

# --- Deteccao do monitor primario via Win32 (portatil e DPI-aware) ---
# EnumDisplayDevices devolve o DeviceID no formato exato que o OBS espera
# (\\?\DISPLAY#MFG#ID#{guid}) e o flag PRIMARY_DEVICE identifica o monitor primario.
# EnumDisplaySettings devolve a resolucao real em pixels, sem escalonamento de DPI.
$displayEnumSrc = @'
using System;
using System.Runtime.InteropServices;

public static class CoopDisplay {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    public static extern bool EnumDisplayDevicesW(IntPtr lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    public static extern bool EnumDisplaySettingsW(IntPtr lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }
}
'@
Add-Type -TypeDefinition $displayEnumSrc -ErrorAction SilentlyContinue

$physW = 0; $physH = 0; $obsMonitorId = $null
$halfH = 0; $halfW = 0

# 1) Enumerar \ .\DISPLAYn ativos: pega o primario (flag 0x4) e a resolucao real
$primaryName = $null
$attachedCount = 0
for ($i = 0; $i -lt 16; $i++) {
    $dd = New-Object CoopDisplay+DISPLAY_DEVICE
    $dd.cb = [Runtime.InteropServices.Marshal]::SizeOf([type][CoopDisplay+DISPLAY_DEVICE])
    if (-not [CoopDisplay]::EnumDisplayDevicesW([IntPtr]::Zero, [uint32]$i, [ref]$dd, 0)) { break }
    # StateFlags: ATTACHED_TO_DESKTOP=0x1, PRIMARY_DEVICE=0x4
    if (($dd.StateFlags -band 0x1) -eq 0) { continue }
    $attachedCount++

    $devMode = New-Object CoopDisplay+DEVMODE
    $devMode.dmSize = [int16][Runtime.InteropServices.Marshal]::SizeOf([type][CoopDisplay+DEVMODE])
    $namePtr = [Runtime.InteropServices.Marshal]::StringToHGlobalUni($dd.DeviceName)
    [void][CoopDisplay]::EnumDisplaySettingsW($namePtr, -1, [ref]$devMode)
    [Runtime.InteropServices.Marshal]::FreeHGlobal($namePtr)

    if (($dd.StateFlags -band 0x4) -ne 0) {
        $primaryName = $dd.DeviceName
        $physW = $devMode.dmPelsWidth
        $physH = $devMode.dmPelsHeight
    }
}
if (-not $primaryName -and $attachedCount -gt 0) {
    # Sem flag PRIMARY: refaz o loop pegando o primeiro attachado
    for ($i = 0; $i -lt 16; $i++) {
        $dd = New-Object CoopDisplay+DISPLAY_DEVICE
        $dd.cb = [Runtime.InteropServices.Marshal]::SizeOf([type][CoopDisplay+DISPLAY_DEVICE])
        if (-not [CoopDisplay]::EnumDisplayDevicesW([IntPtr]::Zero, [uint32]$i, [ref]$dd, 0)) { break }
        if (($dd.StateFlags -band 0x1) -eq 0) { continue }
        $primaryName = $dd.DeviceName
        $devMode = New-Object CoopDisplay+DEVMODE
        $devMode.dmSize = [int16][Runtime.InteropServices.Marshal]::SizeOf([type][CoopDisplay+DEVMODE])
        $namePtr = [Runtime.InteropServices.Marshal]::StringToHGlobalUni($dd.DeviceName)
        [void][CoopDisplay]::EnumDisplaySettingsW($namePtr, -1, [ref]$devMode)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($namePtr)
        $physW = $devMode.dmPelsWidth; $physH = $devMode.dmPelsHeight
        break
    }
}

# 2) monitor_id no formato do OBS: InstanceId PNP -> \\?\DISPLAY#MFG#ID#{guid}
#    O case verdadeiro vem do registry (Get-PnpDevice devolve hex em maiusculas).
$monitors = @(Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue |
    Where-Object { $_.Status -eq 'OK' })

# Excluir monitores filhos do driver de video virtual (VDD)
$physicalMonitors = @()
foreach ($m in $monitors) {
    $parent = (Get-PnpDeviceProperty -InstanceId $m.InstanceId `
        -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue).Data
    if ($parent -notmatch 'ROOT\\DISPLAY') { $physicalMonitors += $m }
}
if (-not $physicalMonitors) { $physicalMonitors = $monitors }

function ConvertTo-ObsMonitorId {
    param([string]$InstanceId)
    # InstanceId: DISPLAY\MFG\TAIL  ->  HKLM\...\Enum\DISPLAY\MFG\TAIL
    $parts = $InstanceId -split '\\'
    $cur = 'HKLM:\SYSTEM\CurrentControlSet\Enum'
    $trueParts = @()
    foreach ($p in $parts) {
        $child = Get-ChildItem $cur -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -ieq $p } | Select-Object -First 1
        if (-not $child) { break }
        $trueParts += $child.PSChildName
        $cur = $child.PSPath
    }
    if ($trueParts.Count -ne $parts.Count) {
        # Registry nao achou: usa o InstanceId como veio (case pode divergir do OBS)
        $trueParts = $parts
    }
    $trueId = $trueParts -join '\'
    return '\\?\' + ($trueId -replace '\\', '#') + '#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}'
}

if ($physicalMonitors.Count -eq 1) {
    $obsMonitorId = ConvertTo-ObsMonitorId -InstanceId $physicalMonitors[0].InstanceId
    Write-Output "Monitor detectado: $($physicalMonitors[0].InstanceId) -> $obsMonitorId"
} elseif ($physicalMonitors.Count -gt 1) {
    # Multiplos monitores fisicos: prefere o ativo segundo WMI, senao o primeiro
    $active = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBasicDisplayParams `
        -ErrorAction SilentlyContinue | Where-Object { $_.Active -eq $true }
    $chosen = $null
    foreach ($a in $active) {
        $hit = $physicalMonitors | Where-Object { $a.InstanceName -like "$($_.InstanceId -replace '\\','*')*" }
        if ($hit) { $chosen = $hit | Select-Object -First 1; break }
    }
    if (-not $chosen) { $chosen = $physicalMonitors | Select-Object -First 1 }
    $obsMonitorId = ConvertTo-ObsMonitorId -InstanceId $chosen.InstanceId
    Write-Warning "Multiplos monitores fisicos detectados. Usando: $($chosen.InstanceId). Se o Player 1 jogar em outro monitor, ajuste manualmente no OBS."
    Write-Output "Monitor selecionado: $obsMonitorId"
}

if ($physW -gt 0 -and $physH -gt 0) {
    $halfH = [math]::Floor($physH / 2)
    $halfW = [math]::Floor($physW / 2)
    Write-Output "Resolucao do monitor primario: $physW x $physH"
}
if (-not $obsMonitorId) {
    Write-Warning "Nenhum monitor fisico detectado. Cena sera gerada sem monitor_id (OBS usara o padrao)."
    $obsMonitorId = ""
}

# Se for modo manual personalizado e o arquivo ja existir, preserva as edicoes manuais feitas no OBS
if ($Mode -eq "Custom_Manual" -and (Test-Path "$sceneDir\CoopSplit.json")) {
    Remove-Item -Path "$env:APPDATA\obs-studio\.sentinel" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path "$obsDir\config\obs-studio\.sentinel" -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "Preserved manual OBS scene configuration."
    exit 0
}

# Resolucao do monitor fisico lida em runtime ($physW x $physH).
# Os cortes usam metade da altura/largura reais, entao funcionam em qualquer resolucao.
$cropTop = 0
$cropBottom = 0
$cropLeft = 0
$cropRight = 0
# bounds_type = 3 (Escalar para as bordas externas):
# Preenche 100% da tela (sem barras pretas) e NUNCA espreme a imagem (mantem proporcao 1:1).
# Permite mover para os lados mudando apenas Recorte Esquerdo / Direito no OBS sem deformar!
$boundsType = 3

switch ($Mode) {
    "Horizontal_Bottom_Full" {
        # Metade de baixo (Player 2) - Tela cheia sem distorcer
        $cropTop = $halfH
        $cropBottom = 0
        $cropLeft = 0
        $cropRight = 0
        $boundsType = 3
    }
    "Horizontal_Top_Full" {
        # Metade de cima (Player 1) - Tela cheia sem distorcer
        $cropTop = 0
        $cropBottom = $halfH
        $cropLeft = 0
        $cropRight = 0
        $boundsType = 3
    }
    "Horizontal_Bottom_Wide" {
        # Metade de baixo inteira - Visao periferica ampla com barras suaves
        $cropTop = $halfH
        $cropBottom = 0
        $cropLeft = 0
        $cropRight = 0
        $boundsType = 2
    }
    "Horizontal_Top_Wide" {
        # Metade de cima inteira - Visao periferica ampla com barras suaves
        $cropTop = 0
        $cropBottom = $halfH
        $cropLeft = 0
        $cropRight = 0
        $boundsType = 2
    }
    "Vertical_Right_Full" {
        # Metade da direita (Player 2) - canvas em pe (1080x1920), imagem inteira sem cortar
        $cropTop = 0
        $cropBottom = 0
        $cropLeft = $halfW
        $cropRight = 0
        $boundsType = 2
    }
    "Vertical_Left_Full" {
        # Metade da esquerda (Player 1) - canvas em pe (1080x1920), imagem inteira sem cortar
        $cropTop = 0
        $cropBottom = 0
        $cropLeft = 0
        $cropRight = $halfW
        $boundsType = 2
    }
}

# Cortes verticais (metade esquerda/direita) sao mais altos que largos:
# usar canvas em pe (1080x1920) para o celular em pe preencher toda a largura.
$isPortrait = $Mode -like "Vertical_*"
if ($isPortrait) { $canvasW = 1080; $canvasH = 1920 } else { $canvasW = 1920; $canvasH = 1080 }

# Atualizar resolucao do canvas/saida do perfil CoopSplit
$profileIni = "$obsDir\config\obs-studio\basic\profiles\CoopSplit\basic.ini"
if (Test-Path $profileIni) {
    $ini = Get-Content $profileIni -Raw
    $ini = $ini -replace "(?m)^BaseCX=\d+", "BaseCX=$canvasW"
    $ini = $ini -replace "(?m)^BaseCY=\d+", "BaseCY=$canvasH"
    $ini = $ini -replace "(?m)^OutputCX=\d+", "OutputCX=$canvasW"
    $ini = $ini -replace "(?m)^OutputCY=\d+", "OutputCY=$canvasH"
    Set-Content -Path $profileIni -Value $ini -Force -NoNewline
}

$luaScriptPath = ($PSScriptRoot -replace '\\', '/') + '/auto_projector.lua'

$sceneCollection = [ordered]@{
    "current_scene" = "CoopSplitScene"
    "current_program_scene" = "CoopSplitScene"
    "name" = "CoopSplit"
    "scene_order" = @(
        [ordered]@{ "name" = "CoopSplitScene" }
    )
    "modules" = [ordered]@{
        "scripts-tool" = @(
            [ordered]@{ "path" = $luaScriptPath }
        )
    }
    "sources" = @(
        [ordered]@{
            "id" = "scene"
            "name" = "CoopSplitScene"
            "versioned_id" = "scene"
            "settings" = [ordered]@{
                "id_counter" = 3
                "custom_size" = $false
                "items" = @(
                    [ordered]@{
                        "name" = "Screen_Capture"
                        "source_uuid" = "c7484df6-1234-5678-90ab-cdef12345678"
                        "visible" = $true
                        "locked" = $false
                        "pos" = [ordered]@{ "x" = 0.0; "y" = 0.0 }
                        "crop_top" = $cropTop
                        "crop_bottom" = $cropBottom
                        "crop_left" = $cropLeft
                        "crop_right" = $cropRight
                        "bounds_type" = $boundsType
                        "bounds_align" = 0
                        "bounds" = [ordered]@{ "x" = [double]$canvasW; "y" = [double]$canvasH }
                    }
                )
            }
        },
        [ordered]@{
            "id" = "monitor_capture"
            "name" = "Screen_Capture"
            "uuid" = "c7484df6-1234-5678-90ab-cdef12345678"
            "versioned_id" = "monitor_capture"
            "settings" = [ordered]@{
                "monitor_id" = $obsMonitorId
                "capture_cursor" = $false
                "method" = 0
            }
        }
    )
}

$json = $sceneCollection | ConvertTo-Json -Depth 10
Set-Content -Path "$sceneDir\CoopSplit.json" -Value $json -Force -Encoding UTF8

# Sincronizar tambem com o AppData por garantia
$appdataScenes = "$env:APPDATA\obs-studio\basic\scenes"
if (-not (Test-Path $appdataScenes)) { New-Item -ItemType Directory -Path $appdataScenes -Force | Out-Null }
Set-Content -Path "$appdataScenes\CoopSplit.json" -Value $json -Force -Encoding UTF8

# Garantir perfil CoopSplit no AppData
$appdataProfile = "$env:APPDATA\obs-studio\basic\profiles\CoopSplit"
if (-not (Test-Path $appdataProfile)) { New-Item -ItemType Directory -Path $appdataProfile -Force | Out-Null }
Copy-Item -Path "$obsDir\config\obs-studio\basic\profiles\CoopSplit\*" -Destination $appdataProfile -Force -ErrorAction SilentlyContinue

# Desativar dialogos de primeira execucao no AppData global.ini
$appdataGlobal = "$env:APPDATA\obs-studio\global.ini"
if (Test-Path $appdataGlobal) {
    $content = Get-Content $appdataGlobal -Raw
    if ($content -notmatch "FirstRun=false") {
        $content = $content -replace "\[General\]", "[General]`r`nFirstRun=false"
        Set-Content -Path $appdataGlobal -Value $content -Force
    }
}

# Limpar arquivos de crash (.sentinel) para nunca exibir tela de Safe Mode
Remove-Item -Path "$env:APPDATA\obs-studio\.sentinel" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$obsDir\config\obs-studio\.sentinel" -Recurse -Force -ErrorAction SilentlyContinue

Write-Output "Configured CoopSplit scene with mode: $Mode (bounds_type: $boundsType)"
