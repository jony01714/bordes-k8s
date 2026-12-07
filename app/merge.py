#!/usr/bin/env python3
"""Une las partes de una ejecución en resultados.csv y summary.json (con desbalance) y arma un mosaico.

Uso: python app/merge.py <carpeta_de_la_ejecucion> [--mosaico N]
"""
import argparse
import csv
import json
import statistics
from pathlib import Path

import cv2
import numpy as np


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("carpeta", help="p. ej. datos/salida/<run_id>")
    ap.add_argument("--mosaico", type=int, default=12, help="número de imágenes en el mosaico")
    a = ap.parse_args()
    d = Path(a.carpeta)

    filas, partes = [], []
    for pj in sorted(d.glob("part-*.json")):
        partes.append(json.loads(pj.read_text()))
    for pc in sorted(d.glob("part-*.csv")):
        with open(pc, newline="") as f:
            filas.extend(csv.DictReader(f))
    if not partes:
        raise SystemExit(f"No hay partes en {d}")
    filas.sort(key=lambda r: int(r["foto_id"]))

    with open(d / "resultados.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=list(filas[0].keys()))
        wr.writeheader()
        wr.writerows(filas)

    tiempos = [p["tiempo_total_s"] for p in partes]
    media = statistics.mean(tiempos)
    resumen = {
        "partes": len(partes),
        "fotos": len(filas),
        "errores": sum(1 for r in filas if r["estado"] != "ok"),
        "tiempo_parte_min_s": min(tiempos),
        "tiempo_parte_max_s": max(tiempos),
        "tiempo_parte_media_s": round(media, 4),
        # desbalance de carga: tiempo de la parte más lenta / tiempo medio (1.0 = perfecto)
        "desbalance_max_sobre_media": round(max(tiempos) / media, 4) if media else None,
        "cv_tiempos": round(statistics.pstdev(tiempos) / media, 4) if media else None,
        "ventana_pared_s": round(max(p["fin_epoch"] for p in partes) - min(p["inicio_epoch"] for p in partes), 4),
        "pods_por_nodo": {},
        "estrategia": partes[0]["estrategia"],
    }
    for p in partes:
        resumen["pods_por_nodo"][p["nodo"]] = resumen["pods_por_nodo"].get(p["nodo"], 0) + 1
    (d / "summary.json").write_text(json.dumps(resumen, indent=2))

    imgs = sorted((d / "bordes").glob("*.png")) if (d / "bordes").exists() else []
    if imgs:
        paso = max(1, len(imgs) // a.mosaico)
        elegidas = imgs[::paso][: a.mosaico]
        celda = 256
        cols = 4
        filas_m = -(-len(elegidas) // cols)
        lienzo = np.zeros((filas_m * celda, cols * celda), np.uint8)
        for k, ruta in enumerate(elegidas):
            im = cv2.imread(str(ruta), cv2.IMREAD_GRAYSCALE)
            if im is None:
                continue
            h, w = im.shape
            esc = celda / max(h, w)
            im = cv2.resize(im, (max(1, int(w * esc)), max(1, int(h * esc))), interpolation=cv2.INTER_AREA)
            r, c = divmod(k, cols)
            lienzo[r * celda: r * celda + im.shape[0], c * celda: c * celda + im.shape[1]] = im
        cv2.imwrite(str(d / "mosaico.png"), lienzo)
        print(f"mosaico.png con {len(elegidas)} imágenes")
    print(json.dumps(resumen, indent=2))


if __name__ == "__main__":
    main()
