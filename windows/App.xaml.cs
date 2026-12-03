using System.Windows;

namespace PsdParaPng;

public partial class App : Application
{
    // Arquivos soltos em cima do .exe chegam como argumentos.
    private void OnStartup(object sender, StartupEventArgs e)
    {
        new MainWindow(e.Args).Show();
    }
}
