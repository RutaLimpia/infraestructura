#!/usr/bin/env bash
# Elimina la infraestructura base. Pide confirmación escribiendo el nombre del stack.
#
# Uso: eliminar-infra.sh
# Se conserva aws/.secretos.env (contraseña de RDS).
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso
estado="$(estado_stack)"
if [ -z "$estado" ]; then
    aviso "El stack $STACK no existe."
else
    aviso "Se eliminará el stack $STACK ($estado):"
    aviso "  - la base RDS y TODOS sus datos (sin snapshot final)"
    aviso "  - las colas SQS y sus mensajes"
    aviso "  - los repositorios ECR y sus imágenes"
    aviso "  - las 3 instancias EC2 (y el Swarm), el ALB y los security groups"
    aviso "Antes deben eliminarse los stacks de fases posteriores que importen sus exports."
    respuesta=""
    read -r -p "Escribe '$STACK' para confirmar: " respuesta || true
    respuesta="${respuesta%$'\r'}"
    [ "$respuesta" = "$STACK" ] || error "Confirmación incorrecta. No se eliminó nada."

    aws cloudformation delete-stack --stack-name "$STACK"
    info "Eliminando (RDS tarda varios minutos)..."
    if ! aws cloudformation wait stack-delete-complete --stack-name "$STACK"; then
        aws cloudformation describe-stack-events --stack-name "$STACK" \
            --query "StackEvents[?ResourceStatus=='DELETE_FAILED'].[LogicalResourceId,ResourceStatusReason]" \
            --output text >&2 || true
        error "No se pudo eliminar el stack."
    fi
    ok "Stack $STACK eliminado."
fi

# Recursos que no pertenecen al stack
for parametro in "$PARAMETRO_AMI" "$PARAM_DB" "$PARAM_JWT" "$PARAM_TOKEN"; do
    if aws ssm get-parameter --name "$parametro" >/dev/null 2>&1; then
        aws ssm delete-parameter --name "$parametro"
        ok "Parámetro $parametro eliminado."
    fi
done
# Versión desplegada de cada servicio (swarm-actualizar-servicio.sh): sin las imágenes de ECR ya no sirve
tags="$(aws_texto ssm get-parameters-by-path --path "/${PROJECT_NAME}/tag" --query 'Parameters[].Name')"
for parametro in $tags; do
    aws ssm delete-parameter --name "$parametro"
    ok "Parámetro $parametro eliminado."
done
if [ -f "$ARCHIVO_SALIDAS" ]; then
    rm -f -- "$ARCHIVO_SALIDAS"
    ok "aws/salidas.env eliminado."
fi
info "aws/.secretos.env se conserva: el próximo despliegue reutiliza esa contraseña."
