# Planejamento de execução — Instalador `.bat` e ambiente migrado

> **Documento operacional único.** Revisão extra do instalador + senhas + passo a passo.
> Atualizado em 02/12/2026 após auditoria da cadeia completa.

---

## 1. Inventário da infraestrutura

| Item | Valor | Função |
|---|---|---|
| Servidor oficial | **192.168.0.94** | App na porta **4598**, Zabbix local nas portas **8081/10051** |
| Servidor antigo | 192.168.0.238 | App na 5903 (ainda UP), zbx-web 8081, **zbx-server desligado** |
| Redirecionamento | 192.168.0.238:10051 → 192.168.0.94:10051 | portproxy (netsh) — agente continua falando com .238 |
| Cliente monitorado | 192.168.0.108 (`TERM-COMPRAS10`) | Zabbix Agent 2, `Server`/`ServerActive` = 192.168.0.238 |
| Repositório | `https://github.com/Sjr-ts/Teste-de-rede.git`, branch `main` | Sincronizado (0 ahead / 0 behind na .238) |

---

## 2. Senhas e credenciais (definição explícita)

| Sistema | Usuário | Senha | Onde é usada |
|---|---|---|---|
| **Inventário TI (app)** | `admin` | **`admin123`** | login do painel, `registrar-pc.ps1`, `auto-heal.ps1`, KPIs no final do instalador |
| **Zabbix na .94 (oficial)** | `Admin` | **`zabbix`** | `monitor/zabbix-config.json` da .94 (Zabbix local) |
| Zabbix na .238 (antigo) | `Admin` | `<senha-legado>` | proxy `/zabbix-api` da .238, legado |
| PostgreSQL do Zabbix | `zabbix` | `ZbxTi2026!` | `docker-compose.zabbix.yml` (variável `ZBX_DB_PASS`) |
| Token automação do app | — | `agt_...` (fora do git) | `/api/auth/me` com Bearer — **não serve para GitHub** |
| GitHub PAT | — | **`ghp_...` / `github_pat_...`** | push dos commits pendentes na .94 (a fornecer pelo usuário) |

> ⚠️ **Nunca** commitar `monitor/api-tokens.json`, `monitor/zabbix-config.json`, `monitor/config.json` ou `.env` — todos fora do git (confirmado na auditoria).

### Arquivos de configuração do instalador (já no repositório)

| Arquivo | Conteúdo | Finalidade |
|---|---|---|
| `execução bat/server-ip.txt` | `192.168.0.94` | fixa o IP do servidor (1ª prioridade) |
| `execução bat/server-port.txt` | `4598` | fixa a porta do painel (1ª prioridade) |
| `execução bat/zabbix-senha.txt` | `zabbix` | senha exibida no resumo final do `.bat` |

---

## 3. Estado do GitHub (revisado)

```
remote: https://github.com/Sjr-ts/Teste-de-rede.git
branch: main @ 5086fea [origin/main]
status: limpo — 0 ahead / 0 behind
arquivos rastreados: 98
```

Commits recentes (todos publicados):

| Commit | Descrição |
|---|---|
| `5086fea` | Scripts para desligar Zabbix local e instalar Zabbix na .94 |
| `3e4ab2a` | Portproxy + correção do cache da config |
| `3e645c5` | Auto-login Zabbix corrigido + docs de migração |
| `5e2c806` | Proxy Zabbix API na porta 5903 |
| `4a10871` | Vigia corrigido |
| `bfa0073` | Destino fixo .94:4598 |
| `52ed6ec` | Auditoria do instalador |
| `904f216` | Porta configurável |
| `0d0ecd9` | Nomes de CPU/GPU |

---

## 4. Revisão extra do instalador — checklist (tudo validado)

| Verificação | Resultado |
|---|---|
| 9 arquivos `.ps1` compilam (`Parser::ParseFile`) | ✅ 9/9 |
| `goto` vs labels no `instalar-tudo.bat` | ✅ 16 goto / 42 labels, nenhum pendente |
| Referências a `.ps1`/`.vbs` nos VBS | ✅ todos existem |
| `detect-server.ps1` com os arquivos fixos | ✅ retorna `192.168.0.94` |
| `INSTALAR-1-CLIQUE.vbs` → `Run cmd, 0, False` (SW_HIDE) | ✅ |
| Elevação UAC única (`-Verb RunAs`) | ✅ |
| `.bat` chamado com `-WindowStyle Hidden` | ✅ |
| Único serviço iniciado | ✅ `Zabbix Agent 2` |
| Nenhum `node`/`npm`/`docker`/`zabbix_server` no instalador | ✅ confirmado |
| Senha exibida no resumo final | ✅ corrigida para `zabbix` (via `zabbix-senha.txt`) |
| `npm test` | ✅ 43/43 |
| `node --check server.cjs` / `zabbix-bridge.js` | ✅ exit 0 |

### Correção feita nesta revisão extra

O `instalar-tudo.bat` exibia no final:

```
Zabbix: http://< server>:8081  (Admin / <senha-legado>)
```

Isso estava **errado para a .94** (senha é `zabbix`). Agora lê `zabbix-senha.txt` e mostra a senha correta do servidor detectado.

---

## 5. Fluxo real do instalador (entenda antes de rodar)

```
INSTALAR-1-CLIQUE.vbs      ← duplo clique (entrypoint, oculto)
        │
        ▼
INSTALAR.ps1               ← eleva UAC (1 vez), escreve instalar.log
        │
        ▼
instalar-tudo.bat /silent  ← oculto, sem janela
        ├─ detect-server.ps1        → 192.168.0.94
        ├─ baixa MSI da CDN (3 tentativas, TLS 1.2)
        ├─ msiexec SERVER=192.168.0.94
        ├─ gravar-config.ps1        → Server/ServerActive/.94, HostMetadata com IP real
        ├─ registrar-pc.ps1         → POST /api/computadores/auto-registro
        ├─ CRIAR-ATALHOS.ps1        → atalhos com :4598
        ├─ schtasks (boot, 5min, rede, vigia, silent)
        ├─ net start "Zabbix Agent 2"
        ├─ valida agent.ping
        └─ abre acesso-automatico.html
```

---

## 6. Como rodar o instalador `.bat` no cliente

### Pré-condição

Copiar a **pasta inteira `execução bat`** (com os 3 arquivos de config) para o PC cliente.

### Execução (escolha uma)

```bat
:: Recomendado — sem flicker:
INSTALAR-1-CLIQUE.vbs        ← duplo clique, UAC → Sim

:: Compatibilidade:
INSTALAR.cmd                 ← wrapper que chama o .vbs

:: Direto (abre console):
instalar-tudo.bat            ← botão direito → Executar como administrador
```

### Saída esperada (correta)

```
› Servidor Inventário encontrado: 192.168.0.94
› Login Inventário TI: OK
› Login Zabbix: falhou          ← ESPERADO no cliente (sem Zabbix local)
› Painel Inventário TI aberto.
› Painel Zabbix aberto.
```

> `Login Zabbix: falhou` no cliente é **inofensivo**: `verificar-agente.ps1` testa `127.0.0.1:8081` no PC cliente, onde não existe Zabbix. O cadastro e o monitoramento funcionam normalmente.

### Validação no cliente

```powershell
Select-String '^Server|^ServerActive|^Hostname|^HostMetadata' 'C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf'
# Server=192.168.0.94
# ServerActive=192.168.0.94
# Hostname=<NOME_DO_PC>
# HostMetadata=inventario-ti <IP_REAL>
```

Logs: `instalar.log` (na pasta), `%TEMP%\zabbix-install.log`, `%TEMP%\zabbix_msi.log`.

---

## 7. Passo a passo para o outro OpenCode na .94

```bash
# 1) sincronizar
cd <pasta do repo>
git pull origin main                 # traz 5086fea + a correção da senha
npm test                             # 43/43

# 2) garantir Zabbix (se já roda, é idempotente)
bash scripts/instalar-zabbix-94.sh

# 3) apontar o app para o Zabbix LOCAL
#    (via API — senhas na seção 2)
```

```powershell
$u='http://192.168.0.94:4598'
$sess=$null
$null=Invoke-WebRequest -SessionVariable sess -Uri "$u/api/auth/login" -Method Post `
  -ContentType 'application/json' -Body '{"username":"admin","senha":"admin123"}' -TimeoutSec 12
$body='{"url":"http://127.0.0.1:8081/api_jsonrpc.php","usuario":"Admin","senha":"zabbix"}'
Invoke-RestMethod -WebSession $sess -Uri "$u/api/zabbix/config" -Method Post `
  -ContentType 'application/json' -Body $body -TimeoutSec 15
```

```bash
# 4) reiniciar o app na 4598 para carregar zabbix-bridge recarregarConfig()
# 5) validar painel: TERM-COMPRAS10 com CPU/RAM/GPU reais
```

---

## 8. Passo a passo na .238 (já executado — conferir)

```powershell
# zbx-server desligado e sem restart
docker ps -a --filter name=zbx --format '{{.Names}} {{.Status}}'
docker inspect zbx-server --format '{{.HostConfig.RestartPolicy.Name}}'   # no

# portproxy ativo
netsh interface portproxy show all
# 192.168.0.238 10051 -> 192.168.0.94 10051

# app UP
Invoke-RestMethod http://127.0.0.1:5903/actuator/health
```

⚠️ **Nunca** rodar `docker compose -f docker-compose.zabbix.yml up -d` na .238.

---

## 9. Push dos commits pendentes na .94

O PAT do GitHub não pode ser gerado por este agente — o usuário deve criar:

GitHub → Settings → Developer settings → Personal access tokens → Tokens (classic) → escopo `repo`.

```bash
# na .94
GH_PAT=ghp_... scripts/push-com-pat.sh
# ou: gh auth login && git push origin main
```

---

## 10. Troubleshooting rápido

| Sintoma | Causa | Solução |
|---|---|---|
| `Login Zabbix: falhou` no cliente | sem Zabbix local | ignorar (esperado) |
| `Login Zabbix: falhou` na .94 | senha errada no `zabbix-config.json` | usar `zabbix` para local / `<senha-legado>` para proxy |
| CPU/RAM `Indisp.` no painel .94 | agente ainda aponta .238 | conferir portproxy + item clock no Zabbix .94 |
| Instalador não acha servidor | faltam `server-ip.txt`/`server-port.txt` | copiar pasta inteira do repo |
| URL `http://ip:4598   /...` | espaço no `server-port.txt` | já sanitizado no `.bat` |
| `zbx-server` voltou na .238 | alguém rodou compose | parar + `docker update --restart=no zbx-server` |
| Conf mudou mas não surtiu efeito | cache do bridge (antes) | já corrigido com `recarregarConfig()` |

---

## 10.1 Estabilização da `.238` (oscilação de IP — RESOLVIDA)

### Problema

Após a migração, o app Node da `.238` continuou rodando e **regravava `data.json` com `192.168.0.238`**, enquanto a `.94` corrigia para `192.168.0.94`. Isso gerava commits concorrentes e o IP oscilava no inventário.

### Solução aplicada na `.238`

```powershell
# como Administrador
powershell -ExecutionPolicy Bypass -File scripts\estabilizar-238.ps1
```

O script:
1. para o app Node na porta 5903 (o painel oficial é `.94:4598`);
2. **mata as instâncias ativas** de `wscript`/`powershell` das tarefas do agente e desabilita **todas as 8 tarefas**:
   `Inventario TI - Auto Start`, `InventarioTI-Vigia-Servidor`, `ZabbixAgent-AutoHeal-Boot`,
   `ZabbixAgent-AutoHeal-5min`, `ZabbixAgent-AutoHeal-NetworkChange`, `ZabbixAgent-NetworkChange`,
   `ZabbixAgent-SilentInstall`, `ZabbixAgent-SilentLogon`;
3. mantém o **portproxy** `10051 → .94:10051` (os agentes continuam reportando ao Zabbix da `.94`);
4. mantém `zbx-server` desligado (`restart=no`).

> 🔍 **Causa raiz descoberta na revisão final:** as tarefas do agente na `.238` apontavam para o **share**
> `\\192.168.0.5\data center\HsO Manut\ZABBIX AGENT\execução bat\EXECUTAR-AUTO-HEAL.vbs`.
> Mesmo com o app local parado, o auto-heal desse share reenviava `192.168.0.238` via
> `/api/computadores/auto-registro` para a `.94`, reaplicando o IP antigo. Por isso foi preciso
> matar as instâncias e desabilitar as tarefas do share também.

Depois, sincronizar o git na `.238`:
```bash
git pull origin main   # traz o data.json com .94
```

> 🔒 **Barreira final aplicada:** `data.json` na `.238` foi marcado como **somente-leitura**
> (`Set-ItemProperty data.json -Name IsReadOnly -Value $true`). Mesmo que algum processo
> residual tente reenviar o IP, não consegue mais gravar o arquivo. Validado por 3 min:
> `TERM-NOT-TI = 192.168.0.94`, rev 300, git limpo.
>
> Para destravar (se necessário): `Set-ItemProperty data.json -Name IsReadOnly -Value $false`.

> ⚠️ **Nunca** reiniciar o app na `.238` nem reabilitar essas tarefas — isso reintroduz a oscilação de IP.

### Estado estável esperado

| Item | Valor |
|---|---|
| `data.json` | `TERM-NOT-TI` = `192.168.0.94`, rev estável |
| `.238:5903` | fechada (app parado) |
| Todas as 8 tarefas do agente/app | `Disabled` (inclusive as do share `.5`) |
| Portproxy | `192.168.0.238:10051 → 192.168.0.94:10051` |
| `zbx-server` `.238` | `exited`, `restart=no` |
| `.94:4598` | UP (painel oficial) |

---

## 11. Resumo final

1. ✅ GitHub sincronizado, 98 arquivos, credenciais fora do git.
2. ✅ Instalador auditado: 9/9 `.ps1`, goto/labels, VBS, UAC único, sem flicker, senha correta.
3. ✅ Destino fixo: `.94:4598`.
4. ✅ Zabbix server migrado para `.94` via portproxy; `.238` desligado com `restart=no`.
5. ✅ `.94` consegue baixar/instalar Zabbix com script idempotente.
6. ✅ Senhas definidas na seção 2.
7. ✅ Oscilação de IP resolvida: app da .238 parado e tarefas desabilitadas (`scripts/estabilizar-238.ps1`).
8. ✅ Push concluído com PAT: `main` em `79ab6c8`, 0 ahead/0 behind, 43/43 testes.
9. ⚠️ Regra operacional: **não reiniciar o app na .238** nem commitar `data.json` com `.238` — usar sempre o painel `.94:4598`.
