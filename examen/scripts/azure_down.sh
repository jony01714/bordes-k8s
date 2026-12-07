#!/usr/bin/env bash
# RUTA B (opcional): borra TODO lo creado por azure_up.sh con un solo `az group delete`, registra horas usadas y
# costo aproximado, y guarda la evidencia de limpieza en examen/resultados/azure/cleanup_evidence.txt.
#
#   examen/scripts/azure_down.sh --ruta-b
#
# Costo aproximado = horas × Σ precio por hora de cada VM (Linux, pago por uso). Los precios por defecto son
# de referencia: compruébalos en https://azure.microsoft.com/pricing/details/virtual-machines/linux/ para tu
# región y ajústalos con PRECIO_<Tamaño>=USD/h (p. ej. PRECIO_Standard_D2s_v5=0.096). Discos e IPs públicas
# suman centavos en unas horas y no se incluyen.
set -euo pipefail
[ "${1:-}" = "--ruta-b" ] || { echo "Ruta B deshabilitada: pasa --ruta-b." >&2; exit 1; }
command -v az >/dev/null || { echo "Falta Azure CLI (az)" >&2; exit 1; }
EXAMEN="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$EXAMEN/resultados/azure"
[ -f "$OUT/azure_inicio.env" ] || { echo "No existe $OUT/azure_inicio.env (¿se corrió azure_up.sh?)" >&2; exit 1; }
# shellcheck disable=SC1091
. "$OUT/azure_inicio.env"
RG="${AZ_RG:?}"

declare -A PRECIO=([Standard_B2s]=0.0416 [Standard_D2s_v5]=0.096 [Standard_D4s_v5]=0.192 [Standard_D2ps_v5]=0.077)
exec > >(tee -a "$OUT/azure_log.txt") 2>&1
FIN="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
HORAS=$(awk -v a="$(date -d "$INICIO" +%s)" -v b="$(date -d "$FIN" +%s)" 'BEGIN{printf "%.2f", (b-a)/3600}')
echo "# $FIN azure_down: grupo=$RG inicio=$INICIO fin=$FIN horas=$HORAS"
TOTAL_H=0
for par in $TAMANOS; do
  vm="${par%%=*}"; tam="${par#*=}"
  var="PRECIO_${tam}"; p="${!var:-${PRECIO[$tam]:-0}}"
  echo "  $vm  $tam  ${p} USD/h (referencia)"
  TOTAL_H=$(awk -v t="$TOTAL_H" -v p="$p" 'BEGIN{print t+p}')
done
COSTO=$(awk -v h="$HORAS" -v t="$TOTAL_H" 'BEGIN{printf "%.2f", h*t}')
echo "  costo aproximado de cómputo: $HORAS h × $TOTAL_H USD/h = $COSTO USD"
echo "costo_aprox,$INICIO,$FIN,$HORAS,$TOTAL_H,$COSTO" >> "$OUT/costo.csv"

echo "== Borrando el grupo $RG (todas las VMs, discos, IPs, VNet y NSG)"
az group delete -n "$RG" --yes
{
  echo "# Evidencia de limpieza $(date -Is)"
  echo "\$ az group exists -n $RG"; az group exists -n "$RG"
  echo "\$ az resource list --tag proyecto=bordes-examen -o table"; az resource list --tag proyecto=bordes-examen -o table
  echo "\$ az vm list --query \"[?resourceGroup=='${RG^^}']\" -o table"; az vm list --query "[?resourceGroup=='${RG^^}']" -o table
  echo "\$ az group list --query \"[?name=='$RG']\" -o table"; az group list --query "[?name=='$RG']" -o table
} | tee "$OUT/cleanup_evidence.txt"
if [ "$(az group exists -n "$RG")" = "false" ]; then
  echo "Grupo $RG eliminado: no queda nada facturando."
else
  echo "ATENCIÓN: el grupo $RG sigue existiendo" >&2; exit 1
fi
