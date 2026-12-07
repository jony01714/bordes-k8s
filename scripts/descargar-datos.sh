#!/usr/bin/env bash
# Descarga y descomprime el dataset asignado y escribe datos/dataset.env.
# Uso: scripts/descargar-datos.sh <dataset>     (dataset soportado: div2k -> DIV2K validation, 100 fotos)
# Se puede repetir: reanuda una descarga parcial (curl -C -) y no vuelve a descargar ni a extraer lo que ya está bien.
set -euo pipefail
cd "$(dirname "$0")/.."

DATASET="${1:?uso: scripts/descargar-datos.sh <dataset>   (div2k)}"
case "$DATASET" in
  div2k)
    URL="http://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_valid_HR.zip"
    CARPETA="DIV2K_valid_HR"
    ESPERADAS=100
    ;;
  *) echo "Dataset desconocido: '$DATASET' (soportado: div2k)" >&2; exit 1 ;;
esac

ZIP="datos/descarga/$(basename "$URL")"
DESTINO="datos/entrada/$CARPETA"
mkdir -p datos/descarga datos/entrada

contar() { find "$DESTINO" -maxdepth 1 -type f -iname '*.png' 2>/dev/null | wc -l; }

if [ "$(contar)" -eq "$ESPERADAS" ]; then
  echo "Ya hay $ESPERADAS fotos en $DESTINO; no se descarga ni se extrae."
else
  if [ -f "$ZIP" ] && unzip -tq "$ZIP" >/dev/null 2>&1; then
    echo "El zip $ZIP ya está completo y verificado."
  else
    echo "Descargando $URL -> $ZIP (reanuda si está a medias)"
    curl -L -C - --retry 5 --fail -o "$ZIP" "$URL"
    echo "Verificando el zip..."
    unzip -tq "$ZIP"
  fi
  echo "Extrayendo en datos/entrada/"
  unzip -q -n "$ZIP" -d datos/entrada/
fi

N="$(contar)"
if [ "$N" -ne "$ESPERADAS" ]; then
  echo "Se esperaban $ESPERADAS fotos en $DESTINO y hay $N" >&2
  exit 1
fi

cat > datos/dataset.env <<EOF
# Generado por scripts/descargar-datos.sh $DATASET
DATASET=$DATASET
CARPETA_LOCAL=$DESTINO
INPUT_DIR=/data/entrada/$CARPETA
FOTOS=$N
EOF
echo "Listo: $N fotos en $DESTINO"
cat datos/dataset.env
