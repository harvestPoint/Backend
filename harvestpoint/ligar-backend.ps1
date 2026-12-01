# Liga o backend do HarvestPoint (porta 3333).
# A senha do Postgres fica salva no Windows (setx DB_PASSWORD ...), nunca neste arquivo.
#
#   .\ligar-backend.ps1          só neste computador (localhost) — o normal
#   .\ligar-backend.ps1 -Rede    também na rede Wi-Fi, para o ESP32 enviar leituras
#                                (o firmware usa http://<IP mostrado>:3333/api/sensores/leitura)
param([switch]$Rede)

Set-Location $PSScriptRoot
$env:DB_HOST = "127.0.0.1"
$env:DB_PORT = "5432"
if (-not $env:DB_USERNAME) { $env:DB_USERNAME = "postgres" }
if (-not $env:DB_PASSWORD) { $env:DB_PASSWORD = [Environment]::GetEnvironmentVariable("DB_PASSWORD", "User") }
if (-not $env:DB_PASSWORD) { Write-Host "Falta a senha: rode  setx DB_PASSWORD ""sua_senha""  e abra um terminal novo." -ForegroundColor Yellow; exit 1 }
ruby bin/rails db:migrate

if ($Rede) {
  $ips = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -ExpandProperty IPAddress
  Write-Host "Servidor aberto na rede. No firmware use SERVER_URL = http://<IP>:3333/api/sensores/leitura com um destes IPs:" -ForegroundColor Green
  $ips | ForEach-Object { Write-Host "  $_" -ForegroundColor Green }
  Write-Host "Se o ESP32 não chegar, libere a porta 3333 no Firewall do Windows para a rede privada." -ForegroundColor Yellow
  ruby bin/rails server -p 3333 -b 0.0.0.0
} else {
  ruby bin/rails server -p 3333
}
