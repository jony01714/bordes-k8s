#!/usr/bin/env python3
"""Toma tiempos.csv y produce la tabla de speedup/eficiencia/fracción serial/desbalance y la gráfica.

tiempos.csv: estrategia,p,rep,T_s   (T_s = completionTime - startTime del Job)
T(p) = PROMEDIO de las repeticiones (la especificación pide reportar el promedio). Columnas extra: desviación estándar
muestral, coeficiente de variación (desv. est. / promedio), mediana, mínimo y máximo. S, E y f se calculan con el promedio.
Desbalance I = max(t_i) / promedio(t_i), con t_i = tiempo_total_s de cada part-XXXX.json de la ejecución
(datos/salida/bordes-<estrategia>-p<p>-r<rep>/); se reporta el promedio de I entre repeticiones.
Además escribe:
- arranque.csv: por ejecución, T, suma del cómputo de las partes, list_seconds medio y retraso entre el startTime del Job
  y el inicio_epoch de la primera parte (startTime sale de job-status.yaml, resolución 1 s).
- costo_vs_tamano.csv/.txt: ms reales por foto frente a bytes y a píxeles (correlación de Pearson) en una ejecución.
Uso: python scripts/analyze.py resultados/tiempos.csv [--salida resultados] [--partes datos/salida]
                                [--corrida-costo bordes-bloques-p1-r1]
"""
import argparse
import csv
import json
import statistics
from collections import defaultdict
from datetime import datetime
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


def desbalance(carpeta: Path):
    """I = max(t_i) / promedio(t_i) con los tiempo_total_s de los part-XXXX.json; None si no hay partes."""
    tiempos = [json.loads(pj.read_text())["tiempo_total_s"] for pj in sorted(carpeta.glob("part-*.json"))]
    if not tiempos or statistics.mean(tiempos) == 0:
        return None
    return max(tiempos) / statistics.mean(tiempos)


def leer_partes(carpeta: Path):
    return [json.loads(pj.read_text()) for pj in sorted(carpeta.glob("part-*.json"))]


def start_time_epoch(carpeta: Path):
    """status.startTime del Job, leído de job-status.yaml (guardado por ejecutar-job.sh)."""
    for linea in (carpeta / "job-status.yaml").read_text().splitlines():
        if linea.strip().startswith("startTime:"):
            valor = linea.split(":", 1)[1].strip().strip('"')
            return datetime.strptime(valor, "%Y-%m-%dT%H:%M:%S%z").timestamp()  # "Z" = UTC
    return None


def escribir_arranque(corridas, partes_raiz: Path, out: Path):
    filas = []
    for c in corridas:
        carpeta = partes_raiz / f"bordes-{c['estrategia']}-p{c['p']}-r{c['rep']}"
        partes = leer_partes(carpeta)
        st = start_time_epoch(carpeta) if (carpeta / "job-status.yaml").exists() else None
        if not partes or st is None:
            continue
        filas.append({
            "estrategia": c["estrategia"], "p": c["p"], "rep": c["rep"], "T_s": c["T_s"],
            "suma_computo_partes_s": round(sum(x["tiempo_total_s"] for x in partes), 3),
            "list_seconds_medio": round(statistics.mean(x["list_seconds"] for x in partes), 4),
            "retraso_startTime_a_primera_parte_s": round(min(x["inicio_epoch"] for x in partes) - st, 3),
            "partes": len(partes),
        })
    with open(out / "arranque.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=list(filas[0].keys()))
        wr.writeheader()
        wr.writerows(filas)


def escribir_costo_vs_tamano(carpeta: Path, out: Path):
    filas = []
    for pc in sorted(carpeta.glob("part-*.csv")):
        with open(pc, newline="") as f:
            filas.extend(r for r in csv.DictReader(f) if r["estado"] == "ok")
    filas.sort(key=lambda r: int(r["foto_id"]))
    ms = [float(r["ms"]) for r in filas]
    b = [int(r["bytes"]) for r in filas]
    px = [int(r["pixeles"]) for r in filas]
    with open(out / "costo_vs_tamano.csv", "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["archivo", "bytes", "pixeles", "ms"])
        wr.writerows([r["archivo"], r["bytes"], r["pixeles"], r["ms"]] for r in filas)
    r_b = statistics.correlation(ms, b)
    r_px = statistics.correlation(ms, px)
    texto = (
        f"Ejecución: {carpeta.name} ({len(filas)} fotos con estado ok)\n"
        f"Correlación de Pearson ms vs bytes:   r = {r_b:.4f}\n"
        f"Correlación de Pearson ms vs pixeles: r = {r_px:.4f}\n"
        f"ms por foto: mín {min(ms):.3f}, máx {max(ms):.3f}, promedio {statistics.mean(ms):.3f}\n"
    )
    (out / "costo_vs_tamano.txt").write_text(texto)
    print(texto)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tiempos")
    ap.add_argument("--salida", default=None)
    ap.add_argument("--partes", default="datos/salida", help="carpeta con las salidas de cada ejecución")
    ap.add_argument("--corrida-costo", default="bordes-bloques-p1-r1", help="ejecución para costo_vs_tamano")
    a = ap.parse_args()
    out = Path(a.salida) if a.salida else Path(a.tiempos).parent
    out.mkdir(parents=True, exist_ok=True)

    datos = defaultdict(list)  # (estrategia, p) -> [T...]
    desbalances = defaultdict(list)  # (estrategia, p) -> [I por repetición]
    corridas = []
    with open(a.tiempos, newline="") as f:
        for r in csv.DictReader(f):
            corridas.append({"estrategia": r["estrategia"], "p": int(r["p"]), "rep": int(r["rep"]),
                             "T_s": float(r["T_s"])})
            clave = (r["estrategia"], int(r["p"]))
            datos[clave].append(float(r["T_s"]))
            I = desbalance(Path(a.partes) / f"bordes-{r['estrategia']}-p{r['p']}-r{r['rep']}")
            if I is not None:
                desbalances[clave].append(I)

    estrategias = sorted({e for e, _ in datos})
    filas = []
    for e in estrategias:
        ps = sorted(p for (ee, p) in datos if ee == e)
        T1 = statistics.mean(datos[(e, 1)]) if (e, 1) in datos else None
        for p in ps:
            ts = datos[(e, p)]
            Tp = statistics.mean(ts)
            Is = desbalances.get((e, p), [])
            S = T1 / Tp if T1 else None
            E = S / p if S is not None else None
            f_serial = None
            if S is not None and p > 1:
                f_serial = (1 / S - 1 / p) / (1 - 1 / p)  # Amdahl despejando f
            filas.append({
                "estrategia": e, "p": p, "n_rep": len(ts),
                "T_promedio_s": round(Tp, 3),
                "T_desv_est_s": round(statistics.stdev(ts), 3) if len(ts) > 1 else None,
                "T_cv": round(statistics.stdev(ts) / Tp, 3) if len(ts) > 1 else None,
                "T_mediana_s": round(statistics.median(ts), 3),
                "T_min_s": round(min(ts), 3), "T_max_s": round(max(ts), 3),
                "speedup": None if S is None else round(S, 3),
                "eficiencia": None if E is None else round(E, 3),
                "fraccion_serial": None if f_serial is None else round(f_serial, 3),
                "desbalance_I": round(statistics.mean(Is), 3) if Is else None,
            })

    campos = list(filas[0].keys())
    with open(out / "tabla.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=campos)
        wr.writeheader()
        wr.writerows(filas)
    with open(out / "tabla.md", "w") as f:
        f.write("| " + " | ".join(campos) + " |\n|" + "---|" * len(campos) + "\n")
        for r in filas:
            f.write("| " + " | ".join("" if r[c] is None else str(r[c]) for c in campos) + " |\n")

    fig, ax = plt.subplots(1, 2, figsize=(10, 4))
    pmax = max(r["p"] for r in filas)
    ax[0].plot([1, pmax], [1, pmax], "k--", lw=1, label="ideal")
    for e in estrategias:
        rs = [r for r in filas if r["estrategia"] == e and r["speedup"] is not None]
        ax[0].plot([r["p"] for r in rs], [r["speedup"] for r in rs], "o-", label=e)
        ax[1].plot([r["p"] for r in rs], [r["eficiencia"] for r in rs], "o-", label=e)
    ax[0].set_xlabel("pods en paralelo (p)")
    ax[0].set_ylabel("speedup S(p)")
    ax[0].set_title("Speedup")
    ax[1].set_xlabel("pods en paralelo (p)")
    ax[1].set_ylabel("eficiencia E(p)")
    ax[1].set_title("Eficiencia")
    ax[1].set_ylim(0, 1.1)
    for x in ax:
        x.grid(alpha=0.3)
        x.legend()
    fig.tight_layout()
    fig.savefig(out / "speedup_eficiencia.png", dpi=150)
    print((out / "tabla.md").read_text())
    escribir_arranque(corridas, Path(a.partes), out)
    escribir_costo_vs_tamano(Path(a.partes) / a.corrida_costo, out)


if __name__ == "__main__":
    main()
