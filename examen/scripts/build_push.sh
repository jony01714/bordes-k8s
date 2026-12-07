#!/usr/bin/env bash
# Construye la imagen del worker (app/, sin cambios) para linux/amd64 y linux/arm64 y la publica en GHCR.
#
#   GHCR_TOKEN=<PAT con write:packages> examen/scripts/build_push.sh          # build + push + verificación
#   examen/scripts/build_push.sh --local                                      # solo valida: build sin push
#
# Variables: GHCR_USER (jony01714), IMAGE (ghcr.io/jony01714/bordes:1.0), PLATFORMS (linux/amd64,linux/arm64),
#            INSTALL_BINFMT=1 instala QEMU (tonistiigi/binfmt) si el builder no puede emular arm64.
# El token se lee de la variable de entorno y se pasa por stdin a `docker login`: nunca se imprime ni se guarda
# en el repositorio. Al terminar se hace `docker logout ghcr.io`.
set -euo pipefail
cd "$(dirname "$0")/../.."

GHCR_USER="${GHCR_USER:-jony01714}"
IMAGE="${IMAGE:-ghcr.io/jony01714/bordes:1.0}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER="${BUILDER:-bordes-multi}"
LOCAL=0
[ "${1:-}" = "--local" ] && LOCAL=1

command -v docker >/dev/null || { echo "Falta docker" >&2; exit 1; }
docker buildx version >/dev/null || { echo "Falta docker buildx" >&2; exit 1; }

# Builder docker-container: el driver "docker" por defecto no construye listas multi-arquitectura.
if ! docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
  docker buildx create --name "$BUILDER" --driver docker-container >/dev/null
fi
plataformas_builder() { docker buildx inspect --bootstrap "$BUILDER" | awk -F': ' '/^Platforms:/{print $2}'; }
if [[ "$PLATFORMS" == *linux/arm64* ]] && ! plataformas_builder | grep -q 'linux/arm64'; then
  if [ "${INSTALL_BINFMT:-0}" = "1" ]; then
    docker run --privileged --rm tonistiigi/binfmt --install arm64
  else
    echo "El builder no puede construir linux/arm64 (falta QEMU/binfmt)." >&2
    echo "Instálalo con:  INSTALL_BINFMT=1 $0 ${1:-}" >&2
    exit 1
  fi
fi
echo "Builder $BUILDER: $(plataformas_builder)"

ETIQUETAS=(--label "org.opencontainers.image.source=https://github.com/jony01714/bordes-k8s"
           --label "org.opencontainers.image.description=Worker de deteccion de bordes (Job indexado)")

if [ "$LOCAL" = "1" ]; then
  echo "== Validación local: build $PLATFORMS sin push =="
  docker buildx build --builder "$BUILDER" --platform "$PLATFORMS" "${ETIQUETAS[@]}" -t "$IMAGE" app/
  echo "== Prueba de humo (amd64, cargada en el docker local como bordes:local-test) =="
  docker buildx build --builder "$BUILDER" --platform linux/amd64 "${ETIQUETAS[@]}" --load -t bordes:local-test app/
  docker run --rm --entrypoint python bordes:local-test -c \
    "import cv2, numpy, platform; print('ok', platform.machine(), 'cv2', cv2.__version__, 'numpy', numpy.__version__)"
  echo "Validación local correcta (no se publicó nada)."
  exit 0
fi

: "${GHCR_TOKEN:?Define GHCR_TOKEN (PAT con write:packages) en el entorno; no se escribe en ningún archivo}"
trap 'docker logout ghcr.io >/dev/null 2>&1 || true' EXIT
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null
echo "Sesión iniciada en ghcr.io como $GHCR_USER"

echo "== Build + push $IMAGE ($PLATFORMS) =="
docker buildx build --builder "$BUILDER" --platform "$PLATFORMS" "${ETIQUETAS[@]}" -t "$IMAGE" --push app/

echo "== Verificación: docker buildx imagetools inspect $IMAGE =="
mkdir -p examen/resultados
docker buildx imagetools inspect "$IMAGE" | tee examen/resultados/imagen_inspect.txt
for plat in ${PLATFORMS//,/ }; do
  grep -q "Platform:[[:space:]]*$plat" examen/resultados/imagen_inspect.txt \
    || { echo "Falta la plataforma $plat en el manifiesto" >&2; exit 1; }
done
echo "Manifiesto multi-arquitectura correcto: $PLATFORMS"

cat <<EOF

RECORDATORIO (paso manual): el paquete debe ser PÚBLICO para que los nodos lo descarguen sin credenciales.
  GitHub -> tu perfil -> Packages -> bordes -> Package settings -> Danger Zone -> Change visibility -> Public
Comprobación sin sesión iniciada (debe funcionar):
  docker logout ghcr.io; docker pull --platform linux/arm64 $IMAGE
EOF
