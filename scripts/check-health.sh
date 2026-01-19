#!/bin/bash
# Rodar via Cron a cada 5 min
TENANTS=("villa_erp")
LOG_FILE="/var/log/smartdata-health.log"

for t in "${TENANTS[@]}"; do
    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" https://$t.smartdataerp.com.br/api/actuator/health 2>/dev/null || echo "000")

    if [ $STATUS -eq 200 ]; then
        echo "[$TIMESTAMP] ✓ $t: OK (200)" >> $LOG_FILE
    else
        echo "[$TIMESTAMP] ❌ ALERT: Tenant $t is DOWN! Status: $STATUS | URL: https://$t.smartdataerp.com.br/api/actuator/health" >> $LOG_FILE
    fi
done
