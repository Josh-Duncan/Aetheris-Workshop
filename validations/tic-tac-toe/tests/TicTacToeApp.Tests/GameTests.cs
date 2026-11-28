using TicTacToeApp.Engine;
using Xunit;

namespace TicTacToeApp.Tests;

/// <summary>Verifies UI-independent game transitions for the desktop application.</summary>
public class GameTests
{
    /// <summary>Verifies illegal human moves do not change the turn or board.</summary>
    [Fact]
    public void HumanMoves_RejectInvalidAndOccupiedSquares()
    {
        var game = new Game(2);
        Assert.False(game.PlayHumanMove(-1));
        Assert.True(game.PlayHumanMove(0));
        Assert.False(game.PlayHumanMove(0));
        Assert.False(game.PlayHumanMove(9));
        Assert.Equal(Mark.X, game.GetSquare(0));
        Assert.Equal(Mark.O, game.CurrentTurn);
        Assert.False(game.PlayComputerMove());
    }

    /// <summary>Verifies a computer move cannot occur on a human turn or vice versa.</summary>
    [Fact]
    public void OneHuman_AlternatesWithComputer()
    {
        var game = new Game(1);
        Assert.False(game.PlayComputerMove());
        Assert.True(game.PlayHumanMove(0));
        Assert.True(game.IsComputerTurn);
        Assert.False(game.PlayHumanMove(1));
        Assert.True(game.PlayComputerMove());
        Assert.Equal(Mark.O, game.GetSquare(4));
        Assert.Equal(Mark.X, game.CurrentTurn);
    }

    /// <summary>Verifies a finished game rejects further moves and can be reset.</summary>
    [Fact]
    public void TwoHumans_WinAndRestart()
    {
        var game = new Game(2);
        foreach (var move in new[] { 0, 3, 1, 4, 2 })
            Assert.True(game.PlayHumanMove(move));

        Assert.True(game.IsFinished);
        Assert.Equal(Mark.X, game.Winner);
        Assert.False(game.PlayHumanMove(5));
        Assert.False(game.PlayComputerMove());
        game.NewGame(1);
        Assert.Equal(Mark.None, game.GetSquare(0));
        Assert.Equal(Mark.X, game.CurrentTurn);
        Assert.False(game.IsFinished);
        Assert.False(game.IsComputerTurn);
    }

    /// <summary>Verifies auto-play makes legal progress and stops at an outcome.</summary>
    [Fact]
    public void ZeroHumans_CompletesAndStops()
    {
        var game = new Game(0);
        Assert.False(game.PlayHumanMove(0));
        int moves = 0;
        while (!game.IsFinished && moves < 9)
        {
            Assert.True(game.IsComputerTurn);
            Assert.True(game.PlayComputerMove());
            moves++;
        }

        Assert.True(game.IsFinished);
        Assert.InRange(moves, 5, 9);
        Assert.False(game.PlayComputerMove());
    }

    /// <summary>Verifies an invalid player count cannot change an existing game.</summary>
    [Fact]
    public void NewGame_RejectsInvalidPlayerCountWithoutResetting()
    {
        var game = new Game(2);
        game.PlayHumanMove(0);
        Assert.Throws<ArgumentOutOfRangeException>(() => game.NewGame(3));
        Assert.Equal(2, game.HumanPlayers);
        Assert.Equal(Mark.X, game.GetSquare(0));
        Assert.Equal(Mark.O, game.CurrentTurn);
    }
}
