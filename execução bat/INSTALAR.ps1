# ============================================================================
#  INSTALADOR UNICO - Inventario TI  (orquestrador PowerShell)
#
#  O que faz, nesta ordem:
#    1. Detecta administrador de forma CONFIARVEL (WindowsPrincipal)
#    2. Se nao for admin, eleva a si proprio (UAC) via $PSCommandPath
#    3. Chama instalar-tudo.bat /silent (instala agente Zabbix + auto-heal)
#    4. Descobre o servidor na rede (detect-server.ps1: scan paralelo de toda a sub-rede)
#    5. Abre o painel ja logado (acesso-automatico.html)
#
#  TUDO e logado em instalar.log ao lado deste arquivo - nada falha em silencio.
# ============================================================================

param(
    # Usado quando re-executado ja elevado (UAC aceito): a janela ORIGINAL fica
    # esperando com -Wait e mostra o resultado; a elevada entao NAO pausa no
    # final (senao o -Wait travaria as duas janelas para sempre).
    [switch]$Elevado,
    # Lancado pelo INSTALAR-1-CLIQUE.vbs: sem console, sem Read-Host.
    [switch]$Oculto
)

$ErrorActionPreference = 'Continue'
$scriptDir = Split-Path -Parent $PSCommandPath
$logPath = Join-Path $scriptDir 'instalar.log'
$resultadoPath = Join-Path $scriptDir 'instalar-resultado.txt'

# Porta do painel (padrão 5903; server-port.txt permite 4598)
$portaPainel = 5903
$pf = Join-Path $scriptDir 'server-port.txt'
if (Test-Path -LiteralPath $pf) {
    $pv = (Get-Content -LiteralPath $pf -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($pv -and "$pv".Trim() -match '^\d{1,5}$') {
        $np = [int]("$pv".Trim())
        if ($np -ge 1 -and $np -le 65535) { $portaPainel = $np }
    }
}
$senhaZabbix = 'zabbix'
$senhaFile = Join-Path $scriptDir 'zabbix-senha.txt'
if (Test-Path -LiteralPath $senhaFile) {
    $sv = (Get-Content -LiteralPath $senhaFile -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($sv) { $senhaZabbix = "$sv".Trim() }
}

function Log([string]$msg, [string]$level = 'INFO') {
    $line = '[{0}] [{1,-5}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $level, $msg
    try { Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 } catch { }
    Write-Host $line
}

function Resultado([string]$status, [string]$detalhe) {
    $linha = '[{0}] STATUS={1} | {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $status, $detalhe
    try { Set-Content -LiteralPath $resultadoPath -Value $linha -Encoding UTF8 } catch { }
    Log $linha 'RESULT'
}

# Bloco de CONCLUSAO legivel no instalar-resultado.txt - e o arquivo que abre
# no bloco de notas ao final, entao precisa dizer em palavras claras se
# CONCLUIU ou FALHOU (a linha tecnica STATUS=... fica no rodape).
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
    $L += '  Log detalhado (nesta pasta): instalar.log'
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
# elevada roda oculta: se ela tambem abrisse o notepad teriamos 2 janelas, e
# se fosse para o Read-Host TRAVARIA para sempre (janela sem console visivel)
# - a janela original, esperando com -Wait, nunca retornaria e o usuario nao
# veria NENHUM log de resultado.
function Finalizar([int]$codigo) {
    if (-not $Elevado) {
        $abrir = $logPath
        if (Test-Path -LiteralPath $resultadoPath) { $abrir = $resultadoPath }
        try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrir + '"') -ErrorAction Stop } catch { }
        if (-not $Oculto) { Read-Host '  Pressione Enter para fechar' }
    }
    exit $codigo
}

Log '=== INSTALADOR INVENTARIO TI ==='
Log "scriptDir = $scriptDir"
Log "usuario   = $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"

# ---------------------------------------------------------------- passo 1/2
if (-not (EhAdmin)) {
    Resultado 'AGUARDANDO' 'Aguardando elevacao UAC'
    Log 'Nao-admin detectado. Solicitando elevacao (UAC)...' 'AVISO'
    # -WindowStyle Hidden: o processo elevado NAO abre console (sem flicker).
    $argList = @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Elevado')
    # -Oculto tambem vai junto: sem ele a elevada cairia no Read-Host de uma
    # janela OCULTA e travaria para sempre (a original esperaria com -Wait).
    if ($Oculto) { $argList += '-Oculto' }
    Write-Host ''
    Write-Host '  ================================================' -ForegroundColor Cyan
    Write-Host '   INSTALADOR INVENTARIO TI - 1 CLIQUE' -ForegroundColor Cyan
    Write-Host '  ================================================' -ForegroundColor Cyan
    Write-Host '   Vai aparecer o UAC (controle de conta de usuario).' -ForegroundColor Yellow
    Write-Host '   Clique em SIM para continuar.' -ForegroundColor Yellow
    Write-Host '   Depois a instalacao roda e esta janela espera ate' -ForegroundColor Gray
    Write-Host '   terminar - nao feche nada.' -ForegroundColor Gray
    Write-Host '  ================================================' -ForegroundColor Cyan
    Write-Host ''
    $rcElev = 1
    try {
        # -Wait: esta janela ESPERA a instalacao elevada terminar (nao fecha cedo)
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru -Wait
        $rcElev = $p.ExitCode
        Log "Elevacao OK (PID=$($p.Id)). Instalacao elevada terminou (exit=$rcElev)." $(if ($rcElev -eq 0) { 'OK' } else { 'ERRO' })
        if (Test-Path -LiteralPath $resultadoPath) {
            # O arquivo agora tem um bloco legivel; a linha tecnica STATUS=... e
            # a unica que interessa para o log (gravar o texto todo embaralhava
            # o instalar.log com varias linhas sem data/hora).
            $lnTec = Get-Content -LiteralPath $resultadoPath -ErrorAction SilentlyContinue | Where-Object { "$_" -like '*STATUS=*' } | Select-Object -Last 1
            if ($lnTec) { Log ('Resultado final: ' + $lnTec) 'RESULT' }
        }
        Write-Host ''
        if ($rcElev -eq 0) {
            Write-Host '  ================================================' -ForegroundColor Green
            Write-Host '   INSTALACAO E ACESSO CONCLUIDOS!' -ForegroundColor Green
            Write-Host '   Se o painel nao abriu, clique no atalho' -ForegroundColor Gray
            Write-Host '   INVENTARIO TI na Area de Trabalho.' -ForegroundColor Gray
            Write-Host '  ================================================' -ForegroundColor Green
        } else {
            Write-Host '  ================================================' -ForegroundColor Red
            Write-Host "   INSTALACAO FALHOU (exit=$rcElev)." -ForegroundColor Red
            # Mostra o motivo real lido do resultado (o usuario nao precisa abrir arquivo)
            if (Test-Path -LiteralPath $resultadoPath) {
                $linhasRes = @(Get-Content -LiteralPath $resultadoPath -ErrorAction SilentlyContinue)
                # Prefere o campo legivel "Motivo : ..." do bloco de conclusao;
                # cai para a linha tecnica "... motivo=..." se ela nao existir.
                $linhaRes = $linhasRes | Where-Object { "$_" -match '^\s*Motivo\s*:' } | Select-Object -Last 1
                if (-not $linhaRes) { $linhaRes = $linhasRes | Where-Object { "$_" -like '*motivo=*' } | Select-Object -Last 1 }
                if ($linhaRes) {
                    $txtMotivo = ("$linhaRes" -replace '^.*?motivo\s*[:=]\s*', '')
                    Write-Host ('   Motivo: ' + $txtMotivo) -ForegroundColor Yellow
                }
            }
            Write-Host '   Veja instalar-resultado.txt e instalar.log nesta pasta.' -ForegroundColor Yellow
            Write-Host '  ================================================' -ForegroundColor Red
        }
        Write-Host ''
    } catch {
        $rcElev = 1
        Resultado 'ERRO' ('Elevacao recusada: ' + $_.Exception.Message)
        Log "Elevacao RECUSADA ou falhou: $($_.Exception.Message)" 'ERRO'
        Write-Host ''
        Write-Host '  A elevacao foi recusada (UAC) ou falhou.' -ForegroundColor Red
        Write-Host '  Execute como Administrador (botao direito).' -ForegroundColor Red
        Write-Host ''
    }
    # Codigo de saida reflete o resultado real (antes era sempre 0).
    Finalizar $(if ($rcElev -eq 0) { 0 } else { 1 })
}

Log "Administrador CONFIRMADO ($([Security.Principal.WindowsIdentity]::GetCurrent().Name))." 'OK'

# ---------------------------------------------------------------- passo 3
$bat = Join-Path $scriptDir 'instalar-tudo.bat'
if (-not (Test-Path -LiteralPath $bat)) {
    Resultado 'ERRO' ('instalar-tudo.bat ausente: ' + $bat)
    Log "instalar-tudo.bat NAO encontrado em: $bat" 'ERRO'
    Write-Host '  ERRO: instalar-tudo.bat nao encontrado ao lado deste arquivo.' -ForegroundColor Red
    Finalizar 1
}

Log 'Chamando instalar-tudo.bat /silent (pode levar ~60s baixando o MSI)...' 'INFO'
$batLog = Join-Path $env:TEMP 'zabbix-install.log'
if (Test-Path -LiteralPath $batLog) { Remove-Item -LiteralPath $batLog -Force -ErrorAction SilentlyContinue }

# -WindowStyle Hidden: nenhuma janela cmd/powershell pisca durante a instalacao.
$batOutFile = Join-Path $env:TEMP 'zabbix-bat-out.log'
$batErrFile = Join-Path $env:TEMP 'zabbix-bat-err.log'
foreach ($f in @($batOutFile, $batErrFile)) {
    if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
}
$proc = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', "`"$bat`" /silent") `
    -WindowStyle Hidden -Wait -PassThru `
    -RedirectStandardOutput $batOutFile -RedirectStandardError $batErrFile
$batExit = $proc.ExitCode
$batOut = @()
foreach ($f in @($batOutFile, $batErrFile)) {
    if (Test-Path -LiteralPath $f) { $batOut += @(Get-Content -LiteralPath $f -ErrorAction SilentlyContinue) }
}
foreach ($l in $batOut) { if ("$l".Trim()) { Log ('  bat> ' + "$l".Trim()) } }
Log "instalar-tudo.bat terminou (exit=$batExit)." $(if ($batExit -eq 0) { 'OK' } else { 'ERRO' })

# anexa o log proprio do bat (modo silent) para auditoria
$motivoFalha = 'sem detalhe nos logs'
if (Test-Path -LiteralPath $batLog) {
    $linhasBat = @(Get-Content -LiteralPath $batLog -ErrorAction SilentlyContinue)
    $linhasBat | ForEach-Object { Log ('  zblog> ' + $_) }
    $errosBat = @($linhasBat | Where-Object { $_ -match '\[ERRO\]' } | Select-Object -Last 2)
    if ($errosBat.Count -gt 0) { $motivoFalha = ($errosBat -join ' ; ') }
    elseif ($linhasBat.Count -gt 0) { $motivoFalha = ($linhasBat | Select-Object -Last 1) }
}
if (Test-Path -LiteralPath $batOutFile) {
    $outLinhas = @(Get-Content -LiteralPath $batOutFile -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() })
    if ($outLinhas.Count -gt 0 -and $batExit -ne 0) { $motivoFalha = $motivoFalha + ' ; stdout=' + ($outLinhas | Select-Object -Last 1) }
}
$msiLog = Join-Path $env:TEMP 'zabbix_msi.log'
if ($motivoFalha -match 'MSI' -and (Test-Path -LiteralPath $msiLog)) {
    $todasMsi = @(Get-Content -LiteralPath $msiLog -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() })
    $msiLinhas = @($todasMsi | Where-Object { $_ -match 'error|1603|1639|fail' } | Select-Object -Last 4)
    if ($msiLinhas.Count -eq 0) { $msiLinhas = @($todasMsi | Select-Object -Last 3) }
    if ($msiLinhas.Count -gt 0) { $motivoFalha = $motivoFalha + ' ; msi=' + ($msiLinhas -join ' ; ') }
}

# ---------------------------------------------------------------- passo 4
# Reutiliza o MESMO detect-server.ps1 do instalador (scan paralelo de toda a
# sub-rede na porta configurada). Antes havia uma faixa hardcoded 192.168.0.100-129
# duplicada aqui - nao cobria o servidor (ex.: .238) e o painel nao abria.
Log 'Descobrindo o servidor na rede (detect-server.ps1)...' 'INFO'
$server = $null
$det = Join-Path $scriptDir 'detect-server.ps1'
if (Test-Path -LiteralPath $det) {
    $serverIp = (& powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $det | Select-Object -First 1)
    if ($serverIp) { $serverIp = "$serverIp".Trim() }
    if ($serverIp -match '^\d{1,3}(\.\d{1,3}){3}$') { $server = "http://${serverIp}:${portaPainel}" }
}
if ($server) { Log "Servidor encontrado: $server" 'OK' }
else { Log "Servidor NAO encontrado (nenhum IP respondeu na porta $portaPainel)." 'AVISO' }

# ---------------------------------------------------------------- passo 5
if ($server) {
    $painel = "$server/acesso-automatico.html"
    Log "Abrindo painel: $painel" 'INFO'
    try { Start-Process $painel; Log 'Painel aberto no navegador.' 'OK' }
    catch { Log "Falha ao abrir navegador: $($_.Exception.Message)" 'ERRO' }
}

# ---------------------------------------------------------------- resumo
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
if ($batExit -ne 0) {
    Write-Host '   INSTALACAO FALHOU — motivo: ' + $motivoFalha -ForegroundColor Red
    Write-Host '   Veja instalar-resultado.txt e instalar.log nesta pasta.' -ForegroundColor Yellow
} elseif ($server) {
    Write-Host "   INSTALACAO E ACESSO CONCLUIDOS  |  Servidor: $server" -ForegroundColor Green
    Write-Host '   Zabbix:     http://' + ($server -replace 'http://','') + ':8081  (Admin / ' + $senhaZabbix + ')' -ForegroundColor Gray
    Write-Host '   Inventario: ' + $painel -ForegroundColor Gray
} else {
    Write-Host '   INSTALACAO executada, mas o servidor nao foi encontrado.' -ForegroundColor Yellow
    Write-Host "   Verifique se o servidor esta ligado (porta $portaPainel) e na mesma rede." -ForegroundColor Yellow
}
Write-Host '   Log completo: instalar.log (ao lado deste arquivo)' -ForegroundColor Gray
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host ''
# Pausa/read e saida: ver bloco final ($saida). Com -Elevado a janela original
# espera com -Wait e mostrara o resultado com o codigo REAL de saida.
$estadoFinal = if ($batExit -ne 0) { 'ERRO' } elseif (-not $server) { 'AVISO' } else { 'OK' }
$detalheFinal = 'batExit=' + $batExit + ' | servidor=' + $(if ($server) { $server } else { 'nao-encontrado' }) + ' | painel=' + $(if ($server) { 'aberto' } else { 'nao-aberto' }) + ' | motivo=' + $motivoFalha
Resultado $estadoFinal $detalheFinal

# Codigo de saida CORRETO em qualquer modo. Antes, no modo -Elevado, o script
# simplesmente caia no fim e retornava 0 - a janela original (esperando com
# -Wait) via exit=0 e mostrava "CONCLUIDOS" mesmo com batExit=1.
$saida = if ($estadoFinal -eq 'ERRO') { 1 } else { 0 }

# ---- LOG DE CONCLUSAO EM BLOCO DE NOTAS ----
# Escrito pela instancia que EXECUTOU (pode ser a elevada). O notepad so abre
# na janela original - ver logo abaixo.
$linhaTecnica = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] STATUS=' + $estadoFinal + ' | ' + $detalheFinal
$hostServidor = if ($server) { ($server -replace '^http://', '') } else { '' }
if ($estadoFinal -eq 'ERRO') {
    FecharResultado 'INSTALACAO FALHOU' @(
        ('Status   : FALHOU (exit ' + $saida + ')'),
        ('Servico  : ver instalar.log - a instalacao NAO foi concluida'),
        ('Servidor : ' + $(if ($server) { $server } else { 'nao encontrado' })),
        ('Motivo   : ' + $motivoFalha)
    ) 'Corrija o motivo acima e execute o instalador de novo. Se houver residuo de tentativas anteriores, rode DESINSTALAR-1-CLIQUE.vbs antes de reinstalar.' $linhaTecnica
} elseif ($estadoFinal -eq 'AVISO') {
    FecharResultado 'INSTALACAO CONCLUIDA (com aviso)' @(
        'Status   : CONCLUIDO',
        ('Servico  : Zabbix Agent 2 instalado'),
        ('Servidor : nao encontrado na porta ' + $portaPainel)
    ) 'Ligue o servidor 192.168.0.94 e reabra o painel pelo atalho INVENTARIO TI na Area de Trabalho.' $linhaTecnica
} else {
    FecharResultado 'INSTALACAO CONCLUIDA COM SUCESSO' @(
        'Status   : CONCLUIDO',
        ('Servidor : ' + $server),
        ('Painel   : ' + $painel),
        'Login    : admin / admin123',
        ('Zabbix   : http://' + $hostServidor + ':8081  (Admin / ' + $senhaZabbix + ')')
    ) 'Se o painel nao abriu, use o atalho INVENTARIO TI na Area de Trabalho.' $linhaTecnica
}

# Notepad de conclusao: UMA vez so, e apenas na janela ORIGINAL (nao elevada).
# A elevada roda oculta e sai direto - senao abririam duas janelas de bloco
# de notas (ou a elevada ficaria presa em Read-Host sem console visivel).
if (-not $Elevado) {
    $abrirFinal = $resultadoPath
    if (-not (Test-Path -LiteralPath $abrirFinal)) { $abrirFinal = $logPath }
    try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrirFinal + '"') -ErrorAction Stop } catch { }
    if (-not $Oculto) { Read-Host '  Pressione Enter para fechar' }
}
exit $saida
