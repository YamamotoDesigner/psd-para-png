using System.Windows;
using System.Windows.Media;
using WF = System.Windows.Forms;

namespace PsdParaPng;

/// Faixas invisíveis de 2 px nas bordas externas das telas. Ficam "transparentes" ao mouse
/// e só passam a receber arquivos enquanto o botão está pressionado (durante um arrastar).
internal sealed class EdgeStrips
{
    private readonly List<Window> _strips = new();
    private bool _clickThrough = true;

    public event Action<IslandEdge, System.Drawing.Rectangle, System.Drawing.Rectangle>? DragArrived;

    public void Build()
    {
        foreach (var s in _strips) s.Close();
        _strips.Clear();

        var screens = WF.Screen.AllScreens;
        double k = Native.Scale;
        foreach (var screen in screens)
        {
            var b = screen.Bounds;
            int midY = b.Top + b.Height / 2;
            bool leftFree = !screens.Any(o => o != screen && o.Bounds.Contains(b.Left - 3, midY));
            bool rightFree = !screens.Any(o => o != screen && o.Bounds.Contains(b.Right + 3, midY));
            if (leftFree) Add(IslandEdge.Left, screen, b.Left, k);
            if (rightFree) Add(IslandEdge.Right, screen, b.Right - 2, k);
        }
        _clickThrough = true;
    }

    private void Add(IslandEdge edge, WF.Screen screen, int x, double k)
    {
        var b = screen.Bounds;
        var w = new Window
        {
            WindowStyle = WindowStyle.None,
            AllowsTransparency = true,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false,
            ShowActivated = false,
            Topmost = true,
            AllowDrop = true,
            Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)),
            Left = x / k,
            Top = b.Top / k,
            Width = 2 / k,
            Height = b.Height / k
        };
        w.SourceInitialized += (_, _) =>
            Native.SetExStyle(w, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE | Native.WS_EX_TRANSPARENT, 0);

        DragEventHandler over = (_, e) =>
        {
            bool files = e.Data.GetDataPresent(DataFormats.FileDrop);
            e.Effects = files ? DragDropEffects.Copy : DragDropEffects.None;
            if (files) DragArrived?.Invoke(edge, screen.Bounds, screen.WorkingArea);
            e.Handled = true;
        };
        w.DragEnter += over;
        w.DragOver += over;
        w.Drop += (_, e) =>
        {
            if (e.Data.GetData(DataFormats.FileDrop) is string[] paths) Converter.Instance.Handle(paths);
        };
        w.Show();
        _strips.Add(w);
    }

    public void Tick(bool buttonDown)
    {
        bool wantClickThrough = !buttonDown;
        if (wantClickThrough == _clickThrough) return;
        _clickThrough = wantClickThrough;
        foreach (var w in _strips)
        {
            if (wantClickThrough) Native.SetExStyle(w, Native.WS_EX_TRANSPARENT, 0);
            else Native.SetExStyle(w, 0, Native.WS_EX_TRANSPARENT);
        }
    }
}
