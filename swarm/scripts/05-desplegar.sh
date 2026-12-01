#!/usr/bin/env bash
# Despliega o actualiza el stack y espera a que todas las réplicas estén listas.
#
# Uso: 05-desplegar.sh [--con-mysql]
#   --con-mysql   incluye MySQL (entorno local). En AWS no se usa: definir DB_HOST con RDS.
# Variables: REGISTRY, DB_HOST, DB_USER, SQS_QUEUE_URL
#            TAG_AUTENTICACION, TAG_SOLICITUDES, TAG_FLOTA y TAG_RUTAS: versión de cada imagen.
#            Si no se definen, valen TAG (por defecto 1.1).
#            TIMEOUT  segundos máximos de espera (por defecto 600)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

CON_MYSQL=false
for arg in "$@"; do
    case "$arg" in
        --con-mysql) CON_MYSQL=true ;;
        -h|--help) echo "Uso: $0 [--con-mysql]"; exit 0 ;;
        *) error "Opción desconocida: $arg" ;;
    esac
done

TIMEOUT="${TIMEOUT:-600}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."

requiere_manager
for secret in "$SECRET_DB" "$SECRET_JWT"; do
    docker secret inspect "$secret" >/dev/null 2>&1 \
        || error "Falta el secret $secret. Ejecuta primero 03-crear-secrets.sh."
done

ARCHIVOS=(-c docker-compose.yml)
if $CON_MYSQL; then
    ARCHIVOS+=(-c docker-compose.mysql.yml)
elif [ -z "${DB_HOST:-}" ] || [ "${DB_HOST:-}" = "mysql" ]; then
    error "Sin --con-mysql debes definir DB_HOST con el endpoint de la base de datos (RDS)."
fi
if $CON_MYSQL && [ -n "${DB_HOST:-}" ] && [ "$DB_HOST" != "mysql" ]; then
    error "--con-mysql y DB_HOST=$DB_HOST se contradicen. Quita uno de los dos."
fi

cd "$DIR/.."

servicios_del_stack() {
    docker service ls --filter "label=com.docker.stack.namespace=$STACK" --format '{{.Name}}'
}

# "estado|inicio" de la última actualización de un servicio (vacío si nunca se actualizó)
ultima_actualizacion() {
    docker service inspect --format '{{if .UpdateStatus}}{{.UpdateStatus.State}}|{{.UpdateStatus.StartedAt}}{{end}}' "$1"
}

# Se guarda el estado previo para distinguir una reversión nueva de una antigua
declare -A ANTES=()
for s in $(servicios_del_stack); do
    ANTES["$s"]="$(ultima_actualizacion "$s")"
done

# El compose usa una versión por servicio. Lo que no venga definido toma TAG
for s in AUTENTICACION SOLICITUDES FLOTA RUTAS; do
    var="TAG_$s"
    export "$var=${!var:-${TAG:-1.1}}"
done

info "Desplegando el stack $STACK (REGISTRY=${REGISTRY:-rutalimpia}; autenticacion:$TAG_AUTENTICACION solicitudes:$TAG_SOLICITUDES flota:$TAG_FLOTA rutas:$TAG_RUTAS)..."
docker stack deploy --with-registry-auth "${ARCHIVOS[@]}" "$STACK"

info "Esperando réplicas listas (máximo ${TIMEOUT} s)..."
SECONDS=0
seguidas=0
anterior=""
while true; do
    sleep 5
    pendientes=""
    while read -r nombre replicas; do
        [ -n "$nombre" ] || continue
        listas="${replicas%%/*}"
        deseadas="${replicas#*/}"; deseadas="${deseadas%% *}"
        actualizacion="$(ultima_actualizacion "$nombre")"
        case "${actualizacion%%|*}" in
            updating|rollback_started) pendientes+=" $nombre($replicas, actualizando)" ;;
            *) [ "$listas" = "$deseadas" ] || pendientes+=" $nombre($replicas)" ;;
        esac
    done < <(docker stack services "$STACK" --format '{{.Name}} {{.Replicas}}')

    if [ -z "$pendientes" ]; then
        # Dos lecturas correctas seguidas: evita dar por bueno un estado antes de que empiece la actualización
        seguidas=$((seguidas + 1))
        [ "$seguidas" -ge 3 ] && break
    else
        seguidas=0
        if [ "$pendientes" != "$anterior" ]; then
            info "[${SECONDS} s] Pendientes:$pendientes"
            anterior="$pendientes"
        fi
    fi

    if [ "$SECONDS" -ge "$TIMEOUT" ]; then
        docker stack services "$STACK"
        echo
        docker stack ps "$STACK" --no-trunc --format 'table {{.Name}}\t{{.Node}}\t{{.CurrentState}}\t{{.Error}}' | head -30 || true
        error "Se agotó el tiempo. Revisa los logs: docker service logs ${STACK}_<servicio>"
    fi
done

fallidos=""
for s in $(servicios_del_stack); do
    despues="$(ultima_actualizacion "$s")"
    if [ "$despues" != "${ANTES[$s]:-}" ]; then
        case "${despues%%|*}" in
            rollback_*|paused) fallidos+=" $s(${despues%%|*})" ;;
        esac
    fi
done

echo
docker stack services "$STACK"
[ -z "$fallidos" ] || error "La actualización falló y se revirtió o quedó en pausa:$fallidos"
ok "Stack $STACK listo en ${SECONDS} s."
