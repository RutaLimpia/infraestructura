#!/usr/bin/env bash
# Construye las 4 imágenes como ${REGISTRY}/<servicio>:${TAG} y, con --push, las sube.
#
# Uso: 04-construir-imagenes.sh [--push]
#   REGISTRY  por defecto "rutalimpia" (solo local). En AWS: <cuenta>.dkr.ecr.<región>.amazonaws.com/rutalimpia
#   TAG       por defecto "1.1"
# Requiere los repositorios ms-* clonados junto a este repositorio.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

PUSH=false
for arg in "$@"; do
    case "$arg" in
        --push) PUSH=true ;;
        -h|--help) echo "Uso: $0 [--push]"; exit 0 ;;
        *) error "Opción desconocida: $arg" ;;
    esac
done

requiere_docker
export REGISTRY="${REGISTRY:-rutalimpia}"
export TAG="${TAG:-1.1}"
# El compose usa una versión por servicio: aquí las 4 se construyen con la misma
for s in AUTENTICACION SOLICITUDES FLOTA RUTAS; do export "TAG_$s=$TAG"; done

if $PUSH && [ "$REGISTRY" = "rutalimpia" ]; then
    error "Para usar --push define REGISTRY con tu registro (por ejemplo, el de ECR)."
fi

cd "$DIR/.."
for servicio in autenticacion solicitudes flota rutas; do
    [ -f "../../ms-$servicio/Dockerfile" ] \
        || error "No existe ms-$servicio/Dockerfile. Clona ms-$servicio junto a este repositorio."
done

info "Construyendo imágenes $REGISTRY/<servicio>:$TAG ..."
# De a un servicio: construir los 4 en paralelo puede cerrar BuildKit ("frontend grpc server
# closed unexpectedly") y exige demasiada memoria en equipos pequeños
for servicio in autenticacion solicitudes flota rutas; do
    info "Construyendo $servicio..."
    docker compose -f docker-compose.yml build "$servicio" \
        || error "Falló la construcción de $servicio."
done
ok "Imágenes construidas."

if $PUSH; then
    info "Subiendo imágenes a $REGISTRY ..."
    docker compose -f docker-compose.yml push \
        || error "No se pudieron subir. Revisa 'docker login' y que existan los repositorios en el registro."
    ok "Imágenes subidas."
fi

echo
for servicio in autenticacion solicitudes flota rutas; do
    docker image ls --format '{{.Repository}}:{{.Tag}}  {{.ID}}  {{.Size}}' "$REGISTRY/$servicio:$TAG"
done
