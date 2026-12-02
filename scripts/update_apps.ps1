$appsJson = Join-Path (Split-Path $PSScriptRoot -Parent) 'configs\sunshine_apps.json'
$dest = 'C:\Program Files\Sunshine\config\apps.json'
Copy-Item $appsJson $dest -Force
Restart-Service SunshineService -ErrorAction SilentlyContinue
Write-Output "apps.json atualizado em $dest"
