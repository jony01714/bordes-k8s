#!/usr/bin/env bash
# Ejecuta UN Job indexado y mide T(p) = completionTime - startTime.
# Uso: scripts/ejecutar-job.sh <estrategia: bloques|ciclica|tamano> <p> <rep>
# Variables opcionales: TOTAL (16), LIMIT, INPUT_DIR (de config.env), SAVE_EDGES (0), FAIL_INDEX ("")
# Imprime una línea final: RESULTADO,<estrategia>,<p>,<rep>,<T_s>
set -euo pipefail
cd "$(dirname "$0")/.."

ESTRATEGIA="${1:?estrategia}"; P="${2:?p}"; REP="${3:?rep}"
# Las variables pasadas por quien llama (p. ej. LIMIT=0 de fase2.sh) tienen prioridad sobre config.env
_LIMIT_CALLER="${LIMIT-}"; _INPUT_CALLER="${INPUT_DIR-}"
[ -f config.env ] && set -a && . ./config.env && set +a
[ -n "$_LIMIT_CALLER" ] && LIMIT="$_LIMIT_CALLER"
[ -n "$_INPUT_CALLER" ] && INPUT_DIR="$_INPUT_CALLER"
export STRATEGY="$ESTRATEGIA" P TOTAL="${TOTAL:-16}" LIMIT="${LIMIT:-0}"
export INPUT_DIR="${INPUT_DIR:-/data/entrada}" SAVE_EDGES="${SAVE_EDGES:-0}" FAIL_INDEX="${FAIL_INDEX:-}"
export RUN_ID="${RUN_ID:-bordes-${ESTRATEGIA}-p${P}-r${REP}}"
export HOST_UID="$(id -u)" HOST_GID="$(id -g)"   # los pods escriben en datos/salida como este usuario
TIMEOUT="${TIMEOUT:-3600}"

kubectl delete job "$RUN_ID" --ignore-not-found --wait=true >/dev/null
rm -rf "datos/salida/$RUN_ID" "datos/salida/.fallos/$RUN_ID"-* 2>/dev/null || true

envsubst '${RUN_ID} ${TOTAL} ${P} ${STRATEGY} ${INPUT_DIR} ${LIMIT} ${SAVE_EDGES} ${FAIL_INDEX} ${HOST_UID} ${HOST_GID}' \
  < k8s/job.yaml.tpl | kubectl apply -f - >/dev/null

# Espera a que el Job termine (Complete) o falle (Failed)
inicio=$(date +%s)
while true; do
  c=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.conditions[?(@.status=="True")].type}' 2>/dev/null || true)
  case "$c" in
    *Complete*) break ;;
    *Failed*) echo "El Job $RUN_ID terminó en Failed" >&2; break ;;
  esac
  [ $(( $(date +%s) - inicio )) -gt "$TIMEOUT" ] && { echo "Timeout esperando $RUN_ID" >&2; exit 1; }
  sleep 2
done

mkdir -p "datos/salida/$RUN_ID"
kubectl get pods -l job-name="$RUN_ID" -o wide > "datos/salida/$RUN_ID/pods.txt"
kubectl get job "$RUN_ID" -o yaml > "datos/salida/$RUN_ID/job-status.yaml"

S=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.startTime}')
E=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.completionTime}')
if [ -z "$E" ]; then E=$(kubectl get job "$RUN_ID" -o jsonpath='{.status.conditions[?(@.type=="Failed")].lastTransitionTime}'); fi
T=$(( $(date -d "$E" +%s) - $(date -d "$S" +%s) ))
echo "RESULTADO,${ESTRATEGIA},${P},${REP},${T}"

[ "${KEEP_JOB:-0}" = "1" ] || kubectl delete job "$RUN_ID" --wait=false >/dev/null
