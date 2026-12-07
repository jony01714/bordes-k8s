#!/usr/bin/env bash
# Ejecuta UN Job indexado en el clúster k3s (examen/k8s/job.yaml) y mide T = completionTime - startTime.
# Uso: examen/scripts/run_job.sh <bloques|tamano> <p> <rep>
# Variables: TOTAL (16), LIMIT (0 = todas), INPUT_DIR (las 100 fotos de kind), SAVE_EDGES (0), RUN_ID,
#            IMAGE, CPU_REQUEST, CPU_LIMIT, KEEP_JOB=1 (no borra el Job), TIMEOUT (s, 3600).
# Guarda pods.txt y job-status.yaml en examen/resultados/corridas/<RUN_ID>/.
# Última línea: RESULTADO,<estrategia>,<p>,<rep>,<T_s>,<inicio_utc>,<fin_utc>,<distribución por nodo>
set -euo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl envsubst

STRATEGY="${1:?estrategia (bloques|tamano)}"; P="${2:?p}"; REP="${3:?rep}"
case "$STRATEGY" in bloques|tamano) ;; *) echo "Estrategia no usada en el examen: $STRATEGY" >&2; exit 1 ;; esac
export STRATEGY P TOTAL="${TOTAL:-16}" LIMIT="${LIMIT:-0}" SAVE_EDGES="${SAVE_EDGES:-0}"
export INPUT_DIR="${INPUT_DIR:-$INPUT_DIR_KIND}"
export RUN_ID="${RUN_ID:-bordes-${STRATEGY}-p${P}-r${REP}}"
TIMEOUT="${TIMEOUT:-3600}"
CORRIDA="$RESULTADOS/corridas/$RUN_ID"
mkdir -p "$CORRIDA"

kubectl delete job "$RUN_ID" --ignore-not-found --wait=true >/dev/null
# Salidas previas con el mismo RUN_ID (solo si este equipo ve el NFS, es decir, si corre en el líder)
if [ -d "$DATOS/salida" ]; then rm -rf "${DATOS:?}/salida/$RUN_ID"; fi

# shellcheck disable=SC2016  # lista literal de variables para envsubst
envsubst '${RUN_ID} ${TOTAL} ${P} ${STRATEGY} ${INPUT_DIR} ${LIMIT} ${SAVE_EDGES} ${IMAGE} ${CPU_REQUEST} ${CPU_LIMIT}' \
  < "$EXAMEN/k8s/job.yaml" | kubectl apply -f - >/dev/null

inicio=$(date +%s)
estado=""
while true; do
  c=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.conditions[?(@.status=="True")].type}' 2>/dev/null || true)
  case "$c" in
    *Complete*) estado=Complete; break ;;
    *Failed*) estado=Failed; echo "El Job $RUN_ID terminó en Failed" >&2; break ;;
  esac
  [ $(( $(date +%s) - inicio )) -gt "$TIMEOUT" ] && { echo "Timeout esperando $RUN_ID" >&2; exit 1; }
  sleep 2
done

kubectl get pods -l "batch.kubernetes.io/job-name=$RUN_ID" -o wide > "$CORRIDA/pods.txt"
kubectl get job "$RUN_ID" -o yaml > "$CORRIDA/job-status.yaml"

S=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.startTime}')
E=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.completionTime}')
[ -z "$E" ] && E=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.conditions[?(@.type=="Failed")].lastTransitionTime}')
T=$(( $(date -d "$E" +%s) - $(date -d "$S" +%s) ))
DIST=$(distribucion_nodos "$RUN_ID")
echo "$DIST" > "$CORRIDA/nodos.txt"

[ "${KEEP_JOB:-0}" = "1" ] || kubectl delete job "$RUN_ID" --wait=false >/dev/null
[ "$estado" = "Complete" ] || exit 1
echo "RESULTADO,${STRATEGY},${P},${REP},${T},${S},${E},${DIST}"
