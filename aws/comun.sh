#!/usr/bin/env bash
# Funciones compartidas por los scripts de aws/. No se ejecuta directamente: se carga con "source".
# Variables opcionales: PROJECT_NAME (por defecto rutalimpia).
# Las variables las usan los scripts que lo cargan: shellcheck no lo ve desde aquí
# shellcheck disable=SC2034

PROJECT_NAME="${PROJECT_NAME:-rutalimpia}"
STACK="${PROJECT_NAME}-infra"
REGION="us-east-1"
# Parametro propio de SSM donde queda fijada la AMI de los nodos
PARAMETRO_AMI="/${PROJECT_NAME}/ami-id"

AWS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARCHIVO_SALIDAS="$AWS_DIR/salidas.env"
ARCHIVO_SECRETOS="$AWS_DIR/.secretos.env"

export AWS_PAGER=""
# La plantilla tiene tildes en los comentarios: la CLI en Windows debe leerla como UTF-8
export AWS_CLI_FILE_ENCODING="UTF-8"
# Y escribir en UTF-8 la salida de los comandos remotos (tildes)
export AWS_CLI_OUTPUT_ENCODING="UTF-8"
# Git Bash: evita que convierta argumentos como /rutalimpia/ami-id en rutas de Windows
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

info()  { printf '[INFO] %s\n' "$*"; }
ok()    { printf '[OK] %s\n' "$*"; }
aviso() { printf '[AVISO] %s\n' "$*" >&2; }
error() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

# Salida en texto sin los retornos de carro que agrega la CLI en Windows
aws_texto() { aws "$@" --output text | tr -d '\r'; }

verificar_acceso() {
    command -v aws >/dev/null 2>&1 || error "No se encontró la AWS CLI."

    local region
    region="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null | tr -d '\r' || true)}}"
    [ "$region" = "$REGION" ] \
        || error "La región debe ser $REGION y es '${region:-sin definir}'. Ejecuta: export AWS_REGION=$REGION"
    export AWS_REGION="$REGION"

    local identidad
    identidad="$(aws_texto sts get-caller-identity --query '[Account,Arn]')" \
        || error "Credenciales inválidas o vencidas. Copia las del Learner Lab (AWS Details > AWS CLI)."
    info "Cuenta $(cut -f1 <<<"$identidad") en la región $REGION."
}

# --- Secretos (Parameter Store, SecureString) -----------------------------------
PARAM_DB="/${PROJECT_NAME}/db-password"
PARAM_JWT="/${PROJECT_NAME}/jwt-secret"
PARAM_TOKEN="/${PROJECT_NAME}/swarm-worker-token"

# Valor de una clave en aws/.secretos.env (sin ejecutar el archivo). Vacío si no está
leer_secreto_local() {
    [ -f "$ARCHIVO_SECRETOS" ] || return 0
    { grep "^$1=" "$ARCHIVO_SECRETOS" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r'
}

# --- Salidas del stack ----------------------------------------------------------
# Carga aws/salidas.env; si no existe (por ejemplo, en un pipeline), lo genera
cargar_salidas() {
    [ -f "$ARCHIVO_SALIDAS" ] || bash "$AWS_DIR/salidas.sh" >/dev/null
    set -a
    # shellcheck disable=SC1090
    source "$ARCHIVO_SALIDAS"
    set +a
    [ -n "${MANAGER_INSTANCE_ID:-}" ] || error "salidas.env incompleto. Ejecuta: bash aws/salidas.sh"
}

cuenta_aws() { aws_texto sts get-caller-identity --query Account; }

# Instancias del stack encendidas con la etiqueta SwarmRole=<rol>: "id nombre ip zona"
nodos_con_rol() {
    aws_texto ec2 describe-instances \
        --filters "Name=tag:aws:cloudformation:stack-name,Values=$STACK" \
        "Name=tag:SwarmRole,Values=$1" "Name=instance-state-name,Values=running" \
        --query 'sort_by(Reservations[].Instances[],&Tags[?Key==`Name`]|[0].Value)[].[InstanceId,Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,Placement.AvailabilityZone]'
}

# --- Ejecución remota por SSM ---------------------------------------------------
# ssm_ejecutar <instance-id> <script bash> [segundos_máximos]
# Envía el script con send-command, espera, muestra stdout y stderr y devuelve su código de salida.
# El texto del script queda en el historial de SSM: NUNCA debe contener secretos
ssm_ejecutar() {
    local instancia="$1" script="$2" maximo="${3:-300}"
    local preambulo codificado parametros comando estado="" salida errores codigo inicio avisado=0

    preambulo="set -euo pipefail
export HOME=/root AWS_REGION=$REGION AWS_DEFAULT_REGION=$REGION AWS_PAGER=''"
    # Comprimido y en base64: sin problemas de comillas y dentro de los límites de tamaño
    codificado="$(printf '%s\n%s\n' "$preambulo" "$script" | gzip -n | base64 | tr -d '\n')"
    parametros='{"commands":["bash -c \"$(echo '"$codificado"' | base64 -d | gunzip)\""],"executionTimeout":["'"$maximo"'"]}'

    comando="$(aws_texto ssm send-command --document-name AWS-RunShellScript \
        --instance-ids "$instancia" --comment "$PROJECT_NAME: $(basename "$0")" \
        --parameters "$parametros" --query Command.CommandId)" \
        || error "No se pudo enviar el comando a $instancia."

    inicio=$SECONDS
    while true; do
        sleep 3
        # Justo después de enviar, la invocación puede no existir todavía
        estado="$(aws_texto ssm get-command-invocation --command-id "$comando" \
            --instance-id "$instancia" --query Status 2>/dev/null || true)"
        case "$estado" in
            ""|Pending|InProgress|Delayed|Cancelling) ;;
            *) break ;;
        esac
        [ $((SECONDS - inicio)) -lt $((maximo + 120)) ] \
            || error "Sin respuesta de $instancia (comando $comando, estado '${estado:-desconocido}')."
        if [ $(((SECONDS - inicio) / 60)) -gt "$avisado" ]; then
            avisado=$(((SECONDS - inicio) / 60))
            info "Esperando a $instancia... ($((SECONDS - inicio)) s)" >&2
        fi
    done

    salida="$(aws_texto ssm get-command-invocation --command-id "$comando" --instance-id "$instancia" --query StandardOutputContent)"
    errores="$(aws_texto ssm get-command-invocation --command-id "$comando" --instance-id "$instancia" --query StandardErrorContent)"
    codigo="$(aws_texto ssm get-command-invocation --command-id "$comando" --instance-id "$instancia" --query ResponseCode)"
    [ -z "$salida" ] || printf '%s\n' "$salida"
    [ -z "$errores" ] || printf '%s\n' "$errores" >&2

    if [ "$estado" != "Success" ]; then
        aviso "El comando remoto terminó en estado $estado (código $codigo, comando $comando)."
        [[ "$codigo" =~ ^[1-9][0-9]*$ ]] && return "$codigo"
        return 1
    fi
}

# Estado del stack; vacío si no existe. Cualquier otro error detiene el script
estado_stack() {
    local salida
    if salida="$(aws cloudformation describe-stacks --stack-name "$STACK" \
        --query 'Stacks[0].StackStatus' --output text 2>&1)"; then
        printf '%s' "$salida" | tr -d '\r'
    elif ! grep -q 'does not exist' <<<"$salida"; then
        error "No se pudo consultar el stack $STACK: $salida"
    fi
}
