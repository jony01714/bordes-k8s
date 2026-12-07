#!/usr/bin/env bash
# Arranque de un pod en un nodo SIN la imagen (frío: hay que descargarla de ghcr.io) frente a un nodo que YA la
# tiene (caliente). El pod sonda usa la imagen del examen y solo importa cv2/numpy; queda fijado al nodo con
# nodeSelector kubernetes.io/hostname.
#
#   examen/scripts/cold_vs_warm.sh <nodo_frio> <nodo_caliente>
#
# El nodo frío NO debe tener la imagen (kubectl get node <nodo> -o jsonpath='{.status.images}').
# Para borrarla (y poder repetir la medición fría), en ese nodo:  sudo k3s crictl rmi ghcr.io/jony01714/bordes:1.0
# Con SSH_FRIO=usuario@host el script lo hace solo antes de cada repetición fría.
# Variables: REPS (3).
# Salida: examen/resultados/cold_vs_warm.csv
#   modo,nodo,rep,creado_utc,inicio_contenedor_utc,arranque_s,pull_s,tamano_imagen,evento
#   arranque_s = inicio del contenedor - creación del pod (resolución 1 s); pull_s sale del evento Pulled (ms).
set -euo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl
FRIO="${1:?nodo frío (sin la imagen)}"; CALIENTE="${2:?nodo caliente (con la imagen)}"
REPS="${REPS:-3}"
mkdir -p "$RESULTADOS"
CSV="$RESULTADOS/cold_vs_warm.csv"
[ -f "$CSV" ] || echo "modo,nodo,rep,creado_utc,inicio_contenedor_utc,arranque_s,pull_s,tamano_imagen,evento" > "$CSV"

tiene_imagen() {
  kubectl get node "$1" -o jsonpath='{range .status.images[*]}{.names}{"\n"}{end}' | grep -q "\"${IMAGE}\""
}

# Duración de Go (850ms, 12.3s, 1m2.5s) -> segundos
segundos_go() {
  echo "$1" | awk '{ t=0; s=$0
    while (match(s, /^[0-9.]+(h|ms|m|s|µs|us)/)) { tok=substr(s, 1, RLENGTH); s=substr(s, RLENGTH+1)
      v=tok+0; u=tok; sub(/^[0-9.]+/, "", u)
      t += (u=="h") ? v*3600 : (u=="m") ? v*60 : (u=="s") ? v : (u=="ms") ? v/1000 : v/1e6 }
    printf "%.3f", t }'
}

sonda() {   # sonda <modo> <nodo> <rep>
  local modo="$1" nodo="$2" rep="$3" pod
  pod="sonda-${1}-${3}-$(date +%s)"
  kubectl delete pod "$pod" --ignore-not-found --wait=true >/dev/null
  kubectl apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $pod
  labels: {app: bordes-sonda}
spec:
  restartPolicy: Never
  nodeSelector: {kubernetes.io/hostname: $nodo}
  containers:
    - name: sonda
      image: $IMAGE
      imagePullPolicy: IfNotPresent
      command: ["python", "-c", "import cv2, numpy; print('ok', cv2.__version__)"]
EOF
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$pod" --timeout=900s >/dev/null
  local creado inicio ev pull tam
  creado=$(kubectl get pod "$pod" -o jsonpath='{.metadata.creationTimestamp}')
  inicio=$(kubectl get pod "$pod" -o jsonpath='{.status.containerStatuses[0].state.terminated.startedAt}')
  ev=$(kubectl get events --field-selector "involvedObject.name=$pod,reason=Pulled" -o jsonpath='{.items[-1:].message}')
  pull=$(echo "$ev" | sed -nE 's/.*Successfully pulled image .* in ([0-9hmsµu.]+) \(.*/\1/p')
  pull=$(segundos_go "${pull:-0s}")
  tam=$(echo "$ev" | sed -nE 's/.*Image size: ([0-9]+) bytes.*/\1/p')
  local arranque=$(( $(date -d "$inicio" +%s) - $(date -d "$creado" +%s) ))
  echo "$modo,$nodo,$rep,$creado,$inicio,$arranque,$pull,${tam:-},\"${ev//\"/\'}\"" >> "$CSV"
  echo "  $modo $nodo rep=$rep: arranque=${arranque}s pull=${pull}s | $ev"
  kubectl delete pod "$pod" --wait=false >/dev/null
}

echo "== Frío: $FRIO"
for rep in $(seq 1 "$REPS"); do
  if tiene_imagen "$FRIO"; then
    if [ -n "${SSH_FRIO:-}" ]; then
      # shellcheck disable=SC2029  # $IMAGE se expande a propósito en este equipo
      ssh "$SSH_FRIO" "sudo k3s crictl rmi $IMAGE" >/dev/null
      for _ in $(seq 1 30); do tiene_imagen "$FRIO" || break; sleep 2; done   # el kubelet reporta cada ~10 s
    else
      [ "$rep" -eq 1 ] && { echo "$FRIO ya tiene $IMAGE. Bórrala ahí (sudo k3s crictl rmi $IMAGE) o define SSH_FRIO." >&2; exit 1; }
      echo "  (sin SSH_FRIO solo hay 1 repetición fría: la imagen ya quedó en $FRIO)"; break
    fi
  fi
  sonda frio "$FRIO" "$rep"
done

echo "== Caliente: $CALIENTE"
tiene_imagen "$CALIENTE" || sonda frio-previo "$CALIENTE" 0   # asegura que la imagen esté (no se cuenta)
for rep in $(seq 1 "$REPS"); do sonda caliente "$CALIENTE" "$rep"; done
echo "Resultados en $CSV"
