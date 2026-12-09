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
// Regressao REAL (log do PC 09/12): msiexec retornava 0 mas o script dizia
// "Falha ... 0 em com SERVER" e apagava a instalacao. Causa: Log usava
// Write-Output e poluia o retorno de Executar-Msi com um array de logs;
// `if ($rc -eq 0)` dava FALSE. Esperar-InstallerLivre tambem era afetado.
check(/function Log\([\s\S]{0,1400}?Write-Host \$linha/.test(msiPs),
    'instalar-msi.ps1: Log deve usar Write-Host (Write-Output polui retorno)');
check(!/function Log\([\s\S]{0,1400}?Write-Output \$linha/.test(msiPs),
    'instalar-msi.ps1: Log NAO pode usar Write-Output');
check(msiPs.includes('PSChildName'), 'instalar-msi.ps1: usar PSChildName (Split-Path -LiteralPath -Leaf e ambiguo no PS 5.1)');
check(!/Split-Path -LiteralPath \$item\.PSPath -Leaf/.test(msiPs),
    'instalar-msi.ps1: nao usar Split-Path -LiteralPath -Leaf (PS 5.1)');
check(/\$rc = @\(Executar-Msi[\s\S]{0,120}?Select-Object -Last 1/.test(msiPs),
    'instalar-msi.ps1: rc deve ser escalar');

check(msiPs.includes('SERVER='), 'instalar-msi.ps1 deve aceitar SERVER');
// Regressao: Start-Process nao adiciona aspas - caminho com "execução bat" quebrava o msiexec
check(msiPs.includes("(\"'\" + $MsiPath + \"'\")") || msiPs.includes(`('"' + $MsiPath + '"')`), 'instalar-msi.ps1 deve citar o caminho do MSI');
check(!/\$args\s*=/.test(msiPs), 'instalar-msi.ps1 nao deve usar a variavel automatica $args');
check(ler('INSTALAR.ps1').includes('msi='), 'resultado deve incluir trecho do log do MSI');
// ---- Regressao PC VERONICA 09/12/2026: espera infinita do Windows Installer ----
// Get-Process -Name msiexec contava o hospede do servico (-Embedding):
// "1 msiexec em execucao" por 5 MINUTOS, 6 tentativas esperando ~70s cada e
// NENHUMA chegou a rodar o MSI. Alem disso o msiexec sem timeout travava o
// instalador inteiro quando a transacao morria (1603).
check(msiPs.includes('Installer-Real-Ocupado'), 'instalar-msi.ps1 deve detectar instalacao REAL (ignora hospede msiexec)');
check(!/Get-Process\s+-Name\s+'msiexec'/.test(msiPs), 'instalar-msi.ps1 nao deve contar TODO msiexec (hospede do servico)');
check(msiPs.includes('Get-CimInstance') && msiPs.includes('CommandLine'), 'instalar-msi.ps1 deve ler a linha de comando do msiexec');
check(msiPs.includes('Esperar-InstallerLivre 15'), 'instalar-msi.ps1 deve ter espera limitada (15s) - nunca ~7 minutos');
check(msiPs.includes('WaitForExit('), 'instalar-msi.ps1 deve esperar o msiexec com timeout');
check(msiPs.includes('taskkill.exe /PID'), 'instalar-msi.ps1 deve matar o msiexec travado');
check(msiPs.includes('WindowsInstaller.Installer'), 'instalar-msi.ps1 deve enumerar produtos via COM (residuo = 1603)');
check(msiPs.includes('zabbix-msi-motivo.txt'), 'instalar-msi.ps1 deve extrair o motivo tecnico do MSI (1603 sem diagnostico)');
check(ler('instalar-tudo.bat').includes('zabbix-msi-motivo.txt'), 'bat deve imprimir o motivo tecnico do MSI');
check(ler('instalar-tudo.bat').includes('Ja instalado e cadastrado'), 'bat deve pular reinstalacao quando ja saudavel (tarefa silenciosa x manual = 1618)');
const desPsNovo = ler('desinstalar.ps1');
check(!/Get-Process\s+-Name\s+'msiexec'/.test(desPsNovo), 'desinstalar.ps1 nao deve contar TODO msiexec (hospede do servico)');
check(desPsNovo.includes('Installer-Real-Ocupado'), 'desinstalar.ps1 deve detectar instalacao REAL');
check((desPsNovo.match(/WaitForExit\(/g) || []).length >= 2, 'desinstalar.ps1 deve ter timeout em todo msiexec /x');
check(ler('INSTALAR.ps1').includes('$batExit = -1'), 'INSTALAR.ps1 deve ter fallback quando o exit do bat vem vazio');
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

// Regressao: o usuario exige UM log em bloco de notas dizendo que CONCLUIU,
// no instalador E no desinstalador, ao terminar a execucao.
const inst2 = ler('INSTALAR.ps1');
check(inst2.includes('FecharResultado'), 'INSTALAR.ps1 deve gravar bloco de conclusao legivel');
check(inst2.includes('INSTALACAO CONCLUIDA COM SUCESSO'), 'INSTALAR.ps1 deve escrever CONCLUIDA COM SUCESSO no resultado');
check(inst2.includes('INSTALACAO FALHOU'), 'INSTALAR.ps1 deve escrever FALHOU no resultado');
check(inst2.includes('notepad.exe'), 'INSTALAR.ps1 deve abrir o resultado no bloco de notas');
// A janela elevada roda oculta: sem -Oculto ela cairia em Read-Host e travaria
// para sempre (a original, esperando com -Wait, nunca veria o log).
check(/if \(\$Oculto\) \{ \$argList \+= '-Oculto' \}/.test(inst2),
    'INSTALAR.ps1 deve repassar -Oculto para a instancia elevada');
check(inst2.includes('if (-not $Elevado) {') && inst2.includes("notepad.exe"),
    'so a janela original (nao elevada) pode abrir o notepad');
check(!/if \(\$Oculto\) \{\s*\r?\n\s*\$abrir = \$logPath/.test(inst2),
    'INSTALAR.ps1 nao pode abrir notepad na instancia elevada (duplicava janela)');

const des2 = ler('desinstalar.ps1');
check(des2.includes('FecharResultado'), 'desinstalar.ps1 deve gravar bloco de conclusao legivel');
check(des2.includes('DESINSTALACAO CONCLUIDA'), 'desinstalar.ps1 deve escrever CONCLUIDA no resultado');
check(des2.includes('notepad.exe'), 'desinstalar.ps1 deve abrir o resultado no bloco de notas');
// Regressao: a elevada ABRIA o segundo notepad (Finalizar so checava $Oculto)
check(/function Finalizar[\s\S]{0,400}?if \(-not \$Elevado\)/.test(des2),
    'desinstalar.ps1: Finalizar deve abrir o notepad so na janela NAO elevada');
// Regressao: UAC recusado reportava exit 0
check(des2.includes('Finalizar $rcElev'), 'desinstalar.ps1 deve devolver o exit code real da elevacao');
// Regressao extra: desinstalador tao rigoroso quanto o instalador
check(des2.includes('$destinoInvalido') && des2.includes('DESINSTALACAO FALHOU'),
    'desinstalar.ps1 deve falhar rapido se server-ip/port apontarem servidor antigo');
check(des2.includes('$cadastroAindaPresente') && des2.includes('$hostAindaPresente'),
    'desinstalar.ps1 deve confirmar que cadastro e host sumiram apos remocao');
check(des2.includes('confirmacao=cadastro-'), 'desinstalar.ps1 deve registrar confirmacao no STATUS final');
check(des2.includes('AINDA PRESENTE'), 'desinstalar.ps1 deve avisar se cadastro/host ainda existirem');


// ================= JANELA VISIVEL + PROGRESSO + PAUSA + NAO TRAVAR =================
// O usuario pediu, nos dois "1 clique": janela de console VISIVEL com
// "Executando instalacao/desinstalacao...", progresso rolando em tempo real,
// e no fim (quando CONCLUIDO) abrir o resultado + "pressione qualquer tecla
// para fechar". A versao antiga lancava tudo OCULTO - o usuario nao vejava
// nada, achava que travou, e no fim nenhuma pausa/log aparecia.
const vbsInst = ler('INSTALAR-1-CLIQUE.vbs').replace(/^\s*'.*$/gm, '');
const vbsDes = ler('DESINSTALAR-1-CLIQUE.vbs').replace(/^\s*'.*$/gm, '');

for (const [nome, vbs] of [['INSTALAR-1-CLIQUE.vbs', vbsInst], ['DESINSTALAR-1-CLIQUE.vbs', vbsDes]]) {
    check(/WshShell\.Run cmd, 1, False/.test(vbs), nome + ': WshShell.Run com SW_SHOWNORMAL (1), nao 0 (SW_HIDE)');
    check(!/-WindowStyle Hidden/.test(vbs), nome + ': nao pode lancar o PowerShell oculto');
    check(!/-Oculto/.test(vbs), nome + ': nao pode passar -Oculto (silencia progresso e pausa)');
}
check(/pressione qualquer tecla/.test(ler('INSTALAR-1-CLIQUE.vbs')), 'INSTALAR-1-CLIQUE.vbs deve prometer "pressione qualquer tecla"');
check(/pressione qualquer tecla/.test(ler('DESINSTALAR-1-CLIQUE.vbs')), 'DESINSTALAR-1-CLIQUE.vbs deve prometer "pressione qualquer tecla"');

for (const [nome, txt] of [['INSTALAR.ps1', inst2], ['desinstalar.ps1', des2]]) {
    check(txt.includes('Esperar-ComProgresso'), nome + ': deve ter funcao Esperar-ComProgresso');
    check(txt.includes('Ler-Linhas'), nome + ': progresso em tempo real le o log novo');
    check(txt.includes('LimiteSeg'), nome + ': Esperar-ComProgresso deve ter limite de espera (nao travar pra sempre)');
    check(txt.includes('-Inicio'), nome + ': nao perder as primeiras linhas logadas apos a elevacao');
    check(!/-PassThru\s+-Wait/.test(txt), nome + ': -PassThru -Wait escondia o progresso (janela muda); usar tail');
    check(!/-PassThru[\s\S]{0,80}-Wait\b/.test(txt.replace(/#[^\n\r]*/g, '')), nome + ': nao usar -Wait junto com -PassThru');
    check(txt.includes('Pausar'), nome + ': funcao Pausar ("pressione qualquer tecla para fechar")');
    check(/pressione qualquer tecla para fechar/.test(txt), nome + ': mensagem "pressione qualquer tecla para fechar"');
    check(txt.includes('Executando'), nome + ': banner "Executando..." com progresso');
    check(!/if \(\$Oculto\) \{\s*\r?\n\s*Pausar/.test(txt), nome + ': pausa nao pode ser pulada por $Oculto no fluxo do VBS');
}
check(/Executando instalacao/.test(inst2), 'INSTALAR.ps1 banner de instalacao');
check(des2.includes('DESINSTALACAO - Inventario TI'), 'desinstalar.ps1 banner de desinstalacao');
check(/Executando desinstalacao/.test(des2), 'desinstalar.ps1: "Executando desinstalacao..."');
// O .bat nao pode ter blocos "if ( ... )" (o cmd casa parenteses textualmente)
const labels = [...bat.matchAll(/^:([A-Za-z0-9_\-]+)/gm)].map(m => m[1]);
// :eof e rotulo ESPECIAL do cmd (fim do lote) - nao precisa ser definido.
const gos = [...bat.matchAll(/\bgoto :([A-Za-z0-9_\-]+)/g)].map(m => m[1]).filter(g => g !== 'eof');
// subrotinas sao alcancadas por "call :nome" (ex.: call :log)
const calls = [...bat.matchAll(/\bcall :([A-Za-z0-9_\-]+)/g)].map(m => m[1]);
const alcancados = new Set([...gos, ...calls]);
for (const g of alcancados) check(labels.includes(g), 'instalar-tudo.bat: destino :' + g + ' sem rotulo');
for (const l of labels) check(alcancados.has(l), 'instalar-tudo.bat: rotulo :' + l + ' nunca usado (bloco morto)');

for (const nome of ['INSTALAR.ps1', 'detect-server.ps1', 'CRIAR-ATALHOS.ps1', 'registrar-pc.ps1']) {
    const txt = ler(nome);
    check(txt.includes('server-port.txt'), nome + ' deve ler server-port.txt');
}
// ================= CADASTRO REAL + COPIA ANTIGA (LF) =====================
// O PC de teste nunca apareceu no painel/Zabbix: o .bat LF nao rodava e
// ainda imprimia "INSTALACAO CONCLUIDA!" incondicionalmente. Agora:
// - INSTALAR.ps1 falha RAPIDO se o .bat tiver LF sem CRLF ou faltar arquivo;
// - so declara CONCLUIDO se o cadastro do PC for CONFIRMADO via /api/data;
// - o .bat so imprime CONCLUIDA e sai 0 se REGISTRO_OK=1.
check(inst2.includes('$bytesBat') && inst2.includes('$lfSoltos'),
    'INSTALAR.ps1 deve detectar instalar-tudo.bat em LF e falhar rapido');
check(inst2.includes('$copiaInvalida'), 'INSTALAR.ps1 deve apontar copia antiga/incompleta');
check(inst2.includes('INSTALACAO FALHOU'), 'INSTALAR.ps1 deve dizer FALHOU na copia invalida');
check(inst2.includes('$cadastroConfirmado'), 'INSTALAR.ps1 deve verificar o cadastro no painel');
check(inst2.includes('/api/data'), 'INSTALAR.ps1 deve consultar /api/data para confirmar cadastro');
check(inst2.includes("cadastro=' + $(if ($cadastroConfirmado) { 'ok' } else { 'ausente' })"),
    'INSTALAR.ps1 deve registrar cadastro=ausente no STATUS final');
check(bat.includes('REGISTRO_OK'), 'instalar-tudo.bat deve controlar sucesso pelo cadastro');
check(bat.includes('if "%REGISTRO_OK%"=="1" exit /b 0'), 'instalar-tudo.bat so pode sair 0 com cadastro confirmado');
check(bat.includes('INSTALACAO FALHOU - PC NAO CADASTRADO NO PAINEL!'),
    'instalar-tudo.bat nao pode imprimir CONCLUIDA sem cadastro');
const batSemComentarios = bat.split(/\r?\n/).filter(l => !/^\s*REM\b/i.test(l) && !/^\s*::/.test(l)).join('\n');
check(!/\bif\b[^\r\n]*\([^\r\n]*\)\s*else\s*\(/i.test(batSemComentarios),
    'instalar-tudo.bat nao pode usar bloco if (...) else (...) - quebra o cmd');

// ================= FIM DE LINHA CRLF (cmd.exe EXIGE em .bat) =================
// Bug real: pasta copiada via ZIP com .bat em LF -> CMD trunca comandos
// ('et', 'f', 'itle'...) e nada roda. Todo script Windows precisa CRLF e
// .gitattributes precisa preservar (-text) para checkout E Download ZIP.
const repoRoot = path.join(root, '..');
check(fs.existsSync(path.join(repoRoot, '.gitattributes')), '.gitattributes em falta na raiz do repo');
const attr = fs.readFileSync(path.join(repoRoot, '.gitattributes'), 'utf8');
check(/\*\.bat\s+-text/.test(attr), '.gitattributes deve preservar CRLF em *.bat (-text)');
check(/\*\.cmd\s+-text/.test(attr), '.gitattributes deve preservar CRLF em *.cmd (-text)');
check(/\*\.vbs\s+-text/.test(attr), '.gitattributes deve preservar CRLF em *.vbs (-text)');
check(/\*\.ps1\s+-text/.test(attr), '.gitattributes deve preservar CRLF em *.ps1 (-text)');

function contaSemCRLF(nome) {
    const raw = fs.readFileSync(path.join(root, nome), 'utf8');
    const lf = (raw.match(/\n/g) || []).length;
    const crlf = (raw.match(/\r\n/g) || []).length;
    return { lf, crlf, soltos: lf - crlf };
}
for (const nome of ['instalar-tudo.bat', 'INSTALAR.cmd', 'INSTALAR-1-CLIQUE.vbs', 'DESINSTALAR-1-CLIQUE.vbs',
    'INSTALAR.ps1', 'desinstalar.ps1', 'instalar-msi.ps1', 'gravar-config.ps1', 'registrar-pc.ps1',
    'detect-server.ps1', 'auto-heal.ps1', 'CRIAR-ATALHOS.ps1']) {
    const r = contaSemCRLF(nome);
    check(r.lf > 0, nome + ' vazio?');
    check(r.soltos === 0, nome + ': ' + r.soltos + ' linha(s) sem CRLF (Windows; empacotar com \r\n). LF=' + r.lf + ' CRLF=' + r.crlf);
}

for (const nome of arquivos) {
    const txt = ler(nome);
    check(!txt.includes('Monitor2026!'), 'senha antiga em ' + nome);
    check(!txt.includes('192.168.0.238'), 'IP antigo em ' + nome);
    check(!txt.includes('..\\'), 'referencia fora da pasta em ' + nome);
    check(!txt.includes('../'), 'referencia fora da pasta em ' + nome);
}

// ============== BOM UTF-8 OBRIGATORIO EM .ps1 (PowerShell 5.1) ==============
// Sem BOM o PS 5.1 le o arquivo como ANSI -> acentos viram mojibake
// ("execuÃ§Ã£o") no Bloco de Notas/logs e Test-Path -LiteralPath com acento
// falha (bug real em instalar-remoto.ps1). O .bat NAO leva BOM (o cmd quebra).
const BOM = Buffer.from([0xEF, 0xBB, 0xBF]);
for (const nome of arquivos.filter(n => n.toLowerCase().endsWith('.ps1'))) {
    const buf = fs.readFileSync(path.join(root, nome));
    check(buf.length >= 3 && buf[0] === BOM[0] && buf[1] === BOM[1] && buf[2] === BOM[2],
        nome + ': precisa comecar com BOM UTF-8 (EF BB BF) para o PowerShell 5.1');
}
check(!fs.existsSync(path.join(root, 'EXECUTAR-VIGIA.vbs')), 'vigia do servidor nao deve ir no cliente');

console.log('instalador OK: todos os caminhos apontam para 192.168.0.94:4598');
