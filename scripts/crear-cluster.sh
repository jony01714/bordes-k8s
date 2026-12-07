#!/usr/bin/env bash
# Fase 2: crea el clúster kind (3 workers, datos/ montada en /data), construye y carga la imagen.
set -euo pipefail
cd "$(dirname "$0")/.."

for c in docker kind kubectl envsubst; do
  command -v "$c" >/dev/null || { echo "Falta '$c' en el PATH"; exit 1; }
done

mkdir -p datos/entrada datos/salida resultados
export DATOS_ABS="$(pwd)/datos"
envsubst '${DATOS_ABS}' < kind-config.yaml.tpl > /tmp/kind-config-bordes.yaml

if kind get clusters 2>/dev/null | grep -qx bordes; then
  echo "El clúster 'bordes' ya existe; se reutiliza."
else
  kind create cluster --name bordes --config /tmp/kind-config-bordes.yaml
fi

docker build -t bordes:1.0 app/
kind load docker-image bordes:1.0 --name bordes

kubectl version | grep -i "server" || true
kubectl get nodes -o wide
echo "Comprobando que /data se ve en los nodos:"
for n in $(kind get nodes --name bordes | grep worker); do
  echo -n "$n: "; docker exec "$n" ls /data | tr '\n' ' '; echo
done
