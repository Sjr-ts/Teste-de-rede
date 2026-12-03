'use strict';
const http = require('http');

const API = process.env.ZBX_API || 'http://127.0.0.1:8081/api_jsonrpc.php';
const USER = process.env.ZBX_USER || 'Admin';
const PASS = process.env.ZBX_PASS || 'zabbix';
const TEMPLATE = process.env.ZBX_TEMPLATE || 'Windows by Zabbix agent active';
const DELAY = process.env.ZBX_DELAY || '1m';

let seq = 1;
function call(method, params, auth) {
    return new Promise((resolve, reject) => {
        const body = JSON.stringify({
            jsonrpc: '2.0', method, params: params || {}, id: seq++,
            ...(auth ? { auth } : {})
        });
        const url = new URL(API);
        const req = (url.protocol === 'https:' ? require('https') : http).request({
            hostname: url.hostname, port: url.port || (url.protocol === 'https:' ? 443 : 80),
            path: url.pathname, method: 'POST',
            headers: { 'Content-Type': 'application/json-rpc', 'Content-Length': Buffer.byteLength(body) }
        }, res => {
            let out = '';
            res.on('data', c => out += c);
            res.on('end', () => {
                try {
                    const j = JSON.parse(out);
                    if (j.error) return reject(new Error(j.error.data || j.error.message));
                    resolve(j.result);
                } catch (e) { reject(new Error('resposta invalida')); }
            });
        });
        req.on('error', reject);
        req.write(body);
        req.end();
    });
}

(async () => {
    const token = await call('user.login', { username: USER, password: PASS });
    const templates = await call('template.get', {
        output: ['templateid', 'name'], filter: { name: TEMPLATE }
    }, token);
    if (!templates.length) throw new Error('template nao encontrado: ' + TEMPLATE);
    const tid = templates[0].templateid;
    const todos = await call('item.get', {
        output: ['itemid', 'key_', 'delay'], hostids: [tid], limit: 500
    }, token);
    const itens = todos.filter(i =>
        i.key_.includes('Win32_Processor') || i.key_.includes('Win32_VideoController')).map(i => ({ ...i, alvo: DELAY }));
    const tempoReal = todos.filter(i => [
        'system.cpu.util', 'vm.memory.util', 'vm.memory.size[used]', 'vm.memory.size[total]'
    ].includes(i.key_)).map(i => ({ ...i, alvo: '1s' }));
    let alterados = 0;
    for (const item of itens.concat(tempoReal)) {
        if (item.delay === item.alvo) continue;
        await call('item.update', { itemid: item.itemid, delay: item.alvo }, token);
        alterados++;
    }
    const cpuInstKey = 'wmi.get[root/cimv2,"SELECT PercentProcessorTime FROM Win32_PerfFormattedData_PerfOS_Processor WHERE Name=\'_Total\'"]';
    if (!todos.some(i => i.key_ === cpuInstKey)) {
        await call('item.create', {
            name: 'CPU instantaneous (_Total)', key_: cpuInstKey,
            hostid: tid, type: 7, value_type: 0, delay: '1s'
        }, token);
        alterados++;
    }
    const cpuUtilKey = 'perf_counter_en["\\Processor Information(_Total)\\% Processor Utility"]';
    if (!todos.some(i => i.key_ === cpuUtilKey)) {
        await call('item.create', {
            name: 'CPU utility (_Total)', key_: cpuUtilKey,
            hostid: tid, type: 7, value_type: 0, delay: '1s'
        }, token);
        alterados++;
    }
    console.log(JSON.stringify({ template: tid, modelos: itens.length, tempoReal: tempoReal.length, alterados }));
})().catch(e => { console.error('ERRO:', e.message); process.exit(1); });
