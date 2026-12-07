# Registra tarefa agendada disparada por evento de REDE (conectou/desconectou).
# Roda o EXECUTAR-REDE.vbs (wscript, sem console) -> auto-heal -Evento REDE.
$dir = $PSScriptRoot
if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$vbs = Join-Path $dir 'EXECUTAR-REDE.vbs'
if (-not (Test-Path -LiteralPath $vbs)) { Write-Output 'ERRO: EXECUTAR-REDE.vbs ausente'; exit 1 }
$argsXml = [System.Security.SecurityElement]::Escape('"' + $vbs + '"')
$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Inventario TI - evento de rede (agente Zabbix)</Description></RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"&gt;&lt;Select Path="Microsoft-Windows-NetworkProfile/Operational"&gt;*[System[(EventID=10000 or EventID=10001)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription>
    </EventTrigger>
  </Triggers>
  <Actions>
    <Exec>
      <Command>wscript.exe</Command>
      <Arguments>$argsXml</Arguments>
    </Exec>
  </Actions>
  <Principals>
    <Principal id="Author"><UserId>SYSTEM</UserId><RunLevel>HighestAvailable</RunLevel></Principal>
  </Principals>
  <Settings>
    <Enabled>true</Enabled>
    <Hidden>true</Hidden>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <StartWhenAvailable>true</StartWhenAvailable>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
  </Settings>
</Task>
"@
try {
    Register-ScheduledTask -TaskName 'ZabbixAgent-NetworkChange' -Xml $xml -Force -ErrorAction Stop | Out-Null
    Write-Output 'OK: tarefa ZabbixAgent-NetworkChange registrada (eventos 10000/10001)'
    exit 0
} catch {
    Write-Output ('ERRO: ' + $_.Exception.Message)
    exit 1
}
