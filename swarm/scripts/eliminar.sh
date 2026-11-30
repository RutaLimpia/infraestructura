#!/usr/bin/env bash
# Elimina el stack. El volumen de MySQL se conserva siempre.
#
# Uso: eliminar.sh [--secrets]
#   --secrets   borra además los secrets del stack
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

BORRAR_SECRETS=false
for arg in "$@"; do
    case "$arg" in
        --secrets) BORRAR_SECRETS=true ;;
        -h|--help) echo "Uso: $0 [--secrets]"; exit 0 ;;
        *) error "Opción desconocida: $arg" ;;
    esac
done

requiere_manager
FILTRO="label=com.docker.stack.namespace=$STACK"

if [ -n "$(docker service ls --quiet --filter "$FILTRO")" ] || [ -n "$(docker network ls --quiet --filter "$FILTRO")" ]; then
    info "Eliminando el stack $STACK..."
    docker stack rm "$STACK"
    # Swarm elimina en segundo plano: se espera para poder redesplegar o borrar secrets
    info "Esperando a que terminen las tareas y se libere la red..."
    SECONDS=0
    while [ -n "$(docker network ls --quiet --filter "$FILTRO")" ] || [ -n "$(docker ps --quiet --filter "$FILTRO")" ]; do
        [ "$SECONDS" -lt 120 ] || error "El stack no terminó de eliminarse en 120 s. Vuelve a ejecutar el script."
        sleep 3
    done
    ok "Stack eliminado."
else
    aviso "El stack $STACK no está desplegado."
fi

if $BORRAR_SECRETS; then
    for secret in "$SECRET_DB" "$SECRET_JWT"; do
        if docker secret inspect "$secret" >/dev/null 2>&1; then
            docker secret rm "$secret" >/dev/null
            ok "Secret $secret eliminado."
        else
            aviso "El secret $secret no existe."
        fi
    done
    echo
    aviso "El volumen ${STACK}_mysql_datos conserva la contraseña anterior de MySQL."
    aviso "Antes de redesplegar: crea el secret con esa misma DB_PASSWORD, o borra el volumen"
    aviso "(se pierden los datos): docker volume rm ${STACK}_mysql_datos"
else
    info "Los secrets se conservan (usa --secrets para borrarlos)."
fi
