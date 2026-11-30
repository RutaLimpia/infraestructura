#!/usr/bin/env bash
# Muestra los comandos "docker swarm join" para sumar workers y managers.
# Los tokens son secretos: no los subas al repositorio ni los muestres en público.
#
# Uso: 02-tokens-union.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/comun.sh"

requiere_manager

info "Para añadir un nodo WORKER, ejecuta en ese nodo:"
docker swarm join-token worker

echo
info "Para añadir un nodo MANAGER, ejecuta en ese nodo:"
docker swarm join-token manager

echo
info "Recomendación: usa un número impar de managers (1, 3 o 5) para mantener el quórum."
