# Relatório de testes completos — 04/12/2026

Executado na `.94` (servidor oficial `192.168.0.94:4598`). Nenhum dado mock foi usado; o teste de IP adaptativo rodou em cópia isolada do repositório na porta 4599.

## 1. Ambiente

| Item | Resultado |
|---|---|
| `systemctl --user is-active teste-de-rede.service` | `active` |
| `/actuator/health` | `{"status":"UP"}` |
| Porta `4598` | escutando |
| Porta `9909` | outro aplicativo (não usar) |
| `npm test` | 43/43 |
| `npm run validate:installer` | instalador OK (`.94:4598`) |
| `monitor/zabbix-config.json` | `http://127.0.0.1:8081/api_jsonrpc.php`, `Admin`/`zabbix` |
| Proxy `/zabbix-api` | `apiinfo.version` = 7.0.32 |

## 2. Zabbix local

| Item | Resultado |
|---|---|
| API | 7.0.32 |
| Grupo `Inventario TI` | id 22 |
| Ação de auto-registro | id 8, habilitada, 5 operações |
| Template Windows agent | id 10351 |
| Host `TERM-COMPRAS10` | id 10684, `.108`, templates Windows + ICMP |
| Host `TERM-NOT-TI` | id 10686, `.128`, template Windows |
| Itens CPU/RAM/GPU | presentes, `delay=1s`, nomes via `wmi.get` |
| `agent.ping` `.108` | `1`, mas com `lastclock` ~20h atrás |
| Itens `.108` | parados ~20h — agente ainda envia para `.238:10051`, hoje fechada |
| Itens `.128` | parados ~1,4h — notebook desligado |

Conclusão: a configuração do Zabbix local está correta. O dado de `.108` está ausente por causa do destino do agente no PC cliente, não do painel nem do Zabbix da `.94`.

## 3. Instalador (validação estática)

- `server-ip.txt=192.168.0.94`, `server-port.txt=4598`, `zabbix-senha.txt=zabbix`.
- `msiexec` recebe `SERVER=%ZBX_SERVER%`.
- `gravar-config.ps1` grava `Server=` e `ServerActive=` com o IP do `server-ip.txt`.
- `registrar-pc.ps1` envia `POST /api/computadores/auto-registro` para `.94:4598`.
- `auto-heal.ps1` usa `atualizarIp=true` com `$env:COMPUTERNAME`.
- `verificar-agente.ps1` consulta a API da `.94`.
- Nenhum arquivo do instalador contém o IP antigo nem a senha legada do proxy.

## 4. IP adaptativo (sandbox na porta 4599)

| Teste | Resultado |
|---|---|
| Novo PC `TESTE-NOVO` `.250` | `criado=true`, id 4 |
| Mesmo nome, novo IP `.251`, sem `atualizarIp` | `criado=false`, IP permanece `.250` |
| Mesmo nome, `atualizarIp=true`, IP `.252` | atualizou id 4, sem duplicata |
| Novo PC `TESTE-COLISAO` com IP já usado (`.108`) | `criado=true`, id 5 — não reaproveitou registro por IP |
| Inventário live após teste | inalterado: `.108` ativo, `.128` inativo |

Validação: `.bat` cria PC novo; troca de IP só acontece com `atualizarIp=true` e mesmo nome.

## 5. Painel

- Notebook `.128` marcado `ativo=false`, fora do monitoramento e sem alerta; registro permanece no inventário.
- `TERM-COMPRAS10` `ACESSIVEL`, porém CPU/GPU/RAM/disco `INDISPONIVEL` até o agente reportar para `.94:10051`.
- Idade exibida nunca negativa (`✓ -8s` corrigido).

## 6. Ação necessária fora da `.94`

Reconfigurar/reinstalar o agente no PC cliente `192.168.0.108` com `server-ip.txt=192.168.0.94` e `server-port.txt=4598`, ou restaurar conectividade do agente com a `.94:10051`. Reconfigurar também o notebook quando voltar.

## 7. Conclusão

Tudo que depende da `.94` está íntegro e testado. O único dado ausente é do PC cliente cujo agente ainda aponta para outro destino.
