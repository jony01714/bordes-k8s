# Plantilla: crear-cluster.sh sustituye ${DATOS_ABS} por la ruta absoluta de datos/
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
# Disco lento (HDD por USB): crear los contenedores del control-plane tarda ~2 min y kubeadm
# se rendía a los 60 s (timeouts.kubernetesAPICall por defecto). Se amplían los timeouts.
kubeadmConfigPatches:
  - |
    kind: InitConfiguration
    timeouts:
      controlPlaneComponentHealthCheck: 10m0s
      kubeletHealthCheck: 10m0s
      kubernetesAPICall: 10m0s
  - |
    kind: JoinConfiguration
    timeouts:
      controlPlaneComponentHealthCheck: 10m0s
      kubeletHealthCheck: 10m0s
      kubernetesAPICall: 10m0s
      tlsBootstrap: 10m0s
      discovery: 10m0s
nodes:
  - role: control-plane
  - role: worker
    extraMounts:
      - hostPath: ${DATOS_ABS}
        containerPath: /data
  - role: worker
    extraMounts:
      - hostPath: ${DATOS_ABS}
        containerPath: /data
  - role: worker
    extraMounts:
      - hostPath: ${DATOS_ABS}
        containerPath: /data
