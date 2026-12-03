using System.Buffers.Binary;
using System.IO;
using System.IO.MemoryMappedFiles;
using System.Text;

namespace PsdParaPng;

/// Lê nome e retângulo de cada prancheta direto da seção de camadas do PSD/PSB.
internal static class ArtboardReader
{
    public sealed record Board(string Name, int X, int Y, int W, int H);
    public sealed record Info(int Width, int Height, List<Board> Boards);

    private static readonly HashSet<string> WideKeys = new()
    {
        "LMsk", "Lr16", "Lr32", "Layr", "Mt16", "Mt32", "Mtrn", "Alph", "FMsk", "lnk2", "FEid", "FXid", "PxSD"
    };

    public static Info? Read(string path)
    {
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            long length = fs.Length;
            using var map = MemoryMappedFile.CreateFromFile(fs, null, 0, MemoryMappedFileAccess.Read, HandleInheritability.None, false);
            using var view = map.CreateViewAccessor(0, 0, MemoryMappedFileAccess.Read);
            return Parse(new Reader(view, length));
        }
        catch
        {
            return null;
        }
    }

    private sealed class Reader
    {
        private readonly MemoryMappedViewAccessor _v;
        private readonly long _len;
        public Reader(MemoryMappedViewAccessor v, long len) { _v = v; _len = len; }

        public int U8(long p)
        {
            if (p < 0 || p >= _len) throw new InvalidDataException();
            return _v.ReadByte(p);
        }
        public int U16(long p) => U8(p) << 8 | U8(p + 1);
        public long U32(long p) => (long)U16(p) << 16 | (uint)U16(p + 2);
        public long U64(long p)
        {
            long hi = U32(p), lo = U32(p + 4);
            if (hi >= 0x7fff_ffff) throw new InvalidDataException();
            return hi << 32 | lo;
        }
        public byte[] Bytes(long p, long n)
        {
            if (p < 0 || n < 0 || n > 64 * 1024 * 1024 || p + n > _len) throw new InvalidDataException();
            var buf = new byte[n];
            _v.ReadArray(p, buf, 0, (int)n);
            return buf;
        }
        public string Tag(long p) => Encoding.ASCII.GetString(Bytes(p, 4));
    }

    private static Info Parse(Reader r)
    {
        if (r.Tag(0) != "8BPS") throw new InvalidDataException();
        bool psb = r.U16(4) == 2;
        int height = (int)r.U32(14);
        int width = (int)r.U32(18);
        int lw = psb ? 8 : 4;
        long Len(long p) => psb ? r.U64(p) : r.U32(p);

        long pos = 26;
        pos += r.U32(pos) + 4;                        // dados de modo de cor
        pos += r.U32(pos) + 4;                        // recursos de imagem
        long layerMaskLen = Len(pos); pos += lw;
        var empty = new Info(width, height, new List<Board>());
        if (layerMaskLen == 0) return empty;
        long layerInfoLen = Len(pos); pos += lw;
        if (layerInfoLen == 0) return empty;
        int count = r.U16(pos); pos += 2;
        if (count >= 0x8000) count = 0x10000 - count;

        var boards = new List<(string name, double l, double t, double rt, double b)>();
        for (int i = 0; i < count; i++)
        {
            pos += 16;                                // top, left, bottom, right
            int channels = r.U16(pos); pos += 2;
            pos += channels * (2 + lw);
            pos += 12;                                // assinatura, blend, opacidade, flags
            long extra = r.U32(pos); pos += 4;
            long end = pos + extra;
            long p = pos;
            p += r.U32(p) + 4;                        // máscara
            p += r.U32(p) + 4;                        // blending ranges
            int nameLen = r.U8(p);
            string name = Encoding.Latin1.GetString(r.Bytes(p + 1, nameLen));
            p += (1 + nameLen + 3) / 4 * 4;

            (double l, double t, double rt, double b)? rect = null;
            while (p + 12 <= end)
            {
                string sig = r.Tag(p);
                if (sig != "8BIM" && sig != "8B64") { p++; continue; }
                string key = r.Tag(p + 4);
                long blockLen, start;
                if (psb && WideKeys.Contains(key)) { blockLen = r.U64(p + 8); start = p + 16; }
                else { blockLen = r.U32(p + 8); start = p + 12; }

                if (key == "luni" && blockLen >= 4)
                {
                    long chars = r.U32(start);
                    var raw = r.Bytes(start + 4, Math.Min(chars * 2, blockLen - 4));
                    name = Encoding.BigEndianUnicode.GetString(raw).TrimEnd('\0');
                }
                else if (key is "artb" or "artd" or "abdd")
                {
                    var found = ArtboardRect(r.Bytes(start, blockLen));
                    if (found != null) rect = found;
                }
                p = start + blockLen;
            }
            if (rect is { } rc) boards.Add((name, rc.l, rc.t, rc.rt, rc.b));
            pos = end;
        }

        var result = new List<Board>();
        foreach (var (name, l0, t0, r0, b0) in boards)
        {
            int l = (int)Math.Max(0, Math.Round(l0)), t = (int)Math.Max(0, Math.Round(t0));
            int rr = (int)Math.Min(width, Math.Round(r0)), bb = (int)Math.Min(height, Math.Round(b0));
            if (rr > l && bb > t) result.Add(new Board(name, l, t, rr - l, bb - t));
        }
        return new Info(width, height, result);
    }

    private static (double l, double t, double rt, double b)? ArtboardRect(byte[] block)
    {
        int i = Find(block, Encoding.ASCII.GetBytes("artboardRect"), 0);
        if (i < 0) return null;
        var v = new double[4];
        string[] keys = { "Top ", "Left", "Btom", "Rght" };
        for (int k = 0; k < 4; k++)
        {
            int j = Find(block, Encoding.ASCII.GetBytes(keys[k] + "doub"), i);
            if (j < 0 || j + 16 > block.Length) return null;
            v[k] = BinaryPrimitives.ReadDoubleBigEndian(block.AsSpan(j + 8, 8));
        }
        return (v[1], v[0], v[3], v[2]);
    }

    private static int Find(byte[] hay, byte[] needle, int from)
    {
        if (from >= hay.Length) return -1;
        int k = hay.AsSpan(from).IndexOf(needle);
        return k < 0 ? -1 : k + from;
    }
}

internal static class FileNames
{
    private static readonly HashSet<string> Reserved = new(StringComparer.OrdinalIgnoreCase)
    {
        "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
    };

    public static string Safe(string s)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var sb = new StringBuilder();
        foreach (var c in s) sb.Append(invalid.Contains(c) || char.IsControl(c) ? '-' : c);
        var name = sb.ToString().Trim().TrimEnd('.').TrimStart('.').Trim();
        if (name.Length == 0) name = "Prancheta";
        if (Reserved.Contains(name)) name += "_";
        return name.Length > 120 ? name[..120] : name;
    }

    public static string Unique(string baseName, HashSet<string> used)
    {
        var name = baseName;
        int n = 2;
        while (!used.Add(name)) name = $"{baseName} {n++}";
        return name;
    }
}
