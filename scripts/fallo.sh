#!/usr/bin/env bash
# Fase 3: provoca un fallo en el índice 3 (exit 1 en el primer intento) y documenta backoffLimitPerIndex.
# Toda la salida queda también en resultados/fallo.txt.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p resultados
exec > >(tee resultados/fallo.txt) 2>&1
export TOTAL=16 SAVE_EDGES=0 KEEP_JOB=1 FAIL_INDEX=3
RUN_ID=bordes-fallo scripts/ejecutar-job.sh bloques 4 1
echo
echo "== pods del Job (el índice 3 aparece con un intento en Error y otro en Completed) =="
cat datos/salida/bordes-fallo/pods.txt
echo
echo "== estado del Job =="
kubectl get job bordes-fallo -o jsonpath='backoffLimitPerIndex={.spec.backoffLimitPerIndex} completedIndexes={.status.completedIndexes} failedIndexes={.status.failedIndexes} succeeded={.status.succeeded} failed={.status.failed}{"\n"}'
echo "== logs del intento fallido y del reintento del índice 3 =="
kubectl logs -l job-name=bordes-fallo --tail=3 --prefix 2>/dev/null | grep -E "FALLO INYECTADO|reintento" || true
echo
echo "== kubectl describe job bordes-fallo (reintento por índice) =="
kubectl describe job bordes-fallo
echo
python3 app/merge.py datos/salida/bordes-fallo | tail -n 20
