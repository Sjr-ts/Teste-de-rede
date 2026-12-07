# =============================================================================
#  VERIFICAR AGENTE — checa se o PC está com ping OK e agente Zabbix conectado
#  Uso: .\verificar-agente.ps1 -Computador 192.168.0.108
# =============================================================================
param([string]$Computador = '192.168.0.108')

$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Servidor = '192.168.0.94'
$Senha = 'zabbix'
$Porta = 4598
$ipFile = Join-Path $dir 'server-ip.txt'
$senhaFile = Join-Path $dir 'zabbix-senha.txt'
$portFile = Join-Path $dir 'server-port.txt'
if (Test-Path -LiteralPath $ipFile) { $v = (Get-Content -LiteralPath $ipFile -TotalCount 1 -ErrorAction SilentlyContinue); if ($v) { $Servidor = "$v".Trim() } }
if (Test-Path -LiteralPath $senhaFile) { $v = (Get-Content -LiteralPath $senhaFile -TotalCount 1 -ErrorAction SilentlyContinue); if ($v) { $Senha = "$v".Trim() } }
if (Test-Path -LiteralPath $portFile) { $v = (Get-Content -LiteralPath $portFile -TotalCount 1 -ErrorAction SilentlyContinue); if ($v -and "$v".Trim() -match '^\d{2,5}$') { $Porta = [int]("$v".Trim()) } }

Write-Output "=== VERIFICACAO DE $Computador (servidor $Servidor) ==="
$ping = Test-Connection -ComputerName $Computador -Count 2 -Quiet -ErrorAction SilentlyContinue
Write-Output "Ping ................ $(if($ping){'OK'}else{'FALHA'})"

$porta = Test-NetConnection -ComputerName $Computador -Port 10050 -InformationLevel Quiet -WarningAction SilentlyContinue
Write-Output "Porta 10050 (agente) . $(if($porta){'ABERTA'}else{'FECHADA — agente NAO esta rodando'})"

$apis = @("http://$Servidor`:8081/api_jsonrpc.php", "http://$Servidor`:$Porta/zabbix-api")
$auth = $null
$apiOk = $null
foreach ($api in $apis) {
    try {
        $body = @{ jsonrpc = '2.0'; method = 'user.login'; params = @{ username = 'Admin'; password = $Senha }; id = 1 } | ConvertTo-Json -Compress
        $r = Invoke-RestMethod -Uri $api -Method Post -Body $body -ContentType 'application/json-rpc' -TimeoutSec 10
        if ($r.result) { $auth = $r.result; $apiOk = $api; break }
    } catch {}
}
if (-not $auth) {
    Write-Output "Zabbix API .......... ERRO: nao foi possivel autenticar em $Servidor"
    exit 1
}
Write-Output "Zabbix API .......... OK ($apiOk)"
try {
    $body2 = @{
        jsonrpc = '2.0'; method = 'host.get'; id = 2; auth = $auth
        params = @{
            output = @('hostid', 'host', 'status')
            selectInterfaces = @('ip', 'available', 'error')
            filter = @{ host = @($Computador) }
        }
    } | ConvertTo-Json -Compress -Depth 8
    $hosts = (Invoke-RestMethod -Uri $apiOk -Method Post -Body $body2 -ContentType 'application/json-rpc' -TimeoutSec 10).result
    if ($hosts -and $hosts.Count -gt 0) {
        $h = $hosts[0]; $i = ($h.interfaces)[0]
        Write-Output "Host Zabbix ......... $($h.host) (id $($h.hostid)), status $($h.status)"
        Write-Output "Interface ........... $($i.ip), disponibilidade: $($i.available) (1=agente ON, 0=OFF)"
        if ($i.available -eq '1') { Write-Output '>>> AGENTE CONECTADO — OK!' }
        else { Write-Output '>>> AGENTE AINDA NAO CONECTOU — execute instalar-tudo.bat no PC' }
    } else {
        Write-Output "Host Zabbix ......... NAO ENCONTRADO (auto-registro cria quando o agente conecta)"
    }
} catch {
    Write-Output "Zabbix API .......... ERRO: $($_.Exception.Message)"
}
