#!/usr/bin/env bash
# =============================================================================
#  INSTALA / GARANTE o Zabbix server na maquina .94 (Linux)
#  Uso (na .94):
#     bash scripts/instalar-zabbix-94.sh
#
#  O projeto ja contem docker-compose.zabbix.yml (Zabbix 7.0 LTS + PostgreSQL).
#  O script e IDEMPOTENTE: se ja estiver rodando, nao duplica nada.
#
#  O que faz:
#    1) verifica Docker + plugin compose
#    2) baixa as imagens do Docker Hub (zabbix-server-pgsql, web, postgres)
#    3) sobe os containers
#    4) valida as portas 8081 (web) e 10051 (server)
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE="$DIR/docker-compose.zabbix.yml"

echo "=== Instalando/validando Zabbix server na .94 ==="
echo "pasta do projeto: $DIR"

if ! command -v docker >/dev/null 2>&1; then
  echo "ERRO: docker nao instalado. Instale: curl -fsSL https://get.docker.com | sudo sh"
  exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
  echo "ERRO: plugin 'docker compose' ausente. Instale docker-compose-plugin."
  exit 1
fi

if [ ! -f "$COMPOSE" ]; then
  echo "ERRO: $COMPOSE nao encontrado. Rode git pull origin main."
  exit 1
fi

echo "--- baixando imagens (pode levar alguns minutos) ---"
docker compose -f "$COMPOSE" pull

echo "--- subindo containers ---"
docker compose -f "$COMPOSE" up -d

echo "--- aguardando health ---"
for i in $(seq 1 60); do
  if docker ps --format '{{.Names}} {{.Status}}' | grep -q 'zbx-web.*healthy' && \
     docker ps --format '{{.Names}} {{.Status}}' | grep -q 'zbx-server.*Up'; then
    break
  fi
  sleep 2
done

echo "--- containers ---"
docker ps --format '{{.Names}} | {{.Status}} | {{.Ports}}' | grep -E 'zbx-' || true

echo "--- validacao API ---"
if command -v curl >/dev/null 2>&1; then
  curl -s -X POST 'http://127.0.0.1:8081/api_jsonrpc.php' \
    -H 'Content-Type: application/json-rpc' \
    -d '{"jsonrpc":"2.0","method":"apiinfo.version","id":1,"params":{}}' || true
  echo ""
fi

echo "=== Concluido. Zabbix server em 127.0.0.1:10051 / web em 127.0.0.1:8081 ==="
