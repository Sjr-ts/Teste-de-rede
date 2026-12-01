'use strict';
/**
 * hostmetrics.js — metricas REAIS da maquina local (onde o servidor roda).
 * Fontes: Node (os) para CPU/RAM/uptime/rede; PowerShell/WMI para disco.
 * Nao inventa valores: se nao conseguir medir, retorna indisponivel.
 */
const os = require('os');
const fs = require('fs');
const { exec, execFile, execFileSync } = require('child_process');
const tempoReal = require('./tempo-real');

// Categorias de contador de CPU, em ordem de preferencia.
// 'Processor Information\% Processor Utility' e o contador que o GERENCIADOR
// DE TAREFAS usa em CPUs hibridas (i7-1255U P+E): '% Processor Time' le
// systematicamente mais baixo nesse tipo de CPU (medido: painel 28-54% x
// Task Manager 34-84%). Diagnosticado em 04/11/2026.
const CONTADORES_CPU = [
    ['Processor Information', '% Processor Utility'],
    ['Processor', '% Processor Time']
];

function montarScriptCpu(categoria, contador, msAmostra) {
    // execFile (sem shell): o caractere '%' de '% Processor Time' nao pode ser
    // interpretado pelo cmd.exe (bug antigo: falhava e caia no fallback).
    return [
        "$pc = New-Object System.Diagnostics.PerformanceCounter('" + categoria + "','" + contador + "','_Total');",
        "$pc.NextValue() | Out-Null;",
        "Start-Sleep -Milliseconds " + msAmostra + ";",
        "$v = $pc.NextValue();",
        "Write-Output $v;"
    ].join(' ');
}

function lerContadorCpu(indice, msAmostra, resolve) {
    if (indice >= CONTADORES_CPU.length) return resolve(null);
    const [categoria, contador] = CONTADORES_CPU[indice];
    execFile('powershell', ['-NoProfile', '-Command', montarScriptCpu(categoria, contador, msAmostra)],
        { timeout: 8000, windowsHide: true }, (err, stdout) => {
            if (!err) {
                const raw = (stdout || '').trim().replace(',', '.');
                const val = parseFloat(raw);
                if (!isNaN(val)) return resolve(Math.round(Math.min(100, Math.max(0, val)) * 10) / 10);
            }
            // Categoria indisponivel nesta maquina -> tenta a proxima
            lerContadorCpu(indice + 1, msAmostra, resolve);
        });
}

function cpuPorNucleo() {
    const cpus = os.cpus();
    const agora = cpus.map(c => {
        const t = c.times;
        const total = t.user + t.nice + t.sys + t.idle + t.irq;
        return { total, idle: t.idle };
    });
    const uso = [];
    if (_cpuAnterior && _cpuAnterior.length === agora.length) {
        for (let i = 0; i < agora.length; i++) {
            const dt = agora[i].total - _cpuAnterior[i].total;
            const di = agora[i].idle - _cpuAnterior[i].idle;
            uso.push(dt > 0 ? Math.round(((dt - di) / dt) * 1000) / 10 : 0);
        }
    }
    _cpuAnterior = agora;
    return uso;
}

function cpuUsoPct() {
    return new Promise((resolve) => {
        // 1) Amostrador persistente (1 amostra/s, contador do Task Manager)
        const s = tempoReal.obter();
        if (s.cpu != null && s.cpuIdadeMs != null && s.cpuIdadeMs < 3000) {
            return resolve(s.cpu);
        }
        // 2) Contador direto (chained: utility -> time) com 1s de amostra
        lerContadorCpu(0, 1000, (val) => {
            if (val != null) return resolve(val);
            resolve(cpuUsoPctFallback());
        });
    });
}

/** Coleta APENAS a CPU (rapido) — para endpoint de tempo real. */
function coletarCpuApenas() {
    return new Promise((resolve) => {
        // 1) Amostrador persistente: resposta instantanea (sem spawn de PS)
        const s = tempoReal.obter();
        if (s.cpu != null && s.cpuIdadeMs != null && s.cpuIdadeMs < 3000) {
            return resolve(s.cpu);
        }
        // 2) Contador direto com 800ms de amostra
        lerContadorCpu(0, 800, (val) => resolve(val));
    });
}

// Fallback usando os.cpus() (delta entre amostras)
let _cpuAnterior = null;
function cpuUsoPctFallback() {
    const cpus = os.cpus();
    const agora = cpus.map(c => {
        const t = c.times;
        const total = t.user + t.nice + t.sys + t.idle + t.irq;
        return { total, idle: t.idle };
    });
    let resultado = null;
    if (_cpuAnterior && _cpuAnterior.length === agora.length) {
        const uso = [];
        for (let i = 0; i < agora.length; i++) {
            const dt = agora[i].total - _cpuAnterior[i].total;
            const di = agora[i].idle - _cpuAnterior[i].idle;
            uso.push(dt > 0 ? Math.round(((dt - di) / dt) * 1000) / 10 : 0);
        }
        const media = uso.reduce((a, b) => a + b, 0) / uso.length;
        resultado = Math.round(media * 10) / 10;
    }
    _cpuAnterior = agora;
    return resultado;
}

function memoria() {
    const total = os.totalmem();
    const livre = os.freemem();
    const usado = total - livre;
    return {
        totalGb: Math.round((total / 1073741824) * 100) / 100,
        usadoGb: Math.round((usado / 1073741824) * 100) / 100,
        livreGb: Math.round((livre / 1073741824) * 100) / 100,
        usoPct: Math.round((usado / total) * 1000) / 10
    };
}

/** Disco via WMI/PowerShell. Cache de 30s para sucesso e de 15s para FALHA:
 *  disco muda devagar e isto evita spawn de PS a cada coleta — inclusive
 *  repeticoes de coletas que falharam (anti-tempestade de processos). */
let _discoCache = { ts: 0, dados: null };
let _discoFalhaTs = 0;
function disco() {
    if (_discoCache.dados && (Date.now() - _discoCache.ts) < 30000) {
        return Promise.resolve(_discoCache.dados);
    }
    if (!_discoCache.dados && _discoFalhaTs && (Date.now() - _discoFalhaTs) < 15000) {
        return Promise.resolve({ indisponivel: 'Falha recente ao consultar discos (nova tentativa em ate 15s).' });
    }
    if (process.platform !== 'win32') {
        try {
            const st = fs.statfsSync('/');
            const total = st.blocks * st.bsize;
            const livre = st.bavail * st.bsize;
            const usado = total - livre;
            const gb = n => Math.round(n / 1073741824 * 100) / 100;
            const dados = { discos: [{
                letra: '/',
                totalGb: gb(total),
                usadoGb: gb(usado),
                livreGb: gb(livre),
                usoPct: Math.round(usado / total * 1000) / 10
            }] };
            _discoCache = { ts: Date.now(), dados };
            return Promise.resolve(dados);
        } catch (e) {
            return Promise.resolve({ indisponivel: 'statfs indisponivel nesta plataforma.' });
        }
    }
    return new Promise((resolve) => {
        const cmd = 'powershell -NoProfile -Command "Get-CimInstance Win32_LogicalDisk -Filter \\"DriveType=3\\" | Select-Object DeviceID,@{n=\'TotalGB\';e={[math]::Round($_.Size/1GB,2)}},@{n=\'FreeGB\';e={[math]::Round($_.FreeSpace/1GB,2)}},@{n=\'UsedGB\';e={[math]::Round(($_.Size-$_.FreeSpace)/1GB,2)}},@{n=\'UsagePct\';e={[math]::Round(($_.Size-$_.FreeSpace)/$_.Size*100,1)}} | ConvertTo-Json"';
        exec(cmd, { timeout: 10000, windowsHide: true }, (err, stdout) => {
            if (err) { _discoFalhaTs = Date.now(); return resolve({ indisponivel: 'Falha ao consultar discos (WMI/PowerShell).' }); }
            try {
                let raw = stdout.trim();
                if (raw.charCodeAt(0) === 0xFEFF) raw = raw.slice(1);
                let d = JSON.parse(raw);
                if (!Array.isArray(d)) d = [d];
                const dados = { discos: d.map(x => ({
                    letra: x.DeviceID,
                    totalGb: x.TotalGB,
                    usadoGb: x.UsedGB,
                    livreGb: x.FreeGB,
                    usoPct: x.UsagePct
                })) };
                _discoCache = { ts: Date.now(), dados };
                resolve(dados);
            } catch (e) {
                _discoFalhaTs = Date.now();
                resolve({ indisponivel: 'Saida do PowerShell ilegivel para disco.' });
            }
        });
    });
}

function nomeGpuLinux() {
    if (_gpuNomeCache) return _gpuNomeCache;
    try {
        const out = execFileSync('lspci', [], { encoding: 'utf8', timeout: 3000 });
        const linha = out.split('\n').find(l => /vga|3d|display/i.test(l));
        const m = linha && /^\d{2}:\d{2}\.\d\s+(\S.*)$/.exec(linha);
        const texto = m && m[1];
        const nome = texto && texto.split(': ').pop().trim();
        if (nome) { _gpuNomeCache = nome; return nome; }
    } catch (e) {}
    return null;
}

/** GPU: primeiro o amostrador persistente (ja em loop); senao nvidia-smi / Get-Counter. */
let _gpuNomeCache = null; // nome resolvido 1x via WMI (evita WMI a cada coleta)
function gpu() {
    return new Promise((resolve) => {
        // 1) Amostrador persistente: ja coleta GPU a cada 2s, sem custo de spawn
        const s = tempoReal.obter();
        if (s.gpu != null && s.gpuIdadeMs != null && s.gpuIdadeMs < 6000) {
            const fonte = s.gpuFonte === 'nvidia' ? 'nvidia-smi' : 'performance-counter';
            const base = { fonte, gpus: [{ nome: _gpuNomeCache || 'GPU local', usoPct: s.gpu }], amostraMs: s.gpuIdadeMs };
            if (_gpuNomeCache) return resolve(base);
            return resolverNomeGpu().then(nome => {
                base.gpus[0].nome = nome || 'GPU local';
                resolve(base);
            });
        }

        // 2) nvidia-smi (NVIDIA)
        exec('nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits', { timeout: 8000, windowsHide: true }, (errNv, outNv) => {
            if (!errNv && outNv && outNv.trim()) {
                const linhas = outNv.trim().split('\n');
                const gpus = linhas.map(l => {
                    const p = l.split(',').map(x => x.trim());
                    return { nome: p[0], usoPct: parseFloat(p[1]), memoriaUsadaMb: parseFloat(p[2]), memoriaTotalMb: parseFloat(p[3]), temperaturaC: parseFloat(p[4]) };
                });
                return resolve({ fonte: 'nvidia-smi', gpus });
            }
            if (process.platform !== 'win32') {
                const nome = nomeGpuLinux();
                return resolve(nome
                    ? { fonte: 'sem-contador', gpus: [{ nome, usoPct: null, observacao: 'GPU sem contador de uso disponivel' }] }
                    : { indisponivel: 'GPU sem contador de uso e sem nome identificavel.' });
            }
            // 2) Get-Counter com amostragem melhorada (3 amostras, media)
            // Para GPU integrada (Intel Iris Xe), usa contador dedicado
            const cmd = [
                '$ErrorActionPreference = "SilentlyContinue"',
                '$samples = @()',
                'for ($i = 0; $i -lt 3; $i++) {',
                '  $c = Get-Counter "\\GPU Engine(*)\\Utilization Percentage" -ErrorAction SilentlyContinue',
                '  if ($c) {',
                '    $total = ($c.CounterSamples | Where-Object { $_.CookedValue -gt 0 } | Measure-Object -Property CookedValue -Sum).Sum',
                '    if ($total -gt 0) { $samples += [math]::Round($total, 1) }',
                '  }',
                '  if ($i -lt 2) { Start-Sleep -Milliseconds 300 }',
                '}',
                'if ($samples.Count -gt 0) {',
                '  $avg = ($samples | Measure-Object -Average).Average',
                '  Write-Output ([math]::Round($avg, 1))',
                '} else {',
                '  Write-Output "0"',
                '}'
            ].join('\n');
            execFile('powershell', ['-NoProfile', '-Command', cmd], { timeout: 10000, windowsHide: true }, (err2, out2) => {
                if (err2) return resolve({ indisponivel: 'Sem nvidia-smi e sem contador GPU (WMI/Performance Counter).' });
                const val = parseFloat((out2 || '').trim());
                if (isNaN(val)) return resolve({ indisponivel: 'Contador GPU sem dados (GPU ociosa ou driver sem contador).' });
                // Nome da GPU via WMI (cacheado — resolvido 1x)
                exec('powershell -NoProfile -Command "(Get-CimInstance Win32_VideoController | Select-Object -First 1).Name"', { timeout: 8000, windowsHide: true }, (err3, out3) => {
                    const nome = (out3 || '').trim() || 'GPU desconhecida';
                    _gpuNomeCache = nome;
                    resolve({ fonte: 'performance-counter', gpus: [{ nome, usoPct: Math.min(100, val) }] });
                });
            });
        });
    });
}

/** Resolve o nome da GPU via WMI (1x; depois fica em cache). */
function resolverNomeGpu() {
    if (_gpuNomeCache) return Promise.resolve(_gpuNomeCache);
    return new Promise((resolve) => {
        exec('powershell -NoProfile -Command "(Get-CimInstance Win32_VideoController | Select-Object -First 1).Name"', { timeout: 8000, windowsHide: true }, (err, out) => {
            const nome = (!err && (out || '').trim()) || null;
            if (nome) _gpuNomeCache = nome;
            resolve(nome);
        });
    });
}

/** Estado do uptime com deteccao REAL de reinicio (uptime diminuiu = reiniciou). */
function uptimeEstado(estadoAnterior) {
    const uptimeSeg = Math.floor(os.uptime());
    const bootTime = new Date(Date.now() - uptimeSeg * 1000).toISOString();
    const reiniciado = estadoAnterior && typeof estadoAnterior.uptimeSeg === 'number'
        ? uptimeSeg < estadoAnterior.uptimeSeg
        : false;
    const horas = Math.floor(uptimeSeg / 3600);
    const minutos = Math.floor((uptimeSeg % 3600) / 60);
    return {
        uptimeSeg,
        uptimeHumano: horas + 'h ' + minutos + 'm',
        bootTime,
        reiniciadoDesdeUltimaColeta: reiniciado,
        deltaUptimeSeg: estadoAnterior && typeof estadoAnterior.uptimeSeg === 'number'
            ? uptimeSeg - estadoAnterior.uptimeSeg
            : null
    };
}

function rede() {
    const ifaces = os.networkInterfaces();
    const placas = [];
    for (const [nome, addrs] of Object.entries(ifaces)) {
        for (const a of (addrs || [])) {
            if ((a.family === 'IPv4' || a.family === 4) && !a.internal) {
                const virtual = /vEthernet|WSL|Hyper-V|VPN|TAP|TUN|Loopback/i.test(nome);
                placas.push({ nome, ip: a.address, mac: a.mac, virtual });
            }
        }
    }
    placas.sort((a, b) => (a.virtual ? 1 : 0) - (b.virtual ? 1 : 0));
    return placas;
}

function infoBase() {
    return {
        hostname: os.hostname(),
        plataforma: os.platform(),
        arquitetura: os.arch(),
        release: os.release(),
        node: process.version,
        cargaMedia: os.loadavg().map(x => Math.round(x * 100) / 100)
    };
}

/** Coleta completa. CPU/GPU vem do amostrador persistente quando fresco;
 *  senao coleta sob demanda (PowerShell). Retorna tambem a FONTE real de cada
 *  metrica para o painel rotular honestamente. */
async function coletar(estadoAnterior) {
    const ant = estadoAnterior || {};
    const t0 = Date.now();
    const s = tempoReal.obter();
    const cpuFresca = s.cpu != null && s.cpuIdadeMs != null && s.cpuIdadeMs < 3000;

    const cpuPct = cpuFresca ? s.cpu : await cpuUsoPct();
    const mem = memoria();
    const up = uptimeEstado(ant.uptime);
    const [discos, gpuInfo] = await Promise.all([disco(), gpu()]);
    return {
        quando: new Date().toISOString(),
        hostname: os.hostname(),
        info: infoBase(),
        cpu: cpuPct != null
            ? {
                usoPct: cpuPct,
                fonte: cpuFresca ? s.cpuFonte : 'contador-direto',
                amostraMs: cpuFresca ? s.cpuIdadeMs : null,
                nucleos: os.cpus().length,
                modelo: (os.cpus()[0] && os.cpus()[0].model || '').trim()
            }
            : { indisponivel: 'Primeira amostra ainda sem delta de tempo — disponivel na proxima coleta.', nucleos: os.cpus().length, modelo: (os.cpus()[0] && os.cpus()[0].model || '').trim() },
        gpu: gpuInfo,
        memoria: mem,
        disco: discos,
        uptime: up,
        rede: rede(),
        _coletaMs: Date.now() - t0,
        // snapshot para comparacao no proximo ciclo
        _snapshot: { uptime: { uptimeSeg: up.uptimeSeg }, cpuPct }
    };
}

/** Nome da GPU cacheado (ou null se ainda nao resolvido). */
function gpuNome() {
    return _gpuNomeCache;
}

module.exports = { coletar, rede, infoBase, memoria, coletarCpuApenas, gpuNome, resolverNomeGpu };
