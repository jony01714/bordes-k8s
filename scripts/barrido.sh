#!/usr/bin/env bash
# Fase 3: 3 estrategias x 4 niveles de paralelismo x 3 repeticiones = 36 ejecuciones, siempre con 16 tareas.
# Escribe resultados/tiempos.csv (estrategia,p,rep,T_s). Se puede interrumpir y reanudar.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p resultados
CSV=resultados/tiempos.csv
[ -f "$CSV" ] || echo "estrategia,p,rep,T_s" > "$CSV"

ESTRATEGIAS=(bloques ciclica tamano)
NIVELES=(1 2 4 8)
REPS=3

# Calentamiento (no se registra): descarta efectos de primera ejecución (caché de disco, etc.)
if [ ! -f resultados/.warmup ]; then
  echo "== calentamiento =="
  RUN_ID=bordes-warmup scripts/ejecutar-job.sh bloques 4 0 >/dev/null
  touch resultados/.warmup
fi

for rep in $(seq 1 $REPS); do
  for e in "${ESTRATEGIAS[@]}"; do
    for p in "${NIVELES[@]}"; do
      if grep -q "^${e},${p},${rep}," "$CSV"; then continue; fi
      echo "== ${e} p=${p} rep=${rep} =="
      linea=$(TOTAL=16 SAVE_EDGES=0 scripts/ejecutar-job.sh "$e" "$p" "$rep" | grep '^RESULTADO,')
      echo "${linea#RESULTADO,}" >> "$CSV"
      echo "   ${linea#RESULTADO,}"
    done
  done
done
echo "Listo: $(($(wc -l < "$CSV") - 1)) ejecuciones en $CSV"
python3 scripts/analyze.py "$CSV"
