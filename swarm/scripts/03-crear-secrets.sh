#!/usr/bin/env bash
# Crea los Docker secrets del stack si no existen. Nunca imprime sus valores.
#
# Uso: 03-crear-secrets.sh
#   DB_PASSWORD  contraseña de la base de datos (en AWS: la de RDS). Si no está, se genera.
#   JWT_SECRET   clave para firmar JWT, mínimo 32 bytes. Si no está, se genera (48 bytes).
#
# Para no dejar la contraseña en el historial de la terminal:
#   read -rs DB_PASSWORD && export DB_PASSWORD
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

requiere_manager

existe_secret() { docker secret inspect "$1" >/dev/null 2>&1; }

# Valores aleatorios desde /dev/urandom
generar_password() { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }   # 48 caracteres hexadecimales
generar_jwt()      { head -c 48 /dev/urandom | base64 | tr -d '\n'; }         # 48 bytes -> 64 caracteres

# Se valida todo antes de crear nada
if [ -n "${DB_PASSWORD+x}" ] && [ -z "$DB_PASSWORD" ]; then
    error "DB_PASSWORD está definida pero vacía."
fi
if [ -n "${JWT_SECRET+x}" ]; then
    bytes="$(printf '%s' "$JWT_SECRET" | wc -c)"
    [ "$bytes" -ge 32 ] || error "JWT_SECRET debe tener al menos 32 bytes; la aplicación no arranca con menos."
fi

# crear_secret <nombre> <variable> <funcion_generadora>
crear_secret() {
    local nombre="$1" variable="$2" generador="$3" valor origen
    if existe_secret "$nombre"; then
        aviso "El secret $nombre ya existe: se conserva."
        if [ -n "${!variable+x}" ]; then
            aviso "  $variable se ignora. Los secrets no se modifican; para cambiarlo: eliminar.sh --secrets."
        fi
        return 0
    fi
    if [ -n "${!variable+x}" ]; then
        valor="${!variable}"
        origen="tomado de la variable $variable"
    else
        valor="$($generador)"
        origen="generado aleatoriamente"
    fi
    # Por la entrada estándar: el valor no aparece en la lista de procesos ni queda en disco
    printf '%s' "$valor" | docker secret create "$nombre" - >/dev/null
    ok "Secret $nombre creado ($origen)."
}

crear_secret "$SECRET_DB" DB_PASSWORD generar_password
crear_secret "$SECRET_JWT" JWT_SECRET generar_jwt

if [ -z "${DB_PASSWORD+x}" ] || [ -z "${JWT_SECRET+x}" ]; then
    echo
    info "Los valores aleatorios sirven para el entorno local."
    info "En AWS define DB_PASSWORD (la de RDS) y JWT_SECRET (el mismo que use el Lambda authorizer)."
fi
echo
docker secret ls --filter name=rutalimpia_
