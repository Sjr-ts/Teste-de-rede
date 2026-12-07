'use strict';
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..', 'execução bat');
const ler = nome => {
    const p = path.join(root, nome);
    if (!fs.existsSync(p)) throw new Error('arquivo ausente: ' + nome);
    return fs.readFileSync(p, 'utf8');
};
const check = (cond, msg) => { if (!cond) throw new Error(msg); };

const arquivos = [
    'INSTALAR-1-CLIQUE.vbs', 'INSTALAR.cmd', 'INSTALAR.ps1', 'instalar-tudo.bat',
    'instalar-msi.ps1',
    'DESINSTALAR-1-CLIQUE.vbs', 'desinstalar.ps1',
    'detect-server.ps1', 'gravar-config.ps1', 'registrar-pc.ps1', 'auto-heal.ps1',
    'verificar-agente.ps1', 'CRIAR-ATALHOS.ps1', 'instalar-remoto.ps1',
    'server-ip.txt', 'server-port.txt', 'zabbix-senha.txt', 'LEIA-ME.md'
];
for (const nome of arquivos) check(fs.existsSync(path.join(root, nome)), 'arquivo ausente: ' + nome);

check(ler('server-ip.txt').trim() === '192.168.0.94', 'server-ip.txt deve ser 192.168.0.94');
check(ler('server-port.txt').trim() === '4598', 'server-port.txt deve ser 4598');
check(ler('zabbix-senha.txt').trim() === 'zabbix', 'zabbix-senha.txt deve ser zabbix');

const bat = ler('instalar-tudo.bat');
check(ler('INSTALAR.ps1').includes('instalar-resultado.txt'), 'INSTALAR.ps1 deve gravar resultado final');
check(ler('INSTALAR.ps1').includes('motivo='), 'resultado do instalador deve incluir o motivo da falha');
check(ler('desinstalar.ps1').includes('desinstalar-resultado.txt'), 'desinstalar.ps1 deve gravar resultado final');
check(bat.includes('instalar-msi.ps1'), 'bat deve chamar instalar-msi.ps1');
check(bat.includes('-MsiPath'), 'bat deve passar -MsiPath para o .ps1');
const msiPs = ler('instalar-msi.ps1');
check(msiPs.includes('Esperar-InstallerLivre'), 'instalar-msi.ps1 deve esperar o Windows Installer');
check(msiPs.includes('1618'), 'instalar-msi.ps1 deve tratar 1618');
check(msiPs.includes('Obter-ProductCode'), 'instalar-msi.ps1 deve desinstalar o produto anterior');
check(msiPs.includes('SERVER='), 'instalar-msi.ps1 deve aceitar SERVER');
// Regressao: Start-Process nao adiciona aspas - caminho com "execução bat" quebrava o msiexec
check(msiPs.includes("(\"'\" + $MsiPath + \"'\")") || msiPs.includes(`('"' + $MsiPath + '"')`), 'instalar-msi.ps1 deve citar o caminho do MSI');
check(!/\$args\s*=/.test(msiPs), 'instalar-msi.ps1 nao deve usar a variavel automatica $args');
check(ler('INSTALAR.ps1').includes('msi='), 'resultado deve incluir trecho do log do MSI');
// Regressao: saida elevada devia sempre 0 (mostrava CONCLUIDOS em falha)
const instPs = ler('INSTALAR.ps1');
check(instPs.includes('$saida'), 'INSTALAR.ps1 deve calcular codigo de saida');
check(instPs.includes('exit $saida'), 'INSTALAR.ps1 deve sair com o codigo real');
check(instPs.includes('INSTALACAO FALHOU'), 'INSTALAR.ps1 deve mostrar falha de verdade');
check(bat.includes('gravar-config.ps1'), 'instalar-tudo deve chamar gravar-config.ps1');
check(bat.includes('registrar-pc.ps1'), 'instalar-tudo deve chamar registrar-pc.ps1');
check(!bat.includes('Monitor2026!'), 'senha antiga no .bat');
check(!bat.includes('192.168.0.238'), 'IP antigo no .bat');

const cfg = ler('gravar-config.ps1');
check(cfg.includes("'Server=' + $Server"), 'gravar-config deve gravar Server=');
check(cfg.includes("'ServerActive=' + $Server"), 'gravar-config deve gravar ServerActive=');
check(cfg.includes('server-ip.txt'), 'gravar-config deve aceitar server-ip.txt');

const reg = ler('registrar-pc.ps1');
check(bat.includes('registrar-pc.ps1" -Servidor %ZBX_SERVER%'), 'instalar-tudo deve passar o servidor ao registrar-pc');
check(bat.includes('[ERRO] Auto-cadastro NAO confirmado'), 'instalar-tudo deve verificar o cadastro no painel');
check(reg.includes('/api/computadores/auto-registro'), 'registrar-pc deve chamar auto-registro');
check(reg.includes('server-port.txt'), 'registrar-pc deve usar server-port.txt');

const heal = ler('auto-heal.ps1');
check(heal.includes('atualizarIp = $true'), 'auto-heal deve enviar atualizarIp');
check(heal.includes('$env:COMPUTERNAME'), 'auto-heal deve usar o nome real do PC');

const des = ler('desinstalar.ps1');
check(des.includes('Unregister-ScheduledTask'), 'desinstalar deve remover tarefas');
check(des.includes('ZabbixAgent-NetworkChange'), 'desinstalar deve remover tarefa de rede');
check(des.includes('msiexec.exe'), 'desinstalar deve remover o MSI via msiexec');
check(des.includes('Remove-Item -LiteralPath $confDir -Recurse'), 'desinstalar deve remover diretorio do agente');
check(des.includes('svcRemovido'), 'desinstalar deve reportar servico');
check(des.includes('-Method Delete'), 'desinstalar deve remover o cadastro no painel');
check(des.includes('host.delete'), 'desinstalar deve remover o host Zabbix');
// Regressao: $svcRemovido/$dirRemovido eram resetados DEPOIS da remocao
const iniSvc = des.indexOf("$svcRemovido = 'ausente'");
const fimSvc = des.lastIndexOf("$svcRemovido = 'ausente'");
check(iniSvc >= 0 && iniSvc === fimSvc, 'desinstalar nao deve resetar $svcRemovido no final');
check(des.indexOf('$svcRemovido') < des.indexOf("sc.exe delete"), '$svcRemovido deve ser iniciado antes da remocao');
// Regressao: log do msiexec /x sem aspas quebrava com TEMP com espaco
check(des.includes('$msiLogPath'), 'desinstalar deve citar o caminho do log do msiexec');

const ver = ler('verificar-agente.ps1');
check(ver.includes('server-ip.txt'), 'verificar-agente deve ler server-ip.txt');
check(ver.includes('zabbix-senha.txt'), 'verificar-agente deve ler zabbix-senha.txt');

for (const nome of ['INSTALAR.ps1', 'detect-server.ps1', 'CRIAR-ATALHOS.ps1', 'registrar-pc.ps1']) {
    const txt = ler(nome);
    check(txt.includes('server-port.txt'), nome + ' deve ler server-port.txt');
}
for (const nome of arquivos) {
    const txt = ler(nome);
    check(!txt.includes('Monitor2026!'), 'senha antiga em ' + nome);
    check(!txt.includes('192.168.0.238'), 'IP antigo em ' + nome);
    check(!txt.includes('..\\'), 'referencia fora da pasta em ' + nome);
    check(!txt.includes('../'), 'referencia fora da pasta em ' + nome);
}
check(!fs.existsSync(path.join(root, 'EXECUTAR-VIGIA.vbs')), 'vigia do servidor nao deve ir no cliente');

console.log('instalador OK: todos os caminhos apontam para 192.168.0.94:4598');
