#!/usr/bin/env bash
# Barrido del examen en el clúster k3s, con la misma lógica que scripts/barrido.sh (kind):
# estrategias bloques (block) y tamano (lpt), 16 tareas, 3 repeticiones, p = 1, 2, 4, 8 y, si el clúster
# tiene más núcleos, también el total de núcleos (tope 16 = número de tareas). Se puede interrumpir y reanudar.
#
# Salida: examen/resultados/tiempos-cluster.csv
#   estrategia,p,rep,T_s            <- mismas columnas que resultados/tiempos.csv
#   ,fotos,inicio_utc,fin_utc,nodos <- extra: ventana del Job y reparto pod->nodo ("nodoA:6;nodoB:5;nodoC:5")
#
# Variables: NIVELES ("1 2 4 8 ..." para fijarlos a mano), REPS (3), INPUT_DIR / LIMIT / FOTOS (por defecto
#   las mismas 100 fotos de validación del barrido en kind, para comparar T(p) directamente), MONITOR=0 para
#   no muestrear los nodos.
set -euo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl envsubst
mkdir -p "$RESULTADOS"
CSV="$RESULTADOS/tiempos-cluster.csv"
[ -f "$CSV" ] || echo "estrategia,p,rep,T_s,fotos,inicio_utc,fin_utc,nodos" > "$CSV"

export INPUT_DIR="${INPUT_DIR:-$INPUT_DIR_KIND}" LIMIT="${LIMIT:-0}" TOTAL=16 SAVE_EDGES=0
FOTOS="${FOTOS:-100}"     # fotos que procesa cada Job (100 = DIV2K_valid_HR completo, como en kind)
ESTRATEGIAS=(bloques tamano)
REPS="${REPS:-3}"

# Núcleos del clúster = suma de la CPU asignable de los nodos Ready
NUCLEOS=0
for n in $(nodos_ready); do
  c=$(kubectl get node "$n" -o jsonpath='{.status.allocatable.cpu}')
  case "$c" in *m) c=$(( ${c%m} / 1000 )) ;; esac
  NUCLEOS=$(( NUCLEOS + c ))
done
if [ -z "${NIVELES:-}" ]; then
  NIVELES="1 2 4 8"
  TOPE=$(( NUCLEOS < TOTAL ? NUCLEOS : TOTAL ))
  [ "$TOPE" -gt 8 ] && NIVELES="$NIVELES $TOPE"
fi
echo "== Nodos Ready: $(nodos_ready | tr '\n' ' ')| núcleos: $NUCLEOS | p: $NIVELES | $FOTOS fotos de $INPUT_DIR"
{
  echo "# $(date -Is) barrido: p = $NIVELES, reps = $REPS, fotos = $FOTOS ($INPUT_DIR), cpu request/limit = $CPU_REQUEST/$CPU_LIMIT"
  kubectl get nodes -o custom-columns='NODO:.metadata.name,ARCH:.status.nodeInfo.architecture,CPU:.status.capacity.cpu,MEM:.status.capacity.memory,SO:.status.nodeInfo.osImage,KERNEL:.status.nodeInfo.kernelVersion,KUBELET:.status.nodeInfo.kubeletVersion'
} > "$RESULTADOS/entorno-cluster.txt"

if [ "${MONITOR:-1}" = "1" ]; then
  "$EXAMEN/scripts/monitor.sh" start
  trap '"$EXAMEN/scripts/monitor.sh" stop "barrido-$(date +%Y%m%d-%H%M%S)"' EXIT
fi

# Calentamiento (no se registra): baja la imagen a los nodos y llena la caché de página del NFS.
# Con topologySpread y p = número de nodos, cada nodo recibe al menos un pod.
if [ ! -f "$RESULTADOS/.warmup-cluster" ]; then
  echo "== calentamiento =="
  RUN_ID=bordes-warmup "$EXAMEN/scripts/run_job.sh" bloques "$(nodos_ready | wc -l)" 0 >/dev/null
  touch "$RESULTADOS/.warmup-cluster"
fi

for rep in $(seq 1 "$REPS"); do
  for e in "${ESTRATEGIAS[@]}"; do
    for p in $NIVELES; do
      if grep -q "^${e},${p},${rep}," "$CSV"; then continue; fi
      echo "== ${e} p=${p} rep=${rep} =="
      linea=$("$EXAMEN/scripts/run_job.sh" "$e" "$p" "$rep" | grep '^RESULTADO,')
      IFS=, read -r _ est pp rr T S E DIST <<< "$linea"
      echo "${est},${pp},${rr},${T},${FOTOS},${S},${E},${DIST}" >> "$CSV"
      echo "   T=${T}s  nodos=${DIST}"
    done
  done
done
echo "Listo: $(($(wc -l < "$CSV") - 1)) ejecuciones en $CSV"
