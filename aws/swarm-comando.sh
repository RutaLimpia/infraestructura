#!/usr/bin/env bash
# Ejecuta un comando en rl-manager por SSM y muestra su salida.
#
# Uso: swarm-comando.sh "<comando>"
#      swarm-comando.sh "docker service logs --tail 50 rutalimpia_solicitudes"
#   TIMEOUT  segundos máximos (por defecto 300)
#
# El texto del comando queda visible en el historial de SSM: no incluyas secretos.
# La salida se corta en 24.000 caracteres (límite de SSM).
set -euo pipefail
source "$(dirname "$0")/comun.sh"

[ $# -eq 1 ] && [ -n "$1" ] || error "Uso: $0 \"<comando>\""
TIMEOUT="${TIMEOUT:-300}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."

verificar_acceso >&2
cargar_salidas
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$1" "$TIMEOUT"
