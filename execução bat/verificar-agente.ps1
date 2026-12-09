# =============================================================================
#  VERIFICAR AGENTE — checa se o PC está com ping OK e agente Zabbix conectado
#  Uso: .\verificar-agente.ps1 [-Computador NOME-ou-IP]   (padrao: este PC)
# =============================================================================
param([string]$Computador = $env:COMPUTERNAME)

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

# NAO usar "$porta" aqui: variaveis do PowerShell sao CASE-INSENSITIVE e este
# valor SOBRESCREVIA $Porta (4598, lido do server-port.txt) com um booleano -
# a URL do proxy virava http://192.168.0.94:True/zabbix-api. Nome distinto.
$portaAgente = Test-NetConnection -ComputerName $Computador -Port 10050 -InformationLevel Quiet -WarningAction SilentlyContinue
Write-Output "Porta 10050 (agente) . $(if($portaAgente){'ABERTA'}else{'FECHADA — agente NAO esta rodando'})"

# Login no painel ANTES do proxy /zabbix-api: o proxy exige SESSAO do app
# (requireAuthApi no server.cjs). A API direta em 8081 nao precisa de sessao.
$sess = $null
try {
    $credPainel = @{ username = 'admin'; senha = 'admin123' } | ConvertTo-Json -Compress
    $null = Invoke-WebRequest -SessionVariable sess -Uri ("http://" + $Servidor + ":" + $Porta + "/api/auth/login") -Method Post -ContentType 'application/json' -Body $credPainel -TimeoutSec 8
} catch { $sess = $null }

function Chamar-Zabbix([string]$Uri, [string]$Body, [int]$Timeout = 10) {
    $p = @{ Uri = $Uri; Method = 'Post'; Body = $Body; ContentType = 'application/json-rpc'; TimeoutSec = $Timeout }
    if ($sess) { $p.WebSession = $sess }
    Invoke-RestMethod @p
}

$apis = @("http://$Servidor`:8081/api_jsonrpc.php", "http://$Servidor`:$Porta/zabbix-api")
$auth = $null
$apiOk = $null
foreach ($api in $apis) {
    try {
        $body = @{ jsonrpc = '2.0'; method = 'user.login'; params = @{ username = 'Admin'; password = $Senha }; id = 1 } | ConvertTo-Json -Compress
        $r = Chamar-Zabbix $api $body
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
        }
    } | ConvertTo-Json -Compress -Depth 8
    $hosts = (Chamar-Zabbix $apiOk $body2).result
    # Casa por NOME (COMPUTERNAME - e assim que os hosts sao criados) OU por
    # IP da interface. O filtro antigo so por $Computador nunca achava nada
    # quando o parametro era o IP e o host se chamava pelo nome (ou vice-versa).
    $alvo = "$Computador"
    $h = @($hosts | Where-Object {
        $_.host -eq $alvo -or (@($_.interfaces | ForEach-Object { "$($_.ip)" }) -contains $alvo)
    }) | Select-Object -First 1
    if ($h) {
        $i = ($h.interfaces)[0]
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
