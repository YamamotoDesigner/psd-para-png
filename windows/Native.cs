using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using Microsoft.Win32;

namespace PsdParaPng;

public enum IslandEdge { Left, Right }

internal static class Native
{
    public const int WS_EX_TRANSPARENT = 0x20;
    public const int WS_EX_TOOLWINDOW = 0x80;
    public const int WS_EX_NOACTIVATE = 0x08000000;
    private const int GWL_EXSTYLE = -20;

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int index);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int index, IntPtr value);

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int key);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    [DllImport("user32.dll")]
    public static extern bool GetCursorPos(out POINT point);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForSystem();

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

    public static double Scale => GetDpiForSystem() / 96.0;

    // Botão principal do mouse (respeita mouse para canhotos).
    public static bool PrimaryButtonDown => (GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 0x02 : 0x01) & 0x8000) != 0;

    public static void SetExStyle(Window window, int add, int remove)
    {
        var handle = new WindowInteropHelper(window).EnsureHandle();
        long style = GetWindowLongPtr(handle, GWL_EXSTYLE).ToInt64();
        long updated = (style | (long)add) & ~(long)remove;
        if (updated != style) SetWindowLongPtr(handle, GWL_EXSTYLE, new IntPtr(updated));
    }

    // Mantém a janela atrás das outras (comportamento de widget de área de trabalho).
    public static void SendToBottom(Window window)
    {
        var handle = new WindowInteropHelper(window).Handle;
        if (handle != IntPtr.Zero) SetWindowPos(handle, new IntPtr(1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
    }
}

internal sealed class Settings
{
    public bool Widget { get; set; }
    public double? WidgetLeft { get; set; }
    public double? WidgetTop { get; set; }
    public bool AutoUpdate { get; set; } = true;
    public string? UpdatedTo { get; set; }

    private static string FilePath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "PSD para PNG", "settings.json");

    public static Settings Load()
    {
        try { return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings(); }
        catch { return new Settings(); }
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this));
        }
        catch { }
    }
}

internal static class AutoStart
{
    private const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Name = "PSD para PNG";

    public static bool IsOn
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(Key);
            return key?.GetValue(Name) is string;
        }
    }

    public static void Set(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(Key);
        if (on) key.SetValue(Name, $"\"{Environment.ProcessPath}\" --background");
        else key.DeleteValue(Name, false);
    }
}

/// Garante uma única cópia aberta: a segunda repassa os arquivos para a primeira.
internal static class InstancePipe
{
    private static string Name => "PSDparaPNG-" + Environment.UserName;

    public static void Send(string[] args)
    {
        try
        {
            using var client = new NamedPipeClientStream(".", Name, PipeDirection.Out);
            client.Connect(1500);
            using var writer = new StreamWriter(client);
            writer.Write(string.Join("\n", args));
        }
        catch { }
    }

    public static void Listen(Action<string[]> onMessage)
    {
        var thread = new Thread(() =>
        {
            while (true)
            {
                try
                {
                    using var server = new NamedPipeServerStream(Name, PipeDirection.In);
                    server.WaitForConnection();
                    using var reader = new StreamReader(server);
                    var parts = reader.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries)
                        .Where(a => a != "--background" && a != "--updated").ToArray();
                    onMessage(parts);
                }
                catch
                {
                    Thread.Sleep(500);
                }
            }
        }) { IsBackground = true };
        thread.Start();
    }
}
