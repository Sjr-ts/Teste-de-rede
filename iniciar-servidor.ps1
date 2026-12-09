# =============================================================================
# Iniciar/Reiniciar o servidor do Inventario TI (porta configuravel; padrao 4598)
#
# Uso:  powershell -ExecutionPolicy Bypass -File iniciar-servidor.ps1
#
# POR QUE REDIRECIONA A SAIDA PARA ARQUIVO (nao para o console):
#   Se o node roda dentro de uma janela de console com QuickEdit ativado
#   (padrao do Windows), uma simples selecao de texto nessa janela faz o
#   console parar de consumir a saida. Quando o buffer enche, o WriteFile do
#   node BLOQUEIA e o event loop inteiro congela -> o painel fica em
#   carregamento infinito para sempre. Foi exatamente o que aconteceu em
#   25/11/2026 (node com 0,42s de CPU em 4,5 horas, aceitando conexao mas
#   nunca respondendo). Gravando em ARQUIVO o WriteFile nunca bloqueia.
# =============================================================================
$dir = $PSScriptRoot
if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$log = Join-Path $dir "server.log"
$err = Join-Path $dir "server.err.log"
$lg = Join-Path $dir "iniciar-servidor.log"

function Log([string]$msg) {
    $linha = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    try { Add-Content -LiteralPath $lg -Value $linha -Encoding UTF8 } catch { }
    Write-Host $linha
}

Log '=== iniciar-servidor ==='

$porta = 4598
if ($env:PORT -and "$env:PORT".Trim() -match '^\d{1,5}$') { $porta = [int]("$env:PORT".Trim()) }
$pf = Join-Path $dir 'server-port.txt'
if (Test-Path -LiteralPath $pf) {
    $pv = (Get-Content -LiteralPath $pf -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($pv -and "$pv".Trim() -match '^\d{1,5}$') { $porta = [int]("$pv".Trim()) }
}

$antigos = Get-NetTCPConnection -LocalPort $porta -State Listen -ErrorAction SilentlyContinue |
           Select-Object -ExpandProperty OwningProcess -Unique
foreach ($p in $antigos) {
    Log "Encerrando processo antigo PID $p na porta $porta..."
    Stop-Process -Id $p -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 1

$env:PORT = "$porta"
Start-Process -FilePath "node" `
    -ArgumentList "server.cjs" `
    -WorkingDirectory $dir `
    -WindowStyle Hidden `
    -RedirectStandardOutput $log `
    -RedirectStandardError $err

Start-Sleep -Seconds 3

try {
    $h = Invoke-RestMethod -Uri "http://127.0.0.1:$porta/actuator/health" -TimeoutSec 8
    Log "SERVIDOR OK -> http://127.0.0.1:$porta  (status: $($h.status))"
} catch {
    Log "Falha ao responder. Veja server.err.log"
    try { Get-Content $err -Tail 20 | ForEach-Object { Log ('  err> ' + $_) } } catch { }
}
