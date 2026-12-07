#!/usr/bin/env bash
# Evidencia del clúster: nodos Ready (>= 3), arquitecturas, PV/PVC Bound y pods de un Job en >= 3 nodos distintos.
# Uso: examen/scripts/check_cluster.sh [job]      (job por defecto: bordes-demo)
# Escribe examen/resultados/check_cluster.txt. Sale con código 1 si algún requisito no se cumple.
set -uo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl
JOB="${1:-bordes-demo}"
mkdir -p "$RESULTADOS"
exec > >(tee "$RESULTADOS/check_cluster.txt") 2>&1
ok=1
marca() { if [ "$1" = 1 ]; then echo "[OK]    $2"; else echo "[FALLA] $2"; ok=0; fi; }

echo "# $(date -Is)"
echo "\$ kubectl get nodes -o wide"; kubectl get nodes -o wide
echo
kubectl get nodes -L kubernetes.io/arch -L node-role.kubernetes.io/control-plane \
  -o custom-columns='NODO:.metadata.name,ARCH:.status.nodeInfo.architecture,CPU:.status.capacity.cpu,MEM:.status.capacity.memory,SO:.status.nodeInfo.osImage,KUBELET:.status.nodeInfo.kubeletVersion'
NREADY=$(nodos_ready | wc -l)
marca $(( NREADY >= 3 )) "$NREADY nodos Ready (se requieren >= 3)"
TAINTS=$(kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath='{.items[*].spec.taints}')
marca "$([ -z "$TAINTS" ] && echo 1 || echo 0)" "el líder no tiene taints: también ejecuta pods (${TAINTS:-sin taints})"

echo; echo "\$ kubectl get pv,pvc"; kubectl get pv,pvc
FASE=$(kubectl get pvc bordes-datos -o jsonpath='{.status.phase}' 2>/dev/null)
marca "$([ "$FASE" = Bound ] && echo 1 || echo 0)" "PVC bordes-datos en estado ${FASE:-inexistente}"
MODO=$(kubectl get pv bordes-nfs -o jsonpath='{.spec.accessModes[0]} {.spec.nfs.server}:{.spec.nfs.path}' 2>/dev/null)
echo "        PV bordes-nfs: $MODO"

echo; echo "\$ kubectl get pods -o wide -l batch.kubernetes.io/job-name=$JOB"
kubectl get pods -o wide -l "batch.kubernetes.io/job-name=$JOB"
NNODOS=$(kubectl get pods -l "batch.kubernetes.io/job-name=$JOB" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' \
  | sort -u | grep -c .)
marca $(( NNODOS >= 3 )) "pods de $JOB en $NNODOS nodos distintos (se requieren >= 3)"
echo "        distribución (pods Succeeded): $(distribucion_nodos "$JOB")"

echo; [ "$ok" = 1 ] && echo "Todo correcto." || echo "Hay requisitos sin cumplir."
[ "$ok" = 1 ]
