#!/usr/bin/env bash
# Devuelve los mensajes de la DLQ a la cola de asignación para que se procesen de nuevo,
# y muestra el estado de la tarea. Útil cuando una solicitud agotó sus intentos (por ejemplo,
# porque no hubo camión con capacidad) y debe seguir pendiente para asignarse después.
#
# Uso: dlq-reprocesar.sh
#   TIMEOUT  segundos máximos de espera (por defecto 300)
set -euo pipefail
source "$(dirname "$0")/comun.sh"

TIMEOUT="${TIMEOUT:-300}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || error "TIMEOUT debe ser un número de segundos."

verificar_acceso
cargar_salidas
[ -n "${SQS_QUEUE_ARN:-}" ] && [ -n "${SQS_DLQ_ARN:-}" ] || error "Faltan los ARN en salidas.env. Ejecuta salidas.sh."

URL_DLQ="$(aws_texto sqs get-queue-url --queue-name "${SQS_DLQ_ARN##*:}" --query QueueUrl)"
pendientes() {
    aws_texto sqs get-queue-attributes --queue-url "$URL_DLQ" \
        --attribute-names ApproximateNumberOfMessages --query 'Attributes.ApproximateNumberOfMessages'
}

# Última tarea de la DLQ: "estado movidos total motivo"
ultima_tarea() {
    aws_texto sqs list-message-move-tasks --source-arn "$SQS_DLQ_ARN" --max-results 1 \
        --query 'Results[0].[Status,ApproximateNumberOfMessagesMoved,ApproximateNumberOfMessagesToMove,FailureReason]'
}

estado="$(ultima_tarea | cut -f1)"
if [ "$estado" = "RUNNING" ]; then
    info "Ya hay una tarea en curso: se espera a que termine."
else
    n="$(pendientes)"
    if [ "$n" = "0" ]; then
        info "La DLQ está vacía: no hay nada que reprocesar."
        exit 0
    fi
    info "Mensajes en la DLQ (aproximado): $n. Devolviéndolos a ${SQS_QUEUE_ARN##*:}..."
    aws sqs start-message-move-task --source-arn "$SQS_DLQ_ARN" --destination-arn "$SQS_QUEUE_ARN" >/dev/null \
        || error "No se pudo iniciar la tarea de movimiento."
fi

SECONDS=0
while true; do
    sleep 3
    IFS=$'\t' read -r estado movidos total motivo <<<"$(ultima_tarea)"
    info "Tarea: estado=$estado, movidos=$movidos de $total"
    case "$estado" in
        COMPLETED) break ;;
        FAILED|CANCELLED|CANCELLING) error "La tarea terminó en $estado${motivo:+: $motivo}" ;;
    esac
    [ "$SECONDS" -lt "$TIMEOUT" ] || error "La tarea sigue en curso tras ${TIMEOUT} s. Vuelve a ejecutar el script."
done
ok "Mensajes devueltos a la cola. La Lambda de asignación los procesará."
