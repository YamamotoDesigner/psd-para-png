using System.Collections.ObjectModel;
using System.ComponentModel;
using System.IO;
using System.Media;
using System.Windows;
using System.Windows.Media;
using ImageMagick;

namespace PsdParaPng;

public abstract record Outcome
{
    public sealed record Saved(string FilePath) : Outcome;
    public sealed record Boards(string FolderPath, int Count, string Noun) : Outcome;

    public static string CountLabel(int n, string noun) => n == 1 ? $"1 {noun}" : $"{n} {noun}s";
    public sealed record Failed(string Message) : Outcome;
}

internal static class Palette
{
    public static readonly Brush Blue = Make(0x3D, 0x7B, 0xFF);
    public static readonly Brush Line = Make(0x33, 0x39, 0x4D);
    public static readonly Brush ZoneFill = Make(0x10, 0x14, 0x20);
    public static readonly Brush HoverFill = Make(0x13, 0x20, 0x40);
    public static readonly Brush Working = Make(0x3A, 0x41, 0x5A);
    public static readonly Brush Green = Make(0x3D, 0xDC, 0x97);
    public static readonly Brush Orange = Make(0xFF, 0xB0, 0x3B);
    public static readonly Brush Muted = Make(0x8B, 0x93, 0xAD);

    private static Brush Make(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }
}

public sealed class ConversionItem : INotifyPropertyChanged
{
    public ConversionItem(string source)
    {
        Source = source;
        Title = Path.GetFileName(source);
    }

    public string Source { get; }
    public string Title { get; private set; }
    public string Subtitle { get; private set; } = "";
    public string Glyph { get; private set; } = "…";
    public Brush Dot { get; private set; } = Palette.Working;
    public string? RevealPath { get; private set; }
    public bool IsWorking { get; private set; } = true;
    public Visibility SubtitleVisibility => Subtitle.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public void Apply(Outcome outcome)
    {
        IsWorking = false;
        switch (outcome)
        {
            case Outcome.Saved s:
                RevealPath = s.FilePath;
                Title = Path.GetFileName(s.FilePath);
                Glyph = "✓"; Dot = Palette.Green;
                break;
            case Outcome.Boards b:
                RevealPath = b.FolderPath;
                Title = Path.GetFileName(b.FolderPath) + "\\";
                Subtitle = Outcome.CountLabel(b.Count, b.Noun);
                Glyph = "✓"; Dot = Palette.Green;
                break;
            case Outcome.Failed f:
                Subtitle = f.Message;
                Glyph = "!"; Dot = Palette.Orange;
                break;
        }
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
    }

    public event PropertyChangedEventHandler? PropertyChanged;
}

public sealed class Converter : INotifyPropertyChanged
{
    public static Converter Instance { get; } = new();

    private static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase) { ".psd", ".psb" };
    private readonly SemaphoreSlim _gate = new(Math.Max(2, Environment.ProcessorCount - 1));
    private int _pending;
    private int _lastDone;

    public ObservableCollection<ConversionItem> Items { get; } = new();
    public event Action? BatchFinished;
    public event PropertyChangedEventHandler? PropertyChanged;

    public int Pending
    {
        get => _pending;
        private set { _pending = value; RaiseAll(); }
    }

    public string PendingText => _pending > 0 ? _pending.ToString() : "";
    public Visibility EmptyVisibility => Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    public string WidgetStatus =>
        _pending > 0 ? $"Convertendo {_pending}…" :
        _lastDone > 0 ? (_lastDone == 1 ? "✓ 1 pronto" : $"✓ {_lastDone} prontos") :
        "Solte PSDs aqui";

    private void RaiseAll() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));

    public bool Handle(IEnumerable<string> paths)
    {
        var files = CollectPsds(paths);
        if (files.Count == 0)
        {
            SystemSounds.Beep.Play();
            return false;
        }
        if (_pending == 0) _lastDone = 0;

        foreach (var file in files)
        {
            var item = new ConversionItem(file);
            Items.Insert(0, item);
            Pending++;
            _ = Task.Run(async () =>
            {
                await _gate.WaitAsync();
                Outcome outcome;
                try { outcome = Export(file); }
                finally { _gate.Release(); }
                Application.Current.Dispatcher.Invoke(() => Finish(item, outcome));
            });
        }
        while (Items.Count > 40) Items.RemoveAt(Items.Count - 1);
        RaiseAll();
        return true;
    }

    private void Finish(ConversionItem item, Outcome outcome)
    {
        item.Apply(outcome);
        _lastDone += outcome switch { Outcome.Saved => 1, Outcome.Boards b => b.Count, _ => 0 };
        Pending--;
        if (_pending == 0)
        {
            SystemSounds.Asterisk.Play();
            BatchFinished?.Invoke();
        }
    }

    // Aceita arquivos soltos e pastas (busca PSDs dentro delas, inclusive subpastas).
    public static List<string> CollectPsds(IEnumerable<string> paths)
    {
        var result = new List<string>();
        var options = new EnumerationOptions
        {
            RecurseSubdirectories = true,
            IgnoreInaccessible = true,
            AttributesToSkip = FileAttributes.Hidden | FileAttributes.System
        };
        foreach (var p in paths)
        {
            if (Directory.Exists(p))
                result.AddRange(Directory.EnumerateFiles(p, "*", options).Where(f => Extensions.Contains(Path.GetExtension(f))));
            else if (File.Exists(p) && Extensions.Contains(Path.GetExtension(p)))
                result.Add(p);
        }
        return result;
    }

    /// PSD sem pranchetas → arquivo.png ao lado. Com pranchetas → pasta "arquivo\" com um PNG por prancheta.
    public static Outcome Export(string path)
    {
        try
        {
            var settings = new MagickReadSettings { FrameIndex = 0, FrameCount = 1 };
            using var image = new MagickImage(path, settings);
            if (image.ColorSpace == ColorSpace.CMYK)
                image.ColorSpace = ColorSpace.sRGB;
            image.Format = MagickFormat.Png;

            // Prioridade: fatias do usuário → pranchetas → documento inteiro.
            string noun = "fatia";
            var info = ArtboardReader.ReadSlices(path);
            if (info is null || info.Boards.Count == 0) { info = ArtboardReader.Read(path); noun = "prancheta"; }
            if (info is null || info.Boards.Count == 0)
            {
                string output = Path.ChangeExtension(path, ".png");
                image.Write(output);
                return new Outcome.Saved(output);
            }

            string folder = Path.Combine(Path.GetDirectoryName(path) ?? "", Path.GetFileNameWithoutExtension(path));
            Directory.CreateDirectory(folder);
            double sx = image.Width / (double)Math.Max(1, info.Width);
            double sy = image.Height / (double)Math.Max(1, info.Height);
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            int saved = 0;
            foreach (var b in info.Boards)
            {
                int x = (int)Math.Round(b.X * sx), y = (int)Math.Round(b.Y * sy);
                int w = (int)Math.Round(b.W * sx), h = (int)Math.Round(b.H * sy);
                if (w <= 0 || h <= 0) continue;
                using var part = image.Clone();
                part.Crop(new MagickGeometry(x, y, (uint)w, (uint)h));
                part.ResetPage();
                part.Format = MagickFormat.Png;
                string name = FileNames.Unique(FileNames.Safe(b.Name), used);
                part.Write(Path.Combine(folder, name + ".png"));
                saved++;
            }
            return saved > 0 ? new Outcome.Boards(folder, saved, noun) : new Outcome.Failed($"Não consegui salvar as {noun}s.");
        }
        catch (UnauthorizedAccessException)
        {
            return new Outcome.Failed("Sem permissão para salvar nesta pasta.");
        }
        catch (Exception)
        {
            return new Outcome.Failed("Não consegui ler. Salve o PSD com “Maximizar compatibilidade”.");
        }
    }
}

/// Modo de linha de comando (usado nos testes automáticos): PSD-para-PNG.exe --export arquivo.psd ...
internal static class Cli
{
    public static int Run(IEnumerable<string> paths)
    {
        var files = Converter.CollectPsds(paths);
        bool failed = files.Count == 0;
        foreach (var f in files)
        {
            var outcome = Converter.Export(f);
            string line = outcome switch
            {
                Outcome.Saved s => $"OK   {Path.GetFileName(f)} -> {Path.GetFileName(s.FilePath)}",
                Outcome.Boards b => $"OK   {Path.GetFileName(f)} -> {Path.GetFileName(b.FolderPath)}\\ ({Outcome.CountLabel(b.Count, b.Noun)})",
                Outcome.Failed x => $"ERRO {Path.GetFileName(f)}: {x.Message}",
                _ => ""
            };
            if (outcome is Outcome.Failed) failed = true;
            Console.WriteLine(line);
        }
        return failed ? 1 : 0;
    }
}
