#!/usr/bin/env bash
# Crea o actualiza el API Gateway (stack <proyecto>-api) y guarda su URL en aws/salidas.env.
#
# Uso: desplegar-api.sh
# Variables opcionales:
#   STACK_AUTH   stack de Serverless de autenticación (por defecto ms-autenticacion-dev)
# Requiere el stack de infraestructura y las Lambdas de ms-autenticacion ya desplegadas.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

API_STACK="${PROJECT_NAME}-api"
STACK_AUTH="${STACK_AUTH:-ms-autenticacion-dev}"
cd "$AWS_DIR"

verificar_acceso
[ -n "$(estado_stack)" ] || error "No existe el stack $STACK. Ejecuta desplegar-infra.sh."

# ARN de las funciones, desde los outputs del stack de Serverless
salida_auth() {
    local valor
    valor="$(aws_texto cloudformation describe-stacks --stack-name "$STACK_AUTH" \
        --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue | [0]")" \
        || error "No se pudo leer el stack $STACK_AUTH. Despliega ms-autenticacion primero."
    [[ "$valor" == arn:aws:lambda:* ]] || error "El stack $STACK_AUTH no publica $1."
    printf '%s' "$valor"
}
ARN_API="$(salida_auth ApiFunctionArn)"
ARN_AUTHORIZER="$(salida_auth AuthorizerFunctionArn)"
info "Funciones: ${ARN_API##*:} y ${ARN_AUTHORIZER##*:}."

estado="$(aws cloudformation describe-stacks --stack-name "$API_STACK" \
    --query 'Stacks[0].StackStatus' --output text 2>/dev/null | tr -d '\r' || true)"
case "$estado" in
    ROLLBACK_COMPLETE|ROLLBACK_FAILED|DELETE_FAILED)
        error "El stack $API_STACK está en $estado. Bórralo: aws cloudformation delete-stack --stack-name $API_STACK" ;;
esac

info "Validando la plantilla..."
aws cloudformation validate-template --template-body file://api.yml >/dev/null || error "La plantilla no es válida."
if command -v cfn-lint >/dev/null 2>&1; then
    cfn-lint --non-zero-exit-code error api.yml || error "cfn-lint encontró errores."
else
    aviso "cfn-lint no está instalado: se omite."
fi
ok "Plantilla válida."

INICIO="$(date -u +%Y-%m-%dT%H:%M:%S)"
info "Desplegando el stack $API_STACK (el VPC Link tarda un par de minutos)..."
if ! aws cloudformation deploy \
    --stack-name "$API_STACK" \
    --template-file api.yml \
    --no-fail-on-empty-changeset \
    --parameter-overrides "ProjectName=$PROJECT_NAME" "ApiFunctionArn=$ARN_API" \
        "AuthorizerFunctionArn=$ARN_AUTHORIZER"; then
    echo
    aviso "Errores informados por CloudFormation:"
    aws cloudformation describe-stack-events --stack-name "$API_STACK" \
        --query "reverse(StackEvents[?Timestamp>='$INICIO' && contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatus,ResourceStatusReason])" \
        --output text >&2 || true
    error "El despliegue falló."
fi

URL="$(aws_texto cloudformation describe-stacks --stack-name "$API_STACK" \
    --query "Stacks[0].Outputs[?OutputKey=='ApiUrl'].OutputValue | [0]")"
# salidas.env incluye API_URL junto a las salidas de la infraestructura
bash "$AWS_DIR/salidas.sh" >/dev/null
ok "API desplegada. URL pública: $URL"
info "Guardada como API_URL en aws/salidas.env"
