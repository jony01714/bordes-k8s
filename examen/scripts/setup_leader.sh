#!/usr/bin/env bash
# Prepara el LÍDER: servidor NFS (/srv/datos/{entrada,salida}) + servidor k3s (que TAMBIÉN corre pods) +
# PV/PVC + dataset descargado directamente en el NFS. Al final imprime el IP y el token para los workers.
#
#   sudo SUBRED=192.168.1.0/24 examen/scripts/setup_leader.sh
#
# Variables (todas opcionales):
#   NODE_IP      IP del líder en la red de los nodos (por defecto, la de la ruta por defecto)
#   SUBRED       red de los workers autorizada en /etc/exports (por defecto NODE_IP/24)
#   FLANNEL_IFACE interfaz para VXLAN si la máquina tiene varias (p. ej. eth1)
#   K3S_VERSION  versión de k3s (por defecto, la estable del instalador)
#   SKIP_DATASET=1  no descarga las fotos (se puede correr después: examen/scripts/dataset_nfs.sh)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Córrelo con sudo" >&2; exit 1; }
DUENO="${SUDO_USER:?Córrelo con sudo desde tu usuario normal (no como root directo)}"
DUENO_UID="$(id -u "$DUENO")"; DUENO_GID="$(id -g "$DUENO")"
DUENO_HOME="$(getent passwd "$DUENO" | cut -d: -f6)"
AQUI="$(cd "$(dirname "$0")" && pwd)"
EXAMEN="$(cd "$AQUI/.." && pwd)"

NODE_IP="${NODE_IP:-$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')}"
SUBRED="${SUBRED:-${NODE_IP%.*}.0/24}"
echo "== Líder: $(hostname)  IP=$NODE_IP  red autorizada para NFS=$SUBRED  dueño de los datos=$DUENO ($DUENO_UID:$DUENO_GID)"

echo "== 1. Paquetes"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nfs-kernel-server nfs-common curl unzip gettext-base >/dev/null

echo "== 2. NFS: /srv/datos/{entrada,salida}"
mkdir -p /srv/datos/entrada /srv/datos/salida /srv/datos/descarga
chown -R "$DUENO_UID:$DUENO_GID" /srv/datos
chmod 0775 /srv/datos /srv/datos/entrada /srv/datos/salida
# Los pods corren como root. all_squash + anonuid/anongid convierte cualquier usuario remoto (root incluido)
# en el dueño de /srv/datos: los pods pueden escribir y los archivos no quedan a nombre de root, sin abrir
# no_root_squash. Solo la red de los nodos puede montar.
LINEA="/srv/datos ${SUBRED}(rw,sync,no_subtree_check,all_squash,anonuid=${DUENO_UID},anongid=${DUENO_GID})"
touch /etc/exports
sed -i '\#^/srv/datos[[:space:]]#d' /etc/exports
echo "$LINEA" >> /etc/exports
systemctl enable --now nfs-server >/dev/null
exportfs -ra
exportfs -v | grep /srv/datos

echo "== 3. Firewall (solo si ufw está activo)"
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  ufw allow from "$SUBRED" to any port 6443 proto tcp    # API de Kubernetes
  ufw allow from "$SUBRED" to any port 10250 proto tcp   # kubelet (logs, exec, métricas)
  ufw allow from "$SUBRED" to any port 8472 proto udp    # flannel VXLAN (red de pods entre nodos)
  ufw allow from "$SUBRED" to any port 2049 proto tcp    # NFSv4
  ufw allow from 10.42.0.0/16; ufw allow from 10.43.0.0/16   # red de pods y de servicios de k3s
else
  echo "ufw inactivo o ausente: abre 6443/TCP, 10250/TCP, 8472/UDP y 2049/TCP entre los nodos si hay otro firewall."
fi

echo "== 4. k3s server (sin taint: el líder también ejecuta pods)"
ARGS=(server --node-ip "$NODE_IP" --tls-san "$NODE_IP" --disable traefik --disable servicelb)
[ -n "${FLANNEL_IFACE:-}" ] && ARGS+=(--flannel-iface "$FLANNEL_IFACE")
if ! systemctl is-active --quiet k3s; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${K3S_VERSION:-}" sh -s - "${ARGS[@]}"
fi
for _ in $(seq 1 60); do
  k3s kubectl get node "$(hostname)" 2>/dev/null | grep -q ' Ready' && break
  sleep 5
done
k3s kubectl get nodes -o wide
# kubeconfig para el usuario normal (no se cambia el modo del archivo de k3s)
install -d -o "$DUENO" -g "$DUENO_GID" -m 0700 "$DUENO_HOME/.kube"
install -o "$DUENO" -g "$DUENO_GID" -m 0600 /etc/rancher/k3s/k3s.yaml "$DUENO_HOME/.kube/config"

echo "== 5. PV (NFS, ReadWriteMany) + PVC"
# shellcheck disable=SC2016  # lista literal de variables para envsubst
NFS_SERVER="$NODE_IP" envsubst '${NFS_SERVER}' < "$EXAMEN/k8s/pv-nfs.yaml" | k3s kubectl apply -f -
k3s kubectl apply -f "$EXAMEN/k8s/pvc.yaml"
for _ in $(seq 1 30); do
  [ "$(k3s kubectl get pvc bordes-datos -o jsonpath='{.status.phase}')" = "Bound" ] && break
  sleep 2
done
k3s kubectl get pv,pvc

if [ "${SKIP_DATASET:-0}" != "1" ]; then
  echo "== 6. Dataset directamente en el NFS (como $DUENO)"
  sudo -u "$DUENO" DATOS=/srv/datos "$AQUI/dataset_nfs.sh"
fi

cat <<EOF

== Listo. En CADA worker (con el repo clonado), copia el token de abajo sin pegarlo en archivos versionados:
  sudo K3S_URL=https://${NODE_IP}:6443 K3S_TOKEN=<token> NFS_SERVER=${NODE_IP} examen/scripts/setup_worker.sh

IP del líder: ${NODE_IP}
Token (secreto, no lo subas al repositorio):
$(cat /var/lib/rancher/k3s/server/node-token)
EOF
