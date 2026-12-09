# =============================================================================
#  ESTABILIZA a .238 apos a migracao para a .94
#  Uso (na maquina .238, como Administrador):
#     powershell -ExecutionPolicy Bypass -File scripts\estabilizar-238.ps1
#
#  PROBLEMA RESOLVIDO:
#  O app Node da .238 ficou rodando e regravava data.json com o IP .238,
#  enquanto a .94 corrigia para .94 -> oscilacao de IP e conflito de commits.
#
#  O que faz:
#    1) para o app Node na porta 5903 (o painel oficial e agora .94:4598)
#    2) desabilita as 2 tarefas que reiniciam o app
#    3) mantem o portproxy 10051 -> .94:10051 (os agentes continuam reportando)
#    4) mantem zbx-server desligado (restart=no)
#
#  NAO afeta: Zabbix .94, dados do inventario no GitHub, instalador.
# =============================================================================
$ErrorActionPreference = 'Continue'
$admin=(New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(-not $admin){ Write-Output 'ERRO: execute como Administrador'; exit 1 }

Write-Output '=== Estabilizando .238 ==='

$conns=Get-NetTCPConnection -LocalPort 5903 -State Listen -ErrorAction SilentlyContinue
foreach($c in $conns){
  $p=Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
  if($p -and $p.ProcessName -eq 'node'){
    Stop-Process -Id $p.Id -Force
    Write-Output ("  app Node parado (pid="+$p.Id+")")
  }
}
Start-Sleep -Seconds 2
Write-Output ('  5903 ainda ouvindo? '+[bool](Get-NetTCPConnection -LocalPort 5903 -State Listen -ErrorAction SilentlyContinue))

# IMPORTANTE: varias tarefas do agente apontam para o SHARE
#   \\192.168.0.5\data center\HsO Manut\ZABBIX AGENT\execução bat
# e continuam reaplicando o IP .238 via auto-registro mesmo com o app local parado.
# Por isso TODAS devem ser desabilitadas (e instancias ativas mortas).
foreach($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'wscript|powershell' })){
  $cl="$($p.CommandLine)"
  if($cl -match 'EXECUTAR-AUTO-HEAL|EXECUTAR-BOOT|EXECUTAR-REDE|auto-heal\.ps1|instalar-silencioso|instalar-tudo'){
    try { Stop-Process -Id $p.ProcessId -Force; Write-Output ("  processo parado pid="+$p.ProcessId) } catch {}
  }
}
Start-Sleep -Seconds 1
$nomes=@(
  'Inventario TI - Auto Start',
  'InventarioTI-Vigia-Servidor',
  'ZabbixAgent-AutoHeal-Boot',
  'ZabbixAgent-AutoHeal-5min',
  'ZabbixAgent-AutoHeal-NetworkChange',
  'ZabbixAgent-NetworkChange',
  'ZabbixAgent-SilentInstall',
  'ZabbixAgent-SilentLogon'
)
foreach($nome in $nomes){
  $t=Get-ScheduledTask -TaskName $nome -ErrorAction SilentlyContinue
  if($t){
    try { Stop-ScheduledTask -TaskName $nome -ErrorAction SilentlyContinue } catch {}
    Disable-ScheduledTask -TaskName $nome -ErrorAction SilentlyContinue | Out-Null
    Write-Output ("  tarefa '$nome' -> "+(Get-ScheduledTask -TaskName $nome).State)
  } else { Write-Output ("  tarefa '$nome' ausente") }
}

Write-Output '=== Portproxy (nao e mais usado: remover) ==='
$pp = (netsh interface portproxy show all) | Where-Object { $_ -match '10051' }
$pp | ForEach-Object { Write-Output ('  encontrado: '+$_) }
foreach($linha in $pp){
    if($linha -match '(\d+\.\d+\.\d+\.\d+)\s+10051'){
        netsh interface portproxy delete v4tov4 listenaddress=$matches[1] listenport=10051 | Out-Null
        Write-Output ('  removido listenaddress='+$matches[1])
    }
}
$regra = Get-NetFirewallRule -DisplayName 'Inventario TI - portproxy 10051' -ErrorAction SilentlyContinue
if($regra){ Remove-NetFirewallRule -DisplayName 'Inventario TI - portproxy 10051' -ErrorAction SilentlyContinue; Write-Output '  firewall portproxy removido' }
Write-Output '  agentes devem apontar Server= e ServerActive= para 192.168.0.94 (reinstalar .bat nos clientes)'

Write-Output '=== Zabbix server local (deve estar exited/no) ==='
Write-Output ('  status='+(docker inspect zbx-server --format '{{.State.Status}}' 2>$null)+' restart='+(docker inspect zbx-server --format '{{.HostConfig.RestartPolicy.Name}}' 2>$null))

# 4) remove temporarios de escrita atomica interrompida
Get-ChildItem -LiteralPath (Split-Path $PSScriptRoot -Parent) -Filter 'data.json.tmp-*' -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        [System.IO.File]::SetAttributes($_.FullName, [System.IO.FileAttributes]::Normal)
        Remove-Item -LiteralPath $_.FullName -Force
        Write-Output ("  temporario removido: "+$_.Name)
    } catch {}
}

# 5) travar data.json como SOMENTE-LEITURA na .238 (barreira final)
$repo = Split-Path $PSScriptRoot -Parent
$dataFile = Join-Path $repo 'data.json'
if (Test-Path -LiteralPath $dataFile) {
    Set-ItemProperty -LiteralPath $dataFile -Name IsReadOnly -Value $true
    Write-Output ("  data.json travado (somente-leitura): " + (Get-ItemProperty -LiteralPath $dataFile).IsReadOnly)
    Write-Output '  Se precisar gravar de novo: Set-ItemProperty data.json -Name IsReadOnly -Value $false'
}

Write-Output '=== Concluido. Agora sincronize o git: git pull origin main ==='
