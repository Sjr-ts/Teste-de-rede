# Instruções definitivas — servidor oficial `192.168.0.94:9909`

> **Propósito:** documento único para quem for operar/migrar a aplicação e o Zabbix.
> Contém diagnóstico, correções aplicadas, passo a passo, validação e histórico.
> Atualizado em 02/12/2026.

---

## 1. Quem é quem (diagnóstico)

| Endereço | O que é | Estado |
|---|---|---|
| `192.168.0.238:5903` | Servidor **antigo** (máquina do desenvolvedor). App Node + Zabbix Docker (8081/10051). | ✅ Continua rodando; **não foi desligado** |
| `192.168.0.94:9909` | **Servidor oficial** (máquina `transobra`, Linux). App Node. | ✅ Rodando, com o mesmo código |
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
const CRED = { inv:{u:'admin',s:'admin123'}, zbx:{u:'Admin',s:'Monitor2026!'} };
```

Na `.94`, o painel está na **9909** e o Zabbix é remoto (proxy), com senha **`zabbix`** no Zabbix local ou **`Monitor2026!`** no proxy. Por isso o auto-login falhava, embora os painéis abrissem normalmente.

### Correção aplicada (commit pendente na `.94`)

`acesso-automatico.html` agora:

- usa a **porta atual** quando aberto via HTTP (5903 ou 9909) e tenta `[9909, 5903]` quando aberto como `file://`;
- tenta Zabbix **local (8081)** e, se falhar, o **proxy `/zabbix-api`** na porta do painel;
- para o proxy tenta `Monitor2026!` e depois `zabbix`; para o local tenta `zabbix` e depois `Monitor2026!`;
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
server-port.txt  → 9909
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
  "senha": "Monitor2026!"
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
$body = '{"jsonrpc":"2.0","method":"user.login","id":1,"params":{"username":"Admin","password":"Monitor2026!"}}'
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
$b=@{jsonrpc='2.0';method='user.login';id=1;params=@{username='Admin';password='Monitor2026!'}}|ConvertTo-Json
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
| `bfa0073` | Fixa `server-ip.txt=192.168.0.94` e `server-port.txt=9909` |
| `4a10871` | Vigia não lê `server-port.txt` do instalador (evita loop) |
| `5e2c806` | Proxy Zabbix API na porta 5903 (`/zabbix-api`) |
| **pendente** | Correção do `acesso-automatico.html` + CORS no proxy |

---

## 9. Resumo executivo

1. ✅ Servidor oficial: **`.94:9909`**.
2. ✅ Instalador aponta para `.94:9909` e instala **apenas o Zabbix Agent 2**.
3. ✅ Painel da `.94` mostra CPU/RAM/GPU/disco do `TERM-COMPRAS10` via proxy.
4. ✅ `Login Zabbix: falhou` no cliente é esperado e inofensivo; na `.94` foi corrigido.
5. ⏳ Falta: push dos commits locais da `.94` (PAT) e, se quiser migração total, reconfigurar o agente da `.108` para `.94`.
