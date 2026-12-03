"""Confere as exportações do app contra a referência do psd-tools.

Uso: python verify.py <pasta-com-os-psds-ja-exportados>
"""
import os
import sys

import numpy as np
from PIL import Image
from psd_tools import PSDImage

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
    boards = [l for l in psd if l.kind == "artboard"]

    if not boards:
        out = base + ".png"
        expected = [(out, merged)]
    else:
        expected = []
        for b in boards:
            l, t, r, btm = b.bbox
            expected.append((os.path.join(base, b.name + ".png"), merged.crop((l, t, r, btm))))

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
