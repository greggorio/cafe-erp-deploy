#!/bin/bash
set -euo pipefail

# ========================
# Deploy Tenant - SmartData ERP
# ========================

TENANT_ID=${1:-}
VERSION=${2:-}
DOMAIN=${3:-}

# Validação de parâmetros
if [ -z "$TENANT_ID" ] || [ -z "$VERSION" ] || [ -z "$DOMAIN" ]; then
    echo "❌ Erro: Parâmetros insuficientes."
    echo "Uso: $0 <TENANT_ID> <VERSION> <DOMAIN>"
    exit 1
fi

# IMPORTANTE: Substitua pelo seu usuário/namespace do GHCR
GHCR_USER="greggorio" 

CLIENT_DIR="/opt/sistemas/$TENANT_ID"

# Validação de ambiente
if [ ! -d "$CLIENT_DIR" ]; then
    echo "❌ ERRO: Diretório $CLIENT_DIR não existe!"
    exit 1
fi

if [ ! -f "$CLIENT_DIR/.env" ]; then
    echo "❌ ERRO: Arquivo .env não encontrado em $CLIENT_DIR"
    exit 1
fi

# Validar variáveis críticas
source "$CLIENT_DIR/.env"
if [ -z "${DB_PASSWORD:-}" ] || [ -z "${DB_NAME:-}" ]; then
    echo "❌ ERRO: Variáveis críticas faltando no .env"
    exit 1
fi

# 1. Validação Pré-Deploy
echo "🔍 Validando imagens no registry..."
for img in "erp-backend" "erp-frontend"; do
    if ! docker manifest inspect ghcr.io/$GHCR_USER/$img:$VERSION > /dev/null 2>&1; then
        echo "❌ ERRO: Imagem $img:$VERSION não encontrada no registry!"
        exit 1
    fi
done

# 2. Preparação
cd $CLIENT_DIR
[ -f .version-atual ] && cp .version-atual .version-anterior || echo "none" > .version-anterior

export TENANT_ID=$TENANT_ID
export APP_VERSION=$VERSION
export DOMAIN=$DOMAIN

echo "📦 Iniciando deploy de $TENANT_ID para versão $VERSION..."

# 3. Execução
docker compose pull
docker compose up -d --remove-orphans

# 4. Verificação de Saúde
echo "⏳ Aguardando estabilização (20s)..."
sleep 20

# Tenta 3 vezes validar a saúde de backend e frontend
for i in {1..3}; do
    BE_OK=0
    FE_OK=0
    
    if docker compose exec -T backend curl -f http://localhost:8080/actuator/health > /dev/null 2>&1; then
        BE_OK=1
    fi
    
    if docker compose exec -T frontend curl -f http://localhost:80/ > /dev/null 2>&1; then
        FE_OK=1
    fi

    if [ $BE_OK -eq 1 ] && [ $FE_OK -eq 1 ]; then
        echo "✅ Healthcheck OK (Backend & Frontend) na tentativa $i"
        echo $VERSION > .version-atual
        echo "🎉 Deploy de $TENANT_ID ($VERSION) concluído com sucesso!"
        exit 0
    fi
    
    echo "⚠️  Tentativa $i falhou (BE: $BE_OK, FE: $FE_OK), aguardando 10s..."
    sleep 10
done

# 5. Rollback Automático
echo "❌ FALHA NO HEALTHCHECK! Iniciando Rollback..."
ROLLBACK_VERSION=$(cat .version-anterior)
if [ "$ROLLBACK_VERSION" != "none" ]; then
    export APP_VERSION=$ROLLBACK_VERSION
    docker compose up -d --remove-orphans
    echo "↩️  Rollback para versão $ROLLBACK_VERSION concluído"
else
    echo "⚠️  Nenhuma versão anterior disponível para rollback!"
fi
exit 1
