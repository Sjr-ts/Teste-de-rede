# Relatório de estado atual — 03/12/2026

Auditoria executada na máquina `192.168.0.94` (Linux `transobra`). Todos os dados
abaixo foram lidos ao vivo das APIs do painel e do Zabbix — nada é estimativa.

## 1. Resumo executivo

| Item | Estado |
|---|---|
| Servidor oficial | `http://192.168.0.94:4598` — UP |
| Porta 9909 | Ocupada por **outra aplicação** (Vite do `marcador-de-reuniao`) — não usar |
| Login do painel | `admin` / `admin123` — OK |
| Zabbix local | `http://127.0.0.1:8081` — 7.0.32, `Admin`/`zabbix` |
| Testes | `npm test` → 43/43 |
| Auditoria de dependências | `npm audit` → 0 vulnerabilidades |
| GitHub | `main` sincronizado, 0 ahead / 0 behind |

## 2. Painel — `/api/monitor/painel`

| Equipamento | IP | Estado | CPU | GPU | RAM | Disco | Modelos |
|---|---|---|---|---|---|---|---|
| TERM-COMPRAS10 | 192.168.0.108 | ACESSIVEL | 5.4% (Zabbix) | 0% (Zabbix) | 71.6% | 36.1% | Intel Pentium G5500 / UHD 630 |
| TERM-NOT-TI | 192.168.0.238 | ACESSIVEL | 6.0% (Zabbix) | 0% (Zabbix) | 85.3% | 67.7% | i7-1255U / Iris Xe |

KPIs: 2 alvos, 2 acessíveis, 0 sem resposta, 0 sem dados, disponibilidade 100%.

O servidor `.94` **não** aparece no monitoramento: o registro antigo foi removido.
O inventário versionado contém somente `.108` e `.238`.

## 3. Zabbix local

- Versão: **7.0.32** (`apiinfo.version`).
- Grupo `Inventario TI` = `22`.
- Ação de auto-registro `8` — **habilitada**, 5 operações.
- Template `10351` (`Windows by Zabbix agent active`) — itens `wmi.get` de
  `Win32_Processor` e `Win32_VideoController` com `delay=1m` (script idempotente
  `scripts/garantir-modelos-zabbix.cjs` garante esse valor).
- Hosts:
  - `10684` TERM-COMPRAS10 → 192.168.0.108, templates Windows agent + ICMP Ping,
    tags `inventario_id=2`, `setor=TI`, `inventario_origem=autoreg`.
  - `10686` TERM-NOT-TI → 192.168.0.238, template Windows agent, tag
    `inventario_origem=autoreg`.
  - `10084` Zabbix server → 127.0.0.1, templates Linux agent + health.
- Itens com `clock` recente nos dois PCs: `system.cpu.util`, `vm.memory.util`,
  `agent.ping`, `perf_counter_en[\GPU Engine(*)\Utilization Percentage]`,
  `wmi.get[...Win32_Processor]` e `wmi.get[...Win32_VideoController]`.
- Problemas abertos: 5, severidade média, nenhum crítico.

## 4. Instalador e configuração

```
execução bat/server-ip.txt     = 192.168.0.94
execução bat/server-port.txt   = 4598
execução bat/zabbix-senha.txt  = zabbix
server-port.txt (raiz)         = 4598
iniciar-servidor.ps1           = porta configurável (padrão 4598)
vigia-servidor.ps1             = lê server-port.txt da raiz
frontend/acesso-automatico.html = porta atual + fallback 4598/5903 e proxy
```

Saída esperada do instalador no cliente:

```
✅ Servidor encontrado em 192.168.0.94:4598
› Login Inventário TI: OK
› Login Zabbix: OK (8081)
› Painel Inventário TI aberto.
› Painel Zabbix aberto.
```

`Login Zabbix: falhou` no cliente é inofensivo: o `verificar-agente.ps1` testa
`127.0.0.1:8081` na máquina cliente, onde não há Zabbix local.

## 5. Correções aplicadas nesta sessão

- Porta da app trocada de 9909 → **4598** (9909 estava ocupada por outro app).
- `ICMP` como fallback real quando o TCP falha; parser de ping corrigido para
  o formato do Linux (`64 bytes from ...`).
- Métricas locais no Linux (CPU/RAM/disco via `os` + `statfs`).
- Identificação de GPU local sem contador (ex.: `Device 1234:1111`).
- Distinção de GPU virtual e nomes de CPU/GPU no painel.
- `data.json` com `.108` + `.238`, sem `.94`.
- Não rebaixar `ACESSIVEL` para `SEM_DADOS` quando o ping está fresco e o
  Zabbix não tem dados para aquele host.
- Script idempotente para `delay=1m` nos itens de nome de CPU/GPU e `delay=1s`
  em CPU/RAM do template (antes médias de 1 minuto eram exibidas como "agora").

## 6. Como reproduzir a validação

```bash
cd /home/transobra/Teste-de-rede
git pull origin main
npm test
curl -sS -c /tmp/c.txt -H 'Content-Type: application/json' \
  -d '{"username":"admin","senha":"admin123"}' \
  http://192.168.0.94:4598/api/auth/login
curl -sS -b /tmp/c.txt http://192.168.0.94:4598/api/monitor/painel
node scripts/garantir-modelos-zabbix.cjs
```

## 6.1 Investigação "os dados não parecem reais"

Comparação ao vivo (API bruta do Zabbix × API do painel) confirmou que o painel
**não inventa nem altera** os números: CPU/RAM/disco exibidos são exatamente
`system.cpu.util`, `vm.memory.util` e `vfs.fs.dependent.size[C:,pused]` dos hosts
`10684`/`10686`, com `lastclock` de segundos. Os agentes se identificam como
`TERM-COMPRAS10` e `TERM-NOT-TI` (`agent.hostname`, `system.uname` Windows).

Prova concreta da divergência investigada (mesmo instante, mesmo host):
`system.cpu.util` = **19.0%** (média `avg1`) × `Win32_PerfFormattedData_PerfOS_Processor`
`PercentProcessorTime[_Total]` = **34%** (instantâneo). O painel estava exibindo a
média de 1 minuto como se fosse "agora".

O que explicava a diferença perceptível na prática:

- CPU em Task Manager no Windows usa **`% Processor Utility`**, não `% Processor
  Time`. Na `.238`, `PercentProcessorTime _Total` ~16% × `\Processor
  Information(_Total)\% Processor Utility` ~46%; contra 30–40% informados pelo
  usuário, `% Processor Utility` é a fonte correta. Adicionado item
  `perf_counter_en["\Processor Information(_Total)\% Processor Utility"]`
  (`1s`, preferido); item `PercentProcessorTime _Total` e `system.cpu.util`
  (`avg1`) ficam como fallback. RAM/CPU itens base ajustados para `1s`.
- O item de GPU inicial era `perf_counter_en["\GPU Engine(*)\Utilization Percentage"]`,
  que pode retornar `0` mesmo com instâncias reais. Adicionado item robusto
  `wmi.getall[root/cimv2,"SELECT Name,UtilizationPercentage FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine"]`,
  que soma `UtilizationPercentage` de todas as instâncias (capado em 100) e é
  preferido; `perf_counter_en` fica como fallback. Se a GPU está ociosa, `0` é o
  valor real do agente — não é injetado pelo painel.

## 7. Observações operacionais

- A app foi iniciada manualmente na 4598; se o servidor reiniciar, suba com:
  `PORT=4598 node server.cjs` (ou use `iniciar-servidor.ps1` no Windows).
- Não rodar `docker compose up -d` na `.238`: isso traria o `zbx-server` de volta
  e quebraria o portproxy `10051 → .94`.
- Não reabilitar tarefas `ZabbixAgent-*` na `.238` nem reiniciar a app lá.
- Tokens de automação (`agt_...`) não servem para o GitHub; push exige PAT
  (`ghp_...`/`github_pat_...`) via `scripts/push-com-pat.sh`.
