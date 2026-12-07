#!/usr/bin/env bash
# Fase 1: simula 4 índices en la terminal (sin Kubernetes) y une los resultados.
set -euo pipefail
cd "$(dirname "$0")/.."
ESTRATEGIA="${1:-bloques}"
RUN="local-${ESTRATEGIA}"
rm -rf "datos/salida/$RUN"
for i in 0 1 2 3; do
  JOB_COMPLETION_INDEX=$i python3 app/worker.py --total 4 --estrategia "$ESTRATEGIA" \
    --entrada "${INPUT_DIR_LOCAL:-datos/entrada}" --salida datos/salida --run-id "$RUN" \
    --limite "${LIMIT:-0}" --guardar-bordes
done
python3 app/merge.py "datos/salida/$RUN"
