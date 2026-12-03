using System.Diagnostics;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media.Animation;
using WF = System.Windows.Forms;

namespace PsdParaPng;

/// Ilha lateral: aparece ao arrastar arquivos até a borda da tela e some sozinha depois.
public partial class IslandWindow : Window
{
    private DateTime _holdUntil = DateTime.MinValue;
    private DateTime _lastDragOver = DateTime.MinValue;
    private bool _visible;
    private bool _targeted;

    public IslandWindow()
    {
        InitializeComponent();
        DataContext = Converter.Instance;
        SourceInitialized += (_, _) => Native.SetExStyle(this, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE, 0);
    }

    public void Hold(double seconds)
    {
        var until = DateTime.Now.AddSeconds(seconds);
        if (until > _holdUntil) _holdUntil = until;
    }

    public void Notify(string text)
    {
        NoticeText.Text = text;
        NoticeBox.Visibility = Visibility.Visible;
        ShowManually();
        Hold(6);
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (NoticeText.Text == text) NoticeBox.Visibility = Visibility.Collapsed;
        };
        timer.Start();
    }

    public void ShowManually()
    {
        var screen = WF.Screen.PrimaryScreen ?? WF.Screen.AllScreens[0];
        ShowAt(IslandEdge.Right, screen.Bounds, screen.WorkingArea, screen.WorkingArea.Top + screen.WorkingArea.Height / 2);
        Hold(4);
    }

    public void ShowAt(IslandEdge edge, System.Drawing.Rectangle bounds, System.Drawing.Rectangle work, int cursorY)
    {
        double k = Native.Scale;
        double w = Width, h = Height;
        double minTop = work.Top / k, maxTop = work.Bottom / k - h;
        double top = Math.Max(minTop, Math.Min(cursorY / k - h / 2, maxTop));
        double finalLeft = edge == IslandEdge.Left ? bounds.Left / k : bounds.Right / k - w;
        double startLeft = edge == IslandEdge.Left ? finalLeft - 30 : finalLeft + 30;

        if (!_visible)
        {
            BeginAnimation(LeftProperty, null);
            BeginAnimation(OpacityProperty, null);
            Left = startLeft;
            Opacity = 0;
            Top = top;
            Show();
        }
        _visible = true;
        Hold(1.2);
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        BeginAnimation(LeftProperty, new DoubleAnimation(finalLeft, TimeSpan.FromMilliseconds(220)) { EasingFunction = ease });
        BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(180)));
    }

    /// Chamado 20x por segundo pelo app.
    public void Tick(int cursorX, int cursorY, bool buttonDown)
    {
        SetTargeted((DateTime.Now - _lastDragOver).TotalMilliseconds < 200);
        if (!_visible) return;

        double k = Native.Scale;
        var area = new Rect(Left * k - 28, Top * k - 28, Width * k + 56, Height * k + 56);
        bool near = area.Contains(cursorX, cursorY);
        if (near || _targeted || Converter.Instance.Pending > 0) Hold(buttonDown ? 0.6 : 1.0);
        if (DateTime.Now > _holdUntil) HideIsland();
    }

    private void HideIsland()
    {
        _visible = false;
        var fade = new DoubleAnimation(0, TimeSpan.FromMilliseconds(160));
        fade.Completed += (_, _) => { if (!_visible) Hide(); };
        BeginAnimation(OpacityProperty, fade);
    }

    private void SetTargeted(bool on)
    {
        if (on == _targeted) return;
        _targeted = on;
        DropRect.Stroke = on ? Palette.Blue : Palette.Line;
        DropRect.Fill = on ? Palette.HoverFill : Palette.ZoneFill;
        DropGlyph.Foreground = on ? Palette.Blue : Palette.Muted;
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        bool files = e.Data.GetDataPresent(DataFormats.FileDrop);
        e.Effects = files ? DragDropEffects.Copy : DragDropEffects.None;
        if (files) _lastDragOver = DateTime.Now;
        e.Handled = true;
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        _lastDragOver = DateTime.MinValue;
        if (e.Data.GetData(DataFormats.FileDrop) is string[] paths && Converter.Instance.Handle(paths))
            Hold(2);
    }

    private void OnRowClick(object sender, MouseButtonEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is ConversionItem { RevealPath: { } path })
            Process.Start("explorer.exe", $"/select,\"{path}\"");
    }
}
