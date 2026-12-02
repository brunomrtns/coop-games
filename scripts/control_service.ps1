param(
    [string]$Action,
    # landscape = monitor virtual 1920x1080 (cortes horizontais)
    # portrait  = monitor virtual 1080x1920 (cortes verticais, celular em pe)
    [ValidateSet("landscape", "portrait")]
    [string]$Orientation = "landscape"
)

$repoRoot = Split-Path $PSScriptRoot -Parent

# Localiza o dispositivo do driver de video virtual (VDD).
# O InstanceId nao e sempre ROOT\DISPLAY\0000 (pode ser 0001 etc. se instalado 2x).
function Get-VddInstanceId {
    $dev = Get-PnpDevice -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -match 'Virtual Display' -or $_.InstanceId -match '^ROOT\\DISPLAY\\\d+$' } |
        Select-Object -First 1
    if ($dev) { return $dev.InstanceId }
    return 'ROOT\DISPLAY\0000'
}
$script:VddInstanceId = Get-VddInstanceId

# apps.json vem do repo quando disponivel; senao usa um template minimo
$repoAppsJson = Join-Path $repoRoot 'configs\sunshine_apps.json'
if (Test-Path $repoAppsJson) {
    $appsContent = Get-Content $repoAppsJson -Raw
} else {
    $appsContent = @"
{
  "env": {},
  "apps": [
    {
      "name": "Desktop",
      "image-path": "desktop.png"
    }
  ]
}
"@
}

# Escreve/remove APENAS a linha output_name do sunshine.conf,
# preservando qualquer outro ajuste feito na Web UI do Sunshine.
# Grava UTF-8 SEM BOM para o parser do Sunshine nao ignorar a 1a chave.
function Set-SunshineOutputName {
    param([string]$ConfPath, [string]$DeviceId)
    $lines = @()
    if (Test-Path $ConfPath) { $lines = @(Get-Content $ConfPath -ErrorAction SilentlyContinue) }
    $lines = @($lines | Where-Object { $_ -notmatch '^\s*output_name\s*=' })
    if ($DeviceId) { $lines += "output_name = $DeviceId" }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllLines($ConfPath, [string[]]$lines, $utf8NoBom)
}

# Resolve o device_id (GUID) que o Sunshine atribui ao monitor virtual.
# O GUID muda conforme a topologia de displays, entao lemos o sunshine.log
# e escolhemos o display nao-primario cuja resolucao bate com a do VDD.
# O sunshine.log e truncado/rotacionado a cada restart, entao a "frescura"
# e validada pelo timestamp da linha do marcador (deve ser >= $Since).
function Resolve-VddOutputName {
    param([int]$Width, [int]$Height, [datetime]$Since)

    $logPath = 'C:\Program Files\Sunshine\config\sunshine.log'
    if (-not (Test-Path $logPath)) { return $null }

    $marker = 'Currently available display devices'
    $deadline = (Get-Date).AddSeconds(45)
    $jsonText = $null

    while ((Get-Date) -lt $deadline) {
        $raw = Get-Content $logPath -Raw -ErrorAction SilentlyContinue
        if ($raw) {
            $idx = $raw.LastIndexOf($marker)
            if ($idx -ge 0) {
                # Extrai o timestamp [yyyy-MM-dd HH:mm:ss] da linha do marcador
                $prefix = $raw.Substring(0, $idx)
                $tsMatches = [regex]::Matches($prefix, '\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})')
                $fresh = $false
                if ($tsMatches.Count -gt 0) {
                    $markerTime = [datetime]::ParseExact($tsMatches[$tsMatches.Count - 1].Groups[1].Value, 'yyyy-MM-dd HH:mm:ss', $null)
                    if ($markerTime -ge $Since.AddSeconds(-2)) { $fresh = $true }
                } else {
                    $fresh = $true  # sem timestamp: aceita (log antigo/incompleto)
                }

                if ($fresh) {
                    $start = $raw.IndexOf('[', $idx)
                    if ($start -ge 0) {
                        $depth = 0; $end = -1; $inStr = $false; $esc = $false
                        for ($i = $start; $i -lt $raw.Length; $i++) {
                            $c = $raw[$i]
                            if ($inStr) {
                                if ($esc) { $esc = $false }
                                elseif ($c -eq '\') { $esc = $true }
                                elseif ($c -eq '"') { $inStr = $false }
                            } else {
                                if ($c -eq '"') { $inStr = $true }
                                elseif ($c -eq '[') { $depth++ }
                                elseif ($c -eq ']') { $depth--; if ($depth -eq 0) { $end = $i; break } }
                            }
                        }
                        if ($end -gt $start) {
                            $candidate = $raw.Substring($start, $end - $start + 1)
                            try {
                                $parsed = $candidate | ConvertFrom-Json
                                # So aceita enumeracao nao-vazia; o servico as vezes loga [] ao subir
                                if (@($parsed).Count -gt 0) { $jsonText = $candidate }
                            } catch {}
                        }
                    }
                }
            }
        }
        if ($jsonText) { break }
        Start-Sleep -Seconds 2
    }

    if (-not $jsonText) { return $null }

    try { $devices = $jsonText | ConvertFrom-Json } catch { return $null }

    $candidates = @($devices | Where-Object {
        $_.info -and $_.info.primary -eq $false -and
        $_.info.resolution -and
        [int]$_.info.resolution.width -eq $Width -and
        [int]$_.info.resolution.height -eq $Height
    })

    if (-not $candidates) {
        # Fallback: qualquer display nao-primario ativo
        $candidates = @($devices | Where-Object { $_.info -and $_.info.primary -eq $false })
    }
    if (-not $candidates) { return $null }

    # Em caso de empate, prefere o DISPLAYn mais alto (VDD costuma enumerar por ultimo)
    $best = $candidates | Sort-Object {
        if ($_.display_name -match 'DISPLAY(\d+)') { [int]$Matches[1] } else { 0 }
    } -Descending | Select-Object -First 1

    return $best.device_id
}

if ($Orientation -eq "portrait") {
    $vddXml = @"
<?xml version="1.0" encoding="utf-8"?>
<vdd_settings>
  <monitors>
    <count>1</count>
  </monitors>
  <gpu>
    <friendlyname>default</friendlyname>
  </gpu>
  <resolutions>
    <resolution>
      <width>1080</width>
      <height>1920</height>
      <refresh_rate>60</refresh_rate>
      <refresh_rate>120</refresh_rate>
      <refresh_rate>144</refresh_rate>
      <refresh_rate>165</refresh_rate>
    </resolution>
  </resolutions>
  <options>
    <CustomEdid>false</CustomEdid>
    <PreventSpoof>false</PreventSpoof>
    <EdidCeaOverride>false</EdidCeaOverride>
    <HardwareCursor>true</HardwareCursor>
    <SDR10bit>false</SDR10bit>
    <HDRPlus>false</HDRPlus>
  </options>
</vdd_settings>
"@
} else {
    $vddXml = @"
<?xml version="1.0" encoding="utf-8"?>
<vdd_settings>
  <monitors>
    <count>1</count>
  </monitors>
  <gpu>
    <friendlyname>default</friendlyname>
  </gpu>
  <resolutions>
    <resolution>
      <width>1920</width>
      <height>1080</height>
      <refresh_rate>60</refresh_rate>
      <refresh_rate>120</refresh_rate>
      <refresh_rate>144</refresh_rate>
      <refresh_rate>165</refresh_rate>
    </resolution>
  </resolutions>
  <options>
    <CustomEdid>false</CustomEdid>
    <PreventSpoof>false</PreventSpoof>
    <EdidCeaOverride>false</EdidCeaOverride>
    <HardwareCursor>true</HardwareCursor>
    <SDR10bit>false</SDR10bit>
    <HDRPlus>false</HDRPlus>
  </options>
</vdd_settings>
"@
}

if ($Action -eq "disable") {
    # Encerrar OBS caso ainda esteja aberto
    Get-Process obs64 -ErrorAction SilentlyContinue | Stop-Process -Force
    pnputil /disable-device $script:VddInstanceId
    Set-SunshineOutputName -ConfPath 'C:\Program Files\Sunshine\config\sunshine.conf' -DeviceId $null
    [System.IO.File]::WriteAllText('C:\Program Files\Sunshine\config\apps.json', $appsContent, (New-Object System.Text.UTF8Encoding($false)))
    Restart-Service SunshineService -ErrorAction SilentlyContinue
} elseif ($Action -eq "enable") {
    # Garantir configuracao do VDD em 1080p com 60/165Hz (sem 800x600@30Hz que trava o DWM do Windows)
    Set-Content -Path "C:\VirtualDisplayDriver\vdd_settings.xml" -Value $vddXml -Force
    Set-Content -Path "C:\VirtualDisplayDriver\VirtualDisplayDriver\vdd_settings.xml" -Value $vddXml -Force

    pnputil /enable-device $script:VddInstanceId

    # Aguardar o Windows detectar o novo monitor
    Start-Sleep -Seconds 2

    # Forcar resolucao correta e taxa de atualizacao alta
    try {
        Import-Module DisplayConfig -ErrorAction SilentlyContinue
        $v = Get-DisplayInfo -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*VDD*" -or $_.DisplayName -like "*Virtual*" }
        if ($v) {
            $id = @($v)[0].DisplayId
            if ($Orientation -eq "portrait") {
                Set-DisplayResolution -DisplayId $id -Width 1080 -Height 1920 -ErrorAction SilentlyContinue
            } else {
                Set-DisplayResolution -DisplayId $id -Width 1920 -Height 1080 -ErrorAction SilentlyContinue
            }
            Set-DisplayRefreshRate -DisplayId $id -RefreshRate 60 -ErrorAction SilentlyContinue
        }
    } catch {}

    # Marca o instante do restart para validar a frescura do bloco de displays no log
    $restartTime = Get-Date

    # Reinicia o Sunshine para que ele enumere o monitor virtual no log
    Restart-Service SunshineService -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3

    # Resolver o device_id do VDD na enumeracao de displays do Sunshine
    $vddW = 1920; $vddH = 1080
    if ($Orientation -eq "portrait") { $vddW = 1080; $vddH = 1920 }
    $vddGuid = Resolve-VddOutputName -Width $vddW -Height $vddH -Since $restartTime

    if ($vddGuid) {
        Set-SunshineOutputName -ConfPath 'C:\Program Files\Sunshine\config\sunshine.conf' -DeviceId $vddGuid
    } else {
        # Fallback: remove output_name (Sunshine usa o display padrao) e avisa
        Set-SunshineOutputName -ConfPath 'C:\Program Files\Sunshine\config\sunshine.conf' -DeviceId $null
        Write-Warning "Nao foi possivel detectar o device_id do monitor virtual no sunshine.log. Sunshine usara o display padrao."
    }

    [System.IO.File]::WriteAllText('C:\Program Files\Sunshine\config\apps.json', $appsContent, (New-Object System.Text.UTF8Encoding($false)))
    Restart-Service SunshineService -ErrorAction SilentlyContinue
}
