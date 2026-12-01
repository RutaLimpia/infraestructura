#!/usr/bin/env bash
# Deja réplicas en al menos dos zonas en cada servicio que tenga 2 o más.
#
# Uso: swarm-rebalancear.sh
# Hace falta porque con "start-first" la tarea nueva se ubica mientras la antigua aún cuenta en
# su zona, y tras una actualización las réplicas pueden quedar juntas. Swarm tampoco rebalancea
# cuando un nodo vuelve. Si un servicio está en una sola zona, lo baja a 1 réplica y lo vuelve a
# subir: sigue atendiendo, sin redundancia durante el arranque de la réplica nueva.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso
cargar_salidas

variables="$(printf 'STACK_SWARM=%q\n' "$PROJECT_NAME")"
read -r -d '' remoto <<'REMOTO' || true
zona_de() { docker node inspect --format '{{index .Spec.Labels "zona"}}' "$1"; }
zonas_en_uso() {
    docker service ps "$1" --filter desired-state=running --format '{{.Node}}' |
        while read -r nodo; do zona_de "$nodo"; done | sort -u | grep -c . || true
}
esperar_replicas() {   # <servicio> <n>
    local fin=$(( $(date +%s) + 300 ))
    until [ "$(docker service ls --filter "name=$1" --format '{{.Replicas}}')" = "$2/$2" ]; do
        [ "$(date +%s)" -lt "$fin" ] || { echo "[ERROR] $1 no llegó a $2/$2 réplicas." >&2; exit 1; }
        sleep 3
    done
}

disponibles="$(for n in $(docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}}' |
    awk '$2 == "Ready" && $3 == "Active" {print $1}'); do zona_de "$n"; done | sort -u | grep -c . || true)"
servicios="$(docker service ls --filter "label=com.docker.stack.namespace=$STACK_SWARM" --format '{{.Name}}')"

for s in $servicios; do
    n="$(docker service inspect --format '{{.Spec.Mode.Replicated.Replicas}}' "$s")"
    [ "$n" -ge 2 ] || continue
    if [ "$disponibles" -lt 2 ]; then
        echo "[AVISO] Solo hay $disponibles zona disponible: no se puede repartir $s."
    elif [ "$(zonas_en_uso "$s")" -ge 2 ]; then
        echo "[INFO] $s ya está repartido entre zonas."
    else
        echo "[INFO] $s tiene todas sus réplicas en una zona: rebalanceando..."
        docker service scale --detach "$s=1" >/dev/null
        esperar_replicas "$s" 1
        docker service scale --detach "$s=$n" >/dev/null
        esperar_replicas "$s" "$n"
        [ "$(zonas_en_uso "$s")" -ge 2 ] || echo "[AVISO] $s sigue en una sola zona."
    fi
done

echo
printf '%-28s %-12s %s\n' TAREA NODO ZONA
for s in $servicios; do
    docker service ps "$s" --filter desired-state=running --format '{{.Name}} {{.Node}}' | sort |
        while read -r tarea nodo; do printf '%-28s %-12s %s\n' "$tarea" "$nodo" "$(zona_de "$nodo")"; done
done
REMOTO
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" 900 || error "No se pudo rebalancear."
