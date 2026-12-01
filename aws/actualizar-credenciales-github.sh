#!/usr/bin/env bash
# Sube las credenciales temporales del Learner Lab a GitHub, como los secrets AWS_ACCESS_KEY_ID,
# AWS_SECRET_ACCESS_KEY y AWS_SESSION_TOKEN que usan los pipelines.
#
# EJECÚTALO CADA VEZ QUE INICIES EL LAB: las credenciales cambian en cada sesión y los pipelines
# fallan con las de la sesión anterior.
#
# Uso: actualizar-credenciales-github.sh
#   ORG   organización de GitHub (por defecto RutaLimpia)
# Requiere la AWS CLI con el perfil "default" actualizado (AWS Details > AWS CLI del lab) y la
# GitHub CLI autenticada (gh auth login) con el scope admin:org para crear secrets de organización.
#
# Modo: si tu usuario es admin de la organización, crea o actualiza los 3 secrets a nivel de
# organización (todos los repositorios). Si no, o si algún repositorio no los recibe por esa vía,
# los crea en cada uno de los 6 repositorios.
# Los valores viajan por stdin hacia gh: no aparecen como argumento ni se imprimen.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

ORG="${ORG:-RutaLimpia}"
REPOS=(infraestructura ms-autenticacion ms-solicitudes ms-flota ms-rutas ms-asignacion)
SECRETS=(AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN)

# En Windows, gh no siempre queda en el PATH de Git Bash
if ! command -v gh >/dev/null 2>&1; then
    for d in "/c/Program Files/GitHub CLI" "/mnt/c/Program Files/GitHub CLI"; do
        [ ! -d "$d" ] || PATH="$PATH:$d"
    done
fi
command -v gh >/dev/null 2>&1 || error "No se encontró la GitHub CLI (gh)."
command -v aws >/dev/null 2>&1 || error "No se encontró la AWS CLI."

# --- Credenciales del perfil default --------------------------------------------
leer() { aws configure get "$1" --profile default 2>/dev/null | tr -d '\r' || true; }
AWS_ACCESS_KEY_ID="$(leer aws_access_key_id)"
AWS_SECRET_ACCESS_KEY="$(leer aws_secret_access_key)"
AWS_SESSION_TOKEN="$(leer aws_session_token)"
for nombre in "${SECRETS[@]}"; do
    [ -n "${!nombre}" ] || error "Falta ${nombre,,} en el perfil default. Copia las credenciales del Learner Lab (AWS Details > AWS CLI) a ~/.aws/credentials."
done

# Se comprueba que funcionen antes de subirlas. Las credenciales se usan solo en este proceso
cuenta="$(AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY" \
    AWS_SESSION_TOKEN="$AWS_SESSION_TOKEN" aws sts get-caller-identity --query Account --output text 2>/dev/null | tr -d '\r')" \
    || error "Las credenciales del perfil default no funcionan (¿venció la sesión del lab?). Actualízalas."
info "Credenciales válidas para la cuenta $cuenta."

# --- Modo: organización o repositorio -------------------------------------------
gh auth status >/dev/null 2>&1 || error "gh no está autenticado. Ejecuta: gh auth login"
USUARIO="$(gh api user --jq .login | tr -d '\r')"
ROL="$(gh api "orgs/$ORG/memberships/$USUARIO" --jq .role 2>/dev/null | tr -d '\r' || true)"
info "Usuario de GitHub: $USUARIO. Rol en $ORG: ${ROL:-ninguno}."

en_repo() {   # <repo>: crea los 3 secrets en un repositorio
    local repo="$1" nombre
    for nombre in "${SECRETS[@]}"; do
        printf '%s' "${!nombre}" | gh secret set "$nombre" --repo "$ORG/$repo" >/dev/null \
            || error "No se pudo crear $nombre en $ORG/$repo."
    done
}

MODO="repositorio"
POR_REPO=("${REPOS[@]}")
if [ "$ROL" = "admin" ]; then
    MODO="organización"
    for nombre in "${SECRETS[@]}"; do
        printf '%s' "${!nombre}" | gh secret set "$nombre" --org "$ORG" --visibility all >/dev/null \
            || error "No se pudo crear $nombre en la organización $ORG."
    done
    ok "Secrets creados o actualizados en la organización $ORG (visibilidad: todos los repositorios)."

    # Un secret de organización puede no llegar a un repositorio (por ejemplo, privado en un plan
    # gratuito). Se comprueba repo por repo y se completa a nivel de repositorio lo que falte
    POR_REPO=()
    for repo in "${REPOS[@]}"; do
        visibles="$(gh api "repos/$ORG/$repo/actions/organization-secrets" --jq '.secrets[].name' 2>/dev/null | tr -d '\r' || true)"
        faltan=false
        for nombre in "${SECRETS[@]}"; do
            grep -qx "$nombre" <<<"$visibles" || faltan=true
        done
        if $faltan; then POR_REPO+=("$repo"); else info "$repo: recibe los 3 secrets de la organización."; fi
    done
    if [ "${#POR_REPO[@]}" -gt 0 ]; then
        aviso "No reciben los secrets de la organización: ${POR_REPO[*]}. Se crean en cada uno."
        MODO="organización y repositorio (${POR_REPO[*]})"
    fi
else
    aviso "No eres admin de $ORG: los secrets se crean en cada repositorio."
fi

for repo in "${POR_REPO[@]}"; do
    en_repo "$repo"
    ok "$repo: secrets creados o actualizados en el repositorio."
done

echo
ok "Listo. Modo: $MODO. Los pipelines ya usan las credenciales de esta sesión del lab."
