const test = require('node:test');
const assert = require('node:assert/strict');
const zb = require('../monitor/zabbix-bridge');
const fs = require('fs');
const path = require('path');

const AGORA = 1800000000000; // epoch ms fixo p/ testes deterministicos
const AGORA_SEG = AGORA / 1000;
const FIVE_MIN = 300000;

// ---------------------------------------------------------------------------
// 1) Regressao do bug REAL: item calculado "mente" o lastclock
// ---------------------------------------------------------------------------
// Caso observado no PC 192.168.0.108 (TERM-COMPRAS10):
//  - vm.memory.util e CALCULADO:
//      params = "last(//vm.memory.size[used]) / last(//vm.memory.size[total]) * 100"
//    O Zabbix o reavalia a cada 1s e renova o lastclock SOZINHO, mesmo com o
//    agente morto ha dias (os masters vm.memory.size[*] estavam de 03/12).
//  - system.cpu.util / system.uptime / GPU / disco estavam com lastclock de
//    4 dias atras (ultimo contato do agente).
//  - O painel usava o MAX global de lastclock: o relogio "fresco" do item
//    calculado contaminava as demais metricas e o painel exibia
//    "0% (Zabbix)", "0.0% usado (Zabbix)", "0d 0h (Zabbix)" como se fossem
//    dados reais, e "73.4% (Zabbix)" de RAM como se fosse ao vivo.
//
// Com o frescor POR METRICA, nada disso pode ser aplicado.
test('regressao: agente morto + item calculado fresco NAO libera CPU/disco/uptime', () => {
    const mz = {
        cpu: 0,
        gpu: 0,
        ram: { usadoPct: 73.4, disponivelPct: 26.6 },
        disco: [{ nome: 'c:', livrePct: 100, usadoPct: 0 }],
        uptime: 0,
        // relogios POR METRICA: so itens do agente (type 0/7) marcam.
        // cpu/gpu/uptime = item type 7 com lastclock 0 (nunca reportou agora).
        // ram/disco = itens calculado/dependente -> SEM relogio proprio.
        _relogios: {
            cpu: 0,
            gpu: 0,
            uptime: 0
        },
        // max global SO de itens do agente: null porque agente nao reporta
        _lastclock: null
    };

    assert.equal(zb.metricaFresca(mz, 'cpu', AGORA, FIVE_MIN), false,
        'CPU com lastclock 0 nao pode ser exibida');
    assert.equal(zb.metricaFresca(mz, 'gpu', AGORA, FIVE_MIN), false,
        'GPU com lastclock 0 nao pode ser exibida');
    assert.equal(zb.metricaFresca(mz, 'uptime', AGORA, FIVE_MIN), false,
        'uptime com lastclock 0 nao pode ser exibido');
    // ram/disco nao tem relogio proprio -> herdam do max so-de-agente (null)
    assert.equal(zb.metricaFresca(mz, 'ram', AGORA, FIVE_MIN), false,
        'RAM sem coleta do agente nao pode ser exibida');
    assert.equal(zb.metricaFresca(mz, 'disco', AGORA, FIVE_MIN), false,
        'disco sem coleta do agente nao pode ser exibido');
});

test('regressao: ram calculada fresca NAO mascara CPU velha (o antigo bug)', () => {
    // O cenario exato do bug: vm.memory.util renovando a cada 1s (calculado)
    // enquanto CPU esta ha 4 dias. Antes o MAX global liberava as DUAS.
    const mz = {
        cpu: 0,
        ram: { usadoPct: 73.4, disponivelPct: 26.6 },
        // ram NAO tem relogio proprio (item type 15 calculado nao marca)
        _relogios: { cpu: AGORA_SEG - (4 * 86400) }, // 4 dias atras
        _lastclock: null                              // agente morto
    };
    assert.equal(zb.metricaFresca(mz, 'cpu', AGORA, FIVE_MIN), false,
        'CPU de 4 dias nunca pode ser exibida, por mais fresca que a RAM pareca');
    assert.equal(zb.metricaFresca(mz, 'ram', AGORA, FIVE_MIN), false,
        'RAM sem coleta do agente tambem nao');
});

// ---------------------------------------------------------------------------
// 2) Host SAUDAVEL: agente reportando, tudo liberado
// ---------------------------------------------------------------------------
test('host saudavel: metricas do agente frescas sao liberadas', () => {
    const mz = {
        cpu: 42.5,
        gpu: 12,
        ram: { usadoPct: 61.2, disponivelPct: 38.8 },
        disco: [{ nome: 'c:', livrePct: 40, usadoPct: 60 }],
        uptime: 864000,
        _relogios: {
            cpu: AGORA_SEG - 1,
            gpu: AGORA_SEG - 2,
            uptime: AGORA_SEG - 3
            // ram/disco: sem relogio proprio -> herdam do _lastclock (agente)
        },
        _lastclock: AGORA_SEG - 1
    };
    for (const nome of ['cpu', 'gpu', 'uptime', 'ram', 'disco']) {
        assert.equal(zb.metricaFresca(mz, nome, AGORA, FIVE_MIN), true,
            'metrica saudavel "' + nome + '" deveria ser liberada');
    }
});

test('metrica propria VELHA nao e salva pelo relogio de outra metrica', () => {
    // CPU velha mas RAM fresca (relogio proprio da RAM) — antes o MAX global
    // liberava a CPU; agora cada metrica responde por si.
    const mz = {
        cpu: 99,
        _relogios: {
            cpu: AGORA_SEG - 3600,     // 1h atras -> velha
            ram: AGORA_SEG - 1         // fresca
        },
        _lastclock: AGORA_SEG - 1      // max global fresco (o antigo bug)
    };
    assert.equal(zb.metricaFresca(mz, 'cpu', AGORA, FIVE_MIN), false,
        'CPU velha nao pode ser liberada pelo relogio fresco da RAM');
    assert.equal(zb.metricaFresca(mz, 'ram', AGORA, FIVE_MIN), true);
});

test('janela de 5 minutos: 4min59s passa, 5min01s falha', () => {
    const base = { _relogios: {}, _lastclock: null };
    assert.equal(zb.metricaFresca({ ...base, _relogios: { cpu: AGORA_SEG - 299 } }, 'cpu', AGORA, FIVE_MIN), true);
    assert.equal(zb.metricaFresca({ ...base, _relogios: { cpu: AGORA_SEG - 301 } }, 'cpu', AGORA, FIVE_MIN), false);
});

// ---------------------------------------------------------------------------
// 3) Entradas invalidas/ausentes nunca liberam dado
// ---------------------------------------------------------------------------
test('entradas invalidas retornam false (nunca exibe dado falso)', () => {
    assert.equal(zb.metricaFresca(null, 'cpu', AGORA, FIVE_MIN), false);
    assert.equal(zb.metricaFresca({}, 'cpu', AGORA, FIVE_MIN), false, 'sem relogios e sem lastclock');
    assert.equal(zb.metricaFresca({ _relogios: {}, _lastclock: null }, 'cpu', AGORA, FIVE_MIN), false);
    assert.equal(zb.metricaFresca({ _relogios: { cpu: 'abc' } }, 'cpu', AGORA, FIVE_MIN), false, 'lastclock nao numerico');
    assert.equal(zb.metricaFresca({ _lastclock: 'lixo' }, 'cpu', AGORA, FIVE_MIN), false);
    assert.equal(zb.metricaFresca({ _lastclock: 0 }, 'cpu', AGORA, FIVE_MIN), false, 'lastclock 0 = nunca reportou');
});

test('compatibilidade: payload ANTIGO sem _relogios usa o max global', () => {
    const antigo = { cpu: 50, _lastclock: AGORA_SEG - 10 };
    assert.equal(zb.metricaFresca(antigo, 'cpu', AGORA, FIVE_MIN), true);
    const antigoVelho = { cpu: 50, _lastclock: AGORA_SEG - 86400 };
    assert.equal(zb.metricaFresca(antigoVelho, 'cpu', AGORA, FIVE_MIN), false);
    // lastclock no proprio objeto (formato ainda mais antigo)
    assert.equal(zb.metricaFresca({ cpu: 50, lastclock: AGORA_SEG - 10 }, 'cpu', AGORA, FIVE_MIN), true);
});

// ---------------------------------------------------------------------------
// 4) Cabos de amarracao: server.cjs realmente usa a funcao
// ---------------------------------------------------------------------------
test('server.cjs aplica frescor POR METRICA via zb.metricaFresca', () => {
    const fonte = fs.readFileSync(path.join(__dirname, '..', 'server.cjs'), 'utf8');
    assert.match(fonte, /zb\.metricaFresca\(mz, nome, now, idadeMaximaMs\)/,
        'server.cjs deve delegar a decisao para metricaFresca');
    assert.match(fonte, /function fresco\(nome\)/);
    // Cada metrica precisa passar pelo frescor individualmente
    for (const m of ["fresco('cpu')", "fresco('gpu')", "fresco('ram')", "fresco('disco')", "fresco('uptime')"]) {
        assert.ok(fonte.includes(m), 'server.cjs deve checar frescor de ' + m);
    }
    // Nada pode ser aplicado sem passar pelo teste
    assert.ok(!/if \(metricaFresca\)/.test(fonte), 'modo antigo (flag unica) nao pode voltar');
});

test('zabbix-bridge: itens calculado/dependente/ICMP nao marcam frescor', () => {
    const fonte = fs.readFileSync(path.join(__dirname, '..', 'monitor', 'zabbix-bridge.js'), 'utf8');
    // So type 0/7 (coletados no PC) marcam relogio
    assert.match(fonte, /function ehItemAgente\(it\)/);
    assert.match(fonte, /t === 7 \|\| t === '7' \|\| t === 0 \|\| t === '0'/,
        'somente itens de agente podem marcar frescor');
    // Deixe explicito que type 15 (calculado) e 18 (dependente) sao excluidos
    assert.match(fonte, /type 15 = calculado/);
    assert.match(fonte, /type 18 = dependente/);
    // O max global tambem precisa ser so-de-agente
    assert.match(fonte, /if \(ehItemAgente\(it\) && it\.lastclock\)/,
        'o _lastclock global deve ignorar itens que nao vem do agente');
    // E o payload precisa expor os relogios
    assert.match(fonte, /_relogios: metricas\._relogios \|\| null/);
});

test('zabbix-bridge pede o campo type ao Zabbix (necessario p/ filtrar)', () => {
    const fonte = fs.readFileSync(path.join(__dirname, '..', 'monitor', 'zabbix-bridge.js'), 'utf8');
    assert.match(fonte, /output: \['itemid', 'hostid', 'name', 'key_', 'lastvalue', 'lastclock', 'units', 'state', 'type'\]/,
        'item.get precisa retornar o campo type para ehItemAgente funcionar');
});
