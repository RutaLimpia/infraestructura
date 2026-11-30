#!/usr/bin/env bash
# Cambia el número de réplicas de un microservicio.
#
# Uso: escalar.sh <servicio> <replicas>      Ejemplo: escalar.sh solicitudes 4
# El cambio dura hasta el próximo despliegue, que vuelve al valor de docker-compose.yml.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

[ $# -eq 2 ] || error "Uso: $0 <autenticacion|solicitudes|flota|rutas> <replicas>"
SERVICIO="$1"
REPLICAS="$2"

case "$SERVICIO" in
    autenticacion|solicitudes|flota|rutas) ;;
    mysql) error "MySQL no se escala: dos instancias sobre el mismo volumen corromperían los datos." ;;
    *) error "Servicio desconocido: $SERVICIO" ;;
esac
[[ "$REPLICAS" =~ ^(0|[1-9][0-9]?)$ ]] || error "Las réplicas deben ser un número entre 0 y 99."

requiere_manager
NOMBRE="${STACK}_${SERVICIO}"
docker service inspect "$NOMBRE" >/dev/null 2>&1 || error "El servicio $NOMBRE no existe. Despliega el stack primero."

info "Escalando $NOMBRE a $REPLICAS réplica(s)..."
docker service scale "$NOMBRE=$REPLICAS"

echo
docker service ls --filter "name=$NOMBRE"
echo
docker service ps "$NOMBRE" --filter desired-state=running \
    --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}'
ok "Listo."
