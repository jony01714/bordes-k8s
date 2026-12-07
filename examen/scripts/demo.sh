#!/usr/bin/env bash
# Corrida de demostración del examen (valores en examen/k8s/demo.env): 8 tareas, parallelism 4, 400 fotos,
# guardando las imágenes de bordes en el NFS. Se corre EN EL LÍDER (lee $DATOS/salida para el mosaico).
# Deja en examen/resultados/demo/: pods_wide.txt, job.txt, resultados.csv, summary.json, mosaico.png, demo.txt
set -euo pipefail
. "$(dirname "$0")/comun.sh"
set -a; . "$EXAMEN/k8s/demo.env"; set +a
PY="${PYTHON:-python3}"
OUT="$RESULTADOS/demo"
mkdir -p "$OUT"
exec > >(tee "$OUT/demo.txt") 2>&1

echo "== Demo: $RUN_ID  completions=$TOTAL  parallelism=$P  estrategia=$STRATEGY  fotos=$LIMIT  ($INPUT_DIR)"
kubectl get pods -o wide -w -l "batch.kubernetes.io/job-name=$RUN_ID" &
VIGIA=$!
trap 'kill "$VIGIA" 2>/dev/null || true' EXIT
KEEP_JOB=1 "$EXAMEN/scripts/run_job.sh" "$STRATEGY" "$P" 1
kill "$VIGIA" 2>/dev/null || true

echo; echo "\$ kubectl get job $RUN_ID"; kubectl get job "$RUN_ID" | tee "$OUT/job.txt"
echo; echo "\$ kubectl get pods -o wide"; kubectl get pods -o wide -l "batch.kubernetes.io/job-name=$RUN_ID" | tee "$OUT/pods_wide.txt"
echo
"$PY" "$EXAMEN/../app/merge.py" "$DATOS/salida/$RUN_ID"
cp "$DATOS/salida/$RUN_ID"/{resultados.csv,summary.json,mosaico.png} "$OUT/"
echo "Bordes guardados en el NFS: $(find "$DATOS/salida/$RUN_ID/bordes" -name '*.png' | wc -l) imágenes"
"$EXAMEN/scripts/check_cluster.sh" "$RUN_ID" || true
