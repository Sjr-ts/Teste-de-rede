# Instruções para testar o instalador — ambiente migrado

> **Para:** outro OpenCode (máquina `.94`) e operador de TI.
> **Objetivo:** validar que o instalador `.bat` funciona de ponta a ponta no ambiente final.
> **Servidor oficial:** `192.168.0.94:4598` · **Zabbix:** `127.0.0.1:8081` (senha `zabbix`)
> Atualizado em 02/12/2026.

---

## 0. Estado atual (já aplicado — NÃO refazer)

| Item | Estado |
|---|---|
| GitHub `main` | `8d3f299`, 0 ahead / 0 behind, árvore limpa |
| App `.94:4598` | UP — painel oficial |
| Zabbix `.94` | 7.0.32, `zbx-server`/`zbx-web`/`zbx-postgres` Up |
| Zabbix `.238` | `exited`, `restart=no` — desligado |
| Portproxy `.238` | `10051 → .94:10051` ativo (agents antigos ainda chegam) |
| App `.238` | parado, 8 tarefas desabilitadas, `data.json` somente-leitura |
| `data.json` | `TERM-NOT-TI = 192.168.0.94`, rev 300, estável |
| Testes | 43/43 |

---

## 1. ⚠️ REGRAS DE OURO (não violar)

1. **Nunca** executar o instalador na máquina `.238` — o app dela está parado e o `data.json` está somente-leitura. O painel oficial é `.94:4598`.
2. **Nunca** reabilitar as tarefas do agente na `.238` (`ZabbixAgent-*`) nem reiniciar o app lá — isso reaplica o IP `.238` e gera oscilação.
3. **Nunca** rodar `docker compose -f docker-compose.zabbix.yml up -d` na `.238` — traria o `zbx-server` de volta e ocuparia a porta 10051.
4. **Não** editar `data.json` manualmente na `.238`; se precisar destravar: `Set-ItemProperty data.json -Name IsReadOnly -Value $false`.
5. O token `agt_...` do app **não** é PAT do GitHub. Para push usar `ghp_...`/`github_pat_...`.

---

## 2. Senhas (para o operador ficar ciente)

| Sistema | Usuário | Senha |
|---|---|---|
| Painel Inventário TI (`.94:4598`) | `admin` | **`admin123`** |
| Zabbix na `.94` | `Admin` | **`zabbix`** |
| PostgreSQL do Zabbix | `zabbix` | `ZbxTi2026!` |
| Zabbix na `.238` (legado) | `Admin` | `<senha-legado>` |
| GitHub | — | PAT `ghp_...` (usuário `suporte04-BA`) |

---

## 3. Pré-teste — conferir na `.94`

```bash
cd <pasta do repositório na .94>
git pull origin main                 # traz 8d3f299
npm test                             # esperado: 43/43
node --check server.cjs              # exit 0
```

Conferir os 3 arquivos de config do instalador:

```bash
cat "execução bat/server-ip.txt"     # 192.168.0.94
cat "execução bat/server-port.txt"   # 4598
cat "execução bat/zabbix-senha.txt"  # zabbix
```

Conferir o app e o Zabbix:

```powershell
Invoke-RestMethod http://127.0.0.1:4598/actuator/health        # UP
$b='{"jsonrpc":"2.0","method":"apiinfo.version","id":1,"params":{}}'
Invoke-RestMethod http://127.0.0.1:8081/api_jsonrpc.php -Method Post -ContentType 'application/json-rpc' -Body $b   # 7.0.32
```

Conferir config do app apontando para o Zabbix local:

```powershell
$u='http://127.0.0.1:4598'
$sess=$null
$null=Invoke-WebRequest -SessionVariable sess -Uri "$u/api/auth/login" -Method Post -ContentType 'application/json' -Body '{"username":"admin","senha":"admin123"}' -TimeoutSec 12
Invoke-RestMethod -WebSession $sess -Uri "$u/api/zabbix/config" -TimeoutSec 15
# esperado: url = http://127.0.0.1:8081/api_jsonrpc.php
```

Se a URL estiver diferente, corrigir:

```powershell
$body='{"url":"http://127.0.0.1:8081/api_jsonrpc.php","usuario":"Admin","senha":"zabbix"}'
Invoke-RestMethod -WebSession $sess -Uri "$u/api/zabbix/config" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 15
```

---

## 4. Preparar o instalador para o teste

Copiar a **pasta inteira `execução bat`** (com os 3 `.txt`) para um **PC Windows cliente** — por exemplo `C:\InstaladorZabbix\`.

Conteúdo mínimo esperado na pasta:

```
INSTALAR-1-CLIQUE.vbs   ← entrypoint
INSTALAR.cmd
INSTALAR.ps1
instalar-tudo.bat
detect-server.ps1
gravar-config.ps1
registrar-pc.ps1
CRIAR-ATALHOS.ps1
auto-heal.ps1
EXECUTAR-*.vbs
server-ip.txt            = 192.168.0.94
server-port.txt          = 4598
zabbix-senha.txt         = zabbix
```

> O MSI do Zabbix Agent 2 (`zabbix_agent2-7.0.31-windows-amd64-openssl.msi`) **não** precisa ser copiado: o instalador baixa da CDN automaticamente (TLS 1.2, 3 tentativas). Se já estiver na pasta, ele aproveita.

---

## 5. Executar o teste no PC cliente

### 5.1 Forma recomendada (sem flicker)

Duplo clique em **`INSTALAR-1-CLIQUE.vbs`** → aparece **UMA** tela de UAC → clique **Sim**.

> Não aparece mais nenhuma janela de PowerShell/cmd. Todo o progresso vai para `instalar.log` na pasta.

### 5.2 Formas alternativas

- `INSTALAR.cmd` → wrapper que chama o `.vbs` (mesmo comportamento).
- `instalar-tudo.bat` → botão direito → **Executar como administrador** (abre console; use apenas para diagnóstico).

### 5.3 Fluxo interno (para conferir no log)

```
detect-server.ps1        → 192.168.0.94        (por causa do server-ip.txt)
download MSI (se faltar) → CDN Zabbix 7.0.31
msiexec SERVER=192.168.0.94 /qn
gravar-config.ps1        → Server/ServerActive/.94 + HostMetadata com IP real
registrar-pc.ps1         → POST /api/computadores/auto-registro em .94:4598
CRIAR-ATALHOS.ps1        → atalhos com :4598
schtasks                 → 5 tarefas (boot, 5min, rede, vigia, silent)
net start "Zabbix Agent 2"
valida agent.ping
abre acesso-automatico.html
```

---

## 6. Saída esperada (SAÍDA CORRETA)

A página `acesso-automatico.html` deve mostrar:

```
› Servidor Inventário encontrado: 192.168.0.94:4598
› Login Inventário TI: OK
› Login Zabbix: OK (4598 via proxy)   ← ou "falhou" se não houver proxy; inofensivo no cliente
› Painel Inventário TI aberto.
› Painel Zabbix aberto.
```

> ⚠️ Se aparecer `Login Zabbix: falhou` no **cliente**, é **esperado**: `verificar-agente.ps1` testa `127.0.0.1:8081` no PC cliente, onde não existe Zabbix. **Não afeta** cadastro nem monitoramento.

O `instalar.log` deve terminar com:

```
[FIM] Concluido. Host=<NOME_DO_PC> Server=192.168.0.94
[OK] Servidor Zabbix 192.168.0.94:10051 alcancavel.
[OK] HostMetadata com IP adaptativo gravado
[OK] Servico Zabbix Agent 2 rodando.
```

---

## 7. Validação no PC cliente (executar após o instalador)

### 7.1 Config do agente

```powershell
Select-String '^Server|^ServerActive|^Hostname|^HostMetadata|^PidFile|^HostMetadataItem' 'C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf'
```

Esperado:

```
Server=192.168.0.94
ServerActive=192.168.0.94
Hostname=<NOME_DO_PC>
HostMetadata=inventario-ti <IP_REAL_DO_PC>
```

**Não deve haver** `PidFile=` nem `HostMetadataItem=` (são inválidos no Agent 2 Windows).

### 7.2 Serviço e porta

```powershell
Get-Service 'Zabbix Agent 2'                          # Running
Test-NetConnection 127.0.0.1 -Port 10050              # TcpTestSucceeded: True
& 'C:\Program Files\Zabbix Agent 2\zabbix_agent2.exe' -c 'C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf' -t agent.ping
# [s|1]
```

### 7.3 Cadastro no inventário

```powershell
$u='http://192.168.0.94:4598'
$sess=$null
$null=Invoke-WebRequest -SessionVariable sess -Uri "$u/api/auth/login" -Method Post -ContentType 'application/json' -Body '{"username":"admin","senha":"admin123"}' -TimeoutSec 12
$d=Invoke-RestMethod -WebSession $sess -Uri "$u/api/data" -TimeoutSec 20
$d.computadores | Where-Object { $_.nomePc -eq $env:COMPUTERNAME } | Format-List nomePc,ipAddress,modeloMarca,processador,memoriaRam,sistemaOperacional
```

> Os campos vêm **reais do Windows** (CIM). Campos desconhecidos ficam vazios de propósito — nunca mock.

### 7.4 Dados chegando ao Zabbix (na `.94`)

```powershell
$api='http://127.0.0.1:8081/api_jsonrpc.php'
$b=@{jsonrpc='2.0';method='user.login';id=1;params=@{username='Admin';password='zabbix'}}|ConvertTo-Json
$a=(Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc' -Body $b).result
$p=@{jsonrpc='2.0';method='host.get';id=2;auth=$a;params=@{output=@('host','hostid');filter=@{host=@($env:COMPUTERNAME)}}}|ConvertTo-Json -Depth 8
$h=Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc' -Body $p
```

Se o host aparecer, conferir os itens:

```powershell
$p2=@{jsonrpc='2.0';method='item.get';id=3;auth=$a;params=@{output=@('key_','lastvalue','lastclock');hostids=@($h[0].hostid);limit=20}}|ConvertTo-Json -Depth 8
Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc' -Body $p2 |
  Where-Object { $_.key_ -match 'system.cpu.util|vm.memory.util|agent.ping' } |
  ForEach-Object { Write-Output "$($_.key_) = $($_.lastvalue) clock=$($_.lastclock)" }
```

> `clock` próximo de `date +%s` = dados frescos. Aguardar até ~1 min após a instalação.

### 7.5 Painel

Abrir `http://192.168.0.94:4598/index.html` → aba **Monitoramento** → o PC testado deve aparecer com CPU/RAM/GPU/disco e badge `ZABBIX`.

---

## 8. Logs para diagnosticar falha

| Log | Conteúdo |
|---|---|
| `instalar.log` (na pasta do instalador) | Orquestração: admin, IP detectado, abertura do painel |
| `%TEMP%\zabbix-install.log` | Cada passo do `instalar-tudo.bat` |
| `%TEMP%\zabbix_msi.log` | Log verboso do Windows Installer |
| `%TEMP%\zabbix-registro-pc.log` | Coleta CIM e POST de auto-cadastro |
| `%TEMP%\zabbix-selfheal.log` | Auto-heal (boot/5min/rede) |

Comando rápido:

```powershell
Get-Content "$env:TEMP\zabbix-install.log" -Tail 30
Get-Content "$env:TEMP\zabbix-registro-pc.log" -Tail 20
```

---

## 9. Troubleshooting

| Sintoma | Causa provável | Ação |
|---|---|---|
| `Login Zabbix: falhou` no cliente | sem Zabbix local no PC | ignorar (esperado) |
| Instalador não acha servidor | faltam `server-ip.txt`/`server-port.txt` | copiar pasta inteira |
| URL `http://ip:4598   /...` | espaço no `server-port.txt` | já sanitizado no `.bat` |
| `Server=127.0.0.1` no conf | detect-server caiu no fallback | conferir `server-ip.txt` |
| MSI falha (1603) | `SERVER=` vazio ou download corrompido | ver `%TEMP%\zabbix_msi.log`; apagar MSI e rerodar |
| `agent.ping` não responde | serviço não subiu | `net start "Zabbix Agent 2"`; ver log do agente |
| PC não aparece no painel | auto-cadastro falhou | ver `zabbix-registro-pc.log`; checar login `admin/admin123` |
| CPU/RAM `Indisp.` no painel | itens ainda sem clock | aguardar ~1 min; checar `host.get`/`item.get` na `.94` |
| `zbx-server` voltou na `.238` | alguém rodou compose | `docker stop zbx-server` + `docker update --restart=no zbx-server` |
| `data.json` oscila | tarefas do share `.5` reativadas | rodar `scripts\estabilizar-238.ps1` na `.238` |

---

## 10. Limpeza após o teste (se quiser remover o PC teste)

1. No painel `.94:4598` → aba **Computadores** → excluir o registro do PC teste (isso grava `data.json` na `.94` — correto).
2. No Zabbix `.94` → **Configuration → Hosts** → remover o host do PC teste (opcional).
3. No PC cliente → desinstalar o agente se desejar:
   ```
   msiexec /x {GUID_DO_ZABBIX_AGENT} /qn
   ```
   (obter GUID com `wmic product where "name='Zabbix Agent 2'" get IdentifyingNumber`).

> **Não** mexer no `data.json` da `.238` — está somente-leitura por Design.

---

## 11. Resumo para repassar (copiar e colar)

> Ambiente oficial: painel `http://192.168.0.94:4598` (admin/admin123), Zabbix local `Admin/zabbix`.
> Fazer `git pull origin main` na .94, `npm test` (43/43), conferir `server-ip.txt=192.168.0.94`,
> `server-port.txt=4598`, `zabbix-senha.txt=zabbix` e `zabbix-config.json` apontando para
> `http://127.0.0.1:8081/api_jsonrpc.php`. Copiar a pasta `execução bat` inteira para um PC Windows
> e rodar `INSTALAR-1-CLIQUE.vbs` (UAC uma vez). Validar: conf com `Server=ServerActive=192.168.0.94`,
> `HostMetadata=inventario-ti <IP>`, serviço Running, PC cadastrado no painel e itens com `clock`
> recente no Zabbix da .94. `Login Zabbix: falhou` no cliente é esperado e inofensivo.
> Nunca rodar o instalador na .238, nunca reabilitar as tarefas `ZabbixAgent-*` lá e nunca rodar
> `docker compose up` na .238. Logs: `instalar.log`, `%TEMP%\zabbix-install.log`,
> `%TEMP%\zabbix-registro-pc.log`. Detalhes completos em `docs/INSTRUCOES-TESTE-INSTALADOR.md`.

## Nomes de CPU/GPU no painel

Os itens `wmi.get[...Win32_Processor]` e `wmi.get[...Win32_VideoController]` do template
`Windows by Zabbix agent active` (10351) precisam ter `delay <= 1m` para que o nome apareça
logo após o auto-registro. Com `delay=1h` o host novo fica sem `cpuModelo`/`gpuModelo` até
a primeira hora. Garante o intervalo correto (idempotente):

```bash
node scripts/garantir-modelos-zabbix.cjs
```

O mesmo script também garante `delay=1s` em `system.cpu.util`, `vm.memory.util`,
`vm.memory.size[used]` e `vm.memory.size[total]` — sem isso o painel mostra médias
de 1 minuto rotuladas como "agora". Saída esperada:
`{"template":"10351","modelos":2,"tempoReal":4,"alterados":0}` (`alterados>0` na
primeira execução). Sobrescreva com `ZBX_API`, `ZBX_USER`, `ZBX_PASS` se necessário.
