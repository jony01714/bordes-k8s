# shellcheck shell=bash
# Valores comunes de los scripts del examen. Se carga con:  . "$(dirname "$0")/comun.sh"
# Todo se puede sobrescribir desde el entorno.
EXAMEN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export EXAMEN
export IMAGE="${IMAGE:-ghcr.io/jony01714/bordes:1.0}"
# Carpeta exportada por NFS en el líder. Los scripts que leen salidas de los pods se corren EN EL LÍDER.
export DATOS="${DATOS:-/srv/datos}"
export RESULTADOS="${RESULTADOS:-$EXAMEN/resultados}"
# Subconjunto de fotos (rutas vistas desde el pod, PVC montado en /data). Ver README: "Dataset".
export INPUT_DIR_KIND="/data/entrada/DIV2K_valid_HR"   # las mismas 100 fotos del barrido en kind
export INPUT_DIR_400="/data/entrada/div2k-400"         # 100 de validación + 300 de train = 400
export CPU_REQUEST="${CPU_REQUEST:-500m}" CPU_LIMIT="${CPU_LIMIT:-1}"

requiere() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null || { echo "Falta '$c' en el PATH" >&2; exit 1; }; done
}

# Nodos Ready (nombres), uno por línea
nodos_ready() {
  kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' \
    | awk '$2=="True"{print $1}'
}

# Distribución de pods terminados con éxito por nodo: "nodoA:6;nodoB:5;nodoC:5"
distribucion_nodos() {
  kubectl get pods -l "batch.kubernetes.io/job-name=$1" --field-selector=status.phase=Succeeded \
    -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort | uniq -c | awk '{printf "%s%s:%s", (NR>1?";":""), $2, $1}'
}
