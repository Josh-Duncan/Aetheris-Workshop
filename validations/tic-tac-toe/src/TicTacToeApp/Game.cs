using TicTacToeApp.Engine;
using TicTacToeApp.Players;

namespace TicTacToeApp;

/// <summary>
/// Coordinates a game without depending on a particular user interface.
/// </summary>
public class Game
{
    private readonly Board _board = new();
    private readonly ComputerPlayer _computerX = new(Mark.X);
    private readonly ComputerPlayer _computerO = new(Mark.O);

    /// <summary>Starts a game with the specified number of human players.</summary>
    /// <param name="humanPlayers">The number of human players, from zero to two.</param>
    /// <exception cref="ArgumentOutOfRangeException">The player count is not between zero and two.</exception>
    public Game(int humanPlayers) => NewGame(humanPlayers);

    /// <summary>Gets the number of human players in the current game.</summary>
    public int HumanPlayers { get; private set; }

    /// <summary>Gets the mark whose turn is current, or the last mark after a game ends.</summary>
    public Mark CurrentTurn { get; private set; }

    /// <summary>Gets the winner, or <see cref="Mark.None"/> if there is none.</summary>
    public Mark Winner => _board.GetWinner();

    /// <summary>Gets whether the board is a draw.</summary>
    public bool IsDraw => _board.IsDraw();

    /// <summary>Gets whether the game has finished.</summary>
    public bool IsFinished => Winner != Mark.None || IsDraw;

    /// <summary>Gets whether the current unfinished turn belongs to a computer.</summary>
    public bool IsComputerTurn => !IsFinished &&
        (HumanPlayers == 0 || (HumanPlayers == 1 && CurrentTurn == Mark.O));

    /// <summary>Returns the mark at a zero-based board position.</summary>
    /// <param name="index">A position from zero through eight.</param>
    /// <returns>The mark at the position, or <see cref="Mark.None"/> if empty.</returns>
    public Mark GetSquare(int index) => _board.GetSquare(index);

    /// <summary>Resets the board and starts a new game with X to move.</summary>
    /// <param name="humanPlayers">The number of human players, from zero to two.</param>
    /// <exception cref="ArgumentOutOfRangeException">The player count is not between zero and two.</exception>
    public void NewGame(int humanPlayers)
    {
        if (humanPlayers is < 0 or > 2)
            throw new ArgumentOutOfRangeException(nameof(humanPlayers));

        HumanPlayers = humanPlayers;
        _board.Reset();
        CurrentTurn = Mark.X;
    }

    /// <summary>Attempts to play a human move without changing state for an invalid move.</summary>
    /// <param name="index">The zero-based board position to play.</param>
    /// <returns>Whether the move was accepted.</returns>
    public bool PlayHumanMove(int index)
    {
        if (IsFinished || IsComputerTurn || index is < 0 or > 8 || !_board.IsSquareAvailable(index))
            return false;

        ApplyMove(index);
        return true;
    }

    /// <summary>Plays one computer turn if the current turn belongs to a computer.</summary>
    /// <returns>Whether a computer move was made.</returns>
    public bool PlayComputerMove()
    {
        if (!IsComputerTurn)
            return false;

        var player = CurrentTurn == Mark.X ? _computerX : _computerO;
        ApplyMove(player.GetMove(_board));
        return true;
    }

    private void ApplyMove(int index)
    {
        _board.ApplyMove(index, CurrentTurn);
        if (!IsFinished)
            CurrentTurn = CurrentTurn == Mark.X ? Mark.O : Mark.X;
    }
}
