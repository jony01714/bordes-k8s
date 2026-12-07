#!/usr/bin/env bash
# Muestreo por nodo de CPU, red, disco y NFS (cliente y servidor) mientras corren los Jobs.
#   examen/scripts/monitor.sh start            # despliega el DaemonSet (busybox) y espera a que corra en cada nodo
#   examen/scripts/monitor.sh stop <nombre>    # junta los logs en examen/resultados/monitor/<nombre>.csv y lo borra
#   examen/scripts/monitor.sh status
# Columnas del CSV: contadores acumulados (ver examen/k8s/monitor.yaml); compare.py los convierte en tasas
# y los recorta a la ventana [inicio, fin] de cada corrida de tiempos-cluster.csv.
set -euo pipefail
. "$(dirname "$0")/comun.sh"
requiere kubectl
CAB="epoch,uptime,nodo,cpu_user,cpu_nice,cpu_system,cpu_idle,cpu_iowait,cpu_irq,cpu_softirq,cpu_steal,ncpu,net_rx_bytes,net_tx_bytes,disk_read_sectors,disk_write_sectors,disk_io_ms,nfs_cli_read_bytes,nfs_cli_write_bytes,nfsd_read_bytes,nfsd_write_bytes"

case "${1:-}" in
  start)
    kubectl apply -f "$EXAMEN/k8s/monitor.yaml" >/dev/null
    kubectl rollout status daemonset/bordes-monitor --timeout=300s
    kubectl get pods -l app=bordes-monitor -o wide
    ;;
  stop)
    NOMBRE="${2:?nombre del archivo, p. ej. barrido}"
    mkdir -p "$RESULTADOS/monitor"
    OUT="$RESULTADOS/monitor/$NOMBRE.csv"
    echo "$CAB" > "$OUT"
    for pod in $(kubectl get pods -l app=bordes-monitor -o jsonpath='{.items[*].metadata.name}'); do
      kubectl logs "$pod" | grep -E '^[0-9]+,' >> "$OUT" || true
    done
    kubectl delete -f "$EXAMEN/k8s/monitor.yaml" --wait=false >/dev/null
    echo "$(($(wc -l < "$OUT") - 1)) muestras en $OUT"
    ;;
  status)
    kubectl get pods -l app=bordes-monitor -o wide
    ;;
  *) echo "uso: $0 start | stop <nombre> | status" >&2; exit 1 ;;
esac
