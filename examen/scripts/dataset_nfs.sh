#!/usr/bin/env bash
# Descarga DIV2K directamente en el NFS del líder y arma el lote de 400 fotos del examen.
#
#   $DATOS/entrada/DIV2K_valid_HR/   100 fotos (0801-0900): dataset del equipo, el mismo del barrido en kind
#   $DATOS/entrada/DIV2K_train_HR/   800 fotos (0001-0800): solo se usan 300
#   $DATOS/entrada/div2k-400/        400 enlaces duros = 0001-0300 (train) + 0801-0900 (validación)
#
# Validación solo tiene 100 fotos y la demostración pide 400, así que se completa con las 300 primeras de train
# (misma fuente, misma resolución 2K). Los enlaces duros no duplican espacio y, a diferencia de los simbólicos,
# el pod los ve como archivos normales a través del NFS.
# Se puede repetir: curl -C - reanuda y no se vuelve a extraer lo que ya está completo.
set -euo pipefail
DATOS="${DATOS:-/srv/datos}"
BASE="http://data.vision.ee.ethz.ch/cvl/DIV2K"
mkdir -p "$DATOS/descarga" "$DATOS/entrada"

contar() { find "$1" -maxdepth 1 -type f -iname '*.png' 2>/dev/null | wc -l; }

obtener() {   # obtener <carpeta> <fotos esperadas>
  local carpeta="$1" esperadas="$2" zip="$DATOS/descarga/$1.zip"
  if [ "$(contar "$DATOS/entrada/$carpeta")" -eq "$esperadas" ]; then
    echo "Ya hay $esperadas fotos en $DATOS/entrada/$carpeta"; return
  fi
  echo "Descargando $BASE/$carpeta.zip -> $zip (reanuda si está a medias)"
  curl -L -C - --retry 5 --fail -o "$zip" "$BASE/$carpeta.zip" || [ -s "$zip" ]
  unzip -tq "$zip"
  unzip -q -n "$zip" -d "$DATOS/entrada/"
  [ "$(contar "$DATOS/entrada/$carpeta")" -eq "$esperadas" ] \
    || { echo "Se esperaban $esperadas fotos en $carpeta" >&2; exit 1; }
}

obtener DIV2K_valid_HR 100
obtener DIV2K_train_HR 800

L="$DATOS/entrada/div2k-400"
mkdir -p "$L"
for i in $(seq -w 1 300); do ln -f "$DATOS/entrada/DIV2K_train_HR/0$i.png" "$L/0$i.png"; done
for f in "$DATOS"/entrada/DIV2K_valid_HR/*.png; do ln -f "$f" "$L/$(basename "$f")"; done
N="$(contar "$L")"
[ "$N" -eq 400 ] || { echo "div2k-400 tiene $N fotos, se esperaban 400" >&2; exit 1; }
echo "Listo: $N fotos en $L ($(du -sh "$L" | cut -f1)); los zips quedan en $DATOS/descarga"
