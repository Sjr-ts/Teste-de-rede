# Inventário de TI + Monitoramento integrado com Zabbix

Sistema interno para uma operação de **~100 ou mais equipamentos**: cadastro de
computadores, monitoramento de rede em tempo real, métricas reais de CPU/GPU/RAM/
disco/uptime, integração com Zabbix 7.0 e **instalador de agente em 1 clique**.

> **Repositório:** https://github.com/Sjr-ts/Teste-de-rede · branch `main`
> **Painel:** `http://<ip-do-servidor>:<porta>/index.html` (nesta instalação:
> `http://192.168.0.94:9909/`) · **login:** `admin` / senha local definida pelo
> administrador (ver `monitor/users.json`, fora do git). A porta é configurável
> por `PORT` (padrão `5903`).
> **Estado atual:** `main` sincronizada com o GitHub; suíte de testes **43/43**
> a partir de um clone limpo (`npm install && npm test`).

---

## Índice

1. [Metas do projeto](#1-metas-do-projeto)
2. [O que o sistema faz hoje](#2-o-que-o-sistema-faz-hoje)
3. [Arquitetura](#3-arquitetura)
4. [Fluxo do monitoramento](#4-fluxo-do-monitoramento)
5. [Fluxo do cadastro e do IP adaptativo](#5-fluxo-do-cadastro-e-do-ip-adaptativo)
6. [Instalador do agente (1 clique)](#6-instalador-do-agente-1-clique)
7. [Módulo de Alertas](#7-módulo-de-alertas)
8. [Interface e navegação](#8-interface-e-navegação)
9. [Tempo real — como funciona](#9-tempo-real--como-funciona)
10. [Teste e validação](#10-teste-e-validação)
11. [Linha do tempo do progresso](#11-linha-do-tempo-do-progresso)
12. [Estrutura de arquivos](#12-estrutura-de-arquivos)
13. [Instalação e operação](#13-instalação-e-operação)
14. [Segurança](#14-segurança)
15. [Documentação complementar](#15-documentação-complementar)

---

## 1. Metas do projeto

| Meta | Como foi atendida |
|---|---|
| **Cadastro centralizado** | Computadores, setores, ramais, manutenções, O.S., trocas, software, usuários e histórico em `data.json`, com logs de auditoria |
| **Monitoramento em tempo real** | Coletor TCP paralelo + Zabbix com itens a cada 1s + SSE/painel a cada 1s |
| **Escala para 100+ PCs** | Paginação (10/25/50/100), ordenação por coluna, modo denso automático acima de 30 linhas, ciclo do coletor em ~300 ms |
| **Sem dado falso** | Nenhum mock alimenta o painel; `/api/monitor/mock/*` existe apenas para testes isolados; prévia `?mock=N` é opt-in e avisada na tela |
| **Instalação sem tocar no teclado** | `INSTALAR-1-CLIQUE.vbs`: duplo clique + UAC, todo o resto oculto |
| **IP adaptativo** | O agente re-registra sozinho quando o IP muda; o servidor substitui o registro antigo (não cria linha fantasma) e grava o novo IP no cadastro |
| **Registro automático no Inventário** | O instalador envia nome, IP, série, fabricante/modelo, processador, RAM, disco, SO e MAC via POST autenticado |
| **Alertas reais** | Eventos de instalação, boot, rede, troca de IP e serviço do agente viram logs e alertas na aplicação |
| **Design profissional e simples** | Menu com 8 itens (5 essenciais + 3 telas com abas), KPIs, barras de uso, cores por severidade |
| **Zero flicker** | Tarefas agendadas via `wscript.exe` + `SW_HIDE`, console do instalador oculto, vigia e auto-heal sem janela |
| **Tudo versionado** | Código e dados da aplicação no GitHub; credenciais e telemetria fora do git |

---

## 2. O que o sistema faz hoje

### Cadastro
- 14 telas preservadas (Dashboard, Computadores, Manutenções, Ordens, Alertas,
  Setores, Histórico, Relatórios, Usuários, Ferramentas, Software, Ramais,
  Trocas, Monitoramento) agrupadas em um menu de **8 itens**.
- Cada computador pode ter: nome, IP, série, modelo/marca, processador, memória,
  armazenamento, SO, MAC, setor, localização, usuário designado, fornecedor,
  ciclo de manutenção e fotos.
- O instalador preenche automaticamente os campos de hardware; o suporte só
  completa o que faltar (usuário, localização, ramal etc.). **Campos já
  preenchidos pelo usuário nunca são sobrescritos.**

### Monitoramento
- Estado por host: `ACESSIVEL`, `SEM_RESPOSTA`, `SEM_DADOS`, `DESLIGADO_ESPERADO`,
  `EMPRESA_PARADA`, `IP_OBSOLETO`.
- Classificador de contexto: falha real × desligamento planejado (janelas
  `EXPEDIENTE`, `ALMOCO`, feriados, horizontality por setor).
- Disponibilidade, latência média/P95, perda %, falhas consecutivas, MTTR,
  alertas evitados e incidentes por setor.
- Métricas de CPU/GPU/RAM/disco/uptime: locais no PC servidor; via Zabbix nos PCs
  remotos (com badge `ZABBIX` e idade do dado).

### Zabbix
- Sincronização inteligente inventário → Zabbix (hosts, manutenções, dashboard).
- Action de auto-registro com 5 operações: adiciona host, grupo `Inventario TI`,
  tag `inventario_origem=autoreg`, template `Windows by Zabbix agent active`
  (id 10351) e `inventory_mode=0`.
- Auto-registro/gravação de IP: nova interface do host quando o metadata muda.
- Problemas em aberto com severidade, tags e resolução automática.

### Alertas
- Módulo próprio com KPIs, filtros, tabela paginada e resolução em massa.
- Eventos do agente + eventos do coletor + Zabbix alimentam a lista.
- Badge no menu com contagem de abertos.

---

## 3. Arquitetura

```
   Navegador (SPA vanilla, sem build)
        │  HTTP :PORT (padrão 5903; aqui 9909) · SSE /api/monitor/stream
        ▼
   server.cjs ── Express ──┬── REST /api/* (auth por cookie HttpOnly)
        │                  ├── enriquecimento com Zabbix (/api/zabbix/*)
        │                  └── player de SSE (métricas locais + Painel)
        │
        ├── monitor/service.js       orquestração do coletor e estado
        │     ├── pinger.js          pingRapido(): TCP paralelo 10050/5903
        │     ├── hostmetrics.js     CPU/GPU/RAM/disco/uptime reais
        │     ├── tempo-real.js      amostrador persistente 1x/s
        │     ├── classificador.js   falha real × desligamento esperado
        │     ├── alerts.js          diagnósticos e limiares
        │     ├── zabbix-bridge.js   API Zabbix, sync, IP adaptativo
        │     └── storage.js         data.json + telemetria em monitor/data/
        │
        ├── data.json                inventário + logs + alertas
        ├── frontend/                index.html, css/style.css, js/app.js, js/monitor.js
        └── Docker Compose           zbx-server, zbx-web, zbx-postgres
```

**Sem framework de frontend, sem build.** Renderização diferencial (o DOM só é
recriado quando a assinatura muda) e SSE para empurrar métricas sem refresh.

---

## 4. Fluxo do monitoramento

1. **`obterAlvos()`** (`monitor/service.js`) monta a lista:
   - `monitor/data/targets.json` (alvos customizados) + `data.json.computadores`;
   - inclui o PC local automaticamente **enquanto o agente Zabbix estiver
     instalado** (sem agente, a linha some — foi testado);
   - quando o IP local muda, **substitui** o registro antigo pelo novo.
2. **Ciclo do coletor** (`executarCiclo()`, a cada **2 s**):
   - `pingRapido()` faz TCP connect paralelo nas portas **10050** (agente) e
     **PORT** do painel (padrão 5903; aqui 9909), timeout 200 ms por porta;
    - 100 IPs levam ~300 ms (medido) — muito abaixo do limite de 15 s;
    - se nenhuma porta TCP responder, usa ICMP nativo como fallback (dado real:
      o TCP sozinho marca como sem resposta hosts que respondem ping);
    - grava medição, atualiza falhas consecutivas e histórico deslizante;
   - classifica o estado e grava alertas.
3. **Enriquecimento Zabbix** (`server.cjs`):
   - disponibilidade/latência e métricas completas vindas da API;
   - casamento por IP **ou por nome do host** (resolve interface `172.22.0.1`
     do bridge Docker);
   - PC local nunca é rebaixado pelo Zabbix (coletor local é a fonte de verdade).
4. **Frontend**: `/api/monitor/painel` + SSE; cache de 1 s; KPIs e tabela
   atualizados a cada 1 s; CPU/GPU locais via amostrador persistente.

### Detecção de desconexão (validada)

Alvo temporário com IP sem resposta: em **~12 s** virou `SEM_RESPOSTA` com
13 falhas consecutivas e gerou 3 alertas. Após 3 falhas (~6 s) o estado já muda;
o limiar configurável é `limites.falhasConsecutivasParaAlerta = 3`.

---

## 5. Fluxo do cadastro e do IP adaptativo

### Auto-cadastro pelo instalador
`registrar-pc.ps1` coleta dados reais via CIM/WMI e envia:

```
POST /api/computadores/auto-registro
{ nomePc, ipAddress, numeroSerie, modeloMarca, fornecedor,
  processador, memoriaRam, armazenamento, sistemaOperacional, macAddress }
```

O servidor cria o registro (ou completa campos vazios), grava log de auditoria e
incrementa `_rev`. Evento `INSTALACAO` também é registrado.

### Mudança de IP
1. `auto-heal.ps1` (boot + a cada 5 min) calcula o IP real (Ethernet antes de
   Wi-Fi, ignora loopback/APIPA/virtual/bridge);
2. reescreve `HostMetadata=inventario-ti <novo-ip>` e reinicia o agente;
3. envia `POST /api/computadores/auto-registro` com `atualizarIp=true`;
4. reporta evento `TROCA_IP`;
5. `obterAlvos()` substitui a linha antiga no painel — sem duplicata, sem
   "linha fantasma";
6. o sync do Zabbix **nunca** grava IP `172.16/12` (bridge Docker) no cadastro.

Teste real: troca para `.250` e volta para `.238` — cadastro e monitoramento
sincronizados, uma linha por PC.

---

## 6. Instalador do agente (1 clique)

Pasta: **`execução bat/`** (copiar a pasta inteira para o PC cliente).

| Arquivo | Papel |
|---|---|
| **`INSTALAR-1-CLIQUE.vbs`** | **entry point**: duplo clique, `WshShell.Run(cmd, 0, True)`, sem console |
| `INSTALAR.cmd` | wrapper de compatibilidade |
| `INSTALAR.ps1` | orquestrador: elevação UAC, log `instalar.log`, descoberta do servidor |
| `instalar-tudo.bat` | download do MSI oficial (TLS 1.2 + 3 tentativas), instalação, conf, cadastro, atalhos, tarefas |
| `detect-server.ps1` | `server-ip.txt` → `127.0.0.1` → scan paralelo de toda a sub-rede na 5903 com health check |
| `gravar-config.ps1` | grava `zabbix_agent2.conf` + `inv-meta.ps1` |
| `registrar-pc.ps1` | cadastra o PC no Inventário |
| `auto-heal.ps1` | boot + 5 min, corrige IP/conf/serviço e reporta eventos |
| `CRIAR-ATALHOS.ps1` | cria atalhos e gera os `ABRIR-*.vbs` |
| `EXECUTAR-AUTO-HEAL.vbs`, `EXECUTAR-BOOT.vbs`, `EXECUTAR-REDE.vbs`, `EXECUTAR-VIGIA.vbs` | wrappers `wscript` + `SW_HIDE` das tarefas |
| `instalar-silencioso.vbs` | tarefa silenciosa boot/logon |
| `registrar-tarefa-rede.ps1` | tarefa por evento `NetworkProfile` 10000/10001 |

**Comportamento:** aparece **somente o UAC uma vez** (obrigatório do Windows para
criar o serviço). Depois: download, instalação, config, cadastro e tarefas rodam
em silêncio. No final, `instalar.log` abre no Bloco de Notas e o painel abre no
navegador. Nenhuma janela de PowerShell/cmd pisca — validado com monitor de 5 min.

**Servidor em outro IP:** o instalador descobre pelo health check na porta 5903;
para fixar, crie `server-ip.txt` ao lado do `.bat` com o IP. Testado com IP fixo
diferente.

---

## 7. Módulo de Alertas

- Rota `GET /api/alertas` (filtro por estado, paginação) e
  `POST /api/alertas/resolver`.
- `POST /api/agente/evento` registra eventos do agente:
  `INSTALACAO`, `BOOT`, `REDE_CONECTADA`, `REDE_DESCONECTADA`, `TROCA_IP`,
  `AGENTE_PARADO`, `AGENTE_RECUPERADO`.
- Eventos informativos viram log; os demais abrem alerta e **se resolvem
  sozinhos** com o evento inverso (ex.: rede reconectada resolve "rede
  desconectada").
- O coletor gera alertas de disponibilidade/classificação; o Zabbix contribui
  com problemas abertos.
- Na tela: KPIs **Abertos / Críticos-altos / Abertos hoje / Resolvidos**, busca,
  filtros, seleção e "Resolver selecionados", atualização automática a cada 15 s.

---

## 8. Interface e navegação

Menu final com **8 itens**:

```
Dashboard
Computadores
Ramais
Monitoramento
Alertas
─────────────────
Gestão ▸ Serviços  (Manutenções, Ordens, Trocas, Software)
         Cadastros (Setores, Usuários, Relatórios)
         Sistema   (Histórico, Ferramentas)
```

As 14 seções originais foram **movidas para dentro de abas**, não apagadas.
Nenhuma funcionalidade foi perdida.

**Monitoramento:** linha de status (coletor, Zabbix, PC, CPU/GPU/RAM/disco),
6 KPIs, tabela paginada com barras de uso e idade do dado, e problemas em aberto.

**Prévia visual:** `index.html?mock=100` gera 100 PCs fictícios **só no
navegador**, com aviso na tela e nada gravado — serve para validar layout com
muitos equipamentos.

---

## 9. Tempo real — como funciona

| Camada | Intervalo |
|---|---|
| Itens do Zabbix (CPU, RAM, GPU, uptime, `agent.ping`) no host e no template | **1 s** |
| Consulta do painel `/api/monitor/painel` | **1 s** |
| Cache de métricas do servidor | **1 s** |
| CPU/GPU do PC local (amostrador persistente + SSE) | **1 s** |
| Ciclo do coletor de disponibilidade (TCP paralelo) | **2 s** (~300 ms de execução) |
| Módulo de Alertas | **15 s** |

O item de disco é dependente (herda do master via LLD) e por regra do Zabbix
permanece `delay=0`; não é falha.

Cada métrica mostra a idade real: `agora`, `há Ns`. Se um valor não muda em 1 s,
é porque o uso do PC não variou — não é travamento.

**Cache do navegador:** HTML/JS/CSS são servidos com `Cache-Control: no-store`,
então correções no painel aparecem na próxima recarga sem `Ctrl+F5`.

---

## 10. Teste e validação

```powershell
npm test        # node:test → 43/43
node --check server.cjs
node --check monitor/service.js
```

O teste de integração HTTP sobe o servidor em **sandbox temporário**, com
configuração e usuário de teste gerados na hora: não lê, copia nem altera
`monitor/config.json`, credenciais ou telemetria locais. Por isso a suíte passa
completa logo após `git clone` + `npm install`.

Validações já executadas e registradas nos commits:

- instalador E2E do zero (desinstalar → UAC → instalar): `exit=0`, MSI baixado,
  PC cadastrado com 8 campos reais, agente `Running`, host no Zabbix com template;
- scan de sub-rede com IP fixo diferente: respeitou `server-ip.txt`;
- troca de IP real (`.238 → .250 → .238`): cadastro e painel sem linha duplicada;
- desconexão simulada: `SEM_RESPOSTA` em ~12 s + alertas;
- prévia com 100 PCs: paginação `1–25 de 100`, 4 páginas;
- monitor de janelas por 5 min: **0 consoles visíveis**;
- 100 TCP connects paralelos: **317 ms**.

---

## 11. Linha do tempo do progresso

| Data | Marco | Commit |
|---|---|---|
| 2026-10-29 | Base do sistema: Inventário + Monitoramento integrado | `b6010bd` |
| 2026-10-29 | CPU real, disponibilidade Zabbix e enriquecimento de hosts | `fc50c19`, `0f50c16` |
| 2026-10-29 | SSE com métricas Zabbix (fim do piscar `INDISP.`) | `ae7f95d` |
| 2026-10-29 | GPU via Zabbix (`perf_counter GPU Engine`) | `7137c5e` |
| 2026-10-30 | Consistência API/SSE, idade dos dados, alerta Zabbix offline | `93b5525`, `5c7cf5e` |
| 2026-11-03 | CPU em tempo real (contador do Task Manager) e KPIs maiores | `b3c228c`, `6e87325` |
| 2026-11-03 | Painel sem travamento; Problemas Zabbix integrados | `99e2a33` |
| 2026-11-04 | Sync inteligente Inventário × Zabbix | `1b59940` |
| 2026-11-11 | Segurança real (scrypt, HttpOnly, tokens, webhook), 100% offline e sem mock | `7df1b0e` |
| 2026-11-12 | Sidebar estilo Zabbix e cards com dados reais | `e689361` |
| 2026-11-25–27 | Instalador 1-clique, atalhos, auto-heal, vigia, **fim do flicker** | `562e861`, `d2d509c`, `663aed7` |
| 2026-11-27 | Auditoria: 511 linhas de código morto removidas, zero mock vazando | `08bed73` |
| 2026-11-30 | Auto-cadastro do PC no Inventário pelo instalador | `95dce43` |
| 2026-11-30 | Troca de IP substitui o registro (sem linha fantasma) | `118cc68` |
| 2026-11-30 | Módulo de Alertas + eventos do agente | `3635982` |
| 2026-11-30 | Menu com 8 itens e 14 seções preservadas em abas | `c6dc0ed` |
| 2026-11-30 | Escala para 100+ PCs: paginação, ordenação, modo denso | `35eac35` |
| 2026-11-30 | Prévia `?mock=100` no app real (opt-in) | `0716a16` |
| 2026-11-30 | IP adaptativo real: auto-heal avisa a aplicação | `d15d1e9` |
| 2026-11-30 | Detecção de IP prefere Ethernet sobre Wi-Fi | `3e7ee47` |
| 2026-11-30 | PC local nunca "Sem Dados" com métrica fresca | `4e2d170` |
| 2026-11-30 | Causa raiz do `Indisp.` remoto: `ReferenceError` no enriquecimento | `df0e6a8` |
| 2026-11-30 | Tempo real 1 s (Zabbix, painel, cache) | `db77507` |
| 2026-11-30 | Coletor TCP paralelo: ~300 ms para 100 PCs | `49ec864` |

Os 29 hashes acima foram conferidos um a um no `git log`; o histórico completo
fica no repositório.

---

## 12. Estrutura de arquivos

```
server.cjs                 Express, REST/SSE, enriquecimento Zabbix
frontend/
  index.html               SPA + menu de 8 itens
  css/style.css            design, abas, paginação, barras de uso
  js/app.js                cadastro, relatórios, módulo de Alertas, hubs
  js/monitor.js            painel, KPIs, tabela, filtros, SSE
  acesso-automatico.html   login automático → abre os painéis
  login.html / registro.html
monitor/
  config.example.json      config do coletor (intervalo 2s, TCP rápido)
  zabbix-config.example.json
  service.js               orquestração, obterAlvos, enriquecimento
  pinger.js                ping() ICMP + pingRapido() TCP paralelo
  hostmetrics.js           CPU/GPU/RAM/disco/uptime reais
  tempo-real.js            amostrador persistente
  classificador.js         contexto de desligamento
  alerts.js / storage.js / zabbix.js / zabbix-bridge.js
  data/                    telemetria local (fora do git: state, alerts, agg, raw)
data.json                  inventário + logs + alertas (versionado)
execução bat/              instalador 1-clique do agente (ver §6)
scripts/                   publicação no GitHub, usuários, tokens, serviços
zabbix-deploy/             instalação legada do agente e PSK de exemplo
test/                      5 arquivos de teste (node:test)
docs/                      estudos, integração Zabbix, apresentação
docker-compose.zabbix.yml  stack local do Zabbix 7.0
iniciar-servidor.ps1/.cmd  start seguro com saída redirecionada
vigia-servidor.ps1         watchdog a cada 1 min
```

**Fora do git** (`.gitignore`): `monitor/config.json`, `monitor/zabbix-config.json`,
`users.json`, `auth-secret.json`, `webhook-secret.json`, `api-tokens.json`,
`monitor/data/*` (exceto `inventario-original.json`), `*.log`, `*.msi`,
`j.py`, `vigia-estado.txt`, `vigia-ultima-restart.txt`, VBS gerados, `*.bak-*`.

---

## 13. Instalação e operação

```powershell
git clone https://github.com/Sjr-ts/Teste-de-rede.git
cd Teste-de-rede
npm install

Copy-Item monitor\config.example.json        monitor\config.json
Copy-Item monitor\zabbix-config.example.json monitor\zabbix-config.json
# edite URL/usuário/senha do Zabbix em monitor/config.json

# stack Zabbix local (opcional)
docker compose -f docker-compose.zabbix.yml up -d

# servidor (padrão 5903; nesta instalação usamos 9909)
node server.cjs
$env:PORT = 9909; node server.cjs
```

Abrir `http://localhost:9909/index.html` (ou `http://192.168.0.94:9909/`).

**Nos PCs clientes:** copiar a pasta `execução bat/` e rodar
`INSTALAR-1-CLIQUE.vbs` (duplo clique → UAC → pronto).

**Manutenção:** `node --check` e `npm test` antes de publicar;
`scripts\enviar-github.ps1` publica com confirmação via `gh auth`.

---

## 14. Segurança

- Login com **scrypt** + sessão em cookie **HttpOnly** assinado (8 h);
  sem cadastro público — contas criadas por ADMIN (`registro.html` ou
  `scripts\criar-usuario.cjs`).
- Tokens de automação (`Authorization: Bearer`) criados por
  `scripts\criar-token.cjs`, revogáveis apagando a entrada do arquivo.
- Webhook do Zabbix exige `X-Webhook-Token`.
- Credenciais nunca commitadas (`.gitignore`).
- Headers: `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`,
  sem `X-Powered-By`. App 100% offline (vendor local).
- **Não exponha a porta 5903 na internet.**

---

## 15. Documentação complementar

- `docs/ZABBIX_INTEGRACAO.md` — arquitetura, sync, dashboard, constantes da API
- `docs/METRICAS_TEMPO_REAL.md` — contador `% Processor Utility`, amostrador
- `docs/RELATORIO_ESTUDO.md` — estudo comparativo e lições aprendidas
- `docs/arquivo/` — relatórios históricos de correção
- `docs/apresentacao/` — slides e gerador
- `execução bat/LEIA-ME.md` — manual do instalador 1-clique

---

**Uso interno — todos os direitos reservados. Repositório privado.**
