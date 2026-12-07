#!/usr/bin/env python3
"""Compara kind (resultados/tiempos.csv) contra el clúster k3s (examen/resultados/tiempos-cluster.csv).

Produce en examen/resultados/:
  comparacion.csv / .md        T(p) promedio y desv. est., S(p) = T(1)/T(p), E(p) = S/p y fotos/s, por entorno y estrategia
  comparacion_T_S_E.png        T(p), S(p) y E(p) de kind y del clúster en UNA figura (block y lpt)
  arranque_frio_caliente.csv/.md  resumen de cold_vs_warm.csv (si existe)
  cuello_botella.csv / .md     por (estrategia, p): CPU de los nodos, red, disco y NFS del líder, con un veredicto
  resumen.md                   todo lo anterior junto, para pegar en el README

S y E se calculan con el T(1) de CADA entorno. fotos/s = fotos procesadas / T(p).
Nombres: bloques = block, tamano = lpt (la estrategia ciclica de kind no se usa en el examen).

Uso: python examen/scripts/compare.py [--kind resultados/tiempos.csv] [--cluster examen/resultados/tiempos-cluster.csv]
     [--fotos-kind 100] [--monitor 'examen/resultados/monitor/*.csv'] [--enlace-mbps 1000] [--salida examen/resultados]
"""
import argparse
import csv
import glob
import statistics
from collections import defaultdict
from datetime import datetime
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

RAIZ = Path(__file__).resolve().parents[2]
NOMBRE = {"bloques": "block", "tamano": "lpt"}
# Color = estrategia (paleta categórica validada, ranuras 1 y 2); trazo = entorno.
COLOR = {"block": "#257de0", "lpt": "#f47230"}
TRAZO = {"kind": dict(ls="--", marker="s", mfc="white"), "cluster": dict(ls="-", marker="o")}
TINTA, TINTA2, REJILLA = "#191919", "#666666", "#e5e5e5"


def leer_tiempos(ruta, entorno, fotos_fijas=None):
    """-> lista de dicts con entorno, estrategia (block/lpt), p, rep, T, fotos, inicio, fin, nodos."""
    filas = []
    with open(ruta, newline="") as f:
        for r in csv.DictReader(f):
            if r["estrategia"] not in NOMBRE:
                continue
            filas.append({
                "entorno": entorno, "estrategia": NOMBRE[r["estrategia"]], "p": int(r["p"]), "rep": int(r["rep"]),
                "T": float(r["T_s"]), "fotos": int(r.get("fotos") or fotos_fijas or 0),
                "inicio": r.get("inicio_utc"), "fin": r.get("fin_utc"), "nodos": r.get("nodos", ""),
            })
    return filas


def tabla_escalamiento(corridas):
    grupos = defaultdict(list)
    for c in corridas:
        grupos[(c["entorno"], c["estrategia"], c["p"])].append(c)
    filas = []
    for (ent, est, p), cs in sorted(grupos.items()):
        ts = [c["T"] for c in cs]
        base = grupos.get((ent, est, 1))
        T1 = statistics.mean(c["T"] for c in base) if base else None
        Tp = statistics.mean(ts)
        S = T1 / Tp if T1 else None
        fotos = statistics.mean(c["fotos"] for c in cs)
        filas.append({
            "entorno": ent, "estrategia": est, "p": p, "n_rep": len(ts), "fotos": round(fotos),
            "T_promedio_s": round(Tp, 2), "T_desv_est_s": round(statistics.stdev(ts), 2) if len(ts) > 1 else None,
            "speedup": round(S, 3) if S else None, "eficiencia": round(S / p, 3) if S else None,
            "fotos_por_s": round(fotos / Tp, 3) if Tp else None,
            "nodos_ejemplo": cs[0]["nodos"],
        })
    return filas


def figura(filas, ruta):
    fig, ax = plt.subplots(1, 3, figsize=(13, 4.2))
    ps_todos = sorted({r["p"] for r in filas})
    ax[1].plot(ps_todos, ps_todos, color=TINTA2, lw=1, ls=":", label="ideal")
    ax[2].axhline(1.0, color=TINTA2, lw=1, ls=":", label="ideal")
    for ent in ("kind", "cluster"):
        for est in ("block", "lpt"):
            rs = sorted((r for r in filas if r["entorno"] == ent and r["estrategia"] == est), key=lambda r: r["p"])
            if not rs:
                continue
            ps = [r["p"] for r in rs]
            estilo = dict(color=COLOR[est], lw=2, ms=8, label=f"{ent} · {est}", **TRAZO[ent])
            ax[0].errorbar(ps, [r["T_promedio_s"] for r in rs], yerr=[r["T_desv_est_s"] or 0 for r in rs],
                           capsize=3, elinewidth=1, **estilo)
            con_s = [r for r in rs if r["speedup"] is not None]
            ax[1].plot([r["p"] for r in con_s], [r["speedup"] for r in con_s], **estilo)
            ax[2].plot([r["p"] for r in con_s], [r["eficiencia"] for r in con_s], **estilo)
    titulos = ("T(p): tiempo del Job [s]", "S(p) = T(1) / T(p)", "E(p) = S(p) / p")
    for a, t in zip(ax, titulos):
        a.set_title(t, color=TINTA, fontsize=11, loc="left")
        a.set_xlabel("pods en paralelo (p)", color=TINTA2)
        a.set_xscale("log", base=2)
        a.set_xticks(ps_todos)
        a.get_xaxis().set_major_formatter(matplotlib.ticker.ScalarFormatter())
        a.grid(color=REJILLA, lw=0.8)
        a.tick_params(colors=TINTA2)
        for s in ("top", "right"):
            a.spines[s].set_visible(False)
        for s in ("left", "bottom"):
            a.spines[s].set_color(REJILLA)
    ax[0].set_ylim(bottom=0)
    ax[2].set_ylim(0, 1.1)
    ax[1].legend(frameon=False, fontsize=9)
    fig.suptitle("kind (1 equipo, 100 fotos) frente a clúster k3s multinodo · color = estrategia, trazo = entorno",
                 color=TINTA, fontsize=11, x=0.01, ha="left")
    fig.tight_layout()
    fig.savefig(ruta, dpi=150)
    plt.close(fig)


def a_md(filas, campos=None):
    campos = campos or list(filas[0].keys())
    lineas = ["| " + " | ".join(campos) + " |", "|" + "---|" * len(campos)]
    lineas += ["| " + " | ".join("" if r.get(c) is None else str(r[c]) for c in campos) + " |" for r in filas]
    return "\n".join(lineas) + "\n"


def frio_caliente(ruta):
    if not Path(ruta).exists():
        return None
    grupos = defaultdict(list)
    with open(ruta, newline="") as f:
        for r in csv.DictReader(f):
            if r["modo"] in ("frio", "caliente"):
                grupos[(r["modo"], r["nodo"])].append(r)
    filas = []
    for (modo, nodo), rs in sorted(grupos.items()):
        arr = [float(r["arranque_s"]) for r in rs]
        pull = [float(r["pull_s"] or 0) for r in rs]
        tam = next((int(r["tamano_imagen"]) for r in rs if r["tamano_imagen"]), None)
        filas.append({"modo": modo, "nodo": nodo, "n": len(rs), "arranque_promedio_s": round(statistics.mean(arr), 2),
                      "arranque_min_s": min(arr), "arranque_max_s": max(arr),
                      "pull_promedio_s": round(statistics.mean(pull), 3),
                      "imagen_MB": round(tam / 1e6, 1) if tam else None})
    return filas


# ---------- cuello de botella ----------
def epoch_iso(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%S%z").timestamp() if s else None


def tasas_monitor(patron):
    """Contadores acumulados -> tasas por intervalo y nodo."""
    crudos = defaultdict(list)
    for ruta in sorted(glob.glob(patron)):
        with open(ruta, newline="") as f:
            for r in csv.DictReader(f):
                crudos[r["nodo"]].append({k: (v if k == "nodo" else float(v)) for k, v in r.items()})
    out = []
    for nodo, ms in crudos.items():
        ms.sort(key=lambda m: (m["epoch"], m["uptime"]))
        for a, b in zip(ms, ms[1:]):
            dt = b["uptime"] - a["uptime"]
            if dt <= 0 or dt > 30:  # reinicio del muestreador o hueco entre corridas
                continue
            cpu = ["cpu_user", "cpu_nice", "cpu_system", "cpu_idle", "cpu_iowait", "cpu_irq", "cpu_softirq", "cpu_steal"]
            d = {k: b[k] - a[k] for k in cpu}
            total = sum(d.values())
            if total <= 0:
                continue

            def tasa(k):
                v = b[k] - a[k]
                return v / dt if v >= 0 else 0.0  # contador reiniciado (p. ej. se desmontó el NFS)

            busy = total - d["cpu_idle"] - d["cpu_iowait"]
            out.append({
                "nodo": nodo, "t": (a["epoch"] + b["epoch"]) / 2, "ncpu": b["ncpu"],
                "cpu_pct": 100 * busy / total, "iowait_pct": 100 * d["cpu_iowait"] / total,
                "nucleos_ocupados": b["ncpu"] * busy / total,
                "net_rx_MBps": tasa("net_rx_bytes") / 1e6, "net_tx_MBps": tasa("net_tx_bytes") / 1e6,
                "disk_read_MBps": tasa("disk_read_sectors") * 512 / 1e6,
                "disk_util_pct": min(100.0, tasa("disk_io_ms") / 10),  # ms de E/S por s -> %
                "nfs_cli_read_MBps": tasa("nfs_cli_read_bytes") / 1e6,
                "nfsd_read_MBps": tasa("nfsd_read_bytes") / 1e6,
                "nfsd_total": b["nfsd_read_bytes"] + b["nfsd_write_bytes"],
            })
    return out


def cuello_botella(corridas, muestras, lider, enlace_MBps):
    if not lider:  # el líder es el nodo cuyo servidor NFS tiene tráfico
        tot = defaultdict(float)
        for m in muestras:
            tot[m["nodo"]] = max(tot[m["nodo"]], m["nfsd_total"])
        lider = max(tot, key=tot.get) if tot and max(tot.values()) > 0 else None
    grupos = defaultdict(list)
    for c in corridas:
        if c["entorno"] != "cluster" or not c["inicio"]:
            continue
        t0, t1 = epoch_iso(c["inicio"]), epoch_iso(c["fin"])
        ventana = [m for m in muestras if t0 <= m["t"] <= t1]
        if not ventana:
            continue
        por_nodo = defaultdict(list)
        for m in ventana:
            por_nodo[m["nodo"]].append(m)
        prom = {n: {k: statistics.mean(x[k] for x in ms) for k in ms[0] if k not in ("nodo",)}
                for n, ms in por_nodo.items()}
        # núcleos ocupados en todo el clúster (suma de los promedios de cada nodo en la ventana)
        nuc = sum(v["nucleos_ocupados"] for v in prom.values())
        workers_cpu = [v["cpu_pct"] for v in prom.values()]
        L = prom.get(lider, {})
        grupos[(c["estrategia"], c["p"])].append({
            "cpu_max_nodo_pct": max(workers_cpu),
            "cpu_prom_nodos_pct": statistics.mean(workers_cpu),
            "nucleos_ocupados": nuc,
            "net_rx_max_MBps": max(v["net_rx_MBps"] for v in prom.values()),
            "nfs_cli_read_total_MBps": sum(v["nfs_cli_read_MBps"] for v in prom.values()),
            "nfsd_read_MBps": L.get("nfsd_read_MBps", 0.0),
            "lider_disk_util_pct": L.get("disk_util_pct", 0.0),
            "lider_disk_read_MBps": L.get("disk_read_MBps", 0.0),
            "lider_iowait_pct": L.get("iowait_pct", 0.0),
        })
    filas = []
    for (est, p), rs in sorted(grupos.items()):
        f = {"estrategia": est, "p": p, "n_rep": len(rs)}
        for k in rs[0]:
            f[k] = round(statistics.mean(r[k] for r in rs), 2)
        if f["cpu_max_nodo_pct"] >= 85:
            v = "CPU de los nodos (algún nodo >= 85 %)"
        elif f["net_rx_max_MBps"] >= 0.7 * enlace_MBps:
            v = "red (>= 70 % del enlace)"
        elif f["lider_disk_util_pct"] >= 80 or f["lider_iowait_pct"] >= 20:
            v = "disco/NFS del líder"
        elif f["nucleos_ocupados"] >= 0.8 * p:
            v = "cómputo: cada pod usa su núcleo (escala con p)"
        else:
            v = "nada saturado: arranque de pods / coordinación del Job"
        f["veredicto"] = v
        filas.append(f)
    return filas, lider


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kind", default=str(RAIZ / "resultados/tiempos.csv"))
    ap.add_argument("--fotos-kind", type=int, default=100, help="fotos por Job en el barrido de kind")
    ap.add_argument("--cluster", default=str(RAIZ / "examen/resultados/tiempos-cluster.csv"))
    ap.add_argument("--monitor", default=str(RAIZ / "examen/resultados/monitor/*.csv"))
    ap.add_argument("--frio", default=str(RAIZ / "examen/resultados/cold_vs_warm.csv"))
    ap.add_argument("--lider", default=None, help="nombre del nodo líder (si no, se detecta por el tráfico NFS)")
    ap.add_argument("--enlace-mbps", type=float, default=1000.0, help="velocidad del enlace entre nodos (Mbit/s)")
    ap.add_argument("--salida", default=str(RAIZ / "examen/resultados"))
    a = ap.parse_args()
    out = Path(a.salida)
    out.mkdir(parents=True, exist_ok=True)

    corridas = leer_tiempos(a.kind, "kind", a.fotos_kind)
    if Path(a.cluster).exists():
        corridas += leer_tiempos(a.cluster, "cluster")
    else:
        print(f"(sin {a.cluster}: solo kind)")
    filas = tabla_escalamiento(corridas)
    campos = ["entorno", "estrategia", "p", "n_rep", "fotos", "T_promedio_s", "T_desv_est_s", "speedup",
              "eficiencia", "fotos_por_s", "nodos_ejemplo"]
    with open(out / "comparacion.csv", "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=campos)
        wr.writeheader()
        wr.writerows(filas)
    md = ["# kind frente a clúster k3s\n", "## Escalamiento (S y E respecto al T(1) de cada entorno)\n",
          a_md(filas, campos)]
    figura(filas, out / "comparacion_T_S_E.png")
    md.append("\n![T, S y E](comparacion_T_S_E.png)\n")

    mejores = {}
    for r in filas:
        k = r["entorno"]
        if r["fotos_por_s"] and (k not in mejores or r["fotos_por_s"] > mejores[k]["fotos_por_s"]):
            mejores[k] = r
    md.append("\n## Rendimiento máximo (fotos/s)\n")
    for k, r in mejores.items():
        md.append(f"- **{k}**: {r['fotos_por_s']} fotos/s con {r['estrategia']} y p = {r['p']} "
                  f"(T = {r['T_promedio_s']} s, {r['fotos']} fotos)\n")

    fc = frio_caliente(a.frio)
    if fc:
        with open(out / "arranque_frio_caliente.csv", "w", newline="") as f:
            wr = csv.DictWriter(f, fieldnames=list(fc[0].keys()))
            wr.writeheader()
            wr.writerows(fc)
        (out / "arranque_frio_caliente.md").write_text(a_md(fc))
        md += ["\n## Arranque de pod: nodo sin la imagen (frío) frente a nodo con la imagen (caliente)\n", a_md(fc)]
        f_ = [r["arranque_promedio_s"] for r in fc if r["modo"] == "frio"]
        c_ = [r["arranque_promedio_s"] for r in fc if r["modo"] == "caliente"]
        if f_ and c_:
            md.append(f"\nDiferencia frío − caliente: {statistics.mean(f_) - statistics.mean(c_):.1f} s por pod "
                      "(se paga una vez por nodo; el calentamiento del barrido la deja fuera de T(p)).\n")

    muestras = tasas_monitor(a.monitor)
    if muestras:
        cb, lider = cuello_botella(corridas, muestras, a.lider, a.enlace_mbps * 1e6 / 8 / 1e6)
        if cb:
            with open(out / "cuello_botella.csv", "w", newline="") as f:
                wr = csv.DictWriter(f, fieldnames=list(cb[0].keys()))
                wr.writeheader()
                wr.writerows(cb)
            (out / "cuello_botella.md").write_text(a_md(cb))
            md += [f"\n## Cuello de botella (promedio de la ventana de cada Job; líder = {lider}, "
                   f"enlace = {a.enlace_mbps:.0f} Mbit/s)\n", a_md(cb)]
    else:
        print("(sin muestras de monitor: no se calcula el cuello de botella)")

    (out / "resumen.md").write_text("".join(md))
    print("".join(md))


if __name__ == "__main__":
    main()
