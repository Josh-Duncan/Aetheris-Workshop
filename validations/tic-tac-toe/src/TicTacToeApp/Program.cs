using Avalonia;

namespace TicTacToeApp;

// Configures and starts the desktop application on the platform UI thread.
internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .StartWithClassicDesktopLifetime(args);
    }
}
