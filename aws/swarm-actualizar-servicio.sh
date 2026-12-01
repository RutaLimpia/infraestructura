#!/usr/bin/env bash
# Actualiza UN servicio del Swarm a la imagen <tag> sin tocar a los demás. Es el paso de despliegue
# de los pipelines de los microservicios. No pide datos.
#
# Uso: swarm-actualizar-servicio.sh <servicio> <tag>
#   servicio  autenticacion | solicitudes | flota | rutas
#   tag       etiqueta de la imagen en ECR (en el pipeline, el SHA completo del commit)
# Variables opcionales:
#   TIMEOUT      segundos máximos para que la actualización converja (por defecto 600)
#   ESPERA_LOCK  segundos máximos esperando que termine otro despliegue (por defecto 900)
#
# En rl-manager, por SSM y en este orden:
#   1. toma un lock (flock en /var/lock/rutalimpia-deploy): dos pipelines no despliegan a la vez;
#   2. inicia sesión en ECR con el rol de la instancia;
#   3. docker service update --with-registry-auth --image <ECR>/rutalimpia/<servicio>:<tag>;
#   4. espera a que converja: falla si la actualización termina en rollback o queda en pausa;
#   5. comprueba que /actuator/health responda UP en 127.0.0.1:<puerto>;
#   6. solo si todo salió bien, guarda el tag en /rutalimpia/tag/<servicio>. Así, un redespliegue
#      del stack (swarm-desplegar.sh) conserva la versión y no revierte el servicio.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

[ $# -eq 2 ] || error "Uso: $0 <servicio> <tag>"
SERVICIO="$1"
TAG="$2"
case "$SERVICIO" in
    autenticacion) PUERTO=8081 ;;
    solicitudes)   PUERTO=8082 ;;
    flota)         PUERTO=8083 ;;
    rutas)         PUERTO=8084 ;;
    *) error "Servicio desconocido: $SERVICIO (autenticacion, solicitudes, flota o rutas)." ;;
esac
[[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]] || error "Tag inválido: $TAG"
TIMEOUT="${TIMEOUT:-600}"
ESPERA_LOCK="${ESPERA_LOCK:-900}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."
[[ "$ESPERA_LOCK" =~ ^[0-9]+$ ]] || error "ESPERA_LOCK debe ser un número de segundos."

verificar_acceso
cargar_salidas
SERVIDOR="$(cuenta_aws).dkr.ecr.$REGION.amazonaws.com"
IMAGEN="$SERVIDOR/$PROJECT_NAME/$SERVICIO:$TAG"

# Falla pronto, sin tomar el lock, si la imagen no está en ECR
aws ecr describe-images --repository-name "$PROJECT_NAME/$SERVICIO" --image-ids "imageTag=$TAG" >/dev/null 2>&1 \
    || error "No existe $PROJECT_NAME/$SERVICIO:$TAG en ECR."

variables="$(printf 'SERVIDOR=%q\nSTACK_SWARM=%q\nSERVICIO=%q\nTAG=%q\nIMAGEN=%q\nPUERTO=%q\nTIMEOUT=%q\nESPERA_LOCK=%q\n' \
    "$SERVIDOR" "$PROJECT_NAME" "$SERVICIO" "$TAG" "$IMAGEN" "$PUERTO" "$TIMEOUT" "$ESPERA_LOCK")"
read -r -d '' remoto <<'REMOTO' || true
fallar() { echo "[ERROR] $*" >&2; exit 1; }
SERVICIO_SWARM="${STACK_SWARM}_${SERVICIO}"

# 1. Un solo despliegue a la vez en el manager
exec 9>/var/lock/rutalimpia-deploy
flock -w "$ESPERA_LOCK" 9 || fallar "Hay otro despliegue en curso: no terminó en $ESPERA_LOCK s."
echo "[OK] Lock de despliegue tomado."

# 2. Sesión en ECR con el rol de la instancia. --with-registry-auth la comparte con los workers
aws ecr get-login-password | docker login --username AWS --password-stdin "$SERVIDOR" >/dev/null 2>&1 \
    || fallar "El manager no pudo iniciar sesión en ECR."
trap 'docker logout "$SERVIDOR" >/dev/null 2>&1 || true' EXIT

docker service inspect "$SERVICIO_SWARM" >/dev/null 2>&1 || fallar "No existe el servicio $SERVICIO_SWARM."
# "estado|inicio" de la última actualización (vacío si nunca hubo): distingue una reversión nueva de una antigua
estado_actualizacion() {
    docker service inspect --format '{{if .UpdateStatus}}{{.UpdateStatus.State}}|{{.UpdateStatus.StartedAt}}{{end}}' "$SERVICIO_SWARM"
}
ANTES="$(estado_actualizacion)"
echo "[INFO] Imagen actual: $(docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' "$SERVICIO_SWARM")"

# 3. Actualización de a una réplica, con start-first y rollback automático (docker-compose.yml)
echo "[INFO] Actualizando $SERVICIO_SWARM a $IMAGEN..."
docker service update --detach --with-registry-auth --image "$IMAGEN" "$SERVICIO_SWARM" >/dev/null \
    || fallar "docker service update falló."
DESEADAS="$(docker service inspect --format '{{.Spec.Mode.Replicated.Replicas}}' "$SERVICIO_SWARM")"

# 4. Espera a que converja: todas las réplicas con la imagen nueva y la actualización terminada
FIN=$(( $(date +%s) + TIMEOUT ))
while true; do
    sleep 5
    ACTUAL="$(estado_actualizacion)"
    if [ "$ACTUAL" != "$ANTES" ]; then
        case "${ACTUAL%%|*}" in
            rollback_started|rollback_completed|rollback_paused|paused)
                docker service ps "$SERVICIO_SWARM" --no-trunc \
                    --format 'table {{.Name}}\t{{.Image}}\t{{.CurrentState}}\t{{.Error}}' | head -12 >&2 || true
                fallar "La actualización de $SERVICIO terminó en ${ACTUAL%%|*} (se revirtió o quedó en pausa)." ;;
        esac
    fi
    LISTAS="$(docker service ps "$SERVICIO_SWARM" --filter desired-state=running \
        --format '{{.Image}} {{.CurrentState}}' | awk -v img="$IMAGEN" '{split($1, a, "@"); if (a[1] == img && $2 == "Running") n++} END {print n + 0}')"
    TOTAL="$(docker service ps "$SERVICIO_SWARM" --filter desired-state=running --format '{{.ID}}' | grep -c . || true)"
    if [ "$LISTAS" = "$DESEADAS" ] && [ "$TOTAL" = "$DESEADAS" ] && [ "${ACTUAL%%|*}" != "updating" ]; then
        break
    fi
    [ "$(date +%s)" -lt "$FIN" ] || fallar "No convergió en $TIMEOUT s ($LISTAS/$DESEADAS réplicas con la imagen nueva, estado de la actualización: '${ACTUAL%%|*}')."
done
echo "[OK] $SERVICIO_SWARM convergió: $LISTAS/$DESEADAS réplicas con $TAG."

# 5. /actuator/health debe responder UP en el puerto del servicio (routing mesh)
SALUD=""
for _ in $(seq 1 24); do
    if curl -fsS --max-time 5 "http://127.0.0.1:$PUERTO/actuator/health" 2>/dev/null | grep -q '"status":"UP"'; then
        SALUD=ok; break
    fi
    sleep 5
done
[ "$SALUD" = ok ] || fallar "/actuator/health en 127.0.0.1:$PUERTO no respondió UP."
echo "[OK] /actuator/health responde UP en el puerto $PUERTO."

# 6. Solo ahora la versión queda registrada
aws ssm put-parameter --name "/$STACK_SWARM/tag/$SERVICIO" --type String --value "$TAG" --overwrite >/dev/null \
    || fallar "No se pudo guardar /$STACK_SWARM/tag/$SERVICIO."
echo "[OK] Versión guardada en /$STACK_SWARM/tag/$SERVICIO = $TAG."
docker service ls --filter "name=$SERVICIO_SWARM" --format 'Servicio {{.Name}}: réplicas {{.Replicas}}, imagen {{.Image}}'
REMOTO

info "Actualizando $SERVICIO a $TAG en el Swarm (con start-first tarda unos minutos)..."
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" "$((TIMEOUT + ESPERA_LOCK + 120))" \
    || error "La actualización de $SERVICIO falló. Revisa: bash aws/swarm-comando.sh 'docker service ps --no-trunc ${PROJECT_NAME}_$SERVICIO'"
ok "$SERVICIO actualizado a $TAG."
