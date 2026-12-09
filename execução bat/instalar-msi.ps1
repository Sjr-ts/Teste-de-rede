# Instala Zabbix Agent 2 via MSI com espera do Windows Installer + retry.
# Causa dos erros 1618 (outra instalacao em andamento) e 1603 (residuo):
# o msiexec era chamado logo apos uma tentativa falha, com o Installer ocupado.
param(
    [Parameter(Mandatory = $true)][string]$MsiPath,
    [string]$Server = '',
    [string]$LogPath = '',
    [string]$ConfDir = 'C:\Program Files\Zabbix Agent 2'
)

$ErrorActionPreference = 'Continue'

function Log([string]$msg) {
    $linha = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    if ($LogPath) { try { Add-Content -LiteralPath $LogPath -Value $linha -Encoding UTF8 } catch { } }
    # CRITICO: Write-Output polui o VALOR DE RETORNO das funcoes. Executar-Msi
    # devolvia @('[log]...','[log]... retornou 0',0) em vez de so 0, e
    # `if ($rc -eq 0)` dava FALSE: msiexec retornava 0 mas o script dizia
    # "Falha ... 0 em com SERVER" e APAGAVA a instalacao recem-feita. O mesmo
    # acontecia em Esperar-InstallerLivre (array de logs = true). Write-Host
    # escreve no console (o .bat/INSTALAR.ps1 captura) SEM entrar no pipeline.
    Write-Host $linha
}

# ---- Deteccao REAL de instalacao em andamento ------------------------------
# REGRESSAO REAL (log do PC VERONICA 09/12/2026): Get-Process -Name msiexec
# contava o hospede do servico Windows Installer (msiexec -Embedding), que
# nasce apos QUALQUER MSI e fica de residuo. O log mostrou "1 msiexec em
# execucao" por 5 MINUTOS: 6 tentativas esperando ~70s cada e NENHUMA chegou
# a chamar o msiexec de verdade (o instalador nunca rodou o MSI). Agora so
# contam processos com linha de comando de instalacao REAL (/i /x /f
# /uninstall /update); o hospede e ignorado.
function Installer-Real-Ocupado {
    try {
        $procs = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='msiexec.exe'" -ErrorAction Stop)
        foreach ($p in $procs) {
            $cl = "$($p.CommandLine)"
            if ($cl -match '(?i)(^|[\s"=])(/i|/x|/f|/uninstall|/update)([\s"]|$)') { return $true }
        }
        return $false
    } catch {
        # Sem WMI: mutex canonico do Windows Installer (existe so com transacao ativa)
        try {
            $m = [System.Threading.Mutex]::TryOpenExisting('Global\_MSIExecute')
            if ($m) { $m.Dispose(); return $true }
        } catch { }
        return $false
    }
}

function Esperar-InstallerLivre([int]$timeoutSeg = 15) {
    $inicio = Get-Date
    $ultimoLog = Get-Date
    while ($true) {
        if (-not (Installer-Real-Ocupado)) { return $true }
        $parado = ((Get-Date) - $inicio).TotalSeconds
        if ($parado -ge $timeoutSeg) { return $false }
        # Log a cada 5s (antes: a cada 2s - enfiava centenas de linhas no log
        # e o usuario via o instalador "travado" repetindo a mesma frase).
        if (((Get-Date) - $ultimoLog).TotalSeconds -ge 5) {
            Log ('Aguardando OUTRA instalacao do Windows Installer terminar (' + [int]$parado + 's de ' + $timeoutSeg + 's)...')
            $ultimoLog = Get-Date
        }
        Start-Sleep -Seconds 2
    }
}

function Parar-Agente {
    try { Stop-Service -Name 'Zabbix Agent 2' -Force -ErrorAction SilentlyContinue } catch { }
    try { & net.exe stop 'Zabbix Agent 2' 2>$null | Out-Null } catch { }
    try { & taskkill.exe /F /IM zabbix_agent2.exe 2>$null | Out-Null } catch { }
    Start-Sleep -Seconds 2
    try { & sc.exe delete 'Zabbix Agent 2' 2>$null | Out-Null } catch { }
    Start-Sleep -Seconds 1
    if ($ConfDir -and (Test-Path -LiteralPath $ConfDir)) {
        try { Remove-Item -LiteralPath $ConfDir -Recurse -Force -ErrorAction Stop; Log ("Removido: " + $ConfDir) } catch {
            Log ("AVISO: nao foi possivel remover " + $ConfDir + ": " + $_.Exception.Message)
        }
    }
}

# Varre TODOS os produtos Zabbix (COM WindowsInstaller + registro). A busca
# antiga so via 'Zabbix Agent 2*' no DisplayName perdia residuo com nome
# alterado/instalacao parcial - a causa classica do 1603 em instalacao repetida.
function Obter-Produtos-Zabbix {
    $lista = @()
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        foreach ($cod in $installer.Products) {
            $nome = ''
            try { $nome = "$($installer.ProductInfo($cod, 'ProductName'))" } catch { }
            if ($nome -match '(?i)zabbix') { $lista += ,@{ Codigo = "$cod"; Nome = $nome } }
        }
    } catch { }
    $chaves = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($chave in $chaves) {
        foreach ($item in (Get-ChildItem -LiteralPath $chave -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue
            if ($p -and "$($p.DisplayName)" -match '(?i)zabbix') {
                # PSChildName e estavel no Windows PowerShell 5.1;
                # Split-Path -LiteralPath + -Leaf era AmbiguousParameterSet
                # no 5.1 (erro real visto no PC de teste).
                $cod = $item.PSChildName
                $jaTem = $false
                foreach ($e in $lista) { if ($e.Codigo -eq $cod) { $jaTem = $true } }
                if (-not $jaTem) { $lista += ,@{ Codigo = $cod; Nome = "$($p.DisplayName)" } }
            }
        }
    }
    return $lista
}

function Obter-ProductCode {
    $produtos = @(Obter-Produtos-Zabbix)
    if ($produtos.Count -gt 0) { return $produtos[0].Codigo }
    return $null
}

function Executar-Msi([string[]]$argms, [string]$rotulo, [int]$limiteSeg = 300) {
    $logLocal = if ($LogPath) { Join-Path (Split-Path -Parent $LogPath) 'zabbix_msi.log' } else { Join-Path $env:TEMP 'zabbix_msi.log' }
    # IMPORTANTE: Start-Process -ArgumentList NAO adiciona aspas. O caminho do
    # MSI costuma ter espaco ("execução bat") e o TEMP do usuario tambem pode
    # ter ("C:\Users\John Doe\..."). Sem aspas o msiexec recebe linha quebrada
    # e retorna 1639/1603. Por isso os caminhos sao citados manualmente.
    $argList = @('/i', ('"' + $MsiPath + '"')) + $argms + @('/qn', '/norestart', '/l*v', ('"' + $logLocal + '"'))
    Log ("MSI " + $rotulo + ": msiexec " + ($argList -join ' '))
    # SEM -Wait: um msiexec pendurado (transacao morta apos 1603) travaria o
    # instalador INTEIRO para sempre. Espera com limite e mata a arvore.
    $p = $null
    try {
        $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $argList -PassThru -WindowStyle Hidden
    } catch {
        Log ("MSI " + $rotulo + " nao conseguiu iniciar o msiexec: " + $_.Exception.Message)
        return 1603
    }
    if (-not $p.WaitForExit($limiteSeg * 1000)) {
        try { & taskkill.exe /PID $p.Id /T /F 2>$null | Out-Null } catch { }
        Log ("MSI " + $rotulo + " TRAVOU apos " + $limiteSeg + "s - msiexec morto.")
        return 1624
    }
    $rc = $p.ExitCode
    Log ("MSI " + $rotulo + " retornou " + $rc)
    return $rc
}

# Cria a infraestrutura de rollback do Windows Installer + reinicia o servico
# + re-registra o msiexec. Caso REAL capturado (PC VERONICA 09/12/2026): com
# erro 1402 no log verbose, a chave
# HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Rollback\Scripts
# NAO existe (system error 2 = nao encontrado); sem ela todo MSI falha com
# 1603 - inclusive o do Zabbix. O doc oficial (Windows Installer Error
# Messages 1402: "Could not open key: [2]. System error [3].") nao prescreve
# recuperacao; o remedio padrao da comunidade Microsoft e recriar a chave,
# reiniciar msiserver e re-registrar msiexec. Requer admin (ja elevado).
function Reparar-WindowsInstaller {
    Log 'Reparando Windows Installer (erro 1402 Rollback\Scripts): chave + servico + registro...'
    $base = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Rollback\Scripts'
    try {
        if (-not (Test-Path -LiteralPath $base)) {
            New-Item -Path $base -Force -ErrorAction Stop | Out-Null
            Log 'Criada chave ausente: HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Rollback\Scripts'
        }
    } catch { Log ('AVISO: nao consegui criar a chave Rollback\Scripts: ' + $_.Exception.Message) }

    # SYSTEM (msiserver roda como LocalSystem) + Administrators com FullControl
    try {
        $acl = Get-Acl -LiteralPath $base -ErrorAction Stop
        $inh = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit
        $prop = [System.Security.AccessControl.PropagationFlags]::None
        $tipo = [System.Security.AccessControl.AccessControlType]::Allow
        $dirs = [System.Security.AccessControl.RegistryRights]::FullControl
        foreach ($sid in @('S-1-5-18', 'S-1-5-32-544')) {
            $sidObj = New-Object System.Security.Principal.SecurityIdentifier $sid
            $regra = New-Object System.Security.AccessControl.RegistryAccessRule($sidObj, $dirs, $inh, $prop, $tipo)
            $acl.SetAccessRule($regra)
        }
        Set-Acl -LiteralPath $base -AclObject $acl -ErrorAction Stop
    } catch { Log ('AVISO: nao consegui ajustar permissoes da chave: ' + $_.Exception.Message) }

    try {
        Stop-Service -Name msiserver -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        Start-Service -Name msiserver -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    } catch { }
    try { & msiexec.exe /regserver 2>$null | Out-Null } catch { }
}

# Remove residuo: desinstala QUALQUER produto Zabbix (COM + registro) e para
# servico/processo/diretorio do agente. Chamado antes da 1a tentativa e apos
# cada falha (1603 = resido de instalacao anterior e a causa classica).
function Remover-Residuo {
    $produtos = @(Obter-Produtos-Zabbix)
    foreach ($pr in $produtos) {
        Log ('Residuo: desinstalando "' + $pr.Nome + '" (' + $pr.Codigo + ')...')
        if (-not (Esperar-InstallerLivre 10)) {
            Log 'AVISO: Installer ocupado - pulando o /x por agora.'
            break
        }
        $rxLog = '"' + (Join-Path $env:TEMP 'zabbix_msi.log') + '"'
        try {
            $rx = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $pr.Codigo, '/qn', '/norestart', '/l*v', $rxLog) -PassThru -WindowStyle Hidden
            if (-not $rx.WaitForExit(120000)) {
                try { & taskkill.exe /PID $rx.Id /T /F 2>$null | Out-Null } catch { }
                Log 'AVISO: msiexec /x travou apos 120s - morto.'
            } else {
                Log ("msiexec /x retornou " + $rx.ExitCode)
            }
        } catch { Log ('AVISO: msiexec /x falhou: ' + $_.Exception.Message) }
        Start-Sleep -Seconds 1
    }
    Parar-Agente
}

# Remove log de motivo de execucao anterior (evita motivo STALE no .bat)
$motivoPath = Join-Path $env:TEMP 'zabbix-msi-motivo.txt'
if (Test-Path -LiteralPath $motivoPath) { Remove-Item -LiteralPath $motivoPath -Force -ErrorAction SilentlyContinue }

# ---- 1) Espera CURTA por instalacao REAL em andamento ----
# Teto de 15s. Antes eram 45s + 6x(30s+10s+30s) = ate ~7 MINUTOS travados
# num loop que contava o hospede msiexec -Embedding (que NUNCA termina).
if (-not (Esperar-InstallerLivre 15)) {
    Log 'ERRO: OUTRA instalacao do Windows Installer esta em andamento (1618).'
    exit 1618
}

# ---- 2) Remove residuo do produto anterior (evita 1603) ----
Remover-Residuo
# Chave interna do Installer ausente (erro 1402 + Rollback\Scripts no log)?
if (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Rollback\Scripts')) {
    Reparar-WindowsInstaller
}

# ---- 3) Instala com retry para 1618 (outra instalacao em andamento) ----
$tentativas = @()
if ($Server) {
    $tentativas += @{ Rotulo = 'com SERVER'; Args = @('SERVER=' + $Server) }
}
$tentativas += @{ Rotulo = 'sem SERVER'; Args = @() }

$ultimoRc = 1
$saiuCedo = $false
foreach ($t in $tentativas) {
    for ($n = 1; $n -le 3; $n++) {
        if (-not (Esperar-InstallerLivre 15)) {
            Log ('Installer ocupado por OUTRA instalacao (tentativa ' + $n + ' ' + $t.Rotulo + '). Abortando rapido (1618).')
            $ultimoRc = 1618
            $saiuCedo = $true
            break
        }
        $rc = @(Executar-Msi $t.Args ($t.Rotulo + ' tentativa ' + $n)) | Select-Object -Last 1
        $ultimoRc = $rc
        if ($rc -eq 0 -or $rc -eq 3010) {
            Log 'MSI instalado com sucesso.'
            exit 0
        }
        if ($rc -eq 1618) {
            Log '1618: outra instalacao em andamento. Aguardando 10s...'
            Start-Sleep -Seconds 10
            continue
        }
        if ($rc -eq 1624) {
            Log 'MSI travou e foi morto - nao vou repetir agora.'
            $saiuCedo = $true
            break
        }
        # Outro erro (1603 etc): repara o Windows Installer (caso real:
        # erro 1402 em Rollback\Scripts), limpa residuo (produto + servico +
        # diretorio) e tenta de novo / proxima variante.
        Log ('Falha ' + $rc + ' em ' + $t.Rotulo + '. Limpando residuo...')
        if ($rc -eq 1603) { Reparar-WindowsInstaller }
        Remover-Residuo
        Start-Sleep -Seconds 2
    }
    if ($saiuCedo) { break }
}

Log ('ERRO: MSI falhou apos todas as tentativas. Ultimo codigo: ' + $ultimoRc)

# ---- Motivo TECNICO do 1603/1618, lido do log verbose do proprio MSI ----
# Sem isto o usuario so ve "Codigo 1603" (erro generico) e o suporte teria
# que pedir %TEMP%\zabbix_msi.log em TODA visita. O .bat imprime este arquivo
# no log (linha "[ERRO] Motivo tecnico do MSI:") e o INSTALAR.ps1 repete no
# resumo final.
try {
    $msiLogLocal = if ($LogPath) { Join-Path (Split-Path -Parent $LogPath) 'zabbix_msi.log' } else { Join-Path $env:TEMP 'zabbix_msi.log' }
    if (Test-Path -LiteralPath $msiLogLocal) {
        $todas = @(Get-Content -LiteralPath $msiLogLocal -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() })
        $alvo = @($todas | Where-Object { $_ -match '(?i)return value 3|actual error code|fatal error|Note: 1: |being used by another|access denied|1603|1618|1639' })
        $pick = if ($alvo.Count -gt 0) { @($alvo | Select-Object -Last 3) } else { @($todas | Select-Object -Last 2) }
        $motivoTxt = ($pick -join '; ')
        # Seguranca CMD: o .bat imprime cada linha via "call :log" e o :log faz
        # echo %~1 SEM aspas - &, |, <, >, ^ ou % dentro da mensagem virariam
        # pipe/comando/variavel no cmd. O conteudo do log do MSI e sanitizado
        # aqui, antes de virar arquivo.
        $motivoTxt = $motivoTxt -replace '[|&<>^%]', '-'
        if ($motivoTxt.Length -gt 400) { $motivoTxt = $motivoTxt.Substring($motivoTxt.Length - 400) }
        if ($motivoTxt) {
            # ANSI (codepage do Windows) para o cmd conseguir ler com for /f.
            try {
                [System.IO.File]::WriteAllText($motivoPath, $motivoTxt, [System.Text.Encoding]::GetEncoding(1252))
            } catch {
                try { Set-Content -LiteralPath $motivoPath -Value $motivoTxt -Encoding Ascii } catch { }
            }
            Log ('Motivo tecnico do MSI: ' + $motivoTxt)
        }
    }
} catch { }

exit $(if ($ultimoRc) { $ultimoRc } else { 1603 })
