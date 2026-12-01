#!/usr/bin/env bash
# Despliega o actualiza el stack en el Swarm de AWS, contra RDS y la cola SQS.
# No pide datos: sirve para un pipeline.
#
# Uso: swarm-desplegar.sh
#   TAG      versión de las imágenes en ECR (por defecto 1.1)
#   TIMEOUT  segundos máximos para que las réplicas estén listas (por defecto 600)
#   DB_POOL_SIZE  conexiones a RDS por réplica (por defecto 5)
set -euo pipefail
source "$(dirname "$0")/comun.sh"

TAG="${TAG:-1.1}"
TIMEOUT="${TIMEOUT:-600}"
DB_POOL_SIZE="${DB_POOL_SIZE:-5}"
[[ "$DB_POOL_SIZE" =~ ^[1-9][0-9]?$ ]] || error "DB_POOL_SIZE debe ser un número entre 1 y 99."
[[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]] || error "TAG inválido: $TAG"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."

verificar_acceso
cargar_salidas
SERVIDOR="$(cuenta_aws).dkr.ecr.$REGION.amazonaws.com"
REGISTRO="$SERVIDOR/$PROJECT_NAME"

for servicio in autenticacion solicitudes flota rutas; do
    aws ecr describe-images --repository-name "$PROJECT_NAME/$servicio" --image-ids "imageTag=$TAG" >/dev/null 2>&1 \
        || error "No existe $PROJECT_NAME/$servicio:$TAG en ECR. Ejecuta: TAG=$TAG bash aws/subir-imagenes.sh"
done

# Al manager viajan el compose y los scripts de despliegue; ninguno contiene secretos
SWARM_DIR="$AWS_DIR/../swarm"
en_base64() { tr -d '\r' <"$1" | base64 | tr -d '\n'; }

variables="$(printf 'SERVIDOR=%q\nSTACK_SWARM=%q\nexport REGISTRY=%q\nexport TAG=%q\nexport DB_HOST=%q\nexport DB_USER=admin\nexport SQS_QUEUE_URL=%q\nexport TIMEOUT=%q\nexport DB_POOL_SIZE=%q\n' \
    "$SERVIDOR" "$PROJECT_NAME" "$REGISTRO" "$TAG" "$RDS_ENDPOINT" "$SQS_QUEUE_URL" "$TIMEOUT" "$DB_POOL_SIZE")"
copias="install -d -m 755 /opt/rutalimpia/scripts
echo $(en_base64 "$SWARM_DIR/docker-compose.yml") | base64 -d >/opt/rutalimpia/docker-compose.yml
echo $(en_base64 "$SWARM_DIR/scripts/comun.sh") | base64 -d >/opt/rutalimpia/scripts/comun.sh
echo $(en_base64 "$SWARM_DIR/scripts/05-desplegar.sh") | base64 -d >/opt/rutalimpia/scripts/05-desplegar.sh"
read -r -d '' remoto <<'REMOTO' || true
echo "[OK] Archivos copiados a /opt/rutalimpia."
# Sesión en ECR con el rol de la instancia. --with-registry-auth la comparte con los workers
aws ecr get-login-password | docker login --username AWS --password-stdin "$SERVIDOR" >/dev/null 2>&1 \
    || { echo "[ERROR] El manager no pudo iniciar sesión en ECR." >&2; exit 1; }
trap 'docker logout "$SERVIDOR" >/dev/null 2>&1 || true' EXIT

# Ejecuta "docker stack deploy --with-registry-auth -c docker-compose.yml" (sin MySQL: se usa RDS),
# espera las réplicas y detecta rollbacks
bash /opt/rutalimpia/scripts/05-desplegar.sh
echo
docker stack ps "$STACK_SWARM" --filter desired-state=running \
    --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}'
REMOTO

info "Desplegando $REGISTRO/<servicio>:$TAG en el Swarm (los servicios tardan algunos minutos)..."
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$copias
$remoto" "$((TIMEOUT + 180))" || error "El despliegue falló. Revisa: bash aws/swarm-comando.sh 'docker service ps --no-trunc ${PROJECT_NAME}_<servicio>'"
ok "Despliegue terminado."

# Con "start-first" las réplicas pueden quedar en la misma zona
info "Comprobando el reparto entre zonas..."
bash "$AWS_DIR/swarm-rebalancear.sh"
