#!/usr/bin/env bash
# Construye las 4 imágenes (linux/amd64) y las sube a ECR con las etiquetas <TAG> y latest.
#
# Uso: subir-imagenes.sh
#   TAG   por defecto 1.1
# Requiere Docker en esta máquina y los repositorios ms-* junto a este repositorio.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

TAG="${TAG:-1.1}"
[[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]] || error "TAG inválido: $TAG"

verificar_acceso
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || error "Docker no está disponible."

SERVIDOR="$(cuenta_aws).dkr.ecr.$REGION.amazonaws.com"
REGISTRO="$SERVIDOR/$PROJECT_NAME"

info "Iniciando sesión en ECR..."
aws ecr get-login-password --region "$REGION" | tr -d '\r\n' \
    | docker login --username AWS --password-stdin "$SERVIDOR" >/dev/null \
    || error "No se pudo iniciar sesión en $SERVIDOR."
# El token de ECR no queda guardado en este equipo
trap 'docker logout "$SERVIDOR" >/dev/null 2>&1 || true' EXIT

# Las instancias son x86_64. Sin atestaciones, ECR recibe una imagen simple (no un índice)
# y puede escanearla
export DOCKER_DEFAULT_PLATFORM=linux/amd64
export BUILDX_NO_DEFAULT_ATTESTATIONS=1

# Reutiliza el script de Swarm: construye de a una imagen
REGISTRY="$REGISTRO" TAG="$TAG" bash "$AWS_DIR/../swarm/scripts/04-construir-imagenes.sh"

for servicio in autenticacion solicitudes flota rutas; do
    imagen="$REGISTRO/$servicio"
    plataforma="$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$imagen:$TAG")"
    [ "$plataforma" = "linux/amd64" ] || error "$imagen:$TAG es $plataforma y debe ser linux/amd64."
    docker tag "$imagen:$TAG" "$imagen:latest"
    for etiqueta in "$TAG" latest; do
        info "Subiendo $servicio:$etiqueta..."
        docker push --quiet "$imagen:$etiqueta" >/dev/null || error "No se pudo subir $imagen:$etiqueta."
    done
done
ok "Imágenes subidas a $REGISTRO con las etiquetas $TAG y latest."
