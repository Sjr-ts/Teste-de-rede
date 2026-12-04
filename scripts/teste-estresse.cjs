'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const net = require('net');
const { spawn } = require('child_process');

const repo = path.join(__dirname, '..');
const TOTAL = 120;
const LOTE = 20;
const resultados = [];
let falhas = 0;

function verificar(nome, ok, detalhe) {
    resultados.push({ nome, ok: !!ok, detalhe: detalhe || '' });
    if (!ok) falhas++;
}
function esperar(ms) { return new Promise(r => setTimeout(r, ms)); }
function portaLivre() {
    return new Promise(resolve => {
        const s = net.createServer();
        s.listen(0, '127.0.0.1', () => {
            const p = s.address().port;
            s.close(() => resolve(p));
        });
    });
}
async function ateServidor(base) {
    for (let i = 0; i < 80; i++) {
        try { const r = await fetch(base + '/actuator/health'); if (r.ok) return true; } catch (e) {}
        await esperar(250);
    }
    return false;
}

async function main() {
    const porta = await portaLivre();
    const base = 'http://127.0.0.1:' + porta;
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'inv-ti-est-'));
    const ignores = /(^|[\\/])(\.git|node_modules)([\\/]|$)|(^|[\\/])(server\.log|server\.err\.log|df\.txt)$/;
    fs.cpSync(repo, tmp, { recursive: true, filter: src => !ignores.test(src) });
    fs.symlinkSync(path.join(repo, 'node_modules'), path.join(tmp, 'node_modules'), 'dir');
    const log = path.join(tmp, 'server.log');
    const child = spawn(process.execPath, ['server.cjs'], {
        cwd: tmp,
        env: Object.assign({}, process.env, { PORT: String(porta) }),
        stdio: ['ignore', fs.openSync(log, 'a'), fs.openSync(log, 'a')]
    });
    let cookie = '';
    try {
        verificar('servidor sobe', await ateServidor(base));
        const login = await fetch(base + '/api/auth/login', {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username: 'admin', senha: 'admin123' })
        });
        cookie = (login.headers.get('set-cookie') || '').split(';')[0];
        verificar('login', login.ok && !!cookie);

        const json = async (p, opts) => {
            const r = await fetch(base + p, Object.assign({ headers: { 'Content-Type': 'application/json', Cookie: cookie } }, opts));
            const t = await r.text();
            let d; try { d = JSON.parse(t); } catch (e) { d = t; }
            return { status: r.status, data: d };
        };
        const registrar = n => json('/api/computadores/auto-registro', {
            method: 'POST',
            body: JSON.stringify({
                nomePc: 'PC-EST-' + String(n).padStart(3, '0'),
                ipAddress: '192.168.1.' + (10 + n),
                numeroSerie: 'SN-EST-' + n,
                modeloMarca: 'Modelo Teste',
                processador: 'CPU Teste',
                memoriaRam: '8 GB',
                armazenamento: '256 GB',
                departamento: 'TI'
            })
        });

        const inicio = Date.now();
        for (let i = 1; i <= TOTAL; i += LOTE) {
            const lote = [];
            for (let n = i; n < Math.min(i + LOTE, TOTAL + 1); n++) lote.push(registrar(n));
            const res = await Promise.all(lote);
            verificar('lote ' + i + '-' + Math.min(i + LOTE - 1, TOTAL), res.every(r => r.status === 200 && r.data.criado === true));
        }
        const duracao = Date.now() - inicio;

        const dados = await json('/api/data');
        const pcs = dados.data.computadores || [];
        const nomes = pcs.map(c => c.nomePc);
        const ips = pcs.map(c => c.ipAddress);
        verificar('total de PCs', pcs.length === TOTAL + 2, 'recebido=' + pcs.length);
        verificar('IDs unicos', new Set(pcs.map(c => c.id)).size === pcs.length);
        verificar('nomes unicos', new Set(nomes).size === nomes.length);
        verificar('IPs unicos', new Set(ips).size === ips.length);
        verificar('tempo de cadastro', duracao < 120000, duracao + 'ms');

        const p1 = await json('/api/computadores/paginado?page=0&size=10');
        const p100 = await json('/api/computadores/paginado?page=0&size=100');
        verificar('paginacao 10', p1.status === 200 && p1.data.content.length === 10 && p1.data.total === TOTAL + 2);
        verificar('paginacao 100', p100.status === 200 && p100.data.content.length === 100);
        verificar('totalPages', p100.data.totalPages === Math.ceil((TOTAL + 2) / 100));

        const ruim1 = await json('/api/computadores/auto-registro', { method: 'POST', body: JSON.stringify({ nomePc: '' }) });
        const ruim2 = await json('/api/computadores/auto-registro', { method: 'POST', body: JSON.stringify({ ipAddress: '192.168.1.1' }) });
        verificar('rejeita nome vazio', ruim1.status === 400);
        verificar('rejeita IP sem nome', ruim2.status === 400);

        const dup = await registrar(1);
        verificar('nome repetido nao cria duplicata', dup.status === 200 && dup.data.criado === false);

        const alvo = pcs.find(c => c.nomePc === 'PC-EST-050');
        const upds = [];
        for (let k = 0; k < 10; k++) {
            upds.push(json('/api/computadores/' + alvo.id, {
                method: 'PUT', body: JSON.stringify({ ipAddress: '192.168.1.' + (200 + k) })
            }));
        }
        await Promise.all(upds);
        const final = await json('/api/computadores/' + alvo.id);
        verificar('concorrencia sem corromper', final.status === 200 && /^192\.168\.1\.(20\d)$/.test(final.data.ipAddress), final.data.ipAddress);

        const painel = await json('/api/monitor/painel');
        const nomesPainel = new Set((painel.data.linhas || []).map(l => l.nome));
        const inativos = pcs.filter(c => c.ativo === false).map(c => c.nomePc);
        const esperados = pcs.filter(c => c.ativo !== false).map(c => c.nomePc);
        verificar('painel após carga', painel.status === 200 && painel.data.resumo.totalAlvos === esperados.length, 'total=' + painel.data.resumo.totalAlvos + ' esperado=' + esperados.length);
        verificar('inativos fora do painel', inativos.every(n => !nomesPainel.has(n)), inativos.join(','));
        verificar('todos ativos no painel', esperados.every(n => nomesPainel.has(n)));

        const health = await json('/actuator/health');
        verificar('saude após carga', health.status === 200 && health.data.status === 'UP');

        const arquivo = JSON.parse(fs.readFileSync(path.join(tmp, 'data.json'), 'utf8'));
        verificar('data.json valido', arquivo.computadores.length === TOTAL + 2 && typeof arquivo._rev === 'number');
        verificar('logs de auditoria', arquivo.logs.length >= TOTAL);
    } finally {
        child.kill();
        await esperar(500);
        fs.rmSync(tmp, { recursive: true, force: true });
    }
}

main().then(() => {
    for (const r of resultados) {
        console.log((r.ok ? 'PASS ' : 'FALHA ') + r.nome + (r.detalhe ? ' | ' + r.detalhe : ''));
    }
    console.log('TOTAL: ' + resultados.length + ' | PASS: ' + (resultados.length - falhas) + ' | FALHAS: ' + falhas);
    process.exit(falhas ? 1 : 0);
}).catch(e => { console.error('ERRO:', e.message); process.exit(1); });
