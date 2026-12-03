using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Media;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using ImageMagick;

namespace PsdParaPng;

public partial class MainWindow : Window
{
    private static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase) { ".psd", ".psb" };

    private readonly ObservableCollection<ConversionItem> _items = new();
    private readonly SemaphoreSlim _gate = new(Math.Max(2, Environment.ProcessorCount - 1));
    private int _pending;

    public MainWindow(string[] startupFiles)
    {
        InitializeComponent();
        List.ItemsSource = _items;
        UpdateFooter();
        if (startupFiles.Length > 0)
            Loaded += (_, _) => Handle(startupFiles);
    }

    // ---------- Arrastar e soltar ----------

    private void OnDragOver(object sender, DragEventArgs e)
    {
        bool ok = e.Data.GetDataPresent(DataFormats.FileDrop);
        e.Effects = ok ? DragDropEffects.Copy : DragDropEffects.None;
        SetHover(ok);
        e.Handled = true;
    }

    private void OnDragLeave(object sender, DragEventArgs e) => SetHover(false);

    private void OnDrop(object sender, DragEventArgs e)
    {
        SetHover(false);
        if (e.Data.GetData(DataFormats.FileDrop) is string[] paths)
            Handle(paths);
    }

    private void SetHover(bool on)
    {
        DropRect.Stroke = on ? Palette.Blue : Palette.Border;
        DropRect.Fill = on ? Palette.HoverFill : Palette.ZoneFill;
    }

    // ---------- Conversão ----------

    private void Handle(IEnumerable<string> paths)
    {
        var files = CollectPsds(paths);
        if (files.Count == 0)
        {
            SystemSounds.Beep.Play();
            return;
        }

        foreach (var file in files)
        {
            var item = new ConversionItem(Path.GetFileName(file));
            _items.Insert(0, item);
            _pending++;

            _ = Task.Run(async () =>
            {
                await _gate.WaitAsync();
                (bool ok, string result) outcome;
                try { outcome = ConvertFile(file); }
                finally { _gate.Release(); }

                Dispatcher.Invoke(() =>
                {
                    if (outcome.ok) item.SetDone(outcome.result);
                    else item.SetFailed(outcome.result);
                    _pending--;
                    UpdateFooter();
                    if (_pending == 0) SystemSounds.Asterisk.Play();
                });
            });
        }
        UpdateFooter();
    }

    // Aceita arquivos soltos e pastas (busca PSDs dentro delas, inclusive subpastas).
    private static List<string> CollectPsds(IEnumerable<string> paths)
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

    // Lê a imagem composta do PSD (o mesmo que o Photoshop mostra) e grava PNG ao lado.
    private static (bool ok, string result) ConvertFile(string path)
    {
        string output = Path.ChangeExtension(path, ".png");
        try
        {
            var settings = new MagickReadSettings { FrameIndex = 0, FrameCount = 1 };
            using var image = new MagickImage(path, settings);
            if (image.ColorSpace == ColorSpace.CMYK)
                image.ColorSpace = ColorSpace.sRGB;
            image.Format = MagickFormat.Png;
            image.Write(output);
            return (true, output);
        }
        catch (UnauthorizedAccessException)
        {
            return (false, "Sem permissão para salvar nesta pasta.");
        }
        catch (Exception)
        {
            return (false, "Não consegui ler. Salve o PSD com “Maximizar compatibilidade”.");
        }
    }

    // ---------- Interface ----------

    private void UpdateFooter()
    {
        Empty.Visibility = _items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        Status.Text = _pending > 0 ? $"{_pending} restante(s)" : "";
        ClearButton.IsEnabled = _items.Count > 0;
    }

    private void OnClear(object sender, RoutedEventArgs e)
    {
        foreach (var done in _items.Where(i => !i.IsWorking).ToList())
            _items.Remove(done);
        UpdateFooter();
    }

    private void OnReveal(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is ConversionItem { OutputPath: { } path })
            Process.Start("explorer.exe", $"/select,\"{path}\"");
    }

    // Barra de título escura no Windows 10/11.
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        int on = 1;
        _ = DwmSetWindowAttribute(new WindowInteropHelper(this).Handle, 20, ref on, sizeof(int));
    }
}

internal static class Palette
{
    public static readonly Brush Blue = Make(0x3D, 0x7B, 0xFF);
    public static readonly Brush Border = Make(0x3A, 0x41, 0x5A);
    public static readonly Brush ZoneFill = Make(0x11, 0x16, 0x25);
    public static readonly Brush HoverFill = Make(0x15, 0x22, 0x44);
    public static readonly Brush Working = Make(0x3A, 0x41, 0x5A);
    public static readonly Brush Green = Make(0x3D, 0xDC, 0x97);
    public static readonly Brush Orange = Make(0xFF, 0xB0, 0x3B);

    private static Brush Make(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }
}

public sealed class ConversionItem : INotifyPropertyChanged
{
    public ConversionItem(string name) => Name = name;

    public string Name { get; private set; }
    public string Detail { get; private set; } = "";
    public string Glyph { get; private set; } = "…";
    public Brush Dot { get; private set; } = Palette.Working;
    public string? OutputPath { get; private set; }
    public bool IsWorking { get; private set; } = true;

    public Visibility DetailVisibility => Detail.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    public Visibility RevealVisibility => OutputPath != null ? Visibility.Visible : Visibility.Collapsed;

    public void SetDone(string outputPath)
    {
        OutputPath = outputPath;
        Name = Path.GetFileName(outputPath);
        Glyph = "✓";
        Dot = Palette.Green;
        IsWorking = false;
        Raise();
    }

    public void SetFailed(string message)
    {
        Detail = message;
        Glyph = "!";
        Dot = Palette.Orange;
        IsWorking = false;
        Raise();
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    private void Raise() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
}
