# Servidor HTTP temporario para transferencia de arquivos via IP Tailscale.
# Bind somente no IPv4 Tailscale (100.x.x.x) — nao expoe na LAN.
# Suporta HTTP Range (206 Partial Content) para compatibilidade total com BITS e retomada de download.
# Uso: powershell -WindowStyle Hidden -File coop_send_server.ps1 -FilePath "X" [-Port 18777] [-TimeoutMin 15]
param(
    [Parameter(Mandatory = $true)][string]$FilePath,
    [int]$Port = 18777,
    [int]$TimeoutMin = 15
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $FilePath)) { exit 1 }
$FilePath = (Resolve-Path $FilePath).Path

# IPv4 Tailscale deste PC (nunca faz bind em 0.0.0.0 para nao expor na LAN)
$bindIp = $null
try {
    $tsExe = 'C:\Program Files\Tailscale\tailscale.exe'
    if (-not (Test-Path $tsExe)) { $tsExe = (Get-Command tailscale -ErrorAction SilentlyContinue).Source }
    if ($tsExe) { $bindIp = (& $tsExe ip -4 2>$null | Select-Object -First 1) }
} catch {}
if (-not $bindIp) { exit 3 }

$fileName = [IO.Path]::GetFileName($FilePath)
$fileSize = (Get-Item $FilePath).Length

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Parse($bindIp), $Port)
try { $listener.Start() } catch { exit 2 }

$deadline = (Get-Date).AddMinutes($TimeoutMin)

function Send-Response {
    param($Stream, [string]$Status, [string]$ContentType, [byte[]]$Body, [bool]$IsHead = $false)
    $head = "HTTP/1.1 $Status`r`nContent-Type: $ContentType`r`nContent-Length: $($Body.Length)`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($hb, 0, $hb.Length)
    if (-not $IsHead -and $Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
}

while ((Get-Date) -lt $deadline) {
    if (-not $listener.Pending()) { Start-Sleep -Milliseconds 300; continue }

    $client = $null
    try {
        $client = $listener.AcceptTcpClient()
        $client.ReceiveTimeout = 15000
        $client.SendTimeout = 60000
        $stream = $client.GetStream()

        # Ler request headers ate CRLFCRLF (limite 64KB)
        $ms = New-Object IO.MemoryStream
        $buf = New-Object byte[] 8192
        $headerEnd = -1
        while ($headerEnd -lt 0 -and $ms.Length -lt 65536) {
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $raw = $ms.ToArray()
            for ($i = 0; $i -lt $raw.Length - 3; $i++) {
                if ($raw[$i] -eq 13 -and $raw[$i+1] -eq 10 -and $raw[$i+2] -eq 13 -and $raw[$i+3] -eq 10) {
                    $headerEnd = $i + 4; break
                }
            }
        }
        if ($headerEnd -lt 0) { continue }

        $req = [Text.Encoding]::ASCII.GetString($ms.ToArray(), 0, $headerEnd)
        $method = 'GET'; $path = '/'
        if ($req -match '^(\S+)\s+(\S+)') { $method = $Matches[1]; $path = $Matches[2] }
        $isHead = ($method -eq 'HEAD')

        if ($path -like '/info*') {
            $json = (@{ name = $fileName; size = $fileSize } | ConvertTo-Json -Compress)
            Send-Response $stream '200 OK' 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json)) $isHead
        }
        elseif ($path -like '/file*') {
            $asciiName = ($fileName -replace '[^\x20-\x7E]', '_' -replace '["\\]', '_')
            $encodedName = [Uri]::EscapeDataString($fileName)
            $disp = "attachment; filename=`"$asciiName`"; filename*=UTF-8''$encodedName"

            # Suporte a HTTP Range (exigido pelo BITS do Windows e retomada de navegador)
            $rangeStart = [long]0
            $rangeEnd = [long]($fileSize - 1)
            $isRange = $false

            if ($fileSize -gt 0 -and $req -match '(?im)^Range:\s*bytes=(\d*)-(\d*)') {
                $sStr = $Matches[1]; $eStr = $Matches[2]
                if ($sStr -ne '') {
                    $rangeStart = [long]$sStr
                    $rangeEnd = if ($eStr -ne '') { [math]::Min([long]$eStr, $fileSize - 1) } else { $fileSize - 1 }
                    $isRange = $true
                } elseif ($eStr -ne '') {
                    $suffix = [long]$eStr
                    $rangeStart = [math]::Max([long]0, $fileSize - $suffix)
                    $rangeEnd = $fileSize - 1
                    $isRange = $true
                }
            }

            if ($isRange -and ($rangeStart -ge $fileSize -or $rangeStart -gt $rangeEnd)) {
                $head = "HTTP/1.1 416 Range Not Satisfiable`r`nContent-Range: bytes */$fileSize`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"
                $hb = [Text.Encoding]::ASCII.GetBytes($head)
                $stream.Write($hb, 0, $hb.Length)
            } else {
                $sendLen = if ($fileSize -eq 0) { [long]0 } else { $rangeEnd - $rangeStart + 1 }
                if ($isRange) {
                    $head = "HTTP/1.1 206 Partial Content`r`nContent-Type: application/octet-stream`r`n" +
                            "Content-Length: $sendLen`r`nContent-Range: bytes $rangeStart-$rangeEnd/$fileSize`r`n" +
                            "Content-Disposition: $disp`r`nAccept-Ranges: bytes`r`nConnection: close`r`n`r`n"
                } else {
                    $head = "HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`n" +
                            "Content-Length: $fileSize`r`nContent-Disposition: $disp`r`n" +
                            "Accept-Ranges: bytes`r`nConnection: close`r`n`r`n"
                }
                $hb = [Text.Encoding]::ASCII.GetBytes($head)
                $stream.Write($hb, 0, $hb.Length)

                if (-not $isHead -and $sendLen -gt 0) {
                    $fs = [IO.File]::OpenRead($FilePath)
                    try {
                        if ($rangeStart -gt 0) { [void]$fs.Seek($rangeStart, [IO.SeekOrigin]::Begin) }
                        $rb = New-Object byte[] (4MB)
                        $remaining = $sendLen
                        while ($remaining -gt 0) {
                            $toRead = [int][math]::Min($rb.Length, $remaining)
                            $n = $fs.Read($rb, 0, $toRead)
                            if ($n -le 0) { break }
                            $stream.Write($rb, 0, $n)
                            $remaining -= $n
                        }
                    } finally { $fs.Close() }
                }
            }
        }
        else {
            $safeHtmlName = [Net.WebUtility]::HtmlEncode($fileName)
            $html = "<html><meta charset='utf-8'><body style='font-family:sans-serif;background:#141418;color:#eee;display:flex;flex-direction:column;align-items:center;justify-content:center;height:100vh;margin:0'>" +
                    "<h2>Coop Transfer</h2><p>Arquivo: <b>$safeHtmlName</b> ($([math]::Round($fileSize/1MB,1)) MB)</p>" +
                    "<p><a style='background:#16a05a;color:#fff;padding:12px 28px;border-radius:8px;text-decoration:none;font-size:18px' href='/file'>Baixar Arquivo</a></p></body></html>"
            Send-Response $stream '200 OK' 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($html)) $isHead
        }
        $stream.Flush()
    }
    catch {}
    finally {
        if ($client) { try { $client.Close() } catch {} }
    }
}

try { $listener.Stop() } catch {}
