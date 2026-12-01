#!/usr/bin/env bash
# Despliega o actualiza el stack en el Swarm de AWS, contra RDS y la cola SQS.
# No pide datos: sirve para un pipeline.
#
# Uso: swarm-desplegar.sh [--rebalancear]
#   --rebalancear  además reparte las réplicas entre zonas (swarm-rebalancear.sh). Reinicia
#                  los servicios que estén en una sola zona: no se usa en cada despliegue.
#
# Versión de cada servicio: la que figura en SSM (/rutalimpia/tag/<servicio>), que dejan
# swarm-actualizar-servicio.sh y este mismo script al terminar bien. Así, redesplegar el stack
# nunca revierte un servicio a una versión antigua. Si el parámetro no existe, se usa TAG o 1.1.
# Las versiones se leen en el manager, ya con el lock tomado: un despliegue concurrente no las pisa.
#
# Variables opcionales:
#   TAG           fuerza esa versión en los 4 servicios (y la guarda en SSM al terminar)
#   TIMEOUT       segundos máximos para que las réplicas estén listas (por defecto 600)
#   ESPERA_LOCK   segundos máximos esperando que termine otro despliegue (por defecto 900)
#   DB_POOL_SIZE  conexiones a RDS por réplica (por defecto 5)
set -euo pipefail
source "$(dirname "$0")/comun.sh"

REBALANCEAR=false
for arg in "$@"; do
    case "$arg" in
        --rebalancear) REBALANCEAR=true ;;
        -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
        *) error "Opción desconocida: $arg" ;;
    esac
done

TAG_FORZADO="${TAG:-}"
TIMEOUT="${TIMEOUT:-600}"
ESPERA_LOCK="${ESPERA_LOCK:-900}"
DB_POOL_SIZE="${DB_POOL_SIZE:-5}"
[[ "$DB_POOL_SIZE" =~ ^[1-9][0-9]?$ ]] || error "DB_POOL_SIZE debe ser un número entre 1 y 99."
[ -z "$TAG_FORZADO" ] || [[ "$TAG_FORZADO" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]] || error "TAG inválido: $TAG_FORZADO"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."
[[ "$ESPERA_LOCK" =~ ^[0-9]+$ ]] || error "ESPERA_LOCK debe ser un número de segundos."

verificar_acceso
cargar_salidas
SERVIDOR="$(cuenta_aws).dkr.ecr.$REGION.amazonaws.com"
REGISTRO="$SERVIDOR/$PROJECT_NAME"

# Al manager viajan el compose y los scripts de despliegue; ninguno contiene secretos
SWARM_DIR="$AWS_DIR/../swarm"
en_base64() { tr -d '\r' <"$1" | base64 | tr -d '\n'; }

variables="$(printf 'SERVIDOR=%q\nSTACK_SWARM=%q\nTAG_FORZADO=%q\nESPERA_LOCK=%q\nexport REGISTRY=%q\nexport DB_HOST=%q\nexport DB_USER=admin\nexport SQS_QUEUE_URL=%q\nexport TIMEOUT=%q\nexport DB_POOL_SIZE=%q\n' \
    "$SERVIDOR" "$PROJECT_NAME" "$TAG_FORZADO" "$ESPERA_LOCK" "$REGISTRO" "$RDS_ENDPOINT" "$SQS_QUEUE_URL" "$TIMEOUT" "$DB_POOL_SIZE")"
copias="install -d -m 755 /opt/rutalimpia/scripts
echo $(en_base64 "$SWARM_DIR/docker-compose.yml") | base64 -d >/opt/rutalimpia/docker-compose.yml
echo $(en_base64 "$SWARM_DIR/scripts/comun.sh") | base64 -d >/opt/rutalimpia/scripts/comun.sh
echo $(en_base64 "$SWARM_DIR/scripts/05-desplegar.sh") | base64 -d >/opt/rutalimpia/scripts/05-desplegar.sh"
read -r -d '' remoto <<'REMOTO' || true
echo "[OK] Archivos copiados a /opt/rutalimpia."

# Un solo despliegue a la vez en el manager (el mismo lock lo usa swarm-actualizar-servicio.sh)
exec 9>/var/lock/rutalimpia-deploy
flock -w "$ESPERA_LOCK" 9 \
    || { echo "[ERROR] Hay otro despliegue en curso: no terminó en $ESPERA_LOCK s." >&2; exit 1; }
echo "[OK] Lock de despliegue tomado."

# Sesión en ECR con el rol de la instancia. --with-registry-auth la comparte con los workers
aws ecr get-login-password | docker login --username AWS --password-stdin "$SERVIDOR" >/dev/null 2>&1 \
    || { echo "[ERROR] El manager no pudo iniciar sesión en ECR." >&2; exit 1; }
trap 'docker logout "$SERVIDOR" >/dev/null 2>&1 || true' EXIT

# Versión de cada servicio: TAG si se fuerza, si no el parámetro de SSM, si no 1.1
for s in autenticacion solicitudes flota rutas; do
    if [ -n "$TAG_FORZADO" ]; then
        tag="$TAG_FORZADO"; origen="variable TAG"
    elif tag="$(aws ssm get-parameter --name "/$STACK_SWARM/tag/$s" --query Parameter.Value --output text 2>/dev/null)" \
        && [ -n "$tag" ] && [ "$tag" != "None" ]; then
        origen="SSM"
    else
        tag="1.1"; origen="por defecto"
    fi
    aws ecr describe-images --repository-name "$STACK_SWARM/$s" --image-ids "imageTag=$tag" >/dev/null 2>&1 \
        || { echo "[ERROR] No existe $STACK_SWARM/$s:$tag en ECR." >&2; exit 1; }
    echo "[INFO] $s: $tag ($origen)"
    export "TAG_${s^^}=$tag"
done

# Ejecuta "docker stack deploy --with-registry-auth -c docker-compose.yml" (sin MySQL: se usa RDS),
# espera las réplicas y detecta rollbacks
bash /opt/rutalimpia/scripts/05-desplegar.sh

# Solo si todo salió bien, las versiones desplegadas quedan registradas
for s in autenticacion solicitudes flota rutas; do
    var="TAG_${s^^}"
    aws ssm put-parameter --name "/$STACK_SWARM/tag/$s" --type String --value "${!var}" --overwrite >/dev/null \
        || { echo "[ERROR] No se pudo guardar /$STACK_SWARM/tag/$s." >&2; exit 1; }
done
echo "[OK] Versiones guardadas en /$STACK_SWARM/tag/<servicio>."
echo
docker stack ps "$STACK_SWARM" --filter desired-state=running \
    --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}'
REMOTO

info "Desplegando el stack en el Swarm (los servicios tardan algunos minutos)..."
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$copias
$remoto" "$((TIMEOUT + ESPERA_LOCK + 180))" || error "El despliegue falló. Revisa: bash aws/swarm-comando.sh 'docker service ps --no-trunc ${PROJECT_NAME}_<servicio>'"
ok "Despliegue terminado."

if $REBALANCEAR; then
    info "Repartiendo las réplicas entre zonas..."
    bash "$AWS_DIR/swarm-rebalancear.sh"
else
    info "Sin rebalanceo por zona (usa --rebalancear si hace falta: reinicia servicios)."
fi
