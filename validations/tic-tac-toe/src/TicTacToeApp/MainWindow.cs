using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Threading;
using TicTacToeApp.Engine;

namespace TicTacToeApp;

/// <summary>Displays the game and translates desktop input into game actions.</summary>
public class MainWindow : Window
{
    private readonly Game _game = new(1);
    private readonly Button[] _squares = new Button[9];
    private readonly ComboBox _mode;
    private readonly TextBlock _status;
    private readonly DispatcherTimer _computerTimer;

    /// <summary>Creates the board, game controls, and computer-turn scheduler.</summary>
    public MainWindow()
    {
        Title = "Tic-Tac-Toe";
        Width = 400;
        Height = 510;
        MinWidth = 340;
        MinHeight = 450;

        _mode = new ComboBox
        {
            ItemsSource = new[] { "0 humans — computer vs computer", "1 human — vs computer", "2 humans" },
            SelectedIndex = 1,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        var newGame = new Button { Content = "New game", HorizontalAlignment = HorizontalAlignment.Stretch };
        newGame.Click += (_, _) => StartNewGame();
        _status = new TextBlock { FontSize = 18, HorizontalAlignment = HorizontalAlignment.Center };

        var board = new Grid
        {
            RowDefinitions = new RowDefinitions("*,*,*"),
            ColumnDefinitions = new ColumnDefinitions("*,*,*"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        for (int i = 0; i < _squares.Length; i++)
        {
            int position = i;
            var square = new Button
            {
                FontSize = 36,
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch,
                Margin = new Thickness(3)
            };
            square.Click += (_, _) => PlaySquare(position);
            Grid.SetRow(square, i / 3);
            Grid.SetColumn(square, i % 3);
            board.Children.Add(square);
            _squares[i] = square;
        }

        var layout = new Grid
        {
            Margin = new Thickness(20),
            RowDefinitions = new RowDefinitions("Auto,Auto,Auto,*"),
            RowSpacing = 12
        };
        Grid.SetRow(_mode, 0);
        Grid.SetRow(newGame, 1);
        Grid.SetRow(_status, 2);
        Grid.SetRow(board, 3);
        layout.Children.Add(_mode);
        layout.Children.Add(newGame);
        layout.Children.Add(_status);
        layout.Children.Add(board);
        Content = layout;

        // One turn per timer tick keeps auto-play responsive and cancellable.
        _computerTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        _computerTimer.Tick += (_, _) =>
        {
            _computerTimer.Stop();
            _game.PlayComputerMove();
            RefreshGame();
        };
        Closed += (_, _) => _computerTimer.Stop();
        RefreshGame();
    }

    private void StartNewGame()
    {
        _computerTimer.Stop();
        _game.NewGame(_mode.SelectedIndex);
        RefreshGame();
    }

    private void PlaySquare(int position)
    {
        if (_game.PlayHumanMove(position))
            RefreshGame();
    }

    private void RefreshGame()
    {
        for (int i = 0; i < _squares.Length; i++)
        {
            var mark = _game.GetSquare(i);
            _squares[i].Content = mark == Mark.None ? "" : mark.ToString();
            _squares[i].IsEnabled = mark == Mark.None && !_game.IsFinished && !_game.IsComputerTurn;
        }

        _status.Text = _game.Winner != Mark.None ? $"Player {_game.Winner} wins!" :
            _game.IsDraw ? "It's a draw!" :
            $"Player {_game.CurrentTurn}'s turn{(_game.IsComputerTurn ? " (computer)" : "")}";

        if (_game.IsComputerTurn)
            _computerTimer.Start();
    }
}
