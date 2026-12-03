using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Text.Json;
using System.Windows;

namespace PsdParaPng;

/// Consulta a última versão no GitHub, baixa o .exe novo, troca o arquivo e reabre o app.
internal static class Updater
{
    private const string Api = "https://api.github.com/repos/YamamotoDesigner/psd-para-png/releases/latest";
    private const string Page = "https://yamamotodesigner.github.io/psd-para-png/";
    private static readonly HttpClient Http = CreateClient();
    private static bool _busy;

    private static HttpClient CreateClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
        client.DefaultRequestHeaders.Add("User-Agent", "PSD-para-PNG");
        client.DefaultRequestHeaders.Add("Accept", "application/vnd.github+json");
        return client;
    }

    public static Version Current
    {
        get
        {
            var v = typeof(Updater).Assembly.GetName().Version ?? new Version(0, 0);
            return Normalize(v);
        }
    }

    public static string CurrentText => $"{Current.Major}.{Current.Minor}" + (Current.Build > 0 ? $".{Current.Build}" : "");

    private static Version Normalize(Version v) => new(v.Major, v.Minor, Math.Max(v.Build, 0));

    public static async Task Check(bool manual, Settings settings, Action<string> notify, Action quit)
    {
        if (_busy) return;
        if (!manual && !settings.AutoUpdate) return;
        _busy = true;
        try
        {
            using var doc = JsonDocument.Parse(await Http.GetStringAsync(Api));
            var root = doc.RootElement;
            string tag = root.GetProperty("tag_name").GetString() ?? "";
            if (!Version.TryParse(tag.TrimStart('v', 'V'), out var latest) || Normalize(latest) <= Current)
            {
                if (manual) MessageBox.Show($"Você já tem a versão mais recente ({CurrentText}).", "PSD para PNG");
                return;
            }

            string? url = null;
            foreach (var asset in root.GetProperty("assets").EnumerateArray())
            {
                if ((asset.GetProperty("name").GetString() ?? "").EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                    url = asset.GetProperty("browser_download_url").GetString();
            }
            if (url == null) return;

            string current = Environment.ProcessPath ?? "";
            string folder = Path.GetDirectoryName(current) ?? "";
            if (!CanWrite(folder))
            {
                if (manual) Process.Start(new ProcessStartInfo(Page) { UseShellExecute = true });
                return;
            }

            string versionText = tag.TrimStart('v', 'V');
            if (manual) notify($"Baixando a versão {versionText}…");
            string temp = Path.Combine(Path.GetTempPath(), $"PSD-para-PNG-{versionText}.exe");
            await using (var input = await Http.GetStreamAsync(url))
            await using (var output = File.Create(temp))
            {
                await input.CopyToAsync(output);
            }

            // Espera terminar qualquer conversão em andamento.
            while (Converter.Instance.Pending > 0) await Task.Delay(2000);

            string script = Path.Combine(Path.GetTempPath(), "PSD-para-PNG-update.cmd");
            int pid = Environment.ProcessId;
            File.WriteAllText(script,
                "@echo off\r\n" +
                ":wait\r\n" +
                $"tasklist /FI \"PID eq {pid}\" | find \"{pid}\" >nul && (ping -n 2 127.0.0.1 >nul & goto wait)\r\n" +
                $"move /Y \"{temp}\" \"{current}\" >nul\r\n" +
                $"start \"\" \"{current}\" --updated\r\n" +
                "del \"%~f0\"\r\n");

            settings.UpdatedTo = versionText;
            settings.Save();
            Process.Start(new ProcessStartInfo("cmd.exe", $"/c \"{script}\"")
            {
                CreateNoWindow = true,
                UseShellExecute = false,
                WindowStyle = ProcessWindowStyle.Hidden
            });
            quit();
        }
        catch
        {
            if (manual) MessageBox.Show("Não consegui procurar atualizações agora. Verifique a internet e tente de novo.", "PSD para PNG");
        }
        finally
        {
            _busy = false;
        }
    }

    private static bool CanWrite(string folder)
    {
        try
        {
            string probe = Path.Combine(folder, $".psdparapng-{Guid.NewGuid():N}.tmp");
            File.WriteAllText(probe, "");
            File.Delete(probe);
            return true;
        }
        catch
        {
            return false;
        }
    }
}
