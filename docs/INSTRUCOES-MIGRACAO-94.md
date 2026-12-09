# Instruções definitivas — servidor oficial `192.168.0.94:4598`

> **Atenção:** a `.238` não é ponte nem servidor de envio. Todo agente deve
> apontar `Server`/`ServerActive` para `192.168.0.94`. Referências antigas a
> portproxy/proxy `.238` neste documento são histórico e não devem ser aplicadas.

> **Propósito:** documento único para quem for operar/migrar a aplicação e o Zabbix.
> Contém diagnóstico, correções aplicadas, passo a passo, validação e histórico.
> Atualizado em 02/12/2026.

---

## 1. Quem é quem (diagnóstico)

| Endereço | O que é | Estado |
|---|---|---|
| `192.168.0.238:5903` | Servidor **antigo** (máquina do desenvolvedor). App Node + Zabbix Docker (8081/10051). | ✅ Continua rodando; **não foi desligado** |
| `192.168.0.94:4598` | **Servidor oficial** (máquina `transobra`, Linux). App Node. | ✅ Rodando, com o mesmo código |
| `192.168.0.94:8081` | Zabbix local da `.94` (7.0.32, senha `zabbix`). | ⚠️ Não coleta do `.108` (agente aponta para `.238`) |
| `192.168.0.108` | PC cliente `TERM-COMPRAS10`, agente Zabbix 2 na porta 10050. | ⚠️ `Server=`/`ServerActive=192.168.0.238` |
| `192.168.0.238:5903/zabbix-api` | **Proxy JSON-RPC** adicionado ao app da `.238`. | ✅ Encaminha para o Zabbix da `.238` |

### Causa raiz do `Indisp.` no `TERM-COMPRAS10` (antes)

O Zabbix da `.94` tinha os hosts com template **ICMP Ping** e nenhum item de CPU/RAM/GPU. Depois de corrigido o template, os itens continuavam com `clock=0` porque o agente da `.108` reporta para o Zabbix da `.238` (`ServerActive=192.168.0.238`). A `.94` nunca recebia os dados.

### Solução em duas camadas

1. **Imediata (em uso):** o app da `.94` consulta o Zabbix da `.238` pelo **proxy** na porta 5903. Painel mostra CPU/RAM/GPU/disco reais.
2. **Definitiva (pendente):** reconfigurar o agente da `.108` para `Server=ServerActive=192.168.0.94`. Isso exige credencial de administrador da `.108` (ou rodar o instalador lá com os arquivos fixos).

---

## 2. O erro `› Login Zabbix: falhou` — o que é

**Não é erro do instalador.** A mensagem vem da página `frontend/acesso-automatico.html`, que o instalador abre no navegador ao final:

```javascript
log('Login Zabbix: ' + (zj.result ? 'OK' : 'falhou'));   // linha antiga 150
```

Antes da correção, a página tinha valores **hardcoded para a `.238`**:

```javascript
const PORTA_INV = 5903, PORTA_ZBX = 8081;
const CRED = { inv:{u:'admin',s:'admin123'}, zbx:{u:'Admin',s:'<senha-legado>'} };
```

Na `.94`, o painel está na **4598** e o Zabbix é remoto (proxy), com senha **`zabbix`** no Zabbix local ou **`<senha-legado>`** no proxy. Por isso o auto-login falhava, embora os painéis abrissem normalmente.

### Correção aplicada (commit pendente na `.94`)

`acesso-automatico.html` agora:

- usa a **porta atual** quando aberto via HTTP (5903 ou 4598) e tenta `[4598, 5903]` quando aberto como `file://`;
- tenta Zabbix **local (8081)** e, se falhar, o **proxy `/zabbix-api`** na porta do painel;
- para o proxy tenta `<senha-legado>` e depois `zabbix`; para o local tenta `zabbix` e depois `<senha-legado>`;
- não marca mais "falhou" quando o Zabbix está disponível só via proxy.

`server.cjs` (commit `5e2c806`) agora responde `OPTIONS`/CORS no proxy, permitindo o fetch mesmo com a página aberta via `file://`.

> **Importante:** o `verificar-agente.ps1` testa `127.0.0.1:8081` no **PC cliente**, onde não existe Zabbix. Essa falha é esperada e **não afeta** cadastro nem monitoramento.

---

## 3. Como rodar o instalador (`.bat` / 1 clique)

### Entrypoint recomendado

```
INSTALAR-1-CLIQUE.vbs   ← duplo clique: instala oculto, sem flicker
```

- `INSTALAR.cmd` é apenas um wrapper que chama o `.vbs`.
- `INSTALAR.ps1` é o orquestrador (elevação UAC única, log, detecção, abertura do painel).
- `instalar-tudo.bat` é o instalador do agente, chamado pelo `.ps1` com `/silent`.

### Pré-condição (já atendida no repositório)

A pasta `execução bat` contém os arquivos fixos:

```
server-ip.txt    → 192.168.0.94
server-port.txt  → 4598
```

Eles são a **primeira prioridade** em `detect-server.ps1`, `gravar-config.ps1`, `registrar-pc.ps1`, `auto-heal.ps1`, `CRIAR-ATALHOS.ps1` e `instalar-tudo.bat`. Isso impede que o instalador descubra o servidor antigo `.238:5903` por scan.

### Fluxo esperado (saída correta)

```
› Servidor Inventário encontrado: 192.168.0.94
› Login Inventário TI: OK
› Login Zabbix: falhou          ← ESPERADO no cliente (sem Zabbix local)
› Painel Inventário TI aberto.
› Painel Zabbix aberto.
```

Se aparecer `Login Zabbix: OK` no cliente, ótimo. Se aparecer `falhou`, **ignore**: o agente installa e cadastra normalmente.

### Validação no PC cliente

```powershell
Select-String '^Server|^ServerActive|^Hostname|^HostMetadata' 'C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf'
# esperado:
#   Server=192.168.0.94
#   ServerActive=192.168.0.94
#   Hostname=<NOME_DO_PC>
#   HostMetadata=inventario-ti <IP_REAL_DO_PC>
```

---

## 4. Configuração da aplicação na `.94`

Arquivo: `monitor/zabbix-config.json`

### Opção A — proxy (em uso)

```json
{
  "apiUrl": "http://192.168.0.238:5903/zabbix-api",
  "usuario": "Admin",
  "senha": "<senha-legado>"
}
```

### Opção B — Zabbix local da `.94`

```json
{
  "apiUrl": "http://127.0.0.1:8081/api_jsonrpc.php",
  "usuario": "Admin",
  "senha": "zabbix"
}
```

> ⚠️ **Atenção:** `127.0.0.1:8081` na máquina `.238` é ocupado pelo `wslrelay`, não pelo Zabbix. O proxy usa o IP LAN `192.168.0.238` para contornar isso.

---

## 5. Validação rápida

### Proxy Zabbix (de qualquer máquina da LAN)

```powershell
$body = '{"jsonrpc":"2.0","method":"apiinfo.version","id":1,"params":{}}'
$r = Invoke-WebRequest 'http://192.168.0.238:5903/zabbix-api' -Method Post -ContentType 'application/json-rpc' -Body $body -TimeoutSec 10 -UseBasicParsing
[System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
# result = "7.0.31"
```

### Login via proxy

```powershell
$body = '{"jsonrpc":"2.0","method":"user.login","id":1,"params":{"username":"Admin","password":"<senha-legado>"}}'
$r = Invoke-WebRequest 'http://192.168.0.238:5903/zabbix-api' -Method Post -ContentType 'application/json-rpc' -Body $body -TimeoutSec 10 -UseBasicParsing
[System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
# result = <token>
```

### Suite de testes

```bash
git pull origin main
npm test        # 43/43
node --check server.cjs
```

### Itens do `TERM-COMPRAS10` no Zabbix da `.238`

```powershell
$api='http://192.168.0.238:8081/api_jsonrpc.php'
$b=@{jsonrpc='2.0';method='user.login';id=1;params=@{username='Admin';password='<senha-legado>'}}|ConvertTo-Json
$a=(Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc' -Body $b).result
$p=@{jsonrpc='2.0';method='item.get';id=1;auth=$a;params=@{output=@('key_','lastvalue','lastclock');hostids=@('10684');limit=10}}|ConvertTo-Json -Depth 8
Invoke-RestMethod $api -Method Post -ContentType 'application/json-rpc' -Body $p |
  ForEach-Object { Write-Output "$($_.key_) = $($_.lastvalue) clock=$($_.lastclock)" }
```

---

## 6. Firewall na `.238` (já liberado)

| Regra | Porta | Remote | Ação |
|---|---|---|---|
| Inventario TI - porta 5903 | 5903 | Any | Allow |
| Inventario TI - Zabbix 8081 | 8081 | 192.168.0.94 | Allow |
| Inventario TI - Zabbix 10051 | 10051 | 192.168.0.94 | Allow |

Verificar (como administrador):

```powershell
Get-NetFirewallRule | Where-Object { $_.DisplayName -like 'Inventario*' } |
  ForEach-Object { $a=$_|Get-NetFirewallAddressFilter; $p=$_|Get-NetFirewallPortFilter
    Write-Output "$($_.DisplayName) | enabled=$($_.Enabled) | port=$($p.LocalPort) | remote=$($a.RemoteAddress)" }
```

---

## 7. Push dos commits pendentes na `.94`

O outro agente tem commits locais (incluindo a correção do `acesso-automatico.html`) e precisa de um **PAT do GitHub** (`ghp_` ou `github_pat_`) com escopo `repo`.

```bash
# na .94
GH_PAT=ghp_... scripts/push-com-pat.sh
# ou
gh auth login && git push origin main
```

O token `agt_...` gerado pelo app (`monitor/api-tokens.json`) **não** serve para o GitHub.

---

## 8. Histórico de commits relevantes

| Commit | Descrição |
|---|---|
| `45c5bbc` | README completo (metas, arquitetura, linha do tempo) |
| `0d0ecd9` | Nomes de CPU/GPU via `wmi.get` no template e no painel |
| `904f216` | Porta do painel configurável via `server-port.txt` |
| `52ed6ec` | Auditoria do instalador (parser de porta, robustez) |
| `bfa0073` | Fixa `server-ip.txt=192.168.0.94` e `server-port.txt=4598` |
| `4a10871` | Vigia não lê `server-port.txt` do instalador (evita loop) |
| `5e2c806` | Proxy Zabbix API na porta 5903 (`/zabbix-api`) |
| **pendente** | Correção do `acesso-automatico.html` + CORS no proxy |

---

## 9. Migração do Zabbix server para a `.94` (portproxy)

Para **não precisar de senha de administrador da `.108`**, o Zabbix foi migrado com redirecionamento de porta:

```
agente .108 ──active──▶ 192.168.0.238:10051 ──portproxy──▶ 192.168.0.94:10051
                                                              (Zabbix server real)
```

### O que foi feito na `.238` (já aplicado)

```powershell
# 1) libera a porta 10051 (Zabbix server local)
docker stop zbx-server

# 2) redireciona 10051 para a .94 (execute como Administrador)
netsh interface portproxy reset
netsh interface portproxy add v4tov4 `
  listenaddress=192.168.0.238 listenport=10051 `
  connectaddress=192.168.0.94  connectport=10051
netsh interface portproxy show all
```

> O `zbx-web` (8081) continua rodando na `.238` — só o `zbx-server` foi parado.

### O que foi feito no Zabbix da `.94`

- Interface do host `TERM-COMPRAS10` (id `10684`) corrigida para `192.168.0.108:10050`
  (o portproxy faz NAT e o Zabbix via a origem `.238`; a interface precisa ser redefinida).
- Ação de auto-registro (id `8`, 5 operações) e template `10351` já estavam corretos.

### Validação

```powershell
# no Zabbix da .94, itens devem ter clock recente:
#   system.cpu.util      -> 16.9
#   vm.memory.util       -> 79.5
#   agent.ping           -> 1
#   perf_counter_en[...GPU Engine...] -> 0
```

### Trocar o app da `.94` para o Zabbix local (depois do pull do commit que corrige o cache)

```powershell
$u='http://192.168.0.94:4598'
$sess=$null
$null=Invoke-WebRequest -SessionVariable sess -Uri "$u/api/auth/login" -Method Post `
  -ContentType 'application/json' -Body '{"username":"admin","senha":"admin123"}' -TimeoutSec 12
$body='{"url":"http://127.0.0.1:8081/api_jsonrpc.php","usuario":"Admin","senha":"zabbix"}'
Invoke-RestMethod -WebSession $sess -Uri "$u/api/zabbix/config" -Method Post `
  -ContentType 'application/json' -Body $body -TimeoutSec 15
```

> ⚠️ Antes da correção do cache, o POST salvava mas o `zabbix-bridge` continuava usando a URL antiga até reiniciar. Agora `recarregarConfig()` invalida o cache na hora.

Depois disso, o proxy `/zabbix-api` da `.238` não é mais necessário (pode ser mantido como fallback).

---

## 9.1 Desligar o Zabbix server da `.238` (definitivo)

O `zbx-server` local **não é mais necessário** — a porta 10051 da `.238` é redirecionada para a `.94`. Para desligar e impedir que volte (inclusive após reboot):

```powershell
# na .238
powershell -ExecutionPolicy Bypass -File scripts\desligar-zabbix-local.ps1
```

O script:
1. para o container `zbx-server`;
2. muda a restart policy para **`no`** (não volta com reboot);
3. mantém `zbx-web` (8081) e `zbx-postgres` rodando;
4. mantém o **portproxy** ativo.

> ⚠️ **Nunca** executar `docker compose -f docker-compose.zabbix.yml up -d` na `.238` — isso traria o `zbx-server` de volta e ocuparia a porta 10051, quebrando o redirecionamento.

Estado esperado na `.238`:

```
zbx-web      Up (healthy)
zbx-postgres Up (healthy)
zbx-server   Exited (0)        ← desligado, restart=no
portproxy    192.168.0.238:10051 -> 192.168.0.94:10051
```

## 9.2 Garantir o Zabbix na `.94` (download do zero)

A `.94` já roda Zabbix 7.0.32. Se precisar reinstalar/baixar as imagens:

```bash
# na .94
git pull origin main
bash scripts/instalar-zabbix-94.sh
```

O script é **idempotente**: verifica Docker + compose, faz `docker compose pull` (baixa `zabbix/zabbix-server-pgsql:alpine-7.0-latest`, `zabbix-web-nginx-pgsql` e `postgres:16-alpine` do Docker Hub), sobe os containers e valida a API em `127.0.0.1:8081`.

---

## 10. Resumo executivo

1. ✅ Servidor oficial: **`.94:4598`**.
2. ✅ Instalador aponta para `.94:4598` e instala **apenas o Zabbix Agent 2**.
3. ✅ **Zabbix server migrado**: `.238:10051` redireciona para `.94:10051` (portproxy).
4. ✅ Painel da `.94` mostra CPU/RAM/GPU/disco do `TERM-COMPRAS10` com dados **reais via Zabbix local**.
5. ✅ `Login Zabbix: falhou` no cliente é esperado e inofensivo; na `.94` foi corrigido.
6. ✅ `zbx-server` da `.238` desligado com `restart=no` (script `scripts/desligar-zabbix-local.ps1`).
7. ✅ `.94` consegue baixar/instalar o Zabbix com `bash scripts/instalar-zabbix-94.sh` (idempotente).
8. ⏳ Falta: push dos commits locais da `.94` (PAT).
