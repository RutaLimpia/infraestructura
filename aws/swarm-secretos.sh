#!/usr/bin/env bash
# Crea en el Swarm los secrets del stack a partir de Parameter Store. El valor va por tubería
# desde SSM hasta "docker secret create", dentro del manager.
#
# Uso: swarm-secretos.sh [--rotar]
#   --rotar   borra y vuelve a crear los secrets. Requiere quitar antes el stack.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

ROTAR=false
for arg in "$@"; do
    case "$arg" in
        --rotar) ROTAR=true ;;
        -h|--help) echo "Uso: $0 [--rotar]"; exit 0 ;;
        *) error "Opción desconocida: $arg" ;;
    esac
done

verificar_acceso
cargar_salidas

variables="$(printf 'ROTAR=%q\nSTACK_SWARM=%q\nPARAM_DB=%q\nPARAM_JWT=%q\n' \
    "$ROTAR" "$PROJECT_NAME" "$PARAM_DB" "$PARAM_JWT")"
read -r -d '' remoto <<'REMOTO' || true
[ "$(docker info --format '{{.Swarm.ControlAvailable}}')" = "true" ] \
    || { echo "[ERROR] El swarm no está iniciado. Ejecuta swarm-iniciar.sh." >&2; exit 1; }

# Los secrets de Docker no se modifican y no se pueden borrar mientras un servicio los use
if [ "$ROTAR" = "true" ] && [ -n "$(docker service ls -q --filter "label=com.docker.stack.namespace=$STACK_SWARM")" ]; then
    echo "[ERROR] --rotar requiere quitar el stack primero (hay una interrupción del servicio):" >&2
    echo "  1) bash aws/swarm-comando.sh 'docker stack rm $STACK_SWARM'" >&2
    echo "  2) si cambia la contraseña: DB_PASSWORD nueva en desplegar-infra.sh y guardar-secretos.sh" >&2
    echo "  3) bash aws/swarm-secretos.sh --rotar" >&2
    echo "  4) bash aws/swarm-desplegar.sh" >&2
    exit 1
fi

crear() {
    local nombre="$1" parametro="$2" valor
    if docker secret inspect "$nombre" >/dev/null 2>&1; then
        if [ "$ROTAR" = "true" ]; then
            # Primero se comprueba que el valor nuevo se pueda leer
            aws ssm get-parameter --name "$parametro" --with-decryption --query Parameter.Name >/dev/null
            docker secret rm "$nombre" >/dev/null
        else
            echo "[INFO] El secret $nombre ya existe: se conserva (usa --rotar para recrearlo)."
            return 0
        fi
    fi
    valor="$(aws ssm get-parameter --name "$parametro" --with-decryption --query Parameter.Value --output text)" \
        || { echo "[ERROR] No se pudo leer $parametro (¿guardar-secretos.sh? ¿permisos del instance profile?)." >&2; exit 1; }
    [ -n "$valor" ] || { echo "[ERROR] $parametro está vacío." >&2; exit 1; }
    printf '%s' "$valor" | docker secret create "$nombre" - >/dev/null
    echo "[OK] Secret $nombre creado desde $parametro."
}

crear "${STACK_SWARM}_db_password" "$PARAM_DB"
crear "${STACK_SWARM}_jwt_secret" "$PARAM_JWT"
echo
docker secret ls
REMOTO
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" || error "No se pudieron preparar los secrets."
