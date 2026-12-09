# =============================================================================
#  DESLIGA DEFINITIVAMENTE o Zabbix SERVER desta maquina
#  Uso (na maquina ANTIGA, ex.: .238):
#     powershell -ExecutionPolicy Bypass -File scripts\desligar-zabbix-local.ps1
#
#  Motivo: apos a migracao, o Zabbix server roda em 192.168.0.94. O agente
#  continua falando com esta maquina na porta 10051, que e redirecionada
#  (netsh portproxy) para a .94. Manter o zbx-server local ocuparia a porta
#  e receberia os dados errados.
#
#  O que faz:
#    1) para o container zbx-server
#    2) muda restart policy para "no" (nao volta apos reboot)
#    3) NAO mexe no zbx-web (frontend 8081) nem no postgres
# =============================================================================
$ErrorActionPreference = 'Continue'

Write-Output '=== Desligando Zabbix server local ==='

$existe = docker ps -a --format '{{.Names}}' 2>$null | Where-Object { $_ -eq 'zbx-server' }
if (-not $existe) {
    Write-Output '  zbx-server nao existe (ja desligado).'
} else {
    docker stop zbx-server 2>&1 | Out-Null
    Write-Output '  container parado.'

    docker update --restart=no zbx-server 2>&1 | Out-Null
    $policy = docker inspect zbx-server --format '{{.HostConfig.RestartPolicy.Name}}' 2>$null
    Write-Output "  restart policy agora: $policy"
}

Write-Output '=== Estado final ==='
docker ps -a --filter 'name=zbx' --format '{{.Names}} | {{.Status}}' 2>$null | ForEach-Object { Write-Output ('  '+$_) }

Write-Output '=== Portproxy (deve continuar ativo) ==='
netsh interface portproxy show all | ForEach-Object { Write-Output ('  '+$_) }

Write-Output ''
Write-Output 'IMPORTANTE: nao execute "docker compose -f docker-compose.zabbix.yml up -d"'
Write-Output 'nesta maquina — isso traria o zbx-server de volta e ocuparia a 10051.'
