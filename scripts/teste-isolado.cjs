'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const net = require('net');
const { spawn } = require('child_process');

const repo = path.join(__dirname, '..');
const resultados = [];
let falhas = 0;

function verificar(nome, condicao, detalhe) {
    resultados.push({ nome, ok: !!condicao, detalhe: detalhe || '' });
    if (!condicao) falhas++;
}

function portaLivre() {
    return new Promise(resolve => {
        const s = net.createServer();
        s.listen(0, '127.0.0.1', () => {
            const p = s.address().port;
            s.close(() => resolve(p));
        });
    });
}

function esperar(ms) { return new Promise(r => setTimeout(r, ms)); }

async function ateServidor(base) {
    for (let i = 0; i < 60; i++) {
        try {
            const r = await fetch(base + '/actuator/health');
            if (r.ok) return true;
        } catch (e) {}
        await esperar(250);
    }
    return false;
}

async function main() {
    const porta = await portaLivre();
    const base = 'http://127.0.0.1:' + porta;
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'inv-ti-iso-'));
    const ignores = /(^|[\\/])(\.git|node_modules)([\\/]|$)|(^|[\\/])(server\.log|server\.err\.log|df\.txt)$/;
    fs.cpSync(repo, tmp, { recursive: true, filter: src => !ignores.test(src) });
    fs.symlinkSync(path.join(repo, 'node_modules'), path.join(tmp, 'node_modules'), 'dir');
    const log = path.join(tmp, 'server.log');
    const env = Object.assign({}, process.env, { PORT: String(porta) });
    const child = spawn(process.execPath, ['server.cjs'], {
        cwd: tmp, env, stdio: ['ignore', fs.openSync(log, 'a'), fs.openSync(log, 'a')]
    });
    let cookie = '';
    try {
        verificar('servidor sobe em porta isolada', await ateServidor(base));
        const login = await fetch(base + '/api/auth/login', {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username: 'admin', senha: 'admin123' })
        });
        const setCookie = login.headers.get('set-cookie') || '';
        cookie = setCookie.split(';')[0];
        verificar('login admin/admin123', login.ok && !!cookie);

        const get = async p => {
            const r = await fetch(base + p, { headers: { Cookie: cookie } });
            const t = await r.text();
            let d; try { d = JSON.parse(t); } catch (e) { d = t; }
            return { status: r.status, data: d };
        };
        const send = async (p, method, body) => {
            const r = await fetch(base + p, {
                method, headers: { 'Content-Type': 'application/json', Cookie: cookie },
                body: body == null ? undefined : JSON.stringify(body)
            });
            const t = await r.text();
            let d; try { d = JSON.parse(t); } catch (e) { d = t; }
            return { status: r.status, data: d };
        };

        const dados0 = await get('/api/data');
        verificar('GET /api/data', dados0.status === 200 && Array.isArray(dados0.data.computadores));

        const g2 = await get('/api/computadores/2');
        verificar('GET /api/computadores/2', g2.status === 200 && g2.data.nomePc === 'TERM-COMPRAS10');

        const criado = await send('/api/computadores', 'POST', {
            nomePc: 'TESTE-ISO', numeroSerie: 'ISO-1', processador: 'CPU',
            memoriaRam: '8GB', armazenamento: '256GB', ipAddress: '192.168.0.240'
        });
        verificar('POST /api/computadores cria', criado.status === 201 && !!criado.data.id, JSON.stringify(criado.data).slice(0, 80));
        const idIso = criado.data.id;

        const gIso = await get('/api/computadores/' + idIso);
        verificar('GET do criado', gIso.status === 200 && gIso.data.nomePc === 'TESTE-ISO');

        const upd = await send('/api/computadores/' + idIso, 'PUT', { usuarioDesignado: 'TESTE' });
        verificar('PUT atualiza', upd.status === 200 && upd.data.usuarioDesignado === 'TESTE');

        const bulk = await send('/api/computadores/bulk-status', 'PATCH', { ids: [idIso], status: 'MANUTENCAO_PREVENTIVA' });
        verificar('PATCH bulk-status', bulk.status === 200 && bulk.data.atualizados === 1);

        const del = await send('/api/computadores/' + idIso, 'DELETE');
        const gDel = await get('/api/computadores/' + idIso);
        verificar('DELETE remove', del.status === 200 && gDel.status === 404);

        const reg1 = await send('/api/computadores/auto-registro', 'POST', {
            nomePc: 'PC-ISO-NOVO', ipAddress: '192.168.0.241', numeroSerie: 'N1'
        });
        verificar('auto-registro PC novo', reg1.status === 200 && reg1.data.criado === true);

        const reg2 = await send('/api/computadores/auto-registro', 'POST', {
            nomePc: 'PC-ISO-NOVO', ipAddress: '192.168.0.242', numeroSerie: 'N2'
        });
        verificar('auto-registro mesmo nome atualiza IP', reg2.status === 200 && reg2.data.criado === false && reg2.data.computador.ipAddress === '192.168.0.242');

        const reg3 = await send('/api/computadores/auto-registro', 'POST', {
            nomePc: 'PC-ISO-COLISAO', ipAddress: '192.168.0.108', numeroSerie: 'C1'
        });
        verificar('auto-registro nao sequestra IP usado', reg3.status === 200 && reg3.data.criado === true);

        const reg4 = await send('/api/computadores/auto-registro', 'POST', {
            nomePc: 'TERM-NOT-TI', ipAddress: '192.168.0.243', numeroSerie: 'R1'
        });
        verificar('reinstala PC inativo reativa', reg4.status === 200 && reg4.data.computador.ativo === true);

        const painel = await get('/api/monitor/painel');
        const nomes = (painel.data.linhas || []).map(l => l.nome);
        verificar('painel mostra PCs reais', nomes.includes('TERM-COMPRAS10') && nomes.includes('TERM-NOT-TI'), nomes.join(','));
        verificar('painel nao mostra TESTE-ISO excluido', !nomes.includes('TESTE-ISO'));
        verificar('KPIs mutuamente exclusivos', painel.data.resumo.acessiveis + painel.data.resumo.semResposta + painel.data.resumo.semDados <= painel.data.resumo.totalAlvos);

        const zstatus = await get('/api/zabbix/status');
        const zcfg = await get('/api/zabbix/config');
        verificar('Zabbix status/config', zstatus.status === 200 && zstatus.data.configurado && zcfg.status === 200 && zcfg.data.url.includes('127.0.0.1:8081'));

        // /zabbix-api exige SESSAO do painel (requireAuthApi): envia o cookie.
        const proxy = await fetch(base + '/zabbix-api', {
            method: 'POST', headers: { 'Content-Type': 'application/json-rpc', Cookie: cookie },
            body: JSON.stringify({ jsonrpc: '2.0', method: 'apiinfo.version', params: {}, id: 1 })
        });
        const pj = await proxy.json();
        verificar('proxy /zabbix-api local', proxy.ok && pj.result === '7.0.32');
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
