#!/usr/bin/env bash
# Crea o actualiza la infraestructura base (stack <proyecto>-infra) con CloudFormation.
#
# Uso: desplegar-infra.sh
# Variables opcionales:
#   DB_PASSWORD    contraseña de RDS (12 caracteres o más). Si no está, se usa aws/.secretos.env;
#                  si tampoco existe y el stack ya existe, se conserva la contraseña actual.
#                  En un pipeline (CI) nunca se genera una: sin stack y sin DB_PASSWORD, falla
#   PROJECT_NAME   por defecto rutalimpia
#   INSTANCE_TYPE  por defecto el de la plantilla (t3.medium)
#   MAX_RECEIVE_COUNT  intentos antes de la DLQ; por defecto el de la plantilla (60)
#   ACTUALIZAR_AMI=1  toma la AMI más reciente. ATENCIÓN: reemplaza las 3 instancias
set -euo pipefail
source "$(dirname "$0")/comun.sh"

# Rutas relativas: sirven igual en Linux y en Git Bash
cd "$AWS_DIR"

verificar_acceso

estado="$(estado_stack)"
case "$estado" in
    ROLLBACK_COMPLETE|ROLLBACK_FAILED|DELETE_FAILED)
        error "El stack $STACK está en $estado y no se puede actualizar. Elimínalo con eliminar-infra.sh." ;;
    *_IN_PROGRESS)
        [ "$estado" = "REVIEW_IN_PROGRESS" ] || error "El stack $STACK está ocupado ($estado). Espera a que termine." ;;
esac
EXISTE=false
if [ -n "$estado" ] && [ "$estado" != "REVIEW_IN_PROGRESS" ]; then EXISTE=true; fi

# --- Red ----------------------------------------------------------------------
VPC_ID="$(aws_texto ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId')"
[[ "$VPC_ID" == vpc-* ]] || error "No se encontró la VPC por defecto en $REGION."

subred_en() {
    local id
    id="$(aws_texto ec2 describe-subnets \
        --filters "Name=vpc-id,Values=$VPC_ID" "Name=availability-zone,Values=$1" "Name=default-for-az,Values=true" \
        --query 'Subnets[0].SubnetId')"
    [[ "$id" == subnet-* ]] || error "La VPC por defecto no tiene subred por defecto en $1."
    printf '%s' "$id"
}
SUBNET_A="$(subred_en "${REGION}a")"
SUBNET_B="$(subred_en "${REGION}b")"
info "VPC $VPC_ID, subredes $SUBNET_A (${REGION}a) y $SUBNET_B (${REGION}b)."

# --- Contraseña de RDS (nunca se imprime) --------------------------------------
CLAVE=""
if [ -n "${DB_PASSWORD+x}" ]; then
    [ -n "$DB_PASSWORD" ] || error "DB_PASSWORD está definida pero vacía."
    CLAVE="$DB_PASSWORD"
    info "Contraseña de RDS: tomada de la variable DB_PASSWORD."
elif [ -f "$ARCHIVO_SECRETOS" ] && grep -q '^DB_PASSWORD=' "$ARCHIVO_SECRETOS"; then
    CLAVE="$(grep '^DB_PASSWORD=' "$ARCHIVO_SECRETOS" | tail -n 1 | cut -d= -f2- | tr -d '\r')"
    info "Contraseña de RDS: leída de aws/.secretos.env."
elif $EXISTE; then
    # Generar otra cambiaría la contraseña de una base en uso
    aviso "No hay DB_PASSWORD ni aws/.secretos.env: se conserva la contraseña actual de RDS."
elif [ -n "${CI:-}${GITHUB_ACTIONS:-}" ]; then
    # En un runner efímero el archivo se perdería junto con la contraseña: nunca se genera una
    error "El stack $STACK no existe y falta DB_PASSWORD. En un pipeline la contraseña de RDS debe venir de un secreto (DB_PASSWORD, 12 caracteres o más): no se genera una nueva."
else
    CLAVE="$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-20)"
    [ "${#CLAVE}" -eq 20 ] || error "No se pudo generar la contraseña."
    (umask 077; printf 'DB_PASSWORD=%s\n' "$CLAVE" >>"$ARCHIVO_SECRETOS")
    ok "Contraseña de RDS generada y guardada en aws/.secretos.env (fuera de git)."
fi
if [ -n "$CLAVE" ]; then
    [ "${#CLAVE}" -ge 12 ] || error "La contraseña de RDS debe tener al menos 12 caracteres."
fi

# --- AMI fijada ----------------------------------------------------------------
# CloudFormation vuelve a leer el parámetro de SSM en cada despliegue. Si apuntara a "la última
# AMI", la publicación de una nueva reemplazaría las 3 instancias (y el Swarm)
PARAMETRO_PUBLICO="/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
if [ "${ACTUALIZAR_AMI:-0}" = "1" ] \
    || ! aws ssm get-parameter --name "$PARAMETRO_AMI" >/dev/null 2>&1; then
    AMI=""
    if $EXISTE && [ "${ACTUALIZAR_AMI:-0}" != "1" ]; then
        # El stack ya existe: se fija la AMI que está usando
        AMI="$(aws_texto cloudformation describe-stacks --stack-name "$STACK" \
            --query "Stacks[0].Parameters[?ParameterKey=='AmiId'].ResolvedValue | [0]")"
    fi
    if [[ "$AMI" != ami-* ]]; then
        AMI="$(aws_texto ssm get-parameter --name "$PARAMETRO_PUBLICO" --query 'Parameter.Value')"
    fi
    [[ "$AMI" == ami-* ]] || error "No se pudo obtener la AMI de Amazon Linux 2023."
    aws ssm put-parameter --name "$PARAMETRO_AMI" --type String --value "$AMI" --overwrite >/dev/null \
        || error "No se pudo guardar el parámetro $PARAMETRO_AMI."
fi
info "AMI de los nodos: $(aws_texto ssm get-parameter --name "$PARAMETRO_AMI" --query 'Parameter.Value') (fijada en $PARAMETRO_AMI)."

# --- Validación ----------------------------------------------------------------
info "Validando la plantilla..."
aws cloudformation validate-template --template-body file://infra.yml >/dev/null \
    || error "La plantilla no es válida."
if command -v cfn-lint >/dev/null 2>&1; then
    # Las advertencias se muestran, pero solo los errores detienen el despliegue. La conocida
    # W1011 sugiere Secrets Manager; aquí la contraseña va en un parámetro NoEcho
    cfn-lint --non-zero-exit-code error infra.yml || error "cfn-lint encontró errores."
else
    aviso "cfn-lint no está instalado: se omite."
fi
ok "Plantilla válida."

# --- Despliegue ----------------------------------------------------------------
PARAMETROS=(
    "ProjectName=$PROJECT_NAME"
    "VpcId=$VPC_ID"
    "SubnetA=$SUBNET_A"
    "SubnetB=$SUBNET_B"
    "AmiId=$PARAMETRO_AMI"
)
[ -z "$CLAVE" ] || PARAMETROS+=("DBPassword=$CLAVE")
[ -z "${INSTANCE_TYPE:-}" ] || PARAMETROS+=("InstanceType=$INSTANCE_TYPE")
[ -z "${MAX_RECEIVE_COUNT:-}" ] || PARAMETROS+=("MaxReceiveCount=$MAX_RECEIVE_COUNT")

# Para mostrar solo los errores de esta ejecución
INICIO="$(date -u +%Y-%m-%dT%H:%M:%S)"

info "Desplegando el stack $STACK (la primera vez tarda unos 10 minutos por RDS)..."
if ! aws cloudformation deploy \
    --stack-name "$STACK" \
    --template-file infra.yml \
    --no-fail-on-empty-changeset \
    --parameter-overrides "${PARAMETROS[@]}"; then
    echo
    aviso "Errores informados por CloudFormation:"
    aws cloudformation describe-stack-events --stack-name "$STACK" \
        --query "reverse(StackEvents[?Timestamp>='$INICIO' && contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatus,ResourceStatusReason])" \
        --output text >&2 || true
    error "El despliegue falló."
fi
ok "Stack $STACK: $(estado_stack)."

echo
bash "$AWS_DIR/salidas.sh"
