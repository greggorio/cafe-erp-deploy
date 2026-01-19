# Arquitetura de Deploy Híbrida - SmartData ERP

## ✅ STATUS DE IMPLEMENTAÇÃO
- **Etapa 1 (Infra Base):** CONCLUÍDA (Traefik ativo em 127.0.0.1:18081)
- **Etapa 2 (CI/CD):** CONCLUÍDA (Workflow GitHub Actions criado)
- **Etapa 3 (Scripts):** CONCLUÍDA (Script de deploy e .env.template criados)
- **Etapa 4 (Piloto):** PENDENTE

---

## 1. Visão Geral
Esta arquitetura integra o **Traefik** como um orquestrador interno de containers, mantendo o **Nginx** como o proxy reverso principal (Edge) do servidor. Isso permite que projetos legados e o novo ecossistema ERP convivam sem interferências.

### Pilares da Solução
1. **Nginx (Edge Proxy):** Responsável por receber o tráfego 80/443, gerenciar SSL (Certbot) e encaminhar domínios específicos para o Traefik.
2. **Traefik (Internal Orchestrator):** Responsável pela descoberta dinâmica de containers via Docker Labels, roteando internamente o tráfego vindo do Nginx para os tenants.
3. **Isolamento de TLS:** O SSL é terminado no Nginx, simplificando a gestão de certificados e evitando conflitos de portas.
4. **Near-Zero Downtime:** Uso de healthchecks e Graceful Shutdown para atualizações sem interrupção de requisições.

---

## 2. Infraestrutura Central (`/opt/sistemas/infra/docker-compose.yml`)

O Traefik é configurado para ouvir apenas conexões locais (`127.0.0.1`), protegendo-o de exposição direta à internet.

**Nota técnica:** A porta `18081` foi validada como disponível no servidor de produção para evitar conflitos com containers existentes (como o `erp-frontend` que utiliza a `8081`).

```yaml
version: '3.8'

services:
  traefik:
    image: traefik:v2.10
    container_name: traefik
    restart: always
    command:
      - "--providers.docker=true"
      - "--providers.docker.exposedbydefault=false"
      - "--entrypoints.web.address=:80"
    ports:
      # Publica apenas para o Host na porta 18081 (validada como livre)
      - "127.0.0.1:18081:80"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    networks:
      - traefik-public

networks:
  traefik-public:
    external: true
```

---

## 3. Integração com Nginx Legado
Para cada domínio gerenciado pelo Traefik, cria-se uma configuração no Nginx que atua como "ponte".

### Template Nginx (`/etc/nginx/sites-available/erp-cliente.conf`)
```nginx
server {
    listen 80;
    server_name cliente.smartdataerp.com.br;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    server_name cliente.smartdataerp.com.br;

    ssl_certificate /etc/letsencrypt/live/cliente.smartdataerp.com.br/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/cliente.smartdataerp.com.br/privkey.pem;

    location / {
        proxy_pass http://127.0.0.1:18081; # Encaminha para o Traefik na porta correta
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

---

## 4. Template do Tenant (`/opt/sistemas/cliente-x/docker-compose.yml`)
As labels do Traefik são simplificadas, pois o tráfego chega via HTTP (decriptografado pelo Nginx).

```yaml
version: '3.8'

services:
  backend:
    image: ghcr.io/seu-usuario/erp-backend:${APP_VERSION}
    restart: always
    env_file: .env
    stop_grace_period: 30s
    stop_signal: SIGTERM
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8080/actuator/health"]
      interval: 10s
      timeout: 5s
      retries: 3
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.${TENANT_ID}-api.rule=Host(`${DOMAIN}`) && PathPrefix(`/api`)"
      - "traefik.http.services.${TENANT_ID}-api.loadbalancer.server.port=8080"
      - "com.smartdata.tenant=${TENANT_ID}"
    networks:
      - traefik-public
      - internal

  frontend:
    image: ghcr.io/seu-usuario/erp-frontend:${APP_VERSION}
    restart: always
    env_file: .env
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:80/"]
      interval: 10s
      timeout: 5s
      retries: 3
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.${TENANT_ID}-web.rule=Host(`${DOMAIN}`)"
      - "traefik.http.services.${TENANT_ID}-web.loadbalancer.server.port=80"
    networks:
      - traefik-public

networks:
  traefik-public:
    external: true
  internal:
    driver: bridge
```

---

## 5. Script de Deploy Blindado (`deploy-tenant.sh`)
```bash
#!/bin/bash
set -euo pipefail  # Fail fast em erros

# ========================
# Deploy Tenant - SmartData ERP
# ========================

TENANT_ID=$1
VERSION=$2
DOMAIN=$3

# Validação de parâmetros
if [ -z "$TENANT_ID" ] || [ -z "$VERSION" ] || [ -z "$DOMAIN" ]; then
    echo "❌ Erro: Parâmetros insuficientes."
    echo "Uso: $0 <TENANT_ID> <VERSION> <DOMAIN>"
    exit 1
fi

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
    if ! docker manifest inspect ghcr.io/seu-usuario/$img:$VERSION > /dev/null 2>&1; then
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
```

---

## 6. Procedimento Operacional (SOP) para Migrações
Para migrations pesadas (alteração de índices, tabelas grandes):
1. **Backup:** Realizar `pg_dump` antes de iniciar.
2. **Maintenance Mode:** Se necessário, avisar o cliente.
3. **Manual Migrate:** Executar `flyway migrate` via container temporário antes do deploy da aplicação.
4. **Validation:** Verificar integridade dos dados.
5. **App Deploy:** Rodar o script `deploy-tenant.sh` após a migração concluída.

---

## 7. Monitoramento Minimalista (`check-health.sh`)
```bash
#!/bin/bash
# Rodar via Cron a cada 5 min
TENANTS=("villa_erp" "cafe_erp")
LOG_FILE="/var/log/smartdata-health.log"

for t in "${TENANTS[@]}"; do
    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" https://$t.smartdata.com/api/actuator/health)
    
    if [ $STATUS -eq 200 ]; then
        echo "[$TIMESTAMP] ✓ $t: OK (200)" >> $LOG_FILE
    else
        echo "[$TIMESTAMP] ❌ ALERT: Tenant $t is DOWN! Status: $STATUS | URL: https://$t.smartdata.com/api/actuator/health" >> $LOG_FILE
        # Adicionar aqui envio de Telegram/Email se desejar
    fi
done
```

---

## 8. Critérios de Evolução
Migrar para o modelo **v11.0 (Orquestrador Java)** quando:
- Número de instâncias > 15.
- Necessidade de auto-provisionamento via painel administrativo.
- Deploys coordenados em massa (ex: atualizar 100 clientes simultaneamente).

---

## 9. Template de Configuração (`.env.template`)
```bash
# /opt/sistemas/_templates/.env.template
# Copiar para cada diretório de tenant e customizar

TENANT_ID=cliente_exemplo
APP_VERSION=v1.0.0
DOMAIN=cliente.smartdata.com

# Database
DB_HOST=postgres-${TENANT_ID}
DB_PORT=5432
DB_NAME=erp_${TENANT_ID}
DB_USER=erp_user
DB_PASSWORD=CHANGE_ME_IN_PRODUCTION

# Application settings
JAVA_OPTS=-Xmx2g -Xms512m
SPRING_PROFILES_ACTIVE=production
TZ=America/Sao_Paulo
```

---

## 10. Setup Inicial do Ambiente

### Preparação do Servidor
```bash
# 1. Criar estrutura de diretórios
mkdir -p /opt/sistemas/{infra,scripts,_templates}

# 2. Criar network do Traefik
docker network create traefik-public

# 3. Configurar permissões dos scripts
chmod +x /opt/sistemas/scripts/*.sh
chown -R deploy:deploy /opt/sistemas  # Assumindo usuário 'deploy'

# 4. Subir infraestrutura base
cd /opt/sistemas/infra
docker compose up -d
```
