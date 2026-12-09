# Instalação em 1 clique — Zabbix Agent + IP adaptativo

Esta pasta contém o instalador único para os computadores Windows monitorados.

## 📌 ARQUIVO ÚNICO — é só dar 2 cliques

**`INSTALAR-1-CLIQUE.vbs`** — duplo-clique nele e **não digita nada**:

1. Abre o **`INSTALAR.ps1` numa janela de console VISÍVEL**
2. **Auto-eleva a Administrador** → aparece **somente o UAC "Sim"** (obrigatório para instalar o serviço)
3. **Janela com progresso em tempo real** ("Executando instalação...") — cada linha que está acontecendo (download do MSI, config, cadastro do PC, atalhos, tarefas) aparece rolando na janela e em `instalar.log`
4. **`instalar.log`** é gravado em tempo real nesta pasta
5. No final, abre em **Bloco de Notas** `instalar-resultado.txt` dizendo claramente:
   - **`INSTALACAO CONCLUIDA COM SUCESSO`** (ou `INSTALACAO CONCLUIDA (com aviso)`) com o que foi feito, **ou**
   - **`INSTALACAO FALHOU`** com o campo **`Motivo :`** explicando por quê — mande esse arquivo + `instalar.log`
6. Na janela, aparece **"pressione qualquer tecla para fechar esta janela..."**; aperte qualquer tecla para fechar
7. Abre o Inventário TI **já logado** no navegador

> `INSTALAR.cmd` continua funcionando como wrapper de compatibilidade; ele abre o `.vbs` acima. **Use o `.vbs`.**
>
> **Sem flicker para as tarefas agendadas (essas sim são silenciosas):** as tarefas agendadas (auto-heal a cada 5 min e instalador silencioso no boot) rodam via **`EXECUTAR-AUTO-HEAL.vbs`** e **`instalar-silencioso.vbs`**. `EXECUTAR-AUTO-HEAL.vbs` chama `WshShell.Run cmd, 0, True`; `instalar-silencioso.vbs` chama `WshShell.Run "cmd /c ...", 0, False`. O `wscript.exe` não tem console e o `SW_HIDE` (0) esconde o processo **desde a criação**. Nada mais abre janela periodicamente. **Só as tarefas agendadas ficam ocultas — o instalador e o desinstalador de 1 clique mostram tudo.**

Tudo que é preciso estar na pasta (ela inteira):

| Arquivo | O que faz |
|---------|-----------|
| **`INSTALAR-1-CLIQUE.vbs`** | **← duplo-clique aqui: instala com progresso + resultado** |
| `INSTALAR.cmd` | Wrapper de compatibilidade (chama o VBS acima) |
| `INSTALAR.ps1` | Orquestrador: auto-elevação, log `instalar.log`, descobre servidor, abre painel |
| `instalar-tudo.bat` | Instalador do agente (MSI + config + serviço) |
| `gravar-config.ps1` | Grava `zabbix_agent2.conf` + script `inv-meta.ps1` (IP adaptativo) |
| `detect-server.ps1` | Detecta o IP do servidor (server-ip.txt → scan PARALELO de toda a sub-rede → 127.0.0.1) |
| `server-ip.txt` | **Pré-configurado:** `192.168.0.94`. Fixa o IP do servidor (mude aqui se o servidor mudar) |
| `server-port.txt` | **Pré-configurado:** `4598`. Fixa a porta do painel (padrão histórico `5903`) |
| `auto-heal.ps1` | Mantém agente vivo (boot + a cada 5 min) |
| `CRIAR-ATALHOS.ps1` | Recria os atalhos na Área de Trabalho |
| `instalar-silencioso.vbs` | Janela oculta para a tarefa agendada no boot/logon |
| `EXECUTAR-AUTO-HEAL.vbs` | Roda o auto-heal sem console (tarefa boot + 5 min) |
| `EXECUTAR-BOOT.vbs` | Roda o auto-heal no boot e registra o evento BOOT no painel |
| `EXECUTAR-REDE.vbs` | Roda o auto-heal quando a rede conecta/desconecta e registra o evento |
| `registrar-tarefa-rede.ps1` | Cria a tarefa por evento do Windows (NetworkProfile 10000/10001) |
| `instalar-msi.ps1` | Instala o MSI oficial com espera do Windows Installer, retry e reparo automatico |
| `registrar-pc.ps1` | Auto-cadastro confirmado do PC no painel (valida via /api/data) |
| `instalar-remoto.ps1` | Instala em outro PC da rede (ex.: 192.168.0.108) |
| `verificar-agente.ps1` | Confirma se o agente de outro PC está conectado |
| **`DESINSTALAR-1-CLIQUE.vbs`** | **← duplo-clique aqui: desinstala tudo (UAC uma vez, com progresso + resultado)** |
| `desinstalar.ps1` | Remove tarefas, serviço, MSI, config, atalhos, logs, cadastro no painel e host Zabbix |

## Logs (onde ver o que aconteceu)

| Log | O que registra |
|-----|----------------|
| `instalar.log` (nesta pasta) | Tudo que o `INSTALAR.ps1` fez: elevação, servidor encontrado, painel aberto |
| `%TEMP%\zabbix-install.log` | Cada passo do `instalar-tudo.bat` (admin, MSI, config, serviço) |
| `%TEMP%\zabbix_msi.log` | Log verboso do Windows Installer (diagnóstico de falha de MSI) |
| `desinstalar.log` (nesta pasta) | Tudo que o `DESINSTALAR-1-CLIQUE.vbs` removeu |
| `instalar-resultado.txt` (nesta pasta) | Resultado final do instalador (STATUS=OK/ERRO/AVISO) |
| `desinstalar-resultado.txt` (nesta pasta) | Resultado final do desinstalador (STATUS=OK/ERRO) |

## Como abrir o painel (SEM digitar IP — o servidor muda por DHCP)

Na Área de Trabalho foram criados **2 atalhos**:

- **INVENTARIO TI - Abrir Painel** → abre `http://<IP-ATUAL>:<PORTA>`
- **ZABBIX - Abrir Painel** → abre `http://<IP-ATUAL>:8081`

Eles detectam o IP do servidor automaticamente (testam `server-ip.txt`, depois `127.0.0.1`, depois fazem um **scan paralelo de toda a sub-rede** na porta configurada — 254 IPs ao mesmo tempo, resposta em ~2s). **Não use IPs antigos fixos** (`192.168.0.102`, `.186`) — mudaram e dão `ERR_CONNECTION_TIMED_OUT`.

Se precisar recriar os atalhos: execute `CRIAR-ATALHOS.ps1` (botão direito → Executar com PowerShell).

## Como usar (usuário final, sem conhecimento técnico)

1. Copie **esta pasta inteira** para o computador.
2. Clique em **`INSTALAR-1-CLIQUE.vbs`** (duplo clique).
3. Clique **"Sim"** no UAC.
4. **Acompanhe a janela**: o progresso rola em tempo real; aguarde até o
   **Bloco de Notas** abrir com **`INSTALACAO CONCLUIDA COM SUCESSO`**
   (ou **`INSTALACAO FALHOU`** + **Motivo**).
5. Aperte **qualquer tecla** na janela para fechá-la.
6. O painel do Inventário TI abrirá sozinho no navegador (ou use o atalho
   **INVENTARIO TI - Abrir Painel** na Área de Trabalho).

**Não é preciso:** baixar nada, editar arquivos, saber senhas ou configurar qualquer coisa. O instalador baixa o MSI oficial do Zabbix (17,6 MB) da CDN se ele ainda não estiver na pasta.

## IP do servidor (detecção automática)

O instalador **detecta sozinho** o IP do servidor:

1. `server-ip.txt` (se existir ao lado do `.bat` — fixa o IP manualmente)
2. Servidor local: `127.0.0.1:<porta>` responde → esta máquina **é** o servidor
3. **Scan paralelo de toda a sub-rede** (254 IPs simultâneos na porta de `server-port.txt`, padrão `5903`, espera global de 2s) e confirma com `/actuator/health` = 200 — só devolve IP que responde **UP**
4. Fallback: `127.0.0.1`

> **Destino oficial (já fixo):** `server-ip.txt` = `192.168.0.94` e `server-port.txt` = `4598` vêm dentro da pasta e são a **primeira prioridade** de todos os scripts. Isso impede que o instalador descubra qualquer outro servidor da rede por scan. Se o servidor mudar, edite **esses dois arquivos** — não é preciso mudar nenhum `.ps1`/`.bat`. O `Server=`/`ServerActive=` do agente continua recebendo **apenas o IP** (a porta 10051 do Zabbix é separada).

> **Por que paralelo:** a versão antiga testava a faixa `192.168.0.100-129` um IP por vez (timeout de 1s cada). Se o servidor estava fora da faixa (ex.: `.238`), o cliente apontava para `127.0.0.1` — o agente falava com ele mesmo e **nenhum dado chegava ao servidor**. Com o scan paralelo isso não acontece mais: qualquer IP da sub-rede é encontrado em ~2s.

Esse IP é passado ao MSI como **`SERVER=`** (exigido pelo `LaunchCondition` do instalador do Zabbix — sem ele o MSI falha com código **1603**) e gravado em `Server=`/`ServerActive=` do `zabbix_agent2.conf`.

## O que o instalador faz automaticamente

- Verifica privilégios de administrador (confiável, via `WindowsPrincipal`).
- Baixa o MSI oficial do Zabbix Agent 2 7.0.31 se necessário (CDN: `cdn.zabbix.com`).
- Instala o agente com `SERVER=<IP detectado>` (instalação silenciosa `/qn`).
- Grava uma configuração **válida para o Agent 2 no Windows** (sem `PidFile`, que é inválido e impede o serviço de subir):
  - `Server` / `ServerActive` = IP do servidor detectado
  - `Hostname` = nome do computador (automático)
  - `HostMetadata=inventario-ti <IP real>` + `UnsafeUserParameters=1` (IP adaptativo)
  - O script `inv-meta.ps1` detecta o **IP real** da interface (ignora IP virtual/APIPA) e grava esse valor no metadata
  - **Não** usa `HostMetadataItem`/`UserParameter`: neste Windows o Agent 2 falha ao executar `cmd.exe` ("Acesso negado") até para `echo OK`, então o metadata é estático e o auto-heal o reescreve
- Cria tarefas agendadas para execução **silenciosa no boot e no logon** (`ZabbixAgent-SilentInstall` / `ZabbixAgent-SilentLogon`).
- Cria o **auto-heal** (`ZabbixAgent-AutoHeal-Boot` + `ZabbixAgent-AutoHeal-5min`).
- Inicia o serviço `Zabbix Agent 2`.
- Registra tudo em `%TEMP%\zabbix-install.log` e `instalar.log`.

## Tempo real (5 segundos)

O painel atualiza a cada **5 s**, o cache do servidor é de **5 s** e os itens principais do template `Windows by Zabbix agent active` (CPU, RAM, GPU, uptime e `agent.ping`) foram ajustados para **delay=5s** — tanto no host atual quanto no template, para valer em PCs novos.

> Valor que não muda em 5 s não está travado: é o uso real do PC naquele instante. CPU varia rapidamente; RAM e disco costumam ficar estáveis por mais tempo. Cada célcula mostra a idade do dado (`agora`, `há Ns`) abaixo da fonte.

## IP adaptativo (o que o usuário não precisa saber)

Quando o IP do PC muda (DHCP), o `auto-heal.ps1` (a cada 5 min) detecta o novo IP, reescreve a linha `HostMetadata=inventario-ti <novo-ip>` e reinicia o agente. Isso faz o agente **re-registrar sozinho no Zabbix**. O servidor Zabbix atualiza a interface do host e o Inventário TI lê esse IP de volta para o cadastro (job a cada 5 min). O monitoramento continua sem perder histórico.

> **Por que não `HostMetadataItem`:** o `UserParameter` do Agent 2 depende de `cmd.exe`, e neste ambiente o Agent 2 não consegue executá-lo ("Acesso negado" até para `echo OK`). O metadata estático reescrito pelo auto-heal evita esse bloqueio e funciona mesmo sem nenhum comando externo do agente.

## Auto-registro no Zabbix (PC novo aparece com dados sozinho)

A ação **"Inventario TI - Auto-registro de agentes"** do Zabbix foi configurada para, quando um agente novo se registra, fazer **tudo automaticamente**:

1. **Adicionar o host** ao Zabbix
2. **Colocar no grupo** `Inventario TI`
3. **Vincular o template** `Windows by Zabbix agent active` (48 itens: CPU, RAM, disco, uptime, rede…) ← *esta etapa faltava; sem ela o PC novo chegava com 0 itens e nenhum dado*
4. **Marcar inventário automático** (`inventory_mode=0`)
5. **Tag** `inventario_origem=autoreg` (identifica veio do instalador)

Ou seja: **basta rodar `INSTALAR-1-CLIQUE.vbs` no PC novo** — em até ~1 min o host aparece no Zabbix com template vinculado e começam a chegar dados reais. Nada de configurar à mão.

Para ver os hosts: painel do Inventário TI → seção **HOSTS ZABBIX** (lista todos, com status "Conectado/Sem Agente" e o template de cada um).

## Auto-heal (sobrevive a reboot, queda de rede e mudanca de IP)

O instalador cria 2 tarefas agendadas no PC:

- **ZabbixAgent-AutoHeal-Boot** — roda no boot do Windows
- **ZabbixAgent-AutoHeal-5min** — roda a cada 5 minutos

O `auto-heal.ps1` garante automaticamente que:

- O serviço **Zabbix Agent 2 está rodando** (reinicia se parou)
- O **`HostMetadata` contém o IP atual** do PC (sobrevive a DHCP)
- O conf aponta para o **servidor certo** (se o IP do servidor mudou, corrige)
- Remove `HostMetadataItem`/`UserParameter` antigos e `PidFile` inválido se aparecerem

Tudo é logado em `%TEMP%\zabbix-selfheal.log`. Ou seja: **o PC se re-registra sozinho no Zabbix** após qualquer reboot, queda de rede ou troca de IP — sem ninguém mexer.

## Situacao atual do TERM-COMPRAS10 (diagnostico verificado 09/12/2026)

| Verificacao | Resultado |
|-------------|-----------|
| Ping (ICMP) | ✅ OK |
| Porta 10050 (agente Zabbix) | ❌ FECHADA |
| Itens do agente no Zabbix (tipo 0/7) | ❌ `lastclock=0` — nenhum item coletado |
| Disponibilidade do agente ativo | ❌ `zabbix[host,active_agent,available]=0` |
| Disponibilidade no painel | ✅ PC listado (ICMP); CPU/RAM/DISCO/GPU `Indisp.` sem agente |

**Ou seja: o PC responde ping, mas o AGENTE não está instalado nele.** O painel
e o servidor estão corretos; falta **executar o instalador no próprio PC .108**
com UAC (Sim). Nenhum dado é inventado: sem agente conectado, as colunas ficam
`Indisp.`, e quando o agente conecta elas preenchem com `(Zabbix)`.

### Como instalar no .108

**Opção A (recomendada — você tem a senha de admin do .108):**
```powershell
.\instalar-remoto.ps1 -Computador 192.168.0.108 -Usuario ADMIN -Senha "SENHA_DO_ADMIN"
```
Ele copia a pasta pro PC e dispara o instalador silenciosamente.

**Opção B (sem senha):** copie a pasta `execução bat` inteira pro PC .108 (pen drive/rede) e rode **`INSTALAR-1-CLIQUE.vbs`** **naquele PC** (ele pede UAC/Sim; não é preciso abrir PowerShell como admin).

Depois confirme com:
```powershell
.\verificar-agente.ps1 -Computador 192.168.0.108
```
O resultado deve virar `>>> AGENTE CONECTADO — OK!` e o Zabbix `available: 1`.

## Credenciais (já embutidas no instalador)

| Sistema | Endereço | Usuário | Senha |
|---------|----------|---------|-------|
| Inventário TI | `http://<IP>:<PORTA>` (`server-ip.txt` + `server-port.txt`; oficial `192.168.0.94:4598`) | `admin` | `admin123` |
| Zabbix | `http://<IP>:8081` | `Admin` | `zabbix` (`zabbix-senha.txt`) |

## Execução silenciosa

A tarefa agendada roda o `instalar-silencioso.vbs`, que chama o bat com `/silent` e janela oculta (`SW_HIDE`). Não aparece nada para o usuário. Se precisar executar manualmente em modo silencioso:

```
instalar-tudo.bat /silent
```

## Verificação (admin)

```powershell
schtasks /query /tn "ZabbixAgent-SilentInstall"
type "%TEMP%\zabbix-install.log"
type "instalar.log"
```
