#!/usr/bin/env bash
# Demostración: un Job indexado (16 tareas, 4 en paralelo) con la estrategia de menor T promedio en p = 4
# según resultados/tabla.csv (o la que se pase como argumento), guardando las imágenes de bordes.
# Muestra el Job y los pods repartidos en los workers, une las partes y deja:
#   resultados/pods_wide.txt  (kubectl get pods -o wide al terminar)
#   resultados/mosaico.png    (mosaico de bordes)
# Uso: scripts/demo.sh [bloques|ciclica|tamano]
set -euo pipefail
cd "$(dirname "$0")/.."

if [ $# -ge 1 ]; then
  ESTRATEGIA="$1"
else
  [ -f resultados/tabla.csv ] || { echo "Falta resultados/tabla.csv: corre scripts/barrido.sh o pasa la estrategia" >&2; exit 1; }
  ESTRATEGIA=$(python3 - <<'EOF'
import csv
filas = [r for r in csv.DictReader(open("resultados/tabla.csv")) if r["p"] == "4"]
print(min(filas, key=lambda r: float(r["T_promedio_s"]))["estrategia"])
EOF
)
fi
echo "== Estrategia de la demostración: ${ESTRATEGIA} (p = 4, 16 tareas, con imágenes de bordes) =="

export RUN_ID=bordes-demo TOTAL=16 LIMIT=0 SAVE_EDGES=1 KEEP_JOB=1

# Observa los pods mientras corre el Job (se detiene al terminar)
kubectl get pods -o wide -w -l job-name="$RUN_ID" &
VIGIA=$!
trap 'kill "$VIGIA" 2>/dev/null || true' EXIT

scripts/ejecutar-job.sh "$ESTRATEGIA" 4 1

kill "$VIGIA" 2>/dev/null || true
echo
echo "== kubectl get job ${RUN_ID} =="
kubectl get job "$RUN_ID"
echo
echo "== kubectl get pods -o wide (nodo de cada índice) =="
kubectl get pods -o wide -l job-name="$RUN_ID" | tee resultados/pods_wide.txt
echo
python3 app/merge.py "datos/salida/$RUN_ID"
cp "datos/salida/$RUN_ID/mosaico.png" resultados/mosaico.png
echo "Mosaico: resultados/mosaico.png · Pods: resultados/pods_wide.txt"
