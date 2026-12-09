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

function Esperar-InstallerLivre([int]$timeoutSeg = 45) {
    $inicio = Get-Date
    while ($true) {
        $ocupado = @(Get-Process -Name 'msiexec' -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })
        if ($ocupado.Count -eq 0) { return $true }
        if (((Get-Date) - $inicio).TotalSeconds -ge $timeoutSeg) { return $false }
        Log ("Aguardando Windows Installer ficar livre (" + $ocupado.Count + " msiexec em execucao)...")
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

function Obter-ProductCode {
    $chaves = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($chave in $chaves) {
        foreach ($item in (Get-ChildItem -LiteralPath $chave -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue
            if ($p -and $p.DisplayName -like 'Zabbix Agent 2*') {
                # PSChildName e estavel no Windows PowerShell 5.1;
                # Split-Path -LiteralPath + -Leaf era AmbiguousParameterSet
                # no 5.1 (erro real visto no PC de teste).
                return $item.PSChildName
            }
        }
    }
    return $null
}

function Executar-Msi([string[]]$argms, [string]$rotulo) {
    $logLocal = if ($LogPath) { Join-Path (Split-Path -Parent $LogPath) 'zabbix_msi.log' } else { Join-Path $env:TEMP 'zabbix_msi.log' }
    # IMPORTANTE: Start-Process -ArgumentList NAO adiciona aspas. O caminho do
    # MSI costuma ter espaco ("execução bat") e o TEMP do usuario tambem pode
    # ter ("C:\Users\John Doe\..."). Sem aspas o msiexec recebe linha quebrada
    # e retorna 1639/1603. Por isso os caminhos sao citados manualmente.
    $argList = @('/i', ('"' + $MsiPath + '"')) + $argms + @('/qn', '/norestart', '/l*v', ('"' + $logLocal + '"'))
    Log ("MSI " + $rotulo + ": msiexec " + ($argList -join ' '))
    $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $argList -Wait -PassThru -WindowStyle Hidden
    $rc = $p.ExitCode
    Log ("MSI " + $rotulo + " retornou " + $rc)
    return $rc
}

# ---- 1) Garante que nao ha outra instalacao em andamento ----
if (-not (Esperar-InstallerLivre 45)) {
    Log 'ERRO: Windows Installer ocupado apos 45s (outra instalacao em andamento).'
    exit 1618
}

# ---- 2) Remove residuo do produto anterior (evita 1603) ----
$guid = Obter-ProductCode
if ($guid) {
    Log ("Produto anterior encontrado: " + $guid + ". Desinstalando...")
    if (-not (Esperar-InstallerLivre 30)) {
        Log 'ERRO: Installer ocupado antes do /x.'
        exit 1618
    }
    $rxLog = '"' + (Join-Path $env:TEMP 'zabbix_msi.log') + '"'
    $rx = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $guid, '/qn', '/norestart', '/l*v', $rxLog) -Wait -PassThru -WindowStyle Hidden
    Log ("msiexec /x retornou " + $rx.ExitCode)
    Start-Sleep -Seconds 2
}
Parar-Agente

# ---- 3) Instala com retry para 1618 (outra instalacao em andamento) ----
$tentativas = @()
if ($Server) {
    $tentativas += @{ Rotulo = 'com SERVER'; Args = @('SERVER=' + $Server) }
}
$tentativas += @{ Rotulo = 'sem SERVER'; Args = @() }

$ultimoRc = 1
foreach ($t in $tentativas) {
    for ($n = 1; $n -le 3; $n++) {
        if (-not (Esperar-InstallerLivre 30)) {
            Log ('Installer ocupado na tentativa ' + $n + ' (' + $t.Rotulo + '). Aguardando 10s...')
            Start-Sleep -Seconds 10
            if (-not (Esperar-InstallerLivre 30)) {
                $ultimoRc = 1618
                continue
            }
        }
        # Entre tentativas, limpa de novo se a anterior falhou
        if ($n -gt 1) { Parar-Agente; Start-Sleep -Seconds 3 }

        # Defesa extra: garante ESCALAR, mesmo que outra funcao venha a
        # imprimir no pipeline no futuro (array quebraria `-eq 0`).
        $rc = @(Executar-Msi $t.Args ($t.Rotulo + ' tentativa ' + $n)) | Select-Object -Last 1
        $ultimoRc = $rc
        if ($rc -eq 0 -or $rc -eq 3010) {
            Log 'MSI instalado com sucesso.'
            exit 0
        }
        if ($rc -eq 1618) {
            Log '1618: outra instalacao em andamento. Aguardando 15s...'
            Start-Sleep -Seconds 15
            continue
        }
        # Outro erro (1603 etc): limpa e tenta de novo / proxima variante
        Log ('Falha ' + $rc + ' em ' + $t.Rotulo + '. Limpando residuo...')
        Parar-Agente
        Start-Sleep -Seconds 3
    }
}

Log ('ERRO: MSI falhou apos todas as tentativas. Ultimo codigo: ' + $ultimoRc)
exit $(if ($ultimoRc) { $ultimoRc } else { 1603 })
