#!/usr/bin/env bash
# Inicia el clúster Swarm en este nodo, que queda como primer manager.
#
# Uso: 01-iniciar-manager.sh [--advertise-addr <ip>]
#      En AWS usa la IP privada de la instancia: 01-iniciar-manager.sh --advertise-addr 10.0.1.10
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

DIRECCION=""
case "${1:-}" in
    "") ;;
    --advertise-addr)
        DIRECCION="${2:-}"
        [ -n "$DIRECCION" ] || error "Falta la dirección después de --advertise-addr."
        ;;
    --advertise-addr=*) DIRECCION="${1#*=}" ;;
    -h|--help) echo "Uso: $0 [--advertise-addr <ip>]"; exit 0 ;;
    -*) error "Opción desconocida: $1" ;;
    *) DIRECCION="$1" ;;
esac

requiere_docker

case "$(estado_swarm)" in
    active)
        aviso "Este nodo ya está en un swarm. No se vuelve a inicializar."
        if ! es_manager; then
            aviso "Además es un worker: los comandos join solo se pueden consultar en un manager."
            exit 0
        fi
        ;;
    inactive)
        info "Iniciando el swarm..."
        if [ -n "$DIRECCION" ]; then
            docker swarm init --advertise-addr "$DIRECCION" >/dev/null
        else
            docker swarm init >/dev/null \
                || error "No se pudo iniciar. Si el nodo tiene varias interfaces, indica --advertise-addr <ip>."
        fi
        ok "Swarm iniciado. Este nodo es manager."
        ;;
    *)
        error "Estado de swarm '$(estado_swarm)'. Revisa 'docker info' o sal con 'docker swarm leave --force'."
        ;;
esac

echo
bash "$DIR/02-tokens-union.sh"
