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
# ===========================================================================
#  JANELA DE PROGRESSO (o usuario pediu ver "Executando desinstalacao..." no
#  cmd). O processo de trabalho roda OCULTO (a elevacao UAC nao herda a janela);
#  entao ESTA janela (visivel) imprime em tempo real as novas linhas do
#  desinstalar.log que ele vai gravando.
# ===========================================================================
function Ler-Linhas([string]$caminho) {
    if (-not $caminho -or -not (Test-Path -LiteralPath $caminho)) { return @() }
    try {
        # FileShare.ReadWrite: o gravador pode estar escrevendo AGORA
        $fs = [System.IO.File]::Open($caminho, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
            $txt = $sr.ReadToEnd()
            $sr.Dispose()
            $linhas = $txt -split "`r?`n"
            # Arquivo terminando com quebra de linha NAO tem uma ultima linha
            # vazia: 'a\n' -split ... devolve @('a',''). Sem remover esse
            # vazio fantasma, o offset inicial fica um a frente e LINHAS NOVAS
            # sao puladas na exibicao (a proxima linha substituiria o vazio).
            if ($linhas.Count -gt 0 -and "$($linhas[$linhas.Count - 1])" -eq '') {
                if ($linhas.Count -eq 1) { return @() }
                return @($linhas[0..($linhas.Count - 2)])
            }
            return @($linhas)
        } finally { $fs.Close() }
    } catch { return @() }
}

# Espera $proc terminar imprimindo somente o conteudo NOVO de cada log.
# -Inicio: offset capturado ANTES de lancar o processo (o Start-Process -Verb
#   RunAs so retorna apos o UAC, quando o elevado ja comecou a logar).
# -LimiteSeg: rede de seguranca - sem ela um elevado pendurado deixaria esta
#   janela presa para SEMPRE. NAO mata o processo, so para de esperar.
function Esperar-ComProgresso($proc, [string[]]$arquivos, [hashtable]$Inicio, [int]$LimiteSeg = 1800) {
    $pos = @{}
    foreach ($f in $arquivos) {
        if (-not $f) { continue }
        if ($Inicio -and $Inicio.ContainsKey($f)) { $pos[$f] = [int]$Inicio[$f] }
        else { $pos[$f] = (Ler-Linhas $f).Count }
    }
    $t0 = Get-Date
    while ($true) {
        foreach ($f in $arquivos) {
            if (-not $f) { continue }
            $linhas = Ler-Linhas $f
            for ($i = $pos[$f]; $i -lt $linhas.Count; $i++) {
                $t = "$($linhas[$i])".TrimEnd()
                if ($t.Trim()) { Write-Host ('    ' + $t) -ForegroundColor DarkGray }
            }
            $pos[$f] = $linhas.Count
        }
        $parou = $false
        try { $parou = [bool]$proc.HasExited } catch { $parou = $false }
        if ($parou) { break }
        if (((Get-Date) - $t0).TotalSeconds -gt $LimiteSeg) {
            Write-Host ''
            Write-Host ('  AVISO: espera de ' + $LimiteSeg + 's atingida - parando de esperar.') -ForegroundColor Yellow
            Write-Host '  O processo continua em segundo plano; acompanhe desinstalar.log.' -ForegroundColor Yellow
            Write-Host ''
            return -1
        }
        Start-Sleep -Milliseconds 400
    }
    foreach ($f in $arquivos) {
        if (-not $f) { continue }
        $linhas = Ler-Linhas $f
        for ($i = $pos[$f]; $i -lt $linhas.Count; $i++) {
            $t = "$($linhas[$i])".TrimEnd()
            if ($t.Trim()) { Write-Host ('    ' + $t) -ForegroundColor DarkGray }
        }
        $pos[$f] = $linhas.Count
    }
    # ExitCode so e valido apos HasExited; pode falhar se o handle nao foi herdado
    try { return $proc.ExitCode } catch { return 1 }
}

function Pausar([string]$msg) {
    Write-Host ''
    Write-Host ('  ' + $msg) -ForegroundColor Yellow
    try {
        if (-not [Console]::IsInputRedirected) { [void][System.Console]::ReadKey($true) }
    } catch {
        try { Read-Host '  Pressione Enter para fechar' } catch { }
    }
    Write-Host ''
}

# Log de CONCLUSAO em bloco de notas + codigo de saida real.
# IMPORTANTE: somente a janela VISIVEL (nao elevada) faz isso. O processo de
# trabalho ($Elevado) roda oculto: se ele tambem abrisse o notepad abririam
# DUAS janelas de bloco de notas (bug observado), e se fosse para a pausa
# ficaria preso esperando uma tecla que nunca chega em janela sem console.
function Finalizar([int]$codigo) {
    if (-not $Elevado) {
        $abrir = $log
        if (Test-Path -LiteralPath $resultadoPath) { $abrir = $resultadoPath }
        try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrir + '"') -ErrorAction Stop } catch { }
        # O texto depende do codigo: dizer "CONCLUIDA" numa falha (ex.: UAC
        # recusado) enganava o usuario.
        if (-not $Oculto) {
            if ($codigo -eq 0) { Pausar 'DESINSTALACAO CONCLUIDA - pressione qualquer tecla para fechar esta janela...' }
            else { Pausar 'DESINSTALACAO FINALIZADA COM ERRO - pressione qualquer tecla para fechar esta janela...' }
        }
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

# Mesma regra do instalador: se esta copia aponta para servidor antigo,
# NAO remove cadastro/host no destino errado. Falha rapido, antes do UAC.
$destinoInvalido = $null
$ipCfg = Join-Path $dir 'server-ip.txt'
if (Test-Path -LiteralPath $ipCfg) {
    $vIp = (Get-Content -LiteralPath $ipCfg -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($vIp) { $vIp = "$vIp".Trim() }
    if ($vIp -and $vIp -ne '192.168.0.94') { $destinoInvalido = 'server-ip.txt=' + $vIp + ' (oficial: 192.168.0.94)' }
}
$portaCfg = Join-Path $dir 'server-port.txt'
if (-not $destinoInvalido -and (Test-Path -LiteralPath $portaCfg)) {
    $vPorta = (Get-Content -LiteralPath $portaCfg -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($vPorta) { $vPorta = "$vPorta".Trim() }
    if ($vPorta -and $vPorta -ne '4598') { $destinoInvalido = 'server-port.txt=' + $vPorta + ' (oficial: 4598)' }
}
if ($destinoInvalido) {
    $motivoDestino = $destinoInvalido + '. Apague esta pasta, baixe o main ATUAL e copie a pasta "execução bat" inteira de novo.'
    $tecDestino = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] STATUS=ERRO | motivo=' + $motivoDestino
    Resultado 'ERRO' $motivoDestino
    Log $motivoDestino 'ERRO'
    FecharResultado 'DESINSTALACAO FALHOU' @(
        'Status   : FALHOU (destino antigo)',
        ('Motivo   : ' + $destinoInvalido),
        'Servidor : 192.168.0.94:4598'
    ) 'Baixe o codigo ATUAL do main e copie a pasta "execução bat" inteira antes de desinstalar.' $tecDestino
    Write-Host ''
    Write-Host '  DESINSTALACAO FALHOU - destino antigo na pasta.' -ForegroundColor Red
    Write-Host ('  ' + $destinoInvalido) -ForegroundColor Yellow
    Write-Host ''
    Finalizar 1
}

if (-not (EhAdmin)) {
    Resultado 'AGUARDANDO' 'Aguardando elevacao UAC'
    Log 'Nao-admin. Solicitando UAC...' 'AVISO'
    $argList = @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), '-Elevado')
    if ($Oculto) { $argList += '-Oculto' }
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host '   DESINSTALACAO - Inventario TI' -ForegroundColor Cyan
    Write-Host '   Executando desinstalacao... o progresso aparece abaixo, nesta janela.' -ForegroundColor Cyan
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host '   Vai aparecer o UAC (controle de conta de usuario).' -ForegroundColor Yellow
    Write-Host '   Clique em SIM para continuar.' -ForegroundColor Yellow
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host ''
    $rcElev = 1
    try {
        # SEM -Wait: o processo de trabalho roda OCULTO e esta janela (visivel)
        # imprime em tempo real as novas linhas do desinstalar.log.
        # Offset capturado ANTES (o RunAs so retorna apos o UAC).
        $offsetLog = (Ler-Linhas $log).Count
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru
        $rcElev = Esperar-ComProgresso $p @($log) -Inicio @{ $log = $offsetLog }
        if ($rcElev -eq -1) {
            Resultado 'ERRO' ('Timeout: o processo elevado nao terminou em 1800s. Veja desinstalar.log.')
            $rcElev = 1
        }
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

Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host '   DESINSTALACAO - Inventario TI' -ForegroundColor Cyan
Write-Host '   Executando desinstalacao... o progresso aparece abaixo, nesta janela.' -ForegroundColor Cyan
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host ''
Log '--- [1/7] Removendo tarefas agendadas ---'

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

Log '--- [2/7] Parando servico e desinstalando o MSI ---'
Log 'Parando servico Zabbix Agent 2...'
net stop 'Zabbix Agent 2' > $null 2>&1
# Inicializa AQUI (antes da remocao) - antes era resetado no final e o
# relatorio sempre reportava "ausente" mesmo com servico/diretorio removidos.
$svcRemovido = 'ausente'
$dirRemovido = 'ausente'

$msi = Join-Path $dir 'zabbix_agent2-7.0.31-windows-amd64-openssl.msi'

# Deteccao REAL de instalacao em andamento (mesmo do instalar-msi.ps1):
# Get-Process -Name msiexec contava o hospede do servico Windows Installer
# (msiexec -Embedding), que fica de residuo - a espera NUNCA terminava.
# So contam processos com linha de comando de instalacao REAL (/i /x /f...).
function Installer-Real-Ocupado {
    try {
        $procs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='msiexec.exe'" -ErrorAction Stop)
        foreach ($p in $procs) {
            $cl = "$($p.CommandLine)"
            if ($cl -match '(?i)(^|[\s"=])(/i|/x|/f|/uninstall|/update)([\s"]|$)') { return $true }
        }
        return $false
    } catch {
        try {
            $m = [System.Threading.Mutex]::TryOpenExisting('Global\_MSIExecute')
            if ($m) { $m.Dispose(); return $true }
        } catch { }
        return $false
    }
}

# Espera CURTA (max 16s) antes do /x (evita 1618) - teto para nao travar
for ($w = 0; $w -lt 8; $w++) {
    if (-not (Installer-Real-Ocupado)) { break }
    if ($w -eq 0) { Log 'Aguardando OUTRA instalacao do Windows Installer terminar...' 'AVISO' }
    Start-Sleep -Seconds 2
}
$msiLogPath = '"' + (Join-Path $env:TEMP 'zabbix_uninstall_msi.log') + '"'
if (Test-Path -LiteralPath $msi) {
    Log 'Desinstalando pelo MSI baixado...'
    try {
        $px = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', ('"' + $msi + '"'), '/qn', '/norestart', '/l*v', $msiLogPath) -PassThru -WindowStyle Hidden
        # SEM -Wait: um msiexec pendurado travaria o desinstalador para sempre.
        if (-not $px.WaitForExit(120000)) {
            try { & taskkill.exe /PID $px.Id /T /F 2>$null | Out-Null } catch { }
            Log 'AVISO: msiexec /x (msi) travou apos 120s - morto.' 'AVISO'
        } else {
            Log ("msiexec /x (msi) retornou " + $px.ExitCode)
        }
    } catch { Log ('AVISO: msiexec /x falhou: ' + $_.Exception.Message) 'AVISO' }
} else {
    Log 'MSI ausente; procurando GUID no registro...'
    $chaves = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
    foreach ($chave in $chaves) {
        foreach ($item in (Get-ChildItem -LiteralPath $chave -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue
            if ($p -and "$($p.DisplayName)" -match '(?i)zabbix') {
                $guid = Split-Path -LiteralPath $item.PSPath -Leaf
                Log ("Desinstalando GUID " + $guid)
                try {
                    $px = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $guid, '/qn', '/norestart', '/l*v', $msiLogPath) -PassThru -WindowStyle Hidden
                    # SEM -Wait: msiexec pendurado travaria o desinstalador.
                    if (-not $px.WaitForExit(120000)) {
                        try { & taskkill.exe /PID $px.Id /T /F 2>$null | Out-Null } catch { }
                        Log 'AVISO: msiexec /x (GUID) travou apos 120s - morto.' 'AVISO'
                    } else {
                        Log ("msiexec /x (" + $guid + ") retornou " + $px.ExitCode)
                    }
                } catch { Log ('AVISO: msiexec /x GUID falhou: ' + $_.Exception.Message) 'AVISO' }
            }
        }
    }
}

# Espera o Windows Installer ficar livre (evita 1618) - deteccao REAL e
# teto de 16s (antes: 40s contando o hospede -Embedding, que nao termina)
for ($w = 0; $w -lt 8; $w++) {
    if (-not (Installer-Real-Ocupado)) { break }
    Log 'Aguardando Windows Installer livre (outra instalacao em andamento)...' 'AVISO'
    Start-Sleep -Seconds 2
}

Log '--- [3/7] Removendo servico e diretorio do agente ---'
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

Log '--- [4/7] Removendo atalhos, VBS e arquivos temporarios ---'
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

Log '--- [5/7] Removendo o cadastro deste PC no painel ---'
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

Log '--- [6/7] Removendo o host deste PC no Zabbix ---'
# O proxy /zabbix-api exige SESSAO do painel (requireAuthApi no server.cjs):
# repassa o $sess do login do painel em TODAS as chamadas. A API direta em 8081
# ignora o cookie, entao o helper serve para os dois caminhos.
function Chamar-Zabbix([string]$Uri, [string]$Body, [int]$Timeout = 10) {
    $p = @{ Uri = $Uri; Method = 'Post'; Body = $Body; ContentType = 'application/json-rpc'; TimeoutSec = $Timeout }
    if ($sess) { $p.WebSession = $sess }
    Invoke-RestMethod @p
}
$apis = @("http://" + $servidor + ":8081/api_jsonrpc.php", "http://" + $servidor + ":" + $porta + "/zabbix-api")
$token = $null
$apiOk = $null
foreach ($api in $apis) {
    try {
        $b = @{ jsonrpc = '2.0'; method = 'user.login'; params = @{ username = 'Admin'; password = $senhaZbx }; id = 1 } | ConvertTo-Json -Compress
        $r = Chamar-Zabbix $api $b
        if ($r.result) { $token = $r.result; $apiOk = $api; break }
    } catch {}
}
if ($token) {
    try {
        $b2 = @{ jsonrpc = '2.0'; method = 'host.get'; params = @{ output = @('hostid', 'host'); filter = @{ host = @($env:COMPUTERNAME) } }; id = 2; auth = $token } | ConvertTo-Json -Compress -Depth 8
        $hosts = (Chamar-Zabbix $apiOk $b2).result
        if ($hosts -and $hosts.Count -gt 0) {
            $ids = @($hosts | ForEach-Object { $_.hostid })
            $b3 = @{ jsonrpc = '2.0'; method = 'host.delete'; params = $ids; id = 3; auth = $token } | ConvertTo-Json -Compress
            Chamar-Zabbix $apiOk $b3 15 | Out-Null
            $hostRemovido = $env:COMPUTERNAME
            Log ("Host Zabbix removido: " + $env:COMPUTERNAME)
        } else { Log 'Host Zabbix nao encontrado.' 'AVISO' }
    } catch { Log ("Falha ao remover host Zabbix: " + $_.Exception.Message) 'AVISO' }
} else { Log 'Nao foi possivel autenticar na API do Zabbix para remover o host.' 'AVISO' }

# ---- Verificacao REAL apos remocao (evita relatorio otimista) ----
$cadastroAindaPresente = $false
if ($sess) {
    try {
        $dbPos = Invoke-RestMethod -WebSession $sess -Uri ("http://" + $servidor + ":" + $porta + "/api/data") -TimeoutSec 15
        $cadastroAindaPresente = @($dbPos.computadores | Where-Object { "$($_.nomePc)" -eq $env:COMPUTERNAME }).Count -gt 0
    } catch { }
}
$hostAindaPresente = $false
if ($token -and $apiOk) {
    try {
        $bCheck = @{ jsonrpc = '2.0'; method = 'host.get'; params = @{ output = @('hostid', 'host'); filter = @{ host = @($env:COMPUTERNAME) } }; id = 4; auth = $token } | ConvertTo-Json -Compress -Depth 8
        $hostsPos = (Chamar-Zabbix $apiOk $bCheck).result
        $hostAindaPresente = @($hostsPos).Count -gt 0
    } catch { }
}
if ($cadastroAindaPresente) { Log ("AVISO: cadastro de " + $env:COMPUTERNAME + " AINDA presente no painel apos a remocao.") 'AVISO' }
if ($hostAindaPresente) { Log ("AVISO: host de " + $env:COMPUTERNAME + " AINDA presente no Zabbix apos a remocao.") 'AVISO' }

Log '--- [7/7] Resumo ---'
$detalheFinal = 'tarefas=' + $tarefasRemovidas + ' | msi=' + $(if ($msiRemovido) { 'removido' } else { 'ausente' }) + ' | servico=' + $svcRemovido + ' | dir=' + $dirRemovido + ' | cadastro=' + $cadastroRemovido + ' | host=' + $hostRemovido + ' | confirmacao=cadastro-' + $(if ($cadastroAindaPresente) { 'PRESENTE' } else { 'ausente-ok' }) + '/host-' + $(if ($hostAindaPresente) { 'PRESENTE' } else { 'ausente-ok' })
Resultado 'OK' $detalheFinal
Log '=== DESINSTALACAO CONCLUIDA ==='

# ---- LOG DE CONCLUSAO EM BLOCO DE NOTAS ----
$linhaTecnica = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] STATUS=OK | ' + $detalheFinal
$avisos = @()
if ($svcRemovido -ne 'removido') { $avisos += 'Servico Zabbix Agent 2 nao confirmado como removido (sc query "Zabbix Agent 2").' }
if ($dirRemovido -ne 'removido' -and $dirRemovido -ne 'ausente') { $avisos += 'Diretorio do agente nao foi removido por completo (pode precisar de reboot).' }
if ($cadastroRemovido -eq 'ausente') { $avisos += 'Este PC nao estava cadastrado no painel (ou o servidor nao respondeu).' }
if ($hostRemovido -eq 'ausente') { $avisos += 'Host deste PC nao foi encontrado no Zabbix (pode ja ter sido removido).' }
if ($cadastroAindaPresente) { $avisos += 'O cadastro deste PC AINDA esta no painel apos a desinstalacao - verifique 192.168.0.94:4598.' }
if ($hostAindaPresente) { $avisos += 'O host deste PC AINDA esta no Zabbix apos a desinstalacao.' }
$tituloFinal = if ($avisos.Count -eq 0) { 'DESINSTALACAO CONCLUIDA' } else { 'DESINSTALACAO CONCLUIDA (com avisos)' }
$camposFinal = @(
    ('Status   : CONCLUIDO'),
    ('Tarefas  : ' + $tarefasRemovidas + ' removida(s)'),
    ('Servico  : ' + $svcRemovido),
    ('Diretorio: ' + $dirRemovido),
    ('MSI      : ' + $(if ($msiRemovido) { 'removido' } else { 'ausente' })),
    ('Painel   : cadastro ' + $cadastroRemovido + $(if ($cadastroAindaPresente) { ' (AINDA PRESENTE)' } else { ' (confirmado ausente)' })),
    ('Zabbix   : host ' + $hostRemovido + $(if ($hostAindaPresente) { ' (AINDA PRESENTE)' } else { ' (confirmado ausente)' }))
)
foreach ($a in $avisos) { $camposFinal += ('AVISO    : ' + $a) }
$rodapeFinal = if ($avisos.Count -eq 0) { 'Este PC ficou limpo. Pode instalar de novo quando quiser.' } else { 'Revise os avisos acima antes de reinstalar.' }
FecharResultado $tituloFinal $camposFinal $rodapeFinal $linhaTecnica

# Resumo na JANELA VISIVEL (o bloco de notas abre logo em seguida)
$corFinal = if ($avisos.Count -eq 0) { 'Green' } else { 'Yellow' }
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor $corFinal
Write-Host ('   ' + $tituloFinal) -ForegroundColor $corFinal
foreach ($c in $camposFinal) { Write-Host ('   ' + $c) -ForegroundColor Gray }
Write-Host '  ============================================================' -ForegroundColor $corFinal
Write-Host ''

Finalizar 0
