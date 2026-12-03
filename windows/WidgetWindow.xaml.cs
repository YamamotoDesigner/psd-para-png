using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using WF = System.Windows.Forms;

namespace PsdParaPng;

/// Widget de área de trabalho: um quadrado onde dá para soltar PSDs. Fica atrás das outras janelas.
public partial class WidgetWindow : Window
{
    private static readonly Brush NormalBorder = Freeze(Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF));
    private readonly Settings _settings;

    internal WidgetWindow(Settings settings)
    {
        InitializeComponent();
        _settings = settings;
        DataContext = Converter.Instance;
        PlaceFromSettings();
        SourceInitialized += (_, _) => Native.SetExStyle(this, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE, 0);
        Loaded += (_, _) => Native.SendToBottom(this);
        Activated += (_, _) => Native.SendToBottom(this);
    }

    private void PlaceFromSettings()
    {
        double k = Native.Scale;
        var work = (WF.Screen.PrimaryScreen ?? WF.Screen.AllScreens[0]).WorkingArea;
        double left = _settings.WidgetLeft ?? work.Right / k - Width - 32;
        double top = _settings.WidgetTop ?? work.Top / k + 32;
        // Se a posição salva ficou fora de todas as telas (monitor removido), volta pro canto.
        bool onScreen = WF.Screen.AllScreens.Any(s => s.WorkingArea.Contains((int)((left + Width / 2) * k), (int)((top + Height / 2) * k)));
        if (!onScreen) { left = work.Right / k - Width - 32; top = work.Top / k + 32; }
        Left = left;
        Top = top;
    }

    private void OnMouseDown(object sender, MouseButtonEventArgs e)
    {
        try { DragMove(); } catch (InvalidOperationException) { return; }
        _settings.WidgetLeft = Left;
        _settings.WidgetTop = Top;
        _settings.Save();
        Native.SendToBottom(this);
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        bool files = e.Data.GetDataPresent(DataFormats.FileDrop);
        e.Effects = files ? DragDropEffects.Copy : DragDropEffects.None;
        Card.BorderBrush = files ? Palette.Blue : NormalBorder;
        Card.BorderThickness = new Thickness(files ? 2 : 1);
        e.Handled = true;
    }

    private void OnDragLeave(object sender, DragEventArgs e)
    {
        Card.BorderBrush = NormalBorder;
        Card.BorderThickness = new Thickness(1);
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        OnDragLeave(sender, e);
        if (e.Data.GetData(DataFormats.FileDrop) is string[] paths) Converter.Instance.Handle(paths);
    }

    private void OnShowIsland(object sender, RoutedEventArgs e) => ((App)Application.Current).ShowIsland();
    private void OnRemove(object sender, RoutedEventArgs e) => ((App)Application.Current).SetWidget(false);

    private static Brush Freeze(Color c)
    {
        var b = new SolidColorBrush(c);
        b.Freeze();
        return b;
    }
}
