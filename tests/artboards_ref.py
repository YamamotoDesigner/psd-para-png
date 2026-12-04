"""Reference artboard reader — the exact algorithm ported to Swift and C#."""
import struct, sys

def read_artboards(data: bytes):
    if data[:4] != b'8BPS':
        return []
    version = struct.unpack('>H', data[4:6])[0]
    psb = version == 2
    width = struct.unpack('>I', data[18:22])[0]
    height = struct.unpack('>I', data[14:18])[0]
    pos = 26
    def u32(p): return struct.unpack('>I', data[p:p+4])[0]
    def u64(p): return struct.unpack('>Q', data[p:p+8])[0]
    def len_at(p, wide): return (u64(p), p + 8) if wide else (u32(p), p + 4)

    n, pos = len_at(pos, False); pos += n           # color mode data
    n, pos = len_at(pos, False); pos += n           # image resources
    lm_len, pos = len_at(pos, psb)                  # layer & mask info
    if lm_len == 0: return []
    li_len, pos = len_at(pos, psb)                  # layer info
    if li_len == 0: return []
    count = struct.unpack('>h', data[pos:pos+2])[0]; pos += 2
    count = abs(count)
    wide_keys = {b'LMsk', b'Lr16', b'Lr32', b'Layr', b'Mt16', b'Mt32', b'Mtrn',
                 b'Alph', b'FMsk', b'lnk2', b'FEid', b'FXid', b'PxSD'}
    boards = []
    for _ in range(count):
        pos += 16                                   # top,left,bottom,right
        ch = struct.unpack('>H', data[pos:pos+2])[0]; pos += 2
        pos += ch * (2 + (8 if psb else 4))
        pos += 12                                   # sig, blend, opacity, clip, flags, filler
        extra = u32(pos); pos += 4
        end = pos + extra
        p = pos
        n = u32(p); p += 4 + n                      # mask data
        n = u32(p); p += 4 + n                      # blending ranges
        nlen = data[p]; name = data[p+1:p+1+nlen].decode('mac_roman', 'replace')
        p += ((1 + nlen + 3) // 4) * 4
        uname, rect = None, None
        while p + 12 <= end:
            sig = data[p:p+4]
            if sig not in (b'8BIM', b'8B64'):
                p += 1; continue                    # tolerate padding
            key = data[p+4:p+8]
            if psb and key in wide_keys:
                blen = u64(p+8); bstart = p + 16
            else:
                blen = u32(p+8); bstart = p + 12
            block = data[bstart:bstart+blen]
            if key == b'luni' and blen >= 4:
                c = struct.unpack('>I', block[:4])[0]
                uname = block[4:4+2*c].decode('utf-16-be', 'replace').rstrip('\x00')
            elif key in (b'artb', b'artd', b'abdd'):
                rect = artboard_rect(block) or rect
            p = bstart + blen
        if rect:
            boards.append((uname or name, rect))
        pos = end
    # file order = Photoshop creation order (Artboard 1 first)
    out = []
    for name, (l, t, r, b) in boards:
        l, t = max(0, round(l)), max(0, round(t))
        r, b = min(width, round(r)), min(height, round(b))
        if r > l and b > t:
            out.append((name, (l, t, r, b)))
    return out

def artboard_rect(block: bytes):
    i = block.find(b'artboardRect')
    if i < 0: return None
    vals = {}
    for key in (b'Top ', b'Left', b'Btom', b'Rght'):
        j = block.find(key + b'doub', i)
        if j < 0: return None
        vals[key] = struct.unpack('>d', block[j+8:j+16])[0]
    return (vals[b'Left'], vals[b'Top '], vals[b'Rght'], vals[b'Btom'])

if __name__ == '__main__':
    for f in sys.argv[1:]:
        print(f, read_artboards(open(f, 'rb').read()))


# ---------------------------------------------------------------------------
# Fatias (recurso 1050). Exporta só as criadas pelo usuário ou por camada.

def _ustr(data, p):
    n = struct.unpack('>I', data[p:p+4])[0]
    s = data[p+4:p+4+2*n].decode('utf-16-be', 'replace').rstrip('\x00')
    return s, p + 4 + 2 * n

def _find(data, needle, start, end):
    i = data.find(needle, start, end)
    return i if i >= 0 else None

def _desc_number(data, p):
    """Valor numérico após uma chave do descriptor: 'long', 'doub' ou 'UntF'."""
    t = data[p:p+4]
    if t == b'long': return struct.unpack('>i', data[p+4:p+8])[0]
    if t == b'doub': return struct.unpack('>d', data[p+4:p+12])[0]
    if t == b'UntF': return struct.unpack('>d', data[p+8:p+16])[0]
    return None

def _slices_descriptor(data, start, end):
    """Lê as fatias de um descriptor (versões 7/8) por varredura das chaves."""
    key = b'\x00\x00\x00\x07sliceID'
    marks = []
    i = _find(data, key, start, end)
    while i is not None:
        marks.append(i)
        i = _find(data, key, i + 1, end)
    out = []
    for k, m in enumerate(marks):
        seg_end = marks[k + 1] if k + 1 < len(marks) else end
        sid = struct.unpack('>i', data[m+15:m+19])[0] if data[m+11:m+15] == b'long' else -1
        seg = data[m:seg_end]
        origin = 2 if b'userGenerated' in seg else 1 if b'layerGenerated' in seg else 0
        name = ''
        j = seg.find(b'Nm  TEXT')
        if j >= 0:
            name, _ = _ustr(data, m + j + 8)
        b = seg.find(b'\x00\x00\x00\x06bounds')
        rect = None
        if b >= 0:
            vals = []
            for kk in (b'Top ', b'Left', b'Btom', b'Rght'):
                q = seg.find(b'\x00\x00\x00\x00' + kk, b)
                if q < 0: break
                v = _desc_number(data, m + q + 8)
                if v is None: break
                vals.append(v)
            if len(vals) == 4:
                t, l, bt, r = vals
                rect = (l, t, r, bt)
        if rect: out.append((sid, origin, name, rect))
    return out

def _slices_v6(data, p, end):
    p += 16                                         # bounds do grupo
    _, p = _ustr(data, p)                           # nome do grupo
    count = struct.unpack('>I', data[p:p+4])[0]; p += 4
    out = []
    for _ in range(count):
        sid, gid, origin = struct.unpack('>3I', data[p:p+12]); p += 12
        if origin == 1: p += 4                      # id da camada associada
        name, p = _ustr(data, p)
        p += 4                                      # tipo
        l, t, r, b = struct.unpack('>4i', data[p:p+16]); p += 16   # esquerda, topo, direita, base
        for _ in range(4): _, p = _ustr(data, p)    # url, target, message, alt
        p += 1                                      # cell is html
        _, p = _ustr(data, p)                       # cell text
        p += 8 + 4                                  # alinhamentos + cor
        out.append((sid, origin, name, (l, t, r, b)))
    return out

def read_slices(data: bytes, doc_name: str):
    if data[:4] != b'8BPS': return []
    height = struct.unpack('>I', data[14:18])[0]
    width = struct.unpack('>I', data[18:22])[0]
    pos = 26
    pos += struct.unpack('>I', data[pos:pos+4])[0] + 4
    res_len = struct.unpack('>I', data[pos:pos+4])[0]; pos += 4
    end = pos + res_len
    raw = None
    while pos + 12 <= end:
        rid = struct.unpack('>H', data[pos+4:pos+6])[0]
        nlen = data[pos+6]
        p = pos + 6 + ((1 + nlen + 1) // 2) * 2
        size = struct.unpack('>I', data[p:p+4])[0]
        body = p + 4
        if rid == 1050:
            ver = struct.unpack('>I', data[body:body+4])[0]
            if ver == 6: raw = _slices_v6(data, body + 4, body + size)
            elif ver in (7, 8): raw = _slices_descriptor(data, body + 4, body + size)
            break
        pos = body + size + (size & 1)
    if not raw: return []
    # numeração igual à do Photoshop: todas as fatias (menos a 0), de cima para baixo, da esquerda para a direita
    ordered = sorted([s for s in raw if s[0] != 0], key=lambda s: (s[3][1], s[3][0]))
    number = {id(s): n + 1 for n, s in enumerate(ordered)}
    out = []
    for s in raw:
        sid, origin, name, (l, t, r, b) = s
        if origin == 0: continue
        if not name:
            n = number.get(id(s), 0)
            name = f'{doc_name}_{n:02d}'
        l, t = max(0, round(l)), max(0, round(t))
        r, b = min(width, round(r)), min(height, round(b))
        if r > l and b > t: out.append((name, (l, t, r, b)))
    return out
