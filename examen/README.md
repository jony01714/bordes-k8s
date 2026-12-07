# Examen: el mismo Job indexado en un clúster k3s multinodo real

Equipo **Jona | Karina** · UPQ, Cómputo de Alto Rendimiento (prof. Moya).

La aplicación es la misma de la práctica (`app/`, sin cambios): un Job indexado reparte un lote de fotos entre pods
y cada pod aplica escala de grises → desenfoque gaussiano → Sobel → umbral. Lo que cambia es **dónde** corre:
en lugar de kind (contenedores en una sola laptop) se usa un clúster **k3s con 3 máquinas**, la imagen sale de
un **registro público** y los datos viven en un **NFS** compartido mediante un PV/PVC.

Nombres de estrategias: en el código `bloques` = **block** y `tamano` = **lpt** (Longest Processing Time). La
estrategia `ciclica` de la práctica no se usa en el examen.

## Ruta elegida y máquinas

**Ruta A**: tres equipos físicos en la misma red local. La **Ruta B** (VMs en Azure) queda como respaldo opcional,
detrás de la bandera `--ruta-b` (ver [Ruta B](#ruta-b-opcional-azure)).

> Completar con la salida de `examen/scripts/check_cluster.sh` (`examen/resultados/check_cluster.txt`) el día del examen.

| Rol | Hostname | IP | CPU (modelo / núcleos) | RAM | SO | Arquitectura |
|---|---|---|---|---|---|---|
| Líder: k3s server + NFS + pods | _(completar)_ | 192.168.1.10 | _(completar)_ | _(completar)_ | _(completar)_ | amd64 |
| Worker 1: k3s agent | _(completar)_ | 192.168.1.11 | _(completar)_ | _(completar)_ | _(completar)_ | _(amd64/arm64)_ |
| Worker 2: k3s agent | _(completar)_ | 192.168.1.12 | _(completar)_ | _(completar)_ | _(completar)_ | _(amd64/arm64)_ |

Las IPs de la tabla y del diagrama son de ejemplo: cámbialas por las reales.

### Diagrama de red

```
                       LAN 192.168.1.0/24 (switch / router)
        ┌──────────────────────────┼──────────────────────────┐
        │                          │                          │
┌───────┴─────────────┐  ┌─────────┴──────────┐  ┌────────────┴───────┐
│ LÍDER 192.168.1.10  │  │ WORKER 1 .11       │  │ WORKER 2 .12       │
│ k3s server          │  │ k3s agent          │  │ k3s agent          │
│  · API 6443/TCP  ◄──┼──┤  · kubelet 10250   │  │  · kubelet 10250   │
│  · kubelet 10250    │  │  · flannel 8472/UDP│  │  · flannel 8472/UDP│
│  · también corre    │  │  · pods bordes     │  │  · pods bordes     │
│    pods bordes      │  │                    │  │                    │
│ NFS server 2049/TCP │  │ nfs-common         │  │ nfs-common         │
│  /srv/datos         │◄─┤ (kubelet monta el  │◄─┤ (kubelet monta el  │
│   ├ entrada/ (fotos)│  │  PV en /data)      │  │  PV en /data)      │
│   └ salida/         │  │                    │  │                    │
└─────────────────────┘  └────────────────────┘  └────────────────────┘
      ▲ todos los nodos descargan ghcr.io/jony01714/bordes:1.0 (público) por Internet
```

Puertos abiertos entre nodos: **6443/TCP** (API), **10250/TCP** (kubelet), **8472/UDP** (VXLAN de flannel) y
**2049/TCP** (NFSv4). Los scripts los abren con `ufw` solo si está activo; con otro firewall hay que abrirlos a mano.

## Decisiones

### Dataset: 400 fotos de DIV2K

Al equipo le corresponde **DIV2K validation** (`DIV2K_valid_HR`), que solo tiene **100 fotos** (0801–0900); es el
dataset del barrido en kind. La demostración del examen pide 400, así que **sí hace falta DIV2K train**:

- `entrada/DIV2K_valid_HR/`: las 100 fotos de validación (el dataset del equipo).
- `entrada/DIV2K_train_HR/`: 800 fotos de train; solo se usan 300.
- `entrada/div2k-400/`: **400 = 0001–0300 de train + 0801–0900 de validación**, como enlaces duros (no ocupan espacio
  extra y el pod los ve como archivos normales a través del NFS). Se conserva todo el dataset del equipo y se completa
  con fotos de la misma fuente y resolución (2K).

`examen/scripts/dataset_nfs.sh` lo descarga **directamente en el NFS** del líder (`/srv/datos`), sin pasar por la laptop.

- **Demostración** (8 tareas, p = 4): `div2k-400`, 400 fotos.
- **Barrido** (16 tareas): por defecto, las **mismas 100 fotos de validación que en kind**, para que T(p) se compare
  directamente en la misma figura. Con `INPUT_DIR=/data/entrada/div2k-400 FOTOS=400 examen/scripts/sweep.sh` se puede
  repetir con 400 (fotos/s normaliza la comparación).

### Imagen pública multi-arquitectura

`ghcr.io/jony01714/bordes:1.0`, para **linux/amd64 y linux/arm64**, construida con `docker buildx` desde `app/`
(`examen/scripts/build_push.sh`). El token de GHCR se lee de la variable `GHCR_TOKEN` y se pasa por stdin a
`docker login`: no se imprime ni se guarda. El paquete se marca como **Public** a mano en GitHub (el script lo recuerda),
así los nodos la descargan sin `imagePullSecrets`.

### Almacenamiento: PV NFS + PVC

- `k8s/pv-nfs.yaml`: PV `bordes-nfs`, **ReadWriteMany**, `nfs.server` = IP del líder (se sustituye con `envsubst`),
  `path: /srv/datos`, `storageClassName: ""` para que el `local-path` de k3s no intervenga.
- `k8s/pvc.yaml`: PVC `bordes-datos`, ligado al PV por `volumeName`. Debe aparecer **Bound**.
- Cada pod monta el PVC en **/data**, así que la app ve `/data/entrada` y escribe en `/data/salida`, igual que en kind
  (donde era un `hostPath`).
- **Permisos**: los pods corren como root. En `/etc/exports` se usa
  `rw,sync,no_subtree_check,all_squash,anonuid=<uid>,anongid=<gid>`: todo usuario remoto (root incluido) escribe como el
  dueño de `/srv/datos`. Los pods pueden escribir, los archivos no quedan a nombre de root (el problema que tuvimos en
  kind, ver `resultados/bitacora.txt`) y no hace falta `no_root_squash`. Solo la subred de los nodos puede montar.

### El Job (`k8s/job.yaml`)

Es el mismo Job indexado de la práctica con cuatro cambios:

1. `image: ghcr.io/jony01714/bordes:1.0` (registro) en lugar de `bordes:1.0` cargada con `kind load`.
2. `persistentVolumeClaim: bordes-datos` en lugar de `hostPath`.
3. **`topologySpreadConstraints`** con `topologyKey: kubernetes.io/hostname`, `maxSkew: 1` y
   `whenUnsatisfiable: DoNotSchedule`: los pods del Job se reparten parejo entre los nodos (con p = 4 y 3 nodos queda
   2/1/1, así que hay pods en los 3). `nodeTaintsPolicy: Honor` hace que un nodo acordonado por `drain` deje de contar,
   para que el reparto no bloquee a los reemplazos.
4. **Tolerancia a `kubectl drain`** (ver abajo).

Parámetros por variables de entorno (`envsubst`): `STRATEGY`, `P` (parallelism), `TOTAL` (completions), `LIMIT`,
`INPUT_DIR`, `SAVE_EDGES`, `IMAGE`, `CPU_REQUEST`/`CPU_LIMIT` (por defecto 500m / 1 núcleo por pod, como en kind).
`k8s/job-demo.yaml` es el Job ya renderizado con `k8s/demo.env` (8 tareas, p = 4, 400 fotos, guardando bordes).

### Por qué el Job sobrevive a un `drain`: `podFailurePolicy` + `backoffLimitPerIndex`

```yaml
backoffLimitPerIndex: 2
maxFailedIndexes: 0
podFailurePolicy:
  rules:
    - action: Ignore
      onPodConditions:
        - type: DisruptionTarget
podReplacementPolicy: Failed
```

- `kubectl drain <nodo> --ignore-daemonsets --delete-emptydir-data` acordona el nodo y **desaloja** sus pods con la
  API de Eviction. Kubernetes marca cada pod desalojado con la condición **`DisruptionTarget`** antes de terminarlo.
- Sin `podFailurePolicy`, ese pod cuenta como un **fallo** del índice. Con `backoffLimitPerIndex: 2`, un nodo drenado
  (o dos drenados seguidos) podría agotar los reintentos de ese índice y el Job acabaría **Failed** aunque el
  programa nunca falló.
- La regla **`Ignore` con `DisruptionTarget`** le dice al controlador que ese fallo no es del programa: **no se descuenta
  de `backoffLimitPerIndex`** y el índice se vuelve a crear. El scheduler lo coloca en otro nodo (el drenado está
  acordonado y, por `nodeTaintsPolicy: Honor`, fuera del cálculo de `maxSkew`).
- `backoffLimitPerIndex` sigue cubriendo los fallos **reales** (exit ≠ 0): cada índice tiene sus propios 2 reintentos
  y uno defectuoso no gasta el presupuesto de los demás. `maxFailedIndexes: 0` hace que, si un índice agota sus
  reintentos, el Job falle en vez de entregar resultados incompletos.
- `podReplacementPolicy: Failed` crea el reemplazo cuando el pod desalojado **terminó del todo**, así nunca hay dos
  pods del mismo índice escribiendo a la vez la misma `part-XXXX`.
- Cada índice escribe sus `part-XXXX.csv/json` **al terminar**, así que un índice interrumpido no deja una parte a medias:
  el reemplazo la recalcula completa y el resultado final es idéntico.
- `--ignore-daemonsets`: el muestreador `bordes-monitor` es un DaemonSet y se queda en el nodo.

`examen/scripts/fault_demo.sh <worker>` lo demuestra (con `MANUAL=1`, el profesor hace el `drain` a mano) y guarda en
`resultados/fault_demo.txt` los pods antes y después, la columna `DISRUPCION` de cada índice y el Job en `Complete`.

## Reproducción paso a paso

Todo se corre desde la raíz del repositorio. Los pasos 3 y 4 van **en el líder**, que es donde se lanza `kubectl`
y donde está `/srv/datos`.

```bash
# 0. (Laptop) Imagen multi-arquitectura en GHCR. Validación sin publicar:
examen/scripts/build_push.sh --local
#    Publicar (el token NO se escribe en ningún archivo; solo en la variable de esta terminal):
read -rs GHCR_TOKEN && export GHCR_TOKEN
INSTALL_BINFMT=1 examen/scripts/build_push.sh        # buildx amd64+arm64, push e `imagetools inspect`
#    -> GitHub > Packages > bordes > Package settings > Change visibility > Public (manual)

# 1. (Líder) NFS + k3s server + PV/PVC + dataset en /srv/datos. Al final imprime IP y token.
git clone git@github.com:jony01714/bordes-k8s.git && cd bordes-k8s
sudo SUBRED=192.168.1.0/24 examen/scripts/setup_leader.sh

# 2. (Cada worker) hostname único, nfs-common, montaje NFS de prueba a mano, k3s agent.
sudo K3S_URL=https://192.168.1.10:6443 K3S_TOKEN=<token> NUEVO_HOSTNAME=worker-1 examen/scripts/setup_worker.sh
#    Evidencia del montaje a mano: examen/resultados/nfs_manual_<hostname>.txt (cópiala al líder: scp)

# 3. (Líder) Entorno de Python para merge.py y compare.py
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt && export PATH="$PWD/.venv/bin:$PATH"
examen/scripts/check_cluster.sh                       # nodos Ready, PVC Bound (los pods se comprueban en el paso 4)

# 4. (Líder) Mediciones
examen/scripts/demo.sh                                # 8 tareas, p=4, 400 fotos, bordes en el NFS + mosaico + check_cluster
systemd-inhibit --what=sleep:idle examen/scripts/sweep.sh 2>&1 | tee examen/resultados/sweep.log
examen/scripts/cold_vs_warm.sh <worker_sin_imagen> <nodo_con_imagen>   # antes: sudo k3s crictl rmi ghcr.io/jony01714/bordes:1.0
examen/scripts/fault_demo.sh <worker>                 # drain a mitad del Job (MANUAL=1 para hacerlo a mano)
python3 examen/scripts/compare.py --enlace-mbps 1000  # tabla + figura + frío/caliente + cuello de botella
```

### Qué mide cada script

| Script | Qué hace | Salida en `examen/resultados/` |
|---|---|---|
| `scripts/build_push.sh` | buildx amd64+arm64, push, `imagetools inspect`, recordatorio de Public | `imagen_inspect.txt` |
| `scripts/setup_leader.sh` | nfs-kernel-server, `/srv/datos/{entrada,salida}`, exports, k3s server, PV/PVC, dataset | IP + token en pantalla |
| `scripts/dataset_nfs.sh` | DIV2K valid + train en el NFS, arma `div2k-400` | — |
| `scripts/setup_worker.sh` | hostname único, nfs-common, montaje NFS manual, k3s agent | `nfs_manual_<host>.txt` |
| `scripts/check_cluster.sh [job]` | nodos Ready ≥ 3, líder sin taints, PVC Bound, pods en ≥ 3 nodos | `check_cluster.txt` |
| `scripts/run_job.sh` | un Job; T = completionTime − startTime; reparto pod→nodo | `corridas/<job>/` |
| `scripts/demo.sh` | demostración 8/4/400 | `demo/` (pods_wide, mosaico, resultados.csv) |
| `scripts/sweep.sh` | block y lpt × p ∈ {1, 2, 4, 8, núcleos ≤ 16} × 3 reps, 16 tareas, con monitoreo | `tiempos-cluster.csv`, `entorno-cluster.txt` |
| `scripts/monitor.sh` | DaemonSet busybox: CPU, iowait, red, disco, NFS cliente y servidor cada 2 s | `monitor/*.csv` |
| `scripts/cold_vs_warm.sh` | arranque de pod en nodo sin imagen frente a nodo con imagen | `cold_vs_warm.csv` |
| `scripts/fault_demo.sh` | drain de un worker a mitad del Job | `fault_demo.txt` |
| `scripts/compare.py` | kind frente a clúster, fotos/s, frío/caliente, cuello de botella | `comparacion*`, `cuello_botella*`, `resumen.md` |

`tiempos-cluster.csv` tiene las mismas columnas que `resultados/tiempos.csv` (`estrategia,p,rep,T_s`) más `fotos`,
`inicio_utc`, `fin_utc` (ventana del Job, para cruzarla con el monitoreo) y `nodos` (pods terminados por nodo, p. ej.
`lider:6;worker-1:5;worker-2:5`).

## Análisis

- `T(p)` = `completionTime − startTime` del Job (resolución 1 s), promedio de 3 repeticiones, igual que en kind.
- `S(p) = T(1)/T(p)` y `E(p) = S(p)/p`, cada entorno con **su propio** T(1). La figura
  `comparacion_T_S_E.png` pone T, S y E de **kind y del clúster en la misma figura** (color = estrategia,
  trazo = entorno).
- **fotos/s** = fotos del Job / T(p).
- **Arranque frío/caliente**: `arranque_s` = inicio del contenedor − creación del pod; `pull_s` sale del evento
  `Pulled` del kubelet. El calentamiento del barrido baja la imagen a todos los nodos, así que T(p) no incluye descargas.
- **Cuello de botella** (`cuello_botella.md`), por (estrategia, p), con el promedio de las muestras dentro de la ventana
  de cada Job:
  - CPU de los nodos: % ocupado del nodo más cargado y núcleos ocupados en total.
  - Red: MB/s recibidos en el nodo con más tráfico, comparados con el enlace (`--enlace-mbps`).
  - Líder: MB/s servidos por `nfsd`, % de utilización del disco e iowait.

  Veredicto automático: CPU ≥ 85 % → **CPU**; red ≥ 70 % del enlace → **red**; disco del líder ≥ 80 % o iowait ≥ 20 %
  → **disco/NFS del líder**; si nada se satura, domina el **arranque/coordinación** de los pods. Es una regla simple:
  hay que leerla junto con las columnas.

_(Pegar aquí `examen/resultados/resumen.md` y la figura cuando estén las mediciones.)_

## Lista de evidencias

- [ ] **Nodos Ready**: `kubectl get nodes -o wide` con 3 nodos y hostnames distintos → `resultados/check_cluster.txt`
- [ ] **Líder sin taints** (también corre pods) → `check_cluster.txt`
- [ ] **Montaje NFS a mano** desde cada worker → `resultados/nfs_manual_<host>.txt`
- [ ] **PVC Bound** (`kubectl get pv,pvc`) → `check_cluster.txt`
- [ ] **Imagen pública multi-arquitectura** → `resultados/imagen_inspect.txt` + `docker pull` sin sesión
- [ ] **Pods en ≥ 3 nodos distintos** en la demo → `resultados/demo/pods_wide.txt`
- [ ] **Mosaico** de bordes → `resultados/demo/mosaico.png`
- [ ] **resultados.csv** (400 fotos, 0 errores) y `summary.json` → `resultados/demo/`
- [ ] **Barrido** block/lpt × p × 3 reps → `resultados/tiempos-cluster.csv`
- [ ] **Figura kind frente a clúster** T/S/E → `resultados/comparacion_T_S_E.png`
- [ ] **Frío frente a caliente** → `resultados/cold_vs_warm.csv`, `arranque_frio_caliente.md`
- [ ] **Cuello de botella** → `resultados/monitor/*.csv`, `cuello_botella.md`
- [ ] **Drain a mitad del Job** y Job Complete → `resultados/fault_demo.txt`

## Ruta B (opcional): Azure

Solo si no hay 3 máquinas físicas. Todo se crea en **un único grupo de recursos** (`rg-bordes-examen`), así que un
solo `az group delete` lo borra todo.

```bash
az login
examen/scripts/azure_up.sh --ruta-b          # 3 VMs Standard_D2s_v5 (ARM_WORKER=1: un worker arm64 D2ps_v5)
# ... setup_leader / setup_worker por SSH con las IPs privadas (las imprime el script) ...
examen/scripts/azure_down.sh --ruta-b        # borra el grupo, calcula horas y costo, guarda la evidencia
```

- Solo SSH desde tu IP; el tráfico entre VMs (6443, 10250, 8472/UDP, 2049) va por la VNet (regla `AllowVnetInBound`).
  El API de Kubernetes no se expone a Internet.
- Registro: `resultados/azure/azure_log.txt` (tamaños de VM, inicio/fin, horas), `costo.csv` (costo aproximado =
  horas × precio por hora de referencia; verifica los precios de tu región) y `cleanup_evidence.txt`
  (`az group exists` → `false`).

## Seguridad y lo que NO se versiona

- No se versionan tokens (GHCR, k3s), kubeconfigs, claves SSH, fotos ni salidas crudas de los pods (ver `.gitignore`).
- `setup_leader.sh` imprime el token de k3s en la terminal para copiarlo a los workers; no lo escribe en el repositorio.
  `setup_worker.sh` lo recibe por variable de entorno y no lo muestra.
- El kubeconfig se copia a `~/.kube/config` con permisos 600 (no se usa `--write-kubeconfig-mode 644`).
