# Detección de bordes por lotes con Jobs indexados en Kubernetes

Equipo **Jona | Karina** · dataset **div2k** (DIV2K validation, `DIV2K_valid_HR`, 100 fotos) · UPQ, Cómputo de Alto Rendimiento.

> **Examen (clúster k3s multinodo real, NFS, imagen en GHCR):** ver [`examen/README.md`](examen/README.md).

Un Job indexado de Kubernetes (`completionMode: Indexed`, 16 `completions`) reparte un lote de fotos entre pods.
Cada pod lee su `JOB_COMPLETION_INDEX`, decide qué fotos le tocan según la estrategia de reparto y aplica:
escala de grises → desenfoque gaussiano → Sobel → umbral. `parallelism` (p) fija cuántos pods corren a la vez.

## Estructura

| Ruta | Qué hace |
|---|---|
| `app/worker.py` | Programa del pod: reparto (bloques / cíclica / tamaño), bordes, CSV y JSON por parte, fallo inyectable |
| `app/merge.py` | Une las partes → `resultados.csv`, `summary.json` (desbalance de carga), `mosaico.png` |
| `app/Dockerfile` | Imagen `bordes:1.0` (contexto de construcción: `app/`) |
| `k8s/job.yaml.tpl` | Plantilla del Job (requests/limits, `backoffLimitPerIndex`, pods sin root) |
| `kind-config.yaml.tpl` | Clúster kind: 1 control-plane + 3 workers, `datos/` montada en `/data` |
| `scripts/descargar-datos.sh` | Descarga y descomprime el dataset; escribe `datos/dataset.env` |
| `scripts/local-sim.sh` | Fase 1: simula 4 índices en la terminal, sin Kubernetes |
| `scripts/crear-cluster.sh` | Crea el clúster kind, construye la imagen y la carga en los nodos |
| `scripts/ejecutar-job.sh` | Ejecuta un Job indexado y mide `T(p)` |
| `scripts/fase2.sh` | Fase 2: 8 tareas, 4 en paralelo, guarda bordes, nodos y mosaico |
| `scripts/barrido.sh` | Fase 3: 3 estrategias × p ∈ {1, 2, 4, 8} × 3 repeticiones = 36 ejecuciones |
| `scripts/analyze.py` | `tiempos.csv` → tabla (T, S, E, f, I), gráfica, `arranque.csv`, `costo_vs_tamano` |
| `scripts/fallo.sh` | Prueba de fallo en el índice 3 con `backoffLimitPerIndex` |
| `scripts/demo.sh` | Demostración: Job con la estrategia de menor T en p = 4, pods en los workers y mosaico |
| `resultados/` | Salidas del experimento y `bitacora.txt` (errores reales y sus correcciones) |

## Estrategias de reparto

- **bloques**: el índice *i* toma un bloque contiguo de ⌈n/16⌉ fotos. Con 100 fotos quedan 14 partes de 7, una de 2 y una de 0.
- **ciclica**: la foto *j* va al índice *j mod 16*. Mezcla tamaños sin conocerlos.
- **tamano**: LPT voraz; ordena las fotos por tamaño de archivo en bytes (`os.stat`), de mayor a menor, y asigna cada una
  al índice con menos carga acumulada.

## Requisitos

- Linux con Docker, [kind](https://kind.sigs.k8s.io/), `kubectl` (Kubernetes ≥ 1.33, por `backoffLimitPerIndex`),
  `envsubst` (paquete `gettext-base`), `curl` y `unzip`.
- Python 3.10 o superior para la fase 1 y el análisis:

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
export PATH="$PWD/.venv/bin:$PATH"     # los scripts llaman a python3
```

## Reproducir de principio a fin

Todos los comandos se ejecutan desde la raíz del repositorio.

```bash
# 1. Dataset: DIV2K_valid_HR (100 fotos) -> datos/entrada/DIV2K_valid_HR, escribe datos/dataset.env.
#    Se puede repetir: reanuda la descarga y no repite lo que ya está bien.
scripts/descargar-datos.sh div2k

# 2. Configuración: INPUT_DIR (ruta vista desde el pod, la de datos/dataset.env) y LIMIT=0 (todas las fotos).
cp config.env.example config.env

# 3. Fase 1, sin Kubernetes (4 índices simulados en la terminal).
for e in bloques ciclica tamano; do
  INPUT_DIR_LOCAL=datos/entrada/DIV2K_valid_HR scripts/local-sim.sh "$e"
done                                     # salida: datos/salida/local-<estrategia>/summary.json y mosaico.png

# 4. Clúster kind + imagen. crear-cluster.sh hace también `docker build -t bordes:1.0 app/`
#    y `kind load docker-image bordes:1.0 --name bordes`.
scripts/crear-cluster.sh
kubectl get nodes -o wide

# 5. Fase 2 (demostración): 8 tareas, 4 en paralelo, las 100 fotos, guardando las imágenes de bordes.
scripts/fase2.sh                         # resultados/fase2/: pods.txt (nodo de cada índice), mosaico.png, summary.json

# 6. Fase 3: barrido de 36 ejecuciones, siempre con 16 tareas. Se puede interrumpir y reanudar.
#    Al terminar llama a scripts/analyze.py. En una laptop conviene evitar la suspensión:
systemd-inhibit --what=sleep:idle scripts/barrido.sh 2>&1 | tee resultados/barrido.log

# 7. Análisis (si se quiere repetir por separado).
python3 scripts/analyze.py resultados/tiempos.csv

# 8. Desbalance de una ejecución por estrategia con p = 4.
for e in bloques ciclica tamano; do python3 app/merge.py "datos/salida/bordes-$e-p4-r1"; done

# 9. Prueba de fallo: el índice 3 falla en su primer intento y se reintenta solo ese índice.
scripts/fallo.sh                         # resultados/fallo.txt, incluye `kubectl describe job bordes-fallo`

# 10. Demostración: estrategia de menor T promedio en p = 4 (o la que se pase), 16 tareas, con bordes.
scripts/demo.sh                          # resultados/pods_wide.txt y resultados/mosaico.png
```

Para una ejecución suelta: `scripts/ejecutar-job.sh <bloques|ciclica|tamano> <p> <rep>` imprime
`RESULTADO,<estrategia>,<p>,<rep>,<T_s>`.

## Métricas

- `T(p)` = `.status.completionTime − .status.startTime` del Job (resolución de 1 s). Se reporta el **promedio** de las
  3 repeticiones; mediana, mínimo y máximo van como columnas extra.
- `S = T(1)/T(p)`, `E = S/p`, `f = (1/S − 1/p)/(1 − 1/p)` (Amdahl despejando la fracción serial), calculados con el promedio.
- Desbalance `I = max(t_i)/promedio(t_i)` con el `tiempo_total_s` de cada `part-XXXX.json` (promedio entre repeticiones).
- `part-XXXX.csv` incluye `bytes` (tamaño del archivo), `pixeles` y `ms` por foto; `part-XXXX.json` incluye
  `tiempo_total_s`, `list_seconds` (tiempo en listar las fotos), `inicio_epoch`, `fin_epoch` y el nodo.
- Las fotos dañadas no detienen el lote: quedan con `estado=error` en `resultados.csv`.

## Archivos de resultados

| Archivo | Contenido |
|---|---|
| `resultados/tiempos.csv` | Una fila por ejecución: `estrategia,p,rep,T_s` |
| `resultados/tabla.md`, `tabla.csv` | T promedio/mediana/mín/máx, speedup, eficiencia, fracción serial y desbalance |
| `resultados/speedup_eficiencia.png` | Gráfica de speedup y eficiencia frente a p |
| `resultados/summary-<estrategia>.json` | `merge.py` sobre la ejecución con p = 4 (desbalance de carga) |
| `resultados/arranque.csv` | Por ejecución: T, suma del cómputo de las partes, `list_seconds` medio y retraso hasta la primera parte |
| `resultados/costo_vs_tamano.csv`, `.txt` | ms por foto frente a bytes y píxeles, con la correlación de Pearson |
| `resultados/fallo.txt` | Prueba de fallo y `kubectl describe job` |
| `resultados/demo.txt`, `pods_wide.txt`, `mosaico.png` | Salida de `scripts/demo.sh`: Job, pods por nodo y mosaico de bordes |
| `resultados/barrido.log` | Registro del barrido |
| `resultados/fase1/`, `resultados/fase2/` | Evidencia de las fases 1 y 2 |
| `resultados/entorno.txt` | Equipo, versiones y parámetros del experimento |
| `resultados/bitacora.txt` | Errores reales encontrados y cómo se corrigieron |

## Notas

- Los pods corren como el usuario del equipo (`runAsUser`/`runAsGroup` = `id -u`/`id -g`, `runAsNonRoot: true`), para que
  lo que escriben en `datos/salida/` no quede a nombre de root.
- `datos/` (fotos, zips y salidas) no se versiona; se regenera con los scripts.
