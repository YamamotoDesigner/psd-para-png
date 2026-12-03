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
