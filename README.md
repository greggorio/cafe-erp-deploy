# Cafe ERP Deploy

Repositório para gestão de deploy e infraestrutura do SmartData ERP.

## Estrutura

```
cafe-erp-deploy/
  docs/                      # Documentação
    pragmatic_deployment_architecture.md
  infra/                     # Infraestrutura base
    docker-compose.yml       # Traefik interno (127.0.0.1:18081)
  scripts/                   # Scripts de automação
    deploy-tenant.sh         # Script de deploy de tenants
    check-health.sh          # Script de verificação de saúde
  templates/                 # Templates para novos tenants
    tenant/
      docker-compose.yml.template
    env/
      .env.template
  tenants/                   # Configurações dos tenants
    erpvilla/
      docker-compose.yml
      .env
  nginx/                     # Configurações do Nginx
    erpvilla.smartdataerp.com.br.conf
```

## Fluxo de Deploy

1. O repositórios `cafe-backend` e `cafe-frontend` publicam imagens no GHCR
2. No repo `cafe-erp-deploy`, atualize as tags de imagens do tenant
3. Execute o script de deploy no servidor:
   ```bash
   /opt/sistemas/scripts/deploy-tenant.sh villa_erp <backend_tag> <frontend_tag> erpvilla.smartdataerp.com.br
   ```

## CI/CD

- **cafe-backend**: builda e publica `ghcr.io/greggorio/cafe-backend:<tag>`
- **cafe-frontend**: builda e publica `ghcr.io/greggorio/cafe-frontend:<tag>`
- **cafe-erp-deploy**: não faz build, apenas orquestra deploy
