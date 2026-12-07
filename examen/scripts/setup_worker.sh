#!/usr/bin/env bash
# Prepara un WORKER: nombre de host único, nfs-common, prueba MANUAL del montaje NFS y agente k3s.
#
#   sudo K3S_URL=https://<IP_LIDER>:6443 K3S_TOKEN=<token> examen/scripts/setup_worker.sh
#
# Variables: K3S_URL, K3S_TOKEN (obligatorias; el token no se imprime), NFS_SERVER (por defecto, el host de K3S_URL),
#            NUEVO_HOSTNAME (lo fija con hostnamectl antes de unirse), NODE_IP, FLANNEL_IFACE, K3S_VERSION.
# La salida de la prueba NFS queda en examen/resultados/nfs_manual_<hostname>.txt (evidencia "montaje a mano").
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Córrelo con sudo" >&2; exit 1; }
: "${K3S_URL:?Define K3S_URL=https://<IP_LIDER>:6443}"
: "${K3S_TOKEN:?Define K3S_TOKEN (lo imprime setup_leader.sh)}"
NFS_SERVER="${NFS_SERVER:-$(echo "$K3S_URL" | sed -E 's#https?://([^:/]+).*#\1#')}"
EXAMEN="$(cd "$(dirname "$0")/.." && pwd)"

echo "== 1. Nombre de host"
if [ -n "${NUEVO_HOSTNAME:-}" ]; then
  hostnamectl set-hostname "$NUEVO_HOSTNAME"
  grep -q "[[:space:]]$NUEVO_HOSTNAME\$" /etc/hosts || echo "127.0.1.1 $NUEVO_HOSTNAME" >> /etc/hosts
fi
H="$(hostname)"
# k3s registra el nodo con el hostname: dos máquinas con el mismo nombre no pueden unirse a la vez.
case "$H" in
  localhost|ubuntu|debian|raspberrypi|k3s|node|worker)
    echo "El hostname '$H' es genérico y probablemente se repite. Usa NUEVO_HOSTNAME=worker-<algo>." >&2; exit 1 ;;
esac
echo "hostname=$H (debe ser distinto en cada máquina; el líder lo verá en kubectl get nodes)"

echo "== 2. nfs-common"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nfs-common curl >/dev/null

echo "== 3. Prueba manual del NFS ($NFS_SERVER:/srv/datos)"
mkdir -p "$EXAMEN/resultados"
EVID="$EXAMEN/resultados/nfs_manual_${H}.txt"
PUNTO=/mnt/prueba-nfs
mkdir -p "$PUNTO"
{
  echo "# $(date -Is) $H"
  echo "\$ showmount -e $NFS_SERVER"; showmount -e "$NFS_SERVER" || echo "(showmount no responde con NFSv4 puro; se sigue)"
  echo "\$ mount -t nfs -o nfsvers=4.1 $NFS_SERVER:/srv/datos $PUNTO"
  mount -t nfs -o nfsvers=4.1 "$NFS_SERVER:/srv/datos" "$PUNTO"
  echo "\$ findmnt $PUNTO"; findmnt "$PUNTO"
  echo "\$ ls $PUNTO $PUNTO/entrada"; ls "$PUNTO" "$PUNTO/entrada"
  echo "\$ escritura como root en salida/"
  echo "prueba desde $H" > "$PUNTO/salida/.prueba-$H"
  ls -ln "$PUNTO/salida/.prueba-$H"
  cat "$PUNTO/salida/.prueba-$H"
  rm -f "$PUNTO/salida/.prueba-$H"
  echo "\$ umount $PUNTO"
} 2>&1 | tee "$EVID"
umount "$PUNTO"
echo "Montaje NFS correcto (evidencia en $EVID)"

echo "== 4. Firewall (solo si ufw está activo)"
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  RED="${NFS_SERVER%.*}.0/24"
  ufw allow from "$RED" to any port 10250 proto tcp
  ufw allow from "$RED" to any port 8472 proto udp
  ufw allow from 10.42.0.0/16; ufw allow from 10.43.0.0/16
fi

echo "== 5. Agente k3s"
ARGS=(agent)
[ -n "${NODE_IP:-}" ] && ARGS+=(--node-ip "$NODE_IP")
[ -n "${FLANNEL_IFACE:-}" ] && ARGS+=(--flannel-iface "$FLANNEL_IFACE")
if systemctl is-active --quiet k3s-agent; then
  echo "k3s-agent ya está activo"
else
  # K3S_URL y K3S_TOKEN viajan en el entorno del instalador; no se escriben en la terminal
  curl -sfL https://get.k3s.io | K3S_URL="$K3S_URL" K3S_TOKEN="$K3S_TOKEN" INSTALL_K3S_VERSION="${K3S_VERSION:-}" \
    sh -s - "${ARGS[@]}"
fi
systemctl --no-pager --lines=0 status k3s-agent | head -3
echo "Comprueba desde el líder: kubectl get nodes -o wide   (debe aparecer $H en Ready)"
