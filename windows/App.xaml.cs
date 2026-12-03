using System.Windows;
using System.Windows.Threading;
using WF = System.Windows.Forms;

namespace PsdParaPng;

public partial class App : Application
{
    private IslandWindow? _island;
    private WidgetWindow? _widget;
    private EdgeStrips? _strips;
    private WF.NotifyIcon? _tray;
    private DispatcherTimer? _timer;
    private Mutex? _mutex;
    private Settings _settings = new();

    private void OnStartup(object sender, StartupEventArgs e)
    {
        var args = e.Args;

        // Modo de teste automático: converte e sai, sem interface.
        if (args.Length > 0 && args[0] == "--export")
        {
            Shutdown(Cli.Run(args.Skip(1)));
            return;
        }

        // Só uma cópia aberta: se já existe, repassa os arquivos para ela.
        _mutex = new Mutex(true, "PSDparaPNG.Instance." + Environment.UserName, out bool first);
        if (!first)
        {
            InstancePipe.Send(args);
            Shutdown();
            return;
        }

        _settings = Settings.Load();
        _island = new IslandWindow();

        _strips = new EdgeStrips();
        _strips.DragArrived += (edge, bounds, work) =>
        {
            Native.GetCursorPos(out var p);
            _island.ShowAt(edge, bounds, work, p.Y);
        };
        _strips.Build();
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += (_, _) => Dispatcher.BeginInvoke(() => _strips.Build());

        Converter.Instance.BatchFinished += () => _island.Hold(3);
        CreateTray();
        if (_settings.Widget) SetWidget(true);

        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
        _timer.Tick += (_, _) =>
        {
            bool down = Native.PrimaryButtonDown;
            _strips.Tick(down);
            Native.GetCursorPos(out var p);
            _island.Tick(p.X, p.Y, down);
        };
        _timer.Start();

        InstancePipe.Listen(files => Dispatcher.Invoke(() =>
        {
            if (files.Length > 0) Converter.Instance.Handle(files);
            ShowIsland();
        }));

        var startupFiles = args.Where(a => a != "--background" && a != "--updated").ToArray();
        if (startupFiles.Length > 0) Converter.Instance.Handle(startupFiles);

        // Acabou de atualizar? Avisa na ilha.
        if (_settings.UpdatedTo is { } updated)
        {
            _settings.UpdatedTo = null;
            _settings.Save();
            _island.Notify($"Atualizado para a versão {Updater.CurrentText}");
        }
        else if (!args.Contains("--background"))
        {
            ShowIsland();
        }

        // Procura atualização 15 s depois de abrir e a cada 6 horas.
        var updateTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
        updateTimer.Tick += async (_, _) =>
        {
            updateTimer.Interval = TimeSpan.FromHours(6);
            await CheckUpdates(false);
        };
        updateTimer.Start();
    }

    private Task CheckUpdates(bool manual) =>
        Updater.Check(manual, _settings, text => _island?.Notify(text), Quit);

    public void ShowIsland() => _island?.ShowManually();

    public bool WidgetOn => _widget?.IsVisible == true;

    public void SetWidget(bool on)
    {
        if (on)
        {
            _widget ??= new WidgetWindow(_settings);
            _widget.Show();
        }
        else
        {
            _widget?.Hide();
        }
        _settings.Widget = on;
        _settings.Save();
    }

    private void CreateTray()
    {
        var menu = new WF.ContextMenuStrip();
        var hint = new WF.ToolStripMenuItem("Arraste PSDs até a borda da tela") { Enabled = false };
        var show = new WF.ToolStripMenuItem("Mostrar ilha", null, (_, _) => ShowIsland());
        var widget = new WF.ToolStripMenuItem("Widget na área de trabalho", null, (_, _) => SetWidget(!WidgetOn));
        var autostart = new WF.ToolStripMenuItem("Iniciar com o Windows", null, (_, _) => AutoStart.Set(!AutoStart.IsOn));
        var check = new WF.ToolStripMenuItem("Procurar atualizações…", null, async (_, _) => await CheckUpdates(true));
        var autoUpdate = new WF.ToolStripMenuItem("Atualizar automaticamente", null, (_, _) =>
        {
            _settings.AutoUpdate = !_settings.AutoUpdate;
            _settings.Save();
        });
        var version = new WF.ToolStripMenuItem($"Versão {Updater.CurrentText}") { Enabled = false };
        var quit = new WF.ToolStripMenuItem("Sair", null, (_, _) => Quit());
        menu.Items.AddRange(new WF.ToolStripItem[]
        {
            hint, new WF.ToolStripSeparator(), show, widget, autostart, new WF.ToolStripSeparator(),
            check, autoUpdate, version, new WF.ToolStripSeparator(), quit
        });
        menu.Opening += (_, _) =>
        {
            widget.Checked = WidgetOn;
            autostart.Checked = AutoStart.IsOn;
            autoUpdate.Checked = _settings.AutoUpdate;
        };

        var iconStream = GetResourceStream(new Uri("pack://application:,,,/AppIcon.ico"))?.Stream;
        _tray = new WF.NotifyIcon
        {
            Icon = iconStream != null ? new System.Drawing.Icon(iconStream, WF.SystemInformation.SmallIconSize) : System.Drawing.SystemIcons.Application,
            Text = "PSD para PNG",
            ContextMenuStrip = menu,
            Visible = true
        };
        _tray.MouseClick += (_, ev) => { if (ev.Button == WF.MouseButtons.Left) ShowIsland(); };
    }

    private void Quit()
    {
        if (_tray != null) { _tray.Visible = false; _tray.Dispose(); }
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        if (_tray != null) { _tray.Visible = false; _tray.Dispose(); }
        base.OnExit(e);
    }
}
