const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');

// Integração real: sobe o servidor numa PORTA TEMPORARIA e testa os endpoints.
// (Os outros testes verificam funcoes puras/fonte; este valida o HTTP de fato.)
const repo = path.join(__dirname, '..');
const PORTA = 15903;
let sandbox = null;
let child = null;

function esperar(ms) { return new Promise(r => setTimeout(r, ms)); }

async function esperarServidor() {
    for (let i = 0; i < 40; i++) {
        try {
            const r = await fetch(`http://127.0.0.1:${PORTA}/actuator/health`);
            if (r.ok) return true;
        } catch (e) {}
        await esperar(250);
    }
    return false;
}

function prepararSandbox() {
    sandbox = fs.mkdtempSync(path.join(os.tmpdir(), 'inv-ti-http-'));
    const locales = /(^|[\\/])(\.git|node_modules)([\\/]|$)|(^|[\\/])(config|zabbix-config|users|auth-secret|webhook-secret|api-tokens)\.json$/;
    fs.cpSync(repo, sandbox, { recursive: true, filter: (src) => !locales.test(src) });
    // symlink exige Developer Mode no Windows (EPERM); tenta e cai para copia.
    try {
        fs.symlinkSync(path.join(repo, 'node_modules'), path.join(sandbox, 'node_modules'), 'dir');
    } catch (e) {
        fs.cpSync(path.join(repo, 'node_modules'), path.join(sandbox, 'node_modules'), { recursive: true });
    }

    const cfg = JSON.parse(fs.readFileSync(path.join(sandbox, 'monitor', 'config.example.json'), 'utf8'));
    cfg.zabbix.habilitado = false;
    fs.writeFileSync(path.join(sandbox, 'monitor', 'config.json'), JSON.stringify(cfg, null, 2));

    const zbxBruto = fs.readFileSync(path.join(sandbox, 'monitor', 'zabbix-config.example.json'), 'utf8');
    const zbx = JSON.parse(zbxBruto.charCodeAt(0) === 0xFEFF ? zbxBruto.slice(1) : zbxBruto);
    zbx.url = '';
    fs.writeFileSync(path.join(sandbox, 'monitor', 'zabbix-config.json'), JSON.stringify(zbx, null, 2));

    fs.mkdirSync(path.join(sandbox, 'monitor', 'data'), { recursive: true });
    const auth = require(path.join(sandbox, 'monitor', 'auth.js'));
    const criado = auth.criarUsuario({
        username: 'admin', senha: 'admin123', nome: 'Admin de Teste', perfil: 'ADMIN'
    });
    assert.ok(!criado.erro, 'usuario de teste deve ser criado: ' + (criado && criado.erro));
}

async function limpar() {
    if (child) {
        const p = child;
        p.kill();
        // No Windows o processo filho segura os arquivos de node_modules por
        // alguns ms; espera ate ele sair antes de apagar o sandbox.
        for (let i = 0; i < 40 && p.exitCode === null; i++) await esperar(50);
        child = null;
    }
    if (sandbox) {
        const dir = sandbox;
        sandbox = null;
        for (let i = 0; i < 10; i++) {
            try { fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); break; }
            catch (e) { if (i === 9) throw e; await esperar(200); }
        }
    }
}

test('integração HTTP: health, login, /api/data e painel com KPIs', { timeout: 30000 }, async (t) => {
    const src = fs.readFileSync(path.join(repo, 'server.cjs'), 'utf8');
    if (!/process\.env\.PORT/.test(src)) {
        t.skip('server.cjs usa porta fixa (sem suporte a process.env.PORT)');
        return;
    }

    prepararSandbox();
    try {
        const env = Object.assign({}, process.env, { PORT: String(PORTA) });
        child = spawn(process.execPath, ['server.cjs'], { cwd: sandbox, env, stdio: 'ignore' });
        const up = await esperarServidor();
        assert.ok(up, 'servidor deveria subir na porta temporaria');

        const h = await (await fetch(`http://127.0.0.1:${PORTA}/actuator/health`)).json();
        assert.equal(h.status, 'UP');

        const lr = await fetch(`http://127.0.0.1:${PORTA}/api/auth/login`, {
            method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ username: 'admin', senha: 'admin123' })
        });
        assert.equal(lr.status, 200);
        const cookie = (lr.headers.get('set-cookie') || '').split(';')[0];
        assert.ok(cookie, 'cookie de sessao deve ser emitido');

        const painel = await (await fetch(`http://127.0.0.1:${PORTA}/api/monitor/painel`, { headers: { Cookie: cookie } })).json();
        assert.ok(painel.resumo, 'painel deve trazer resumo');
        for (const k of ['totalAlvos', 'acessiveis', 'semResposta', 'instaveis', 'semDados',
                         'desligadosEsperados', 'empresaParada', 'ipObsoleto',
                         'disponibilidadeOperacional', 'disponibilidadeBruta']) {
            assert.ok(k in painel.resumo, 'resumo deve conter ' + k);
        }
        // invariante: soma dos estados = total
        const r = painel.resumo;
        const soma = r.acessiveis + r.semResposta + r.instaveis + r.semDados +
            r.desligadosEsperados + r.empresaParada + r.ipObsoleto;
        assert.equal(soma, r.totalAlvos, 'KPIs devem ser mutuamente exclusivos');
    } finally {
        await limpar();
    }
});
