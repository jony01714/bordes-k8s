#!/usr/bin/env bash
# Fase 2: 8 tareas, 4 en paralelo, todas las fotos del dataset (LIMIT=0), guardando las imágenes de bordes;
# evidencia de nodos (get pods -o wide) y mosaico, copiadas a resultados/fase2/.
set -euo pipefail
cd "$(dirname "$0")/.."
export TOTAL=8 LIMIT=0 SAVE_EDGES=1 KEEP_JOB=1
RUN_ID=bordes-fase2 scripts/ejecutar-job.sh bloques 4 1
echo
echo "== kubectl get pods -o wide (en qué nodo corrió cada índice) =="
cat datos/salida/bordes-fase2/pods.txt
python3 app/merge.py datos/salida/bordes-fase2
mkdir -p resultados/fase2
cp datos/salida/bordes-fase2/{pods.txt,mosaico.png,summary.json} resultados/fase2/
echo "Mosaico: resultados/fase2/mosaico.png"
