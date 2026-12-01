#!/usr/bin/env bash
# Funciones compartidas por los scripts. No se ejecuta directamente: se carga con "source".
# Las variables las usan los scripts que lo cargan: shellcheck no lo ve desde aquí
# shellcheck disable=SC2034

STACK="rutalimpia"
SECRET_DB="rutalimpia_db_password"
SECRET_JWT="rutalimpia_jwt_secret"

info()  { printf '[INFO] %s\n' "$*"; }
ok()    { printf '[OK] %s\n' "$*"; }
aviso() { printf '[AVISO] %s\n' "$*" >&2; }
error() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

# inactive, pending, active, error o locked
estado_swarm() {
    docker info --format '{{.Swarm.LocalNodeState}}'
}

es_manager() {
    [ "$(docker info --format '{{.Swarm.ControlAvailable}}')" = "true" ]
}

requiere_docker() {
    command -v docker >/dev/null 2>&1 || error "No se encontró el comando docker."
    docker info >/dev/null 2>&1 || error "Docker no responde. Verifica que esté iniciado y que tu usuario tenga permisos."
}

requiere_manager() {
    requiere_docker
    [ "$(estado_swarm)" = "active" ] || error "Este nodo no está en un swarm. Ejecuta primero 01-iniciar-manager.sh."
    es_manager || error "Este nodo es worker. Ejecuta el script en un nodo manager."
}
