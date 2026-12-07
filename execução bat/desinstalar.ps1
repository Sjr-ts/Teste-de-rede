param([switch]$Elevado, [switch]$Oculto)

$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$log = Join-Path $dir 'desinstalar.log'
$resultadoPath = Join-Path $dir 'desinstalar-resultado.txt'

function Log([string]$msg, [string]$level = 'INFO') {
    $linha = '[{0}] [{1,-5}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $level, $msg
    try { Add-Content -LiteralPath $log -Value $linha -Encoding UTF8 } catch { }
    Write-Output $linha
}
function Resultado([string]$status, [string]$detalhe) {
    $linha = '[{0}] STATUS={1} | {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $status, $detalhe
    try { Set-Content -LiteralPath $resultadoPath -Value $linha -Encoding UTF8 } catch { }
    Log $linha 'RESULT'
}

# Bloco de CONCLUSAO legivel no desinstalar-resultado.txt - e o arquivo que
# abre no bloco de notas ao final, entao precisa dizer em palavras claras se
# CONCLUIU (a linha tecnica STATUS=... fica no rodape).
function FecharResultado([string]$titulo, [string[]]$campos, [string]$rodape, [string]$linhaTecnica) {
    $L = @()
    $L += '=================================================================='
    $L += ('  ' + $titulo)
    $L += ('  PC: ' + $env:COMPUTERNAME + '   Data: ' + (Get-Date -Format 'dd/MM/yyyy HH:mm:ss'))
    $L += '=================================================================='
    foreach ($c in $campos) { $L += ('  ' + $c) }
    $L += '------------------------------------------------------------------'
    if ($rodape) { $L += ('  ' + $rodape) }
    $L += ''
    $L += '  Log detalhado (nesta pasta): desinstalar.log'
    $L += ('  Linha tecnica: ' + $linhaTecnica)
    try { Set-Content -LiteralPath $resultadoPath -Value ($L -join [Environment]::NewLine) -Encoding UTF8 } catch { }
}

function EhAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
# Log de CONCLUSAO em bloco de notas + codigo de saida real.
# IMPORTANTE: somente a janela ORIGINAL (nao elevada) faz isso. A instancia
# elevada roda oculta: se ela tambem abrisse o notepad abririam DUAS janelas
# de bloco de notas (bug observado), e se fosse para o Read-Host travaria
# para sempre - a janela original, esperando com -Wait, nunca retornaria.
function Finalizar([int]$codigo) {
    if (-not $Elevado) {
        $abrir = $log
        if (Test-Path -LiteralPath $resultadoPath) { $abrir = $resultadoPath }
        try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrir + '"') -ErrorAction Stop } catch { }
        if (-not $Oculto) { Read-Host '  Pressione Enter para fechar' }
    }
    exit $codigo
}
function LerTxt([string]$nome, [string]$padrao) {
    $p = Join-Path $dir $nome
    if (Test-Path -LiteralPath $p) {
        $v = (Get-Content -LiteralPath $p -TotalCount 1 -ErrorAction SilentlyContinue)
        if ($v) { return "$v".Trim() }
    }
    return $padrao
}

Log '=== DESINSTALADOR INVENTARIO TI - 1 CLIQUE ==='
Resultado 'EM_ANDAMENTO' 'Iniciando desinstalacao'
Log ("pasta: " + $dir)

if (-not (EhAdmin)) {
    Resultado 'AGUARDANDO' 'Aguardando elevacao UAC'
    Log 'Nao-admin. Solicitando UAC...' 'AVISO'
    $argList = @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), '-Elevado')
    if ($Oculto) { $argList += '-Oculto' }
    $rcElev = 1
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru -Wait
        $rcElev = $p.ExitCode
        Log ("Elevacao OK. Processo elevado terminou (exit=" + $rcElev + ").") $(if ($rcElev -eq 0) { 'OK' } else { 'ERRO' })
        if (Test-Path -LiteralPath $resultadoPath) {
            $lnTec = Get-Content -LiteralPath $resultadoPath -ErrorAction SilentlyContinue | Where-Object { "$_" -like '*STATUS=*' } | Select-Object -Last 1
            if ($lnTec) { Log ('Resultado final: ' + $lnTec) 'RESULT' }
        }
    } catch {
        $rcElev = 1
        Resultado 'ERRO' ('Elevacao recusada: ' + $_.Exception.Message)
        Log ("Elevacao recusada ou falhou: " + $_.Exception.Message) 'ERRO'
    }
    # Codigo REAL: antes era sempre 0, mesmo quando o UAC era recusado.
    Finalizar $rcElev
}

Log ("Administrador confirmado: " + [Security.Principal.WindowsIdentity]::GetCurrent().Name)

$tarefas = @(
    'ZabbixAgent-AutoHeal-Boot', 'ZabbixAgent-AutoHeal-5min',
    'ZabbixAgent-AutoHeal-NetworkChange', 'ZabbixAgent-NetworkChange',
    'ZabbixAgent-SilentInstall', 'ZabbixAgent-SilentLogon',
    'InventarioTI-Vigia-Servidor'
)
$tarefasRemovidas = 0
foreach ($t in $tarefas) {
    $task = Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
    if ($task) {
        try {
            Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction Stop
            $tarefasRemovidas++
            Log ("Tarefa removida: " + $t)
        } catch { Log ("Falha ao remover tarefa " + $t + ": " + $_.Exception.Message) 'AVISO' }
    }
}
foreach ($task in (Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -like 'ZabbixAgent-*' -or $_.TaskName -like 'InventarioTI-*' })) {
    try { Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false -ErrorAction Stop; $tarefasRemovidas++
        Log ("Tarefa removida: " + $task.TaskName) } catch {}
}

Log 'Parando servico Zabbix Agent 2...'
net stop 'Zabbix Agent 2' > $null 2>&1
# Inicializa AQUI (antes da remocao) - antes era resetado no final e o
# relatorio sempre reportava "ausente" mesmo com servico/diretorio removidos.
$svcRemovido = 'ausente'
$dirRemovido = 'ausente'

$msi = Join-Path $dir 'zabbix_agent2-7.0.31-windows-amd64-openssl.msi'
# Espera Installer livre antes do /x (evita 1618)
for ($w = 0; $w -lt 15; $w++) {
    $ocupado = @(Get-Process -Name 'msiexec' -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
    if ($ocupado.Count -eq 0) { break }
    Start-Sleep -Seconds 2
}
$msiLogPath = '"' + (Join-Path $env:TEMP 'zabbix_uninstall_msi.log') + '"'
if (Test-Path -LiteralPath $msi) {
    Log 'Desinstalando pelo MSI baixado...'
    try {
        $px = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', ('"' + $msi + '"'), '/qn', '/norestart', '/l*v', $msiLogPath) -Wait -PassThru -WindowStyle Hidden
        Log ("msiexec /x (msi) retornou " + $px.ExitCode)
    } catch { Log ('AVISO: msiexec /x falhou: ' + $_.Exception.Message) 'AVISO' }
} else {
    Log 'MSI ausente; procurando GUID no registro...'
    $chaves = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
    foreach ($chave in $chaves) {
        foreach ($item in (Get-ChildItem -LiteralPath $chave -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue
            if ($p -and $p.DisplayName -like 'Zabbix Agent 2*') {
                $guid = Split-Path -LiteralPath $item.PSPath -Leaf
                Log ("Desinstalando GUID " + $guid)
                try {
                    $px = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $guid, '/qn', '/norestart', '/l*v', $msiLogPath) -Wait -PassThru -WindowStyle Hidden
                    Log ("msiexec /x (" + $guid + ") retornou " + $px.ExitCode)
                } catch { Log ('AVISO: msiexec /x GUID falhou: ' + $_.Exception.Message) 'AVISO' }
            }
        }
    }
}

# Espera o Windows Installer ficar livre (evita 1618 no /x)
for ($w = 0; $w -lt 20; $w++) {
    $ocupado = @(Get-Process -Name 'msiexec' -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
    if ($ocupado.Count -eq 0) { break }
    Log ("Aguardando Windows Installer livre (" + $ocupado.Count + " msiexec)...") 'AVISO'
    Start-Sleep -Seconds 2
}

sc.exe delete 'Zabbix Agent 2' > $null 2>&1
if (-not (Get-Service -Name 'Zabbix Agent 2' -ErrorAction SilentlyContinue)) { $svcRemovido = 'removido' }

# Forca remocao do diretorio do agente (residuo de instalacao parcial)
$confDir = 'C:\Program Files\Zabbix Agent 2'
if (Test-Path -LiteralPath $confDir) {
    try {
        Remove-Item -LiteralPath $confDir -Recurse -Force -ErrorAction Stop
        $dirRemovido = 'removido'
        Log ("Diretorio removido: " + $confDir)
    } catch {
        # Fallback: remove o que conseguir
        foreach ($f in @('zabbix_agent2.conf', 'zabbix_agent2.log')) {
            $p = Join-Path $confDir $f
            if (Test-Path -LiteralPath $p) { try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop; Log ("Removido: " + $p) } catch {} }
        }
        $meta = Join-Path $confDir 'scripts\inv-meta.ps1'
        if (Test-Path -LiteralPath $meta) { try { Remove-Item -LiteralPath $meta -Force -ErrorAction Stop; Log 'Removido: inv-meta.ps1' } catch {} }
        $include = Join-Path $confDir 'zabbix_agent2.d'
        if (Test-Path -LiteralPath $include) {
            Get-ChildItem -LiteralPath $include -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            if (-not (Get-ChildItem -LiteralPath $include -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $include -Force -ErrorAction SilentlyContinue }
        }
        if (Test-Path -LiteralPath $confDir) {
            $scriptsDir = Join-Path $confDir 'scripts'
            if (Test-Path -LiteralPath $scriptsDir) {
                if (-not (Get-ChildItem -LiteralPath $scriptsDir -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $scriptsDir -Force -ErrorAction SilentlyContinue }
            }
            if (-not (Get-ChildItem -LiteralPath $confDir -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $confDir -Force -ErrorAction SilentlyContinue
                $dirRemovido = 'removido'
            } else {
                # Antes ficava 'ausente' e o relatorio dizia "diretorio: ausente"
                # mesmo com restos na maquina - escondia a falha da limpeza.
                $dirRemovido = 'restos'
                Log ("AVISO: diretorio nao vazio apos limpeza: " + $confDir) 'AVISO'
            }
        } else { $dirRemovido = 'removido' }
    }
} else { $dirRemovido = 'ausente' }

$desktops = @()
try { $desktops += [Environment]::GetFolderPath('Desktop') } catch {}
try { $desktops += [Environment]::GetFolderPath('CommonDesktopDirectory') } catch {}
foreach ($desktop in ($desktops | Select-Object -Unique)) {
    foreach ($nome in @('INVENTARIO TI - Abrir Painel.lnk', 'ZABBIX - Abrir Painel.lnk')) {
        $lnk = Join-Path $desktop $nome
        if (Test-Path -LiteralPath $lnk) { try { Remove-Item -LiteralPath $lnk -Force -ErrorAction Stop; Log ("Atalho removido: " + $lnk) } catch {} }
    }
}
foreach ($vbs in @('ABRIR-PAINEL.vbs', 'ABRIR-ZABBIX.vbs')) {
    $p = Join-Path $dir $vbs
    if (Test-Path -LiteralPath $p) { try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop; Log ("Removido: " + $vbs) } catch {} }
}
$msiRemovido = $false
if (Test-Path -LiteralPath $msi) { try { Remove-Item -LiteralPath $msi -Force -ErrorAction Stop; $msiRemovido = $true
    Log 'MSI baixado removido' } catch { Log ('AVISO: MSI nao removido: ' + $_.Exception.Message) 'AVISO' } }

foreach ($nome in @('zabbix-install.log', 'zabbix_msi.log', 'zabbix-registro-pc.log', 'zabbix-selfheal.log', 'zbx-schtasks.log', 'inv-ip-detectado.txt', 'zabbix_uninstall_msi.log', 'zabbix-bat-out.log', 'zabbix-bat-err.log')) {
    $p = Join-Path $env:TEMP $nome
    if (Test-Path -LiteralPath $p) { try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } catch {} }
}
# Logs/resultados do instalador na pasta do instalador
foreach ($nome in @('instalar-resultado.txt', 'instalar.log')) {
    $p = Join-Path $dir $nome
    if (Test-Path -LiteralPath $p) { try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } catch {} }
}

$cadastroRemovido = 'ausente'
$hostRemovido = 'ausente'
# $svcRemovido e $dirRemovido ja foram inicializados ANTES da remocao
# (inicializar aqui os zerava e o relatorio sempre dizia "ausente").

$servidor = LerTxt 'server-ip.txt' '192.168.0.94'
$porta = [int](LerTxt 'server-port.txt' '4598')
$senhaZbx = LerTxt 'zabbix-senha.txt' 'zabbix'

try {
    $sess = $null
    $cred = @{ username = 'admin'; senha = 'admin123' } | ConvertTo-Json -Compress
    $null = Invoke-WebRequest -SessionVariable sess -Uri ("http://" + $servidor + ":" + $porta + "/api/auth/login") -Method Post -ContentType 'application/json' -Body $cred -TimeoutSec 10
    $db = Invoke-RestMethod -WebSession $sess -Uri ("http://" + $servidor + ":" + $porta + "/api/data") -TimeoutSec 15
    $comp = $db.computadores | Where-Object { $_.nomePc -eq $env:COMPUTERNAME } | Select-Object -First 1
    if ($comp) {
        Invoke-RestMethod -WebSession $sess -Uri ("http://" + $servidor + ":" + $porta + "/api/computadores/" + $comp.id) -Method Delete -TimeoutSec 15 | Out-Null
        $cadastroRemovido = $comp.nomePc
        Log ("Cadastro removido no painel: " + $comp.nomePc + " (id " + $comp.id + ")")
    } else { Log 'Cadastro deste PC nao encontrado no painel.' 'AVISO' }
} catch { Log ("Falha ao remover cadastro no painel: " + $_.Exception.Message) 'AVISO' }

$apis = @("http://" + $servidor + ":8081/api_jsonrpc.php", "http://" + $servidor + ":" + $porta + "/zabbix-api")
$token = $null
$apiOk = $null
foreach ($api in $apis) {
    try {
        $b = @{ jsonrpc = '2.0'; method = 'user.login'; params = @{ username = 'Admin'; password = $senhaZbx }; id = 1 } | ConvertTo-Json -Compress
        $r = Invoke-RestMethod -Uri $api -Method Post -Body $b -ContentType 'application/json-rpc' -TimeoutSec 10
        if ($r.result) { $token = $r.result; $apiOk = $api; break }
    } catch {}
}
if ($token) {
    try {
        $b2 = @{ jsonrpc = '2.0'; method = 'host.get'; params = @{ output = @('hostid', 'host'); filter = @{ host = @($env:COMPUTERNAME) } }; id = 2; auth = $token } | ConvertTo-Json -Compress -Depth 8
        $hosts = (Invoke-RestMethod -Uri $apiOk -Method Post -Body $b2 -ContentType 'application/json-rpc' -TimeoutSec 10).result
        if ($hosts -and $hosts.Count -gt 0) {
            $ids = @($hosts | ForEach-Object { $_.hostid })
            $b3 = @{ jsonrpc = '2.0'; method = 'host.delete'; params = $ids; id = 3; auth = $token } | ConvertTo-Json -Compress
            Invoke-RestMethod -Uri $apiOk -Method Post -Body $b3 -ContentType 'application/json-rpc' -TimeoutSec 15 | Out-Null
            $hostRemovido = $env:COMPUTERNAME
            Log ("Host Zabbix removido: " + $env:COMPUTERNAME)
        } else { Log 'Host Zabbix nao encontrado.' 'AVISO' }
    } catch { Log ("Falha ao remover host Zabbix: " + $_.Exception.Message) 'AVISO' }
} else { Log 'Nao foi possivel autenticar na API do Zabbix para remover o host.' 'AVISO' }

$detalheFinal = 'tarefas=' + $tarefasRemovidas + ' | msi=' + $(if ($msiRemovido) { 'removido' } else { 'ausente' }) + ' | servico=' + $svcRemovido + ' | dir=' + $dirRemovido + ' | cadastro=' + $cadastroRemovido + ' | host=' + $hostRemovido
Resultado 'OK' $detalheFinal
Log '=== DESINSTALACAO CONCLUIDA ==='

# ---- LOG DE CONCLUSAO EM BLOCO DE NOTAS ----
$linhaTecnica = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] STATUS=OK | ' + $detalheFinal
$avisos = @()
if ($svcRemovido -ne 'removido') { $avisos += 'Servico Zabbix Agent 2 nao confirmado como removido (sc query "Zabbix Agent 2").' }
if ($dirRemovido -ne 'removido' -and $dirRemovido -ne 'ausente') { $avisos += 'Diretorio do agente nao foi removido por completo (pode precisar de reboot).' }
if ($cadastroRemovido -eq 'ausente') { $avisos += 'Este PC nao estava cadastrado no painel (ou o servidor nao respondeu).' }
if ($hostRemovido -eq 'ausente') { $avisos += 'Host deste PC nao foi encontrado no Zabbix (pode ja ter sido removido).' }
$tituloFinal = if ($avisos.Count -eq 0) { 'DESINSTALACAO CONCLUIDA' } else { 'DESINSTALACAO CONCLUIDA (com avisos)' }
$camposFinal = @(
    ('Status   : CONCLUIDO'),
    ('Tarefas  : ' + $tarefasRemovidas + ' removida(s)'),
    ('Servico  : ' + $svcRemovido),
    ('Diretorio: ' + $dirRemovido),
    ('MSI      : ' + $(if ($msiRemovido) { 'removido' } else { 'ausente' })),
    ('Painel   : cadastro ' + $cadastroRemovido),
    ('Zabbix   : host ' + $hostRemovido)
)
foreach ($a in $avisos) { $camposFinal += ('AVISO    : ' + $a) }
$rodapeFinal = if ($avisos.Count -eq 0) { 'Este PC ficou limpo. Pode instalar de novo quando quiser.' } else { 'Revise os avisos acima antes de reinstalar.' }
FecharResultado $tituloFinal $camposFinal $rodapeFinal $linhaTecnica
Finalizar 0
