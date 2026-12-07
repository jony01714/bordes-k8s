#!/usr/bin/env python3
"""Worker del Job indexado: detección de bordes sobre la parte del lote que le toca.

Cada pod lista las fotos en el mismo orden, decide cuáles le corresponden según su
índice (JOB_COMPLETION_INDEX) y la estrategia de reparto, y aplica:
escala de grises -> desenfoque gaussiano -> filtro Sobel -> umbral.

Salida (en OUT_DIR/RUN_ID/): part-XXXX.csv (una fila por foto) y part-XXXX.json (tiempos y nodo).
"""
import argparse
import csv
import json
import os
import socket
import sys
import time
from pathlib import Path

import cv2
import numpy as np

EXTS = {".jpg", ".jpeg", ".png", ".bmp", ".webp", ".tif", ".tiff"}
ESTRATEGIAS = ("bloques", "ciclica", "tamano")


def listar_fotos(raiz: Path, limite: int):
    """Lista fotos en orden determinista (ruta ordenada). Todos los pods ven la misma lista."""
    fotos = sorted(p for p in raiz.rglob("*") if p.is_file() and p.suffix.lower() in EXTS)
    return fotos[:limite] if limite and limite > 0 else fotos


def costo_estimado(ruta: Path) -> int:
    """Costo proxy = tamaño del archivo en bytes (os.stat), según la definición de la especificación."""
    return os.stat(ruta).st_size


def plan_bloques(n: int, total: int):
    """Bloques contiguos: el índice i recibe las fotos [i*b, (i+1)*b)."""
    b = -(-n // total)  # techo
    return [list(range(i * b, min((i + 1) * b, n))) for i in range(total)]


def plan_ciclica(n: int, total: int):
    """Cíclica (round-robin): la foto j va al índice j % total."""
    return [list(range(i, n, total)) for i in range(total)]


def plan_tamano(costos, total: int):
    """Por tamaño (LPT): fotos de mayor a menor tamaño en bytes, cada una al índice con menos carga acumulada."""
    orden = sorted(range(len(costos)), key=lambda j: (-costos[j], j))
    carga = [0] * total
    plan = [[] for _ in range(total)]
    for j in orden:
        i = min(range(total), key=lambda k: (carga[k], k))
        plan[i].append(j)
        carga[i] += costos[j]
    return [sorted(p) for p in plan]


def asignar(fotos, total: int, estrategia: str):
    n = len(fotos)
    if estrategia == "bloques":
        return plan_bloques(n, total)
    if estrategia == "ciclica":
        return plan_ciclica(n, total)
    if estrategia == "tamano":
        return plan_tamano([costo_estimado(f) for f in fotos], total)
    raise ValueError(f"estrategia desconocida: {estrategia}")


def detectar_bordes(img_bgr: np.ndarray, umbral: int):
    gris = cv2.cvtColor(img_bgr, cv2.COLOR_BGR2GRAY)
    suave = cv2.GaussianBlur(gris, (5, 5), 1.4)
    gx = cv2.Sobel(suave, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(suave, cv2.CV_32F, 0, 1, ksize=3)
    mag = cv2.magnitude(gx, gy)
    mag = np.clip(mag / (mag.max() + 1e-9) * 255.0, 0, 255).astype(np.uint8)
    _, bordes = cv2.threshold(mag, umbral, 255, cv2.THRESH_BINARY)
    return bordes


def inyectar_fallo(indice: int, run_id: str, salida_raiz: Path):
    """Si FAIL_INDEX == índice, falla (exit 1) solo en el primer intento. El marcador queda en disco."""
    fail = os.environ.get("FAIL_INDEX", "")
    if fail == "" or int(fail) != indice:
        return
    marcador = salida_raiz / ".fallos" / f"{run_id}-{indice}"
    marcador.parent.mkdir(parents=True, exist_ok=True)
    if not marcador.exists():
        marcador.write_text("fallo inyectado en el primer intento\n")
        print(f"[worker {indice}] FALLO INYECTADO (primer intento)", file=sys.stderr, flush=True)
        sys.exit(1)
    print(f"[worker {indice}] reintento: el fallo ya se inyectó antes, continúa", flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--indice", type=int, default=int(os.environ.get("JOB_COMPLETION_INDEX", "0")))
    ap.add_argument("--total", type=int, default=int(os.environ.get("TOTAL", "16")))
    ap.add_argument("--estrategia", default=os.environ.get("STRATEGY", "bloques"), choices=ESTRATEGIAS)
    ap.add_argument("--entrada", default=os.environ.get("INPUT_DIR", "/data/entrada"))
    ap.add_argument("--salida", default=os.environ.get("OUT_DIR", "/data/salida"))
    ap.add_argument("--run-id", default=os.environ.get("RUN_ID", "local"))
    ap.add_argument("--limite", type=int, default=int(os.environ.get("LIMIT", "0")))
    ap.add_argument("--umbral", type=int, default=int(os.environ.get("THRESHOLD", "40")))
    ap.add_argument("--guardar-bordes", action="store_true",
                    default=os.environ.get("SAVE_EDGES", "0") == "1")
    a = ap.parse_args()

    salida_raiz = Path(a.salida)
    destino = salida_raiz / a.run_id
    destino.mkdir(parents=True, exist_ok=True)
    inyectar_fallo(a.indice, a.run_id, salida_raiz)

    t_lista = time.perf_counter()
    fotos = listar_fotos(Path(a.entrada), a.limite)
    list_seconds = time.perf_counter() - t_lista
    if not fotos:
        print(f"No hay fotos en {a.entrada}", file=sys.stderr)
        sys.exit(2)
    plan = asignar(fotos, a.total, a.estrategia)
    mias = plan[a.indice]
    print(f"[worker {a.indice}/{a.total}] estrategia={a.estrategia} fotos={len(mias)} de {len(fotos)}", flush=True)

    dir_bordes = destino / "bordes"
    if a.guardar_bordes:
        dir_bordes.mkdir(exist_ok=True)

    t_ini = time.time()
    p0 = time.perf_counter()
    filas = []
    for j in mias:
        ruta = fotos[j]
        t0 = time.perf_counter()
        tam_bytes = os.stat(ruta).st_size
        try:
            img = cv2.imread(str(ruta), cv2.IMREAD_COLOR)
            if img is None:
                raise ValueError("no se pudo decodificar")
            h, w = img.shape[:2]
            bordes = detectar_bordes(img, a.umbral)
            prop = float(np.count_nonzero(bordes)) / bordes.size
            ms = (time.perf_counter() - t0) * 1000.0
            if a.guardar_bordes:
                cv2.imwrite(str(dir_bordes / f"{j:06d}.png"), bordes)
            filas.append([j, ruta.name, tam_bytes, w, h, w * h, round(ms, 3), round(prop, 6), "ok"])
        except Exception as e:  # archivo dañado: se registra y se sigue
            ms = (time.perf_counter() - t0) * 1000.0
            print(f"[worker {a.indice}] ERROR en {ruta.name}: {e}", file=sys.stderr, flush=True)
            filas.append([j, ruta.name, tam_bytes, 0, 0, 0, round(ms, 3), 0.0, f"error: {e}"])
    total_s = time.perf_counter() - p0
    t_fin = time.time()

    base = destino / f"part-{a.indice:04d}"
    with open(str(base) + ".csv", "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["foto_id", "archivo", "bytes", "ancho", "alto", "pixeles", "ms", "prop_bordes", "estado"])
        wr.writerows(filas)
    with open(str(base) + ".json", "w") as f:
        json.dump({
            "indice": a.indice, "total": a.total, "estrategia": a.estrategia,
            "fotos": len(mias), "errores": sum(1 for r in filas if r[8] != "ok"),
            "tiempo_total_s": round(total_s, 4), "list_seconds": round(list_seconds, 4),
            "inicio_epoch": t_ini, "fin_epoch": t_fin,
            "nodo": os.environ.get("NODE_NAME", socket.gethostname()),
        }, f)
    print(f"[worker {a.indice}] listo en {total_s:.2f} s", flush=True)


if __name__ == "__main__":
    main()
