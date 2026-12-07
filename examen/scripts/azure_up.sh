#!/usr/bin/env bash
# RUTA B (opcional): crea las 3 VMs del examen en Azure dentro de UN SOLO grupo de recursos, para que
# `examen/scripts/azure_down.sh --ruta-b` lo borre todo con un único `az group delete`.
#
#   az login
#   examen/scripts/azure_up.sh --ruta-b
#
# Variables: AZ_RG (rg-bordes-examen), AZ_LOCATION (eastus), AZ_SIZE (Standard_D2s_v5: 2 vCPU / 8 GiB, CPU no
#   "burstable" para que las mediciones no dependan de créditos), N_WORKERS (2), ARM_WORKER=1 hace que el último
#   worker sea arm64 (Standard_D2ps_v5) para probar la imagen multi-arquitectura, MI_IP (IP desde la que se
#   permite SSH; por defecto se consulta api.ipify.org), ADMIN (azureuser).
# Registro (sin secretos): examen/resultados/azure/azure_log.txt  y  azure_inicio.env (hora de inicio y tamaños).
set -euo pipefail
[ "${1:-}" = "--ruta-b" ] || { echo "Ruta B deshabilitada: pasa --ruta-b para crear recursos en Azure (con costo)." >&2; exit 1; }
command -v az >/dev/null || { echo "Falta Azure CLI (az)" >&2; exit 1; }
EXAMEN="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$EXAMEN/resultados/azure"
mkdir -p "$OUT"

RG="${AZ_RG:-rg-bordes-examen}"
LOC="${AZ_LOCATION:-eastus}"
SIZE="${AZ_SIZE:-Standard_D2s_v5}"
SIZE_ARM="${AZ_SIZE_ARM:-Standard_D2ps_v5}"
N_WORKERS="${N_WORKERS:-2}"
ADMIN="${ADMIN:-azureuser}"
IMG_X64="Canonical:ubuntu-24_04-lts:server:latest"
IMG_ARM="Canonical:ubuntu-24_04-lts:server-arm64:latest"
MI_IP="${MI_IP:-$(curl -fsS https://api.ipify.org)}"
SUBRED="10.0.1.0/24"

if [ "$(az group exists -n "$RG")" = "true" ]; then
  echo "El grupo $RG ya existe: bórralo con azure_down.sh o usa otro AZ_RG." >&2; exit 1
fi
exec > >(tee -a "$OUT/azure_log.txt") 2>&1
INICIO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "# $INICIO azure_up: grupo=$RG región=$LOC tamaño=$SIZE workers=$N_WORKERS arm=${ARM_WORKER:-0} suscripción=$(az account show --query name -o tsv)"

az group create -n "$RG" -l "$LOC" --tags proyecto=bordes-examen -o none
az network vnet create -g "$RG" -n vnet-bordes --address-prefixes 10.0.0.0/16 --subnet-name nodos --subnet-prefixes "$SUBRED" -o none
az network nsg create -g "$RG" -n nsg-bordes -o none
# Solo SSH desde tu IP. El tráfico entre VMs de la VNet (6443, 10250, 8472/UDP, 2049) ya lo permite la regla
# por defecto AllowVnetInBound; no se publica el API de Kubernetes a Internet.
az network nsg rule create -g "$RG" --nsg-name nsg-bordes -n ssh-mi-ip --priority 100 --access Allow --protocol Tcp \
  --direction Inbound --source-address-prefixes "$MI_IP/32" --destination-port-ranges 22 -o none
az network vnet subnet update -g "$RG" --vnet-name vnet-bordes -n nodos --network-security-group nsg-bordes -o none

crear_vm() {   # crear_vm <nombre> <tamaño> <imagen>
  az vm create -g "$RG" -n "$1" --computer-name "$1" --size "$2" --image "$3" \
    --vnet-name vnet-bordes --subnet nodos --nsg "" --public-ip-sku Standard \
    --admin-username "$ADMIN" --generate-ssh-keys --os-disk-size-gb 64 -o none
  echo "VM $1: $2 ($3)"
}
TAMANOS=("bordes-lider=$SIZE")
crear_vm bordes-lider "$SIZE" "$IMG_X64"
for i in $(seq 1 "$N_WORKERS"); do
  if [ "${ARM_WORKER:-0}" = "1" ] && [ "$i" -eq "$N_WORKERS" ]; then
    crear_vm "bordes-worker-$i" "$SIZE_ARM" "$IMG_ARM"; TAMANOS+=("bordes-worker-$i=$SIZE_ARM")
  else
    crear_vm "bordes-worker-$i" "$SIZE" "$IMG_X64"; TAMANOS+=("bordes-worker-$i=$SIZE")
  fi
done

cat > "$OUT/azure_inicio.env" <<EOF
AZ_RG=$RG
AZ_LOCATION=$LOC
INICIO=$INICIO
TAMANOS="${TAMANOS[*]}"
EOF
echo; az vm list-ip-addresses -g "$RG" \
  --query "[].{vm:virtualMachine.name, privada:virtualMachine.network.privateIpAddresses[0], publica:virtualMachine.network.publicIpAddresses[0].ipAddress}" -o table
LIDER_PRIV=$(az vm list-ip-addresses -g "$RG" -n bordes-lider --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv)
cat <<EOF

Siguiente (IPs públicas arriba; las claves SSH quedan en ~/.ssh, fuera del repositorio):
  ssh $ADMIN@<ip_publica_lider>
    git clone https://github.com/jony01714/bordes-k8s && cd bordes-k8s
    sudo SUBRED=$SUBRED NODE_IP=$LIDER_PRIV examen/scripts/setup_leader.sh
  ssh $ADMIN@<ip_publica_worker>   (en cada worker)
    git clone https://github.com/jony01714/bordes-k8s && cd bordes-k8s
    sudo K3S_URL=https://$LIDER_PRIV:6443 K3S_TOKEN=<token> examen/scripts/setup_worker.sh
Al terminar:  examen/scripts/azure_down.sh --ruta-b
EOF
