#!/usr/bin/env bash
# Muestra nodos, servicios, tareas por nodo y la salud de los target groups del ALB.
#
# Uso: swarm-estado.sh
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso
cargar_salidas

variables="$(printf 'STACK_SWARM=%q\n' "$PROJECT_NAME")"
read -r -d '' remoto <<'REMOTO' || true
echo "== Nodos"
docker node ls
echo
if [ -z "$(docker service ls -q --filter "label=com.docker.stack.namespace=$STACK_SWARM")" ]; then
    echo "[AVISO] El stack $STACK_SWARM no está desplegado."
    exit 0
fi
echo "== Servicios"
docker stack services "$STACK_SWARM"
echo
echo "== Tareas activas por nodo"
docker stack ps "$STACK_SWARM" --filter desired-state=running \
    --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}\t{{.Error}}'
REMOTO
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" || error "No se pudo consultar el Swarm."

echo
echo "== Target groups del ALB"
# Para mostrar el nombre de cada instancia en lugar de su ID
NOMBRES="$(aws_texto ec2 describe-instances --filters "Name=tag:aws:cloudformation:stack-name,Values=$STACK" \
    --query 'Reservations[].Instances[].[InstanceId,Tags[?Key==`Name`]|[0].Value]')"
for servicio in solicitudes flota rutas; do
    arn="$(aws_texto elbv2 describe-target-groups --names "$PROJECT_NAME-tg-$servicio" --query 'TargetGroups[0].TargetGroupArn')"
    echo "$PROJECT_NAME-tg-$servicio"
    aws_texto elbv2 describe-target-health --target-group-arn "$arn" \
        --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State,TargetHealth.Reason]' |
        while IFS=$'\t' read -r id puerto estado razon; do
            nombre="$(awk -F'\t' -v i="$id" '$1 == i {print $2}' <<<"$NOMBRES")"
            [ "$razon" != "None" ] || razon=""
            printf '  %-12s %-5s %-10s %s\n' "${nombre:-$id}" "$puerto" "$estado" "$razon"
        done
done
