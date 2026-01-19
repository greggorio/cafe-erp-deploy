#!/bin/bash
set -euo pipefail

# ========================
# Deploy Tenant - SmartData ERP
# ========================

TENANT_ID=${1:-}
BACKEND_TAG=${2:-}
FRONTEND_TAG=${3:-}
DOMAIN=${4:-}

# Validação de parâmetros
if [ -z "$TENANT_ID" ] || [ -z "$BACKEND_TAG" ] || [ -z "$FRONTEND_TAG" ] || [ -z "$DOMAIN" ]; then
    echo "❌ Erro: Parâmetros insuficientes."
    echo "Uso: $0 <TENANT_ID> <BACKEND_TAG> <FRONTEND_TAG> <DOMAIN>"
    echo "Exemplo: $0 villa_erp v1.0.0 v1.0.0 erpvilla.smartdataerp.com.br"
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
BACKEND_IMAGE="ghcr.io/$GHCR_USER/cafe-backend:$BACKEND_TAG"
FRONTEND_IMAGE="ghcr.io/$GHCR_USER/cafe-frontend:$FRONTEND_TAG"

if ! docker manifest inspect $BACKEND_IMAGE > /dev/null 2>&1; then
    echo "❌ ERRO: Imagem backend $BACKEND_IMAGE não encontrada no registry!"
    exit 1
fi

if ! docker manifest inspect $FRONTEND_IMAGE > /dev/null 2>&1; then
    echo "❌ ERRO: Imagem frontend $FRONTEND_IMAGE não encontrada no registry!"
    exit 1
fi

echo "✅ Imagens validadas com sucesso"
echo "   Backend: $BACKEND_IMAGE"
echo "   Frontend: $FRONTEND_IMAGE"

# 2. Preparação
cd $CLIENT_DIR
[ -f .version-atual ] && cp .version-atual .version-anterior || echo "none" > .version-anterior

export TENANT_ID=$TENANT_ID
export BACKEND_IMAGE=$BACKEND_IMAGE
export FRONTEND_IMAGE=$FRONTEND_IMAGE
export DOMAIN=$DOMAIN

echo "📦 Iniciando deploy de $TENANT_ID..."
echo "   Backend: $BACKEND_TAG"
echo "   Frontend: $FRONTEND_TAG"
echo "   Domain: $DOMAIN"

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
        echo "BACKEND=$BACKEND_IMAGE" > .version-atual
        echo "FRONTEND=$FRONTEND_IMAGE" >> .version-atual
        echo "🎉 Deploy de $TENANT_ID concluído com sucesso!"
        exit 0
    fi
    
    echo "⚠️  Tentativa $i falhou (BE: $BE_OK, FE: $FE_OK), aguardando 10s..."
    sleep 10
done

# 5. Rollback Automático
echo "❌ FALHA NO HEALTHCHECK! Iniciando Rollback..."
if [ -f .version-anterior ]; then
    ROLLBACK_BACKEND=$(grep "^BACKEND=" .version-anterior | cut -d'=' -f2)
    ROLLBACK_FRONTEND=$(grep "^FRONTEND=" .version-anterior | cut -d'=' -f2)
    
    if [ -n "$ROLLBACK_BACKEND" ] && [ -n "$ROLLBACK_FRONTEND" ]; then
        export BACKEND_IMAGE=$ROLLBACK_BACKEND
        export FRONTEND_IMAGE=$ROLLBACK_FRONTEND
        docker compose up -d --remove-orphans
        echo "↩️  Rollback para versão anterior concluído"
    else
        echo "⚠️  Nenhuma versão anterior disponível para rollback!"
    fi
else
    echo "⚠️  Nenhuma versão anterior disponível para rollback!"
fi
exit 1
