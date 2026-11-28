using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Themes.Fluent;

namespace TicTacToeApp;

/// <summary>Composes the desktop window and application theme.</summary>
public class App : Application
{
    /// <summary>Installs the controls' theme.</summary>
    public override void Initialize() => Styles.Add(new FluentTheme());

    /// <summary>Creates the main window for the desktop application lifetime.</summary>
    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
            desktop.MainWindow = new MainWindow();

        base.OnFrameworkInitializationCompleted();
    }
}
