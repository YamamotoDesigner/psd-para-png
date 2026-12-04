"""Confere as exportações do app contra a referência do psd-tools.

Uso: python verify.py <pasta-com-os-psds-ja-exportados>
"""
import os
import sys

import numpy as np
from PIL import Image
from psd_tools import PSDImage
from psd_tools.constants import Resource


def user_slices(psd, doc):
    """Fatias do usuário pela leitura do psd-tools (referência independente)."""
    r = psd.image_resources.get_data(Resource.SLICES)
    if r is None:
        return []
    if r.version == 6:
        items = [(i.slice_id, i.origin, i.name, tuple(i.bbox)) for i in r.data.items]
    else:
        items = []
        for it in r.data[b"slices"]:
            o = {b"userGenerated": 2, b"layerGenerated": 1}.get(getattr(it[b"origin"], "enum", b""), 0)
            b = it[b"bounds"]
            items.append((it[b"sliceID"], o, (getattr(it.get(b"Nm  "), "value", it.get(b"Nm  ")) or "").rstrip("\x00"),
                          (b[b"Left"], b[b"Top "], b[b"Rght"], b[b"Btom"])))
    ordered = sorted([i for i in items if i[0] != 0], key=lambda i: (i[3][1], i[3][0]))
    number = {i[0]: n + 1 for n, i in enumerate(ordered)}
    w, h = psd.size
    out = []
    for sid, origin, name, (l, t, r_, b) in items:
        if origin == 0:
            continue
        name = name or f"{doc}_{number[sid]:02d}"
        l, t, r_, b = max(0, l), max(0, t), min(w, r_), min(h, b)
        if r_ > l and b > t:
            out.append((name, (l, t, r_, b)))
    return out

folder = sys.argv[1]
problems = []
checked = 0

for fname in sorted(os.listdir(folder)):
    if not fname.lower().endswith(".psd"):
        continue
    path = os.path.join(folder, fname)
    base = os.path.splitext(path)[0]
    psd = PSDImage.open(path)
    merged = psd.topil().convert("RGBA")
    slices = user_slices(psd, os.path.basename(base))
    boards = [l for l in psd if l.kind == "artboard"]

    if slices:
        expected = [(os.path.join(base, name + ".png"), merged.crop(rect)) for name, rect in slices]
    elif boards:
        expected = []
        for b in boards:
            l, t, r, btm = b.bbox
            expected.append((os.path.join(base, b.name + ".png"), merged.crop((l, t, r, btm))))
    else:
        expected = [(base + ".png", merged)]

    for out, ref in expected:
        checked += 1
        if not os.path.exists(out):
            problems.append(f"FALTANDO {out}")
            continue
        got = Image.open(out).convert("RGBA")
        if got.size != ref.size:
            problems.append(f"TAMANHO  {out}: {got.size} (esperado {ref.size})")
            continue
        a = np.asarray(got).astype(int)
        b = np.asarray(ref).astype(int)
        diff = np.abs(a - b)[..., :3].mean()
        status = "ok" if diff < 6 else "DIFERENTE"
        print(f"{status:9} {os.path.relpath(out, folder)}  {got.size[0]}x{got.size[1]}  diferença média {diff:.2f}")
        if diff >= 6:
            problems.append(f"PIXELS   {out}: diferença média {diff:.2f}")

print(f"\n{checked} arquivos conferidos, {len(problems)} problema(s)")
for p in problems:
    print("  " + p)
sys.exit(1 if problems or checked == 0 else 0)
