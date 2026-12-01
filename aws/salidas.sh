#!/usr/bin/env bash
# Muestra los outputs del stack y regenera aws/salidas.env (fuera de git).
#
# Uso: salidas.sh
# Cada output pasa a ser una variable: RdsEndpoint -> RDS_ENDPOINT
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso
estado="$(estado_stack)"
case "$estado" in
    CREATE_COMPLETE|UPDATE_COMPLETE|UPDATE_ROLLBACK_COMPLETE) ;;
    "") error "El stack $STACK no existe. Ejecuta desplegar-infra.sh." ;;
    *) error "El stack $STACK está en $estado: sus salidas no son confiables." ;;
esac

salidas="$(aws_texto cloudformation describe-stacks --stack-name "$STACK" \
    --query 'sort_by(Stacks[0].Outputs,&OutputKey)[].[OutputKey,OutputValue]')"
[ -n "$salidas" ] && [ "$salidas" != "None" ] || error "El stack no tiene outputs."

# Si el API Gateway ya está desplegado, se agrega su URL (API_URL)
if salidas_api="$(aws cloudformation describe-stacks --stack-name "${PROJECT_NAME}-api" \
    --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output text 2>/dev/null | tr -d '\r')" \
    && [ -n "$salidas_api" ] && [ "$salidas_api" != "None" ]; then
    salidas+=$'\n'"$salidas_api"
fi

# Se arma en memoria y se escribe de una vez: no queda un archivo a medias
contenido="# Generado por aws/salidas.sh desde el stack $STACK. No editar ni subir a git."
while IFS=$'\t' read -r clave valor; do
    variable="$(sed -E 's/([a-z0-9])([A-Z])/\1_\2/g; s/([A-Z])([A-Z][a-z])/\1_\2/g' <<<"$clave" | tr '[:lower:]' '[:upper:]')"
    contenido+=$'\n'"$variable=$valor"
done <<<"$salidas"
printf '%s\n' "$contenido" >"$ARCHIVO_SALIDAS"

echo
printf '%s\n' "$contenido" | tail -n +2
echo
ok "Salidas guardadas en aws/salidas.env"
