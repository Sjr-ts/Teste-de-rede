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

# ===========================================================================
#  JANELA DE PROGRESSO (o usuario pediu ver "Executando instalacao..." no cmd)
#  O processo de trabalho roda OCULTO (elevacao UAC nao permite herdar a
#  janela); entao ESTA janela (visivel) imprime em tempo real as novas linhas
#  dos logs que ele vai gravando. Sem isso o usuario ficava ~60s sem ver
#  nada acontecendo (baixando o MSI) e achava que travou.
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
# -Inicio: offset capturado ANTES de lancar o processo. Sem ele as primeiras
#   linhas escritas logo apos a elevacao se perdiam na exibicao (o Start-Process
#   -Verb RunAs so retorna apos o UAC, quando o elevado ja comecou a logar).
# -Registrar: ecoa as linhas no $logPath (instalar.log). Usado pelo processo de
#   trabalho OCULTO, para que a janela visivel - que esta fazendo tail do
#   instalar.log - mostre o progresso do .bat em tempo real.
# -LimiteSeg: rede de seguranca. Sem ela, um processo elevado pendurado deixaria
#   a janela visivel presa para SEMPRE (nao ha quem mate o loop). NAO mata o
#   processo - so para de esperar e avisa.
function Esperar-ComProgresso($proc, [string[]]$arquivos, [hashtable]$Inicio, [switch]$Registrar, [int]$LimiteSeg = 1800) {
    $pos = @{}
    foreach ($f in $arquivos) {
        if (-not $f) { continue }
        if ($Inicio -and $Inicio.ContainsKey($f)) { $pos[$f] = [int]$Inicio[$f] }
        else { $pos[$f] = (Ler-Linhas $f).Count }   # pula o que ja existia
    }
    $t0 = Get-Date
    while ($true) {
        foreach ($f in $arquivos) {
            if (-not $f) { continue }
            $linhas = Ler-Linhas $f
            for ($i = $pos[$f]; $i -lt $linhas.Count; $i++) {
                $t = "$($linhas[$i])".TrimEnd()
                if ($t.Trim()) {
                    Write-Host ('    ' + $t) -ForegroundColor DarkGray
                    if ($Registrar) { Log ('  bat> ' + $t) }
                }
            }
            $pos[$f] = $linhas.Count
        }
        $parou = $false
        try { $parou = [bool]$proc.HasExited } catch { $parou = $false }
        if ($parou) { break }
        if (((Get-Date) - $t0).TotalSeconds -gt $LimiteSeg) {
            Write-Host ''
            Write-Host ('  AVISO: espera de ' + $LimiteSeg + 's atingida - parando de esperar.') -ForegroundColor Yellow
            Write-Host '  O processo continua em segundo plano; acompanhe instalar.log.' -ForegroundColor Yellow
            Write-Host ''
            return -1
        }
        Start-Sleep -Milliseconds 400
    }
    # drena o que foi gravado entre a ultima leitura e a saida do processo
    foreach ($f in $arquivos) {
        if (-not $f) { continue }
        $linhas = Ler-Linhas $f
        for ($i = $pos[$f]; $i -lt $linhas.Count; $i++) {
            $t = "$($linhas[$i])".TrimEnd()
            if ($t.Trim()) {
                Write-Host ('    ' + $t) -ForegroundColor DarkGray
                if ($Registrar) { Log ('  bat> ' + $t) }
            }
        }
        $pos[$f] = $linhas.Count
    }
    # ExitCode so e valido apos HasExited; pode falhar se o handle nao foi herdado
    try { return $proc.ExitCode } catch { return 1 }
}

# "Pressione qualquer tecla para fechar..." - com protecao para janela sem
# console interativo (senao travaria para sempre).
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
# IMPORTANTE: so a janela VISIVEL (nao elevada) faz isso. O processo de
# trabalho ($Elevado) roda oculto: se ele tambem abrisse o notepad teriamos 2
# janelas, e se fosse para a pausa TRAVARIA (janela sem console visivel).
function Finalizar([int]$codigo) {
    if (-not $Elevado) {
        $abrir = $logPath
        if (Test-Path -LiteralPath $resultadoPath) { $abrir = $resultadoPath }
        try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrir + '"') -ErrorAction Stop } catch { }
        # $Oculto = lancado por script sem console: nao pausa (nao ha tecla
        # para esperar). Nos demais casos, o usuario pediu "pressione uma tecla".
        # O texto depende do codigo: dizer "CONCLUIDA" numa falha enganava.
        if (-not $Oculto) {
            if ($codigo -eq 0) { Pausar 'INSTALACAO CONCLUIDA - pressione qualquer tecla para fechar esta janela...' }
            else { Pausar 'INSTALACAO FINALIZADA COM ERRO - pressione qualquer tecla para fechar esta janela...' }
        }
    }
    exit $codigo
}

Log '=== INSTALADOR INVENTARIO TI ==='
Log "scriptDir = $scriptDir"
Log "usuario   = $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"

# ------------------------------------------------------ valida a copia da pasta
# Copia ANTIGA / ZIP baixado antes da correcao: instalar-tudo.bat em LF faz o
# CMD cortar cada comando ('et', 'f', 'title' -> 'itle', 'color' -> 'olor'...)
# e NADA roda, enquanto o proprio .bat ainda imprime "INSTALACAO CONCLUIDA!"
# no fim. Falha RAPIDO e com motivo, antes ate do UAC, para nao enganar.
$batCheck = Join-Path $scriptDir 'instalar-tudo.bat'
$copiaInvalida = $null
if (-not (Test-Path -LiteralPath $batCheck)) {
    $copiaInvalida = 'instalar-tudo.bat ausente nesta pasta'
} else {
    $bytesBat = [System.IO.File]::ReadAllBytes($batCheck)
    $lfSoltos = 0
    for ($i = 1; $i -lt $bytesBat.Length; $i++) {
        if ($bytesBat[$i] -eq 10 -and $bytesBat[$i - 1] -ne 13) { $lfSoltos++ }
    }
    if ($lfSoltos -gt 0) {
        $copiaInvalida = ('instalar-tudo.bat com ' + $lfSoltos + ' linha(s) LF sem CRLF - copia antiga/ invalida')
    }
}
if (-not $copiaInvalida) {
    foreach ($arquivoCheck in @('server-ip.txt', 'server-port.txt', 'detect-server.ps1', 'instalar-msi.ps1', 'gravar-config.ps1', 'registrar-pc.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $scriptDir $arquivoCheck))) { $copiaInvalida = $arquivoCheck + ' ausente nesta pasta'; break }
    }
}
if (-not $copiaInvalida) {
    $ipCheck = (Get-Content -LiteralPath (Join-Path $scriptDir 'server-ip.txt') -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($ipCheck) { $ipCheck = "$ipCheck".Trim() }
    if ($ipCheck -ne '192.168.0.94') {
        $copiaInvalida = 'server-ip.txt=' + $(if ($ipCheck) { $ipCheck } else { 'vazio' }) + ' (oficial: 192.168.0.94)'
    }
}
if (-not $copiaInvalida) {
    $portaCheck = (Get-Content -LiteralPath (Join-Path $scriptDir 'server-port.txt') -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($portaCheck) { $portaCheck = "$portaCheck".Trim() }
    if ($portaCheck -ne '4598') {
        $copiaInvalida = 'server-port.txt=' + $(if ($portaCheck) { $portaCheck } else { 'vazio' }) + ' (oficial: 4598)'
    }
}
if ($copiaInvalida) {
    $motivoCopia = $copiaInvalida + '. Apague esta pasta, baixe o main ATUAL do GitHub (ZIP ou git pull) e copie a pasta "execução bat" INTEIRA de novo. Servidor oficial: 192.168.0.94:4598.'
    $linhaTecnicaCopia = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] STATUS=ERRO | motivo=' + $motivoCopia
    Resultado 'ERRO' $motivoCopia
    Log $motivoCopia 'ERRO'
    FecharResultado 'INSTALACAO FALHOU' @(
        'Status   : FALHOU (copia antiga/incompleta)',
        ('Motivo   : ' + $copiaInvalida),
        'Servidor : 192.168.0.94:4598'
    ) 'Baixe o codigo ATUAL do main, copie a pasta "execução bat" inteira e rode de novo. Se houver residuo, rode DESINSTALAR-1-CLIQUE.vbs primeiro.' $linhaTecnicaCopia
    Write-Host ''
    Write-Host '  INSTALACAO FALHOU - copia antiga/incompleta da pasta.' -ForegroundColor Red
    Write-Host ('  ' + $copiaInvalida) -ForegroundColor Yellow
    Write-Host ''
    Finalizar 1
}

# ---------------------------------------------------------------- passo 1/2
if (-not (EhAdmin)) {
    Resultado 'AGUARDANDO' 'Aguardando elevacao UAC'
    Log 'Nao-admin detectado. Solicitando elevacao (UAC)...' 'AVISO'
    # -WindowStyle Hidden: o processo de trabalho NAO abre console. A janela
    # VISIVEL e esta - ela imprime o progresso em tempo real (ver abaixo).
    $argList = @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Elevado')
    # -Oculto vai junto: sem ele o processo oculto tentaria pausar no final e
    # travaria para sempre (nao ha tecla para esperar em janela sem console).
    if ($Oculto) { $argList += '-Oculto' }
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host '   INSTALACAO - Inventario TI' -ForegroundColor Cyan
    Write-Host '   Executando instalacao... o progresso aparece abaixo, nesta janela.' -ForegroundColor Cyan
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host '   Vai aparecer o UAC (controle de conta de usuario).' -ForegroundColor Yellow
    Write-Host '   Clique em SIM para continuar.' -ForegroundColor Yellow
    Write-Host '  ============================================================' -ForegroundColor Cyan
    Write-Host ''
    $rcElev = 1
    try {
        # SEM -Wait: o processo de trabalho roda OCULTO e esta janela (visivel)
        # imprime em tempo real as novas linhas do instalar.log. Com -Wait o
        # console ficaria MUDO ~60s (download do MSI) e parecia travado.
        # Offset capturado ANTES: o Start-Process -Verb RunAs so retorna apos o
        # UAC, entao o elevado ja pode ter escrito as primeiras linhas.
        $offsetLog = (Ler-Linhas $logPath).Count
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru
        $rcElev = Esperar-ComProgresso $p @($logPath) -Inicio @{ $logPath = $offsetLog }
        if ($rcElev -eq -1) {
            # Espera desistiu (limite atingido): deixa um resultado claro no
            # arquivo que o bloco de notas vai abrir, senao ele mostraria
            # apenas "AGUARDANDO" sem explicar nada.
            Resultado 'ERRO' ('Timeout: o processo elevado nao terminou em ' + '1800' + 's. Veja instalar.log.')
            $rcElev = 1
        }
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
Write-Host ''
Write-Host '  ---- Executando instalar-tudo.bat (progresso) ----' -ForegroundColor Cyan
# SEM -Wait: imprime o progresso do .bat em tempo real. No processo de
# trabalho oculto, -Registrar ecoa para o instalar.log, que e o que a janela
# visivel esta lendo (senao ela ficaria muda os ~60s do download do MSI).
$proc = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', "`"$bat`" /silent") `
    -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput $batOutFile -RedirectStandardError $batErrFile
$batExit = Esperar-ComProgresso $proc @($batLog, $batOutFile, $batErrFile) -Registrar:$Elevado
# REGRESSAO (log do PC 09/12): "instalar-tudo.bat terminou (exit=)" - o
# ExitCode chegou VAZIO e o resumo perdia o codigo real. Captura defensiva:
# tenta o ExitCode direto no processo e, se ainda assim falhar, -1 (erro).
if ($null -eq $batExit -or "$batExit" -eq '') {
    $batExit = -1
    try { if ($proc.HasExited) { $batExit = $proc.ExitCode } } catch { }
    if ($null -eq $batExit -or "$batExit" -eq '') { $batExit = -1 }
}
Write-Host '  ---- fim do instalar-tudo.bat ----' -ForegroundColor Cyan
Write-Host ''
$batOut = @()
foreach ($f in @($batOutFile, $batErrFile)) {
    if (Test-Path -LiteralPath $f) { $batOut += @(Get-Content -LiteralPath $f -ErrorAction SilentlyContinue) }
}
# Linhas JA apareceram na janela (Esperar-ComProgresso) e, no processo
# elevado, ja foram registradas (-Registrar). Re-gravar duplicaria tudo no
# instalar.log. Sem -Registrar (janela nao elevada), registra aqui.
if (-not $Elevado) {
    foreach ($l in $batOut) { if ("$l".Trim()) { Log ('  bat> ' + "$l".Trim()) } }
}
Log "instalar-tudo.bat terminou (exit=$batExit)." $(if ($batExit -eq 0) { 'OK' } else { 'ERRO' })

# anexa o log proprio do bat (modo silent) para auditoria
$motivoFalha = 'sem detalhe nos logs'
if (Test-Path -LiteralPath $batLog) {
    $linhasBat = @(Get-Content -LiteralPath $batLog -ErrorAction SilentlyContinue)
    if (-not $Elevado -and $linhasBat.Count -gt 0) { $linhasBat | ForEach-Object { Log ('  zblog> ' + $_) } }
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
    $msiLinhas = @($todasMsi | Where-Object { $_ -match '(?i)return value 3|actual error code|fatal error|being used by another|error|1603|1639|fail' } | Select-Object -Last 4)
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

# --------------------------------------------- verificacao REAL do cadastro
# O .bat avisa em log quando registrar-pc.ps1 falha, mas ainda sai 0. Sem
# esta checagem o painel poderia dizer "CONCLUIDO" com o PC AUSENTE (foi o
# que aconteceu no PC de teste: nenhum registro chegou ao servidor).
$cadastroConfirmado = $false
$cadastroErro = ''
if ($server) {
    try {
        $sess = $null
        $cred = @{ username = 'admin'; senha = 'admin123' } | ConvertTo-Json -Compress
        $null = Invoke-WebRequest -SessionVariable sess -Uri ($server + '/api/auth/login') -Method Post -ContentType 'application/json' -Body $cred -TimeoutSec 10
        $dadosPainel = Invoke-RestMethod -WebSession $sess -Uri ($server + '/api/data') -TimeoutSec 15
        $cadastroConfirmado = @($dadosPainel.computadores | Where-Object { "$($_.nomePc)" -eq $env:COMPUTERNAME }).Count -gt 0
    } catch {
        $cadastroErro = $_.Exception.Message
    }
    if ($cadastroConfirmado) { Log "Cadastro CONFIRMADO no painel: $env:COMPUTERNAME" 'OK' }
    else {
        $motivoCad = 'PC ' + $env:COMPUTERNAME + ' NAO cadastrado no painel'
        if ($cadastroErro) { $motivoCad += ' (' + $cadastroErro + ')' }
        $motivoCad += ' - veja %TEMP%\zabbix-registro-pc.log e %TEMP%\zabbix-install.log'
        $motivoFalha = if ($motivoFalha -eq 'sem detalhe nos logs') { $motivoCad } else { $motivoFalha + ' ; ' + $motivoCad }
        Log $motivoCad 'ERRO'
    }
}

# ---------------------------------------------------------------- resumo
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
if ($batExit -ne 0 -or ($server -and -not $cadastroConfirmado)) {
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
$estadoFinal = if ($batExit -ne 0) { 'ERRO' } elseif (-not $server) { 'AVISO' } elseif (-not $cadastroConfirmado) { 'ERRO' } else { 'OK' }
$detalheFinal = 'batExit=' + $batExit + ' | servidor=' + $(if ($server) { $server } else { 'nao-encontrado' }) + ' | painel=' + $(if ($server) { 'aberto' } else { 'nao-aberto' }) + ' | cadastro=' + $(if ($cadastroConfirmado) { 'ok' } else { 'ausente' }) + ' | motivo=' + $motivoFalha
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
        ('Cadastro : ' + $(if ($cadastroConfirmado) { 'ok' } else { 'AUSENTE - o PC NAO aparece no painel' })),
        ('Servico  : ver instalar.log - quando batExit=0 o agente pode estar ativo, mas a instalacao NAO foi concluida'),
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
        ('Cadastro : CONFIRMADO no painel (' + $env:COMPUTERNAME + ')'),
        ('Servidor : ' + $server),
        ('Painel   : ' + $painel),
        'Login    : admin / admin123',
        ('Zabbix   : http://' + $hostServidor + ':8081  (Admin / ' + $senhaZabbix + ')')
    ) 'Se o painel nao abriu, use o atalho INVENTARIO TI na Area de Trabalho.' $linhaTecnica
}

# Notepad de conclusao + "pressione qualquer tecla": UMA vez so, e apenas na
# janela VISIVEL (nao elevada). O processo de trabalho ($Elevado) roda oculto
# e sai direto - senao abririam duas janelas de bloco de notas e a janela
# oculta ficaria presa esperando uma tecla que nunca chega.
if (-not $Elevado) {
    $abrirFinal = $resultadoPath
    if (-not (Test-Path -LiteralPath $abrirFinal)) { $abrirFinal = $logPath }
    try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $abrirFinal + '"') -ErrorAction Stop } catch { }
    if (-not $Oculto) { Pausar 'Pressione qualquer tecla para fechar esta janela...' }
}
exit $saida
