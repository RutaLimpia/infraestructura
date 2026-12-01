#!/usr/bin/env bash
# Inicia el Swarm en rl-manager, une los workers y etiqueta cada nodo con su zona.
# Idempotente: lo que ya está hecho solo se informa. Todo por SSM, sin SSH.
#
# Uso: swarm-iniciar.sh
# Une todas las instancias encendidas del stack con la etiqueta SwarmRole=worker.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

verificar_acceso
cargar_salidas

WORKERS="$(nodos_con_rol worker)"
[ -n "$WORKERS" ] || error "No hay workers encendidos en el stack $STACK."

# --- Manager: iniciar el swarm y publicar el token de worker ---------------------
info "== rl-manager ($MANAGER_INSTANCE_ID)"
variables="$(printf 'IP_MANAGER=%q\nPARAM_TOKEN=%q\n' "$MANAGER_PRIVATE_IP" "$PARAM_TOKEN")"
read -r -d '' remoto <<'REMOTO' || true
estado="$(docker info --format '{{.Swarm.LocalNodeState}}')"
case "$estado" in
    inactive)
        # La salida de "swarm init" incluye un token: se descarta
        docker swarm init --advertise-addr "$IP_MANAGER" >/dev/null
        echo "[OK] Swarm iniciado en $IP_MANAGER." ;;
    active)
        [ "$(docker info --format '{{.Swarm.ControlAvailable}}')" = "true" ] \
            || { echo "[ERROR] Este nodo está en un swarm como worker." >&2; exit 1; }
        echo "[INFO] El swarm ya estaba iniciado." ;;
    *)
        echo "[ERROR] Estado de swarm inesperado: $estado" >&2; exit 1 ;;
esac
# El token va directo del manager a Parameter Store: no se imprime ni sale del nodo en texto
docker swarm join-token -q worker | tr -d '\n' \
    | aws ssm put-parameter --name "$PARAM_TOKEN" --type SecureString --overwrite \
        --value file:///dev/stdin >/dev/null
echo "[OK] Token de worker guardado en $PARAM_TOKEN (SecureString)."
REMOTO
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" || error "Falló la preparación del manager."

# --- Workers: unirse ------------------------------------------------------------
read -r -d '' remoto <<'REMOTO' || true
estado="$(docker info --format '{{.Swarm.LocalNodeState}}')"
case "$estado" in
    active)
        if docker info --format '{{range .Swarm.RemoteManagers}}{{.Addr}} {{end}}' | grep -qw "$IP_MANAGER:2377"; then
            echo "[INFO] $(hostname) ya está unido al swarm."
        else
            echo "[ERROR] $(hostname) pertenece a otro swarm. Ejecuta en él: docker swarm leave" >&2; exit 1
        fi ;;
    inactive)
        token="$(aws ssm get-parameter --name "$PARAM_TOKEN" --with-decryption --query Parameter.Value --output text)" \
            || { echo "[ERROR] Este nodo no puede leer $PARAM_TOKEN (revisa LabInstanceProfile)." >&2; exit 1; }
        # Se oculta cualquier token que apareciera en un mensaje de error
        docker swarm join --token "$token" "$IP_MANAGER:2377" 2>&1 | sed -E 's/SWMTKN-[A-Za-z0-9-]+/SWMTKN-***/g'
        echo "[OK] $(hostname) se unió al swarm." ;;
    *)
        echo "[ERROR] Estado de swarm inesperado en $(hostname): $estado. Prueba: docker swarm leave --force" >&2; exit 1 ;;
esac
REMOTO
while IFS=$'\t' read -r id nombre _ _ <&3; do
    info "== $nombre ($id)"
    ssm_ejecutar "$id" "$variables
$remoto" || error "No se pudo unir $nombre."
done 3<<<"$WORKERS"

# --- Etiquetas de zona y resumen -------------------------------------------------
info "== Etiquetas de zona y nodos"
ZONAS="$({ nodos_con_rol manager; printf '%s\n' "$WORKERS"; } | awk -F'\t' 'NF >= 4 {print $2" "$4}')"
variables="$(printf 'ZONAS=%q\n' "$ZONAS")"
read -r -d '' remoto <<'REMOTO' || true
while read -r nombre zona; do
    [ -n "$nombre" ] || continue
    # Solo nodos Ready: una entrada antigua en estado Down puede repetir el nombre
    id="$(docker node ls --format '{{.ID}} {{.Hostname}} {{.Status}}' | awk -v n="$nombre" '$2 == n && $3 == "Ready" {print $1; exit}')"
    [ -n "$id" ] || { echo "[ERROR] El nodo $nombre no aparece como Ready." >&2; exit 1; }
    docker node update --label-add "zona=$zona" "$id" >/dev/null
    echo "[OK] $nombre: zona=$zona"
done <<<"$ZONAS"
echo
docker node ls
REMOTO
ssm_ejecutar "$MANAGER_INSTANCE_ID" "$variables
$remoto" || error "No se pudieron etiquetar los nodos."
