#!/usr/bin/env bash
# Defensa en vivo: se drena un worker A MITAD del Job y el Job debe terminar igual.
#
#   examen/scripts/fault_demo.sh <worker>            # el script drena <worker> cuando tiene pods del Job corriendo
#   MANUAL=1 examen/scripts/fault_demo.sh <worker>   # lanza el Job y espera; el profesor drena a mano con
#                                                    #   kubectl drain <worker> --ignore-daemonsets --delete-emptydir-data
# Por qué funciona (ver README): los pods desalojados reciben la condición DisruptionTarget; podFailurePolicy la
# ignora (no cuenta para backoffLimitPerIndex) y el índice se vuelve a crear en otro nodo. topologySpread con
# nodeTaintsPolicy: Honor deja de contar el nodo acordonado. Cada índice escribe sus partes al terminar, así que
# un índice interrumpido no deja resultados a medias: su reemplazo lo procesa completo.
# Variables: P (6), TOTAL (16), STRATEGY (tamano), INPUT_DIR (400 fotos), LIMIT (400), UNCORDON=0 para no
# devolver el nodo al final. Salida: examen/resultados/fault_demo.txt
set -euo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl
NODO="${1:?worker a drenar}"
export RUN_ID=bordes-drain TOTAL="${TOTAL:-16}" P="${P:-6}" STRATEGY="${STRATEGY:-tamano}"
export INPUT_DIR="${INPUT_DIR:-$INPUT_DIR_400}" LIMIT="${LIMIT:-400}" SAVE_EDGES=0 KEEP_JOB=1
mkdir -p "$RESULTADOS"
exec > >(tee "$RESULTADOS/fault_demo.txt") 2>&1
kubectl get node "$NODO" >/dev/null
if kubectl get node "$NODO" -o jsonpath='{.metadata.labels}' | grep -q 'node-role.kubernetes.io/control-plane'; then
  echo "$NODO es el líder: drena un worker" >&2; exit 1
fi
[ "${UNCORDON:-1}" = "1" ] && trap 'echo; echo "\$ kubectl uncordon $NODO"; kubectl uncordon "$NODO"' EXIT

echo "# $(date -Is) Job $RUN_ID: $TOTAL tareas, p=$P, $LIMIT fotos, estrategia $STRATEGY; nodo a drenar: $NODO"
kubectl get nodes
"$EXAMEN/scripts/run_job.sh" "$STRATEGY" "$P" 1 > "$RESULTADOS/.fault_run.out" 2>&1 &
RUNNER=$!

echo "== Esperando pods del Job en Running sobre $NODO..."
for _ in $(seq 1 300); do
  n=$(kubectl get pods -l "batch.kubernetes.io/job-name=$RUN_ID" --field-selector "spec.nodeName=$NODO,status.phase=Running" \
        -o name 2>/dev/null | wc -l)
  [ "$n" -ge 1 ] && break
  sleep 1
done
echo; echo "\$ kubectl get pods -o wide   (ANTES del drain)"
kubectl get pods -o wide -l "batch.kubernetes.io/job-name=$RUN_ID"

if [ "${MANUAL:-0}" = "1" ]; then
  echo; echo ">>> Ahora: kubectl drain $NODO --ignore-daemonsets --delete-emptydir-data"
  until kubectl get node "$NODO" -o jsonpath='{.spec.unschedulable}' | grep -q true; do sleep 1; done
  echo ">>> $(date -Is) $NODO acordonado"
else
  sleep "${ESPERA_DRAIN:-10}"   # que los pods lleven un rato trabajando
  echo; echo "\$ $(date -Is) kubectl drain $NODO --ignore-daemonsets --delete-emptydir-data"
  kubectl drain "$NODO" --ignore-daemonsets --delete-emptydir-data --timeout=180s
fi

echo; echo "\$ kubectl get pods -o wide   (DESPUÉS del drain)"
sleep 5
kubectl get pods -o wide -l "batch.kubernetes.io/job-name=$RUN_ID"

echo; echo "== Esperando a que el Job termine..."
estado=0; wait "$RUNNER" || estado=$?
cat "$RESULTADOS/.fault_run.out"; rm -f "$RESULTADOS/.fault_run.out"

echo; echo "\$ kubectl get job $RUN_ID"; kubectl get job "$RUN_ID"
echo; echo "== Estado: completados, fallidos y por qué"
kubectl get job "$RUN_ID" -o jsonpath='succeeded={.status.succeeded} failed={.status.failed} completedIndexes={.status.completedIndexes} failedIndexes={.status.failedIndexes}{"\n"}conditions={range .status.conditions[*]}{.type}={.status} {end}{"\n"}'
echo; echo "== Pods de cada índice (los desalojados muestran DisruptionTarget y NO cuentan como fallo del índice)"
printf '%-28s %-7s %-20s %-10s %s\n' POD INDICE NODO FASE DISRUPCION
kubectl get pods -l "batch.kubernetes.io/job-name=$RUN_ID" --no-headers \
  -o custom-columns='POD:.metadata.name,INDICE:.metadata.labels.batch\.kubernetes\.io/job-completion-index,NODO:.spec.nodeName,FASE:.status.phase,DISRUPCION:.status.conditions[?(@.type=="DisruptionTarget")].reason' \
  | sort -k2,2n | awk '{printf "%-28s %-7s %-20s %-10s %s\n", $1, $2, $3, $4, $5}'
echo; echo "== Eventos de desalojo"
kubectl get events --field-selector reason=Evicted -o custom-columns='HORA:.lastTimestamp,OBJETO:.involvedObject.name,MENSAJE:.message' 2>/dev/null \
  | grep -E "HORA|$RUN_ID" || true
echo; echo "\$ kubectl describe job $RUN_ID"; kubectl describe job "$RUN_ID"
[ "$estado" -eq 0 ] && echo "RESULTADO: el Job terminó Complete pese al drain de $NODO." \
                    || echo "RESULTADO: el Job NO terminó bien (código $estado)."
exit "$estado"
