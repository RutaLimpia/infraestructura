#!/usr/bin/env bash
# Muestra los nodos del clúster, los servicios del stack y en qué nodo corre cada tarea.
#
# Uso: estado.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

requiere_manager

info "Nodos del clúster"
docker node ls

echo
if [ -z "$(docker service ls --quiet --filter "label=com.docker.stack.namespace=$STACK")" ]; then
    aviso "El stack $STACK no está desplegado."
    exit 0
fi

info "Servicios del stack $STACK"
docker stack services "$STACK"

echo
info "Tareas activas y nodo donde corre cada una"
docker stack ps "$STACK" --filter desired-state=running \
    --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}\t{{.Error}}'
