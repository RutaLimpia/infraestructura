#!/usr/bin/env bash
# Guarda la contraseña de RDS y la clave JWT en Parameter Store como SecureString.
# Nunca imprime los valores.
#
# Uso: guardar-secretos.sh
# Valores: variables DB_PASSWORD / JWT_SECRET (pipeline) o aws/.secretos.env.
# Si no hay JWT_SECRET en ningún lado, genera uno de 64 caracteres y lo guarda en el archivo.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso

CLAVE_DB="${DB_PASSWORD:-$(leer_secreto_local DB_PASSWORD)}"
[ -n "$CLAVE_DB" ] || error "No hay DB_PASSWORD (variable o aws/.secretos.env). Ejecuta desplegar-infra.sh."

CLAVE_JWT="${JWT_SECRET:-$(leer_secreto_local JWT_SECRET)}"
if [ -z "$CLAVE_JWT" ]; then
    # En un runner efímero la clave generada se perdería
    [ -z "${CI:-}" ] || error "En un pipeline define JWT_SECRET como secreto."
    CLAVE_JWT="$(head -c 2048 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-64)"
    [ "${#CLAVE_JWT}" -eq 64 ] || error "No se pudo generar la clave JWT."
    # Si el archivo no termina en salto de línea, se agrega antes
    if [ -s "$ARCHIVO_SECRETOS" ] && [ -n "$(tail -c 1 "$ARCHIVO_SECRETOS")" ]; then
        echo >>"$ARCHIVO_SECRETOS"
    fi
    (umask 077; printf 'JWT_SECRET=%s\n' "$CLAVE_JWT" >>"$ARCHIVO_SECRETOS")
    ok "JWT_SECRET generado y guardado en aws/.secretos.env."
fi
[ "$(printf '%s' "$CLAVE_JWT" | wc -c)" -ge 32 ] || error "JWT_SECRET debe tener al menos 32 bytes."

# guardar <parametro> <valor>
guardar() {
    local nombre="$1" valor="$2" actual
    actual="$(aws_texto ssm get-parameter --name "$nombre" --with-decryption --query Parameter.Value 2>/dev/null || true)"
    if [ "$actual" = "$valor" ]; then
        info "$nombre ya tiene el valor actual: sin cambios."
        return 0
    fi
    aws ssm put-parameter --name "$nombre" --type SecureString --overwrite --value "$valor" >/dev/null \
        || error "No se pudo guardar $nombre."
    ok "$nombre guardado (SecureString)."
}

guardar "$PARAM_DB" "$CLAVE_DB"
guardar "$PARAM_JWT" "$CLAVE_JWT"
