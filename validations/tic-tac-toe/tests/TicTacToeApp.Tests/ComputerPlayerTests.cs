using System;
using TicTacToeApp.Engine;
using TicTacToeApp.Players;
using Xunit;

namespace TicTacToeApp.Tests;

/// <summary>
/// Verifies computer-player identity and move availability.
/// </summary>
public class ComputerPlayerTests
{
    /// <summary>
    /// Verifies that the player retains the mark supplied to its constructor.
    /// </summary>
    [Fact]
    public void Constructor_SetsMarkCorrectly()
    {
        var player = new ComputerPlayer(Mark.X);
        
        Assert.Equal(Mark.X, player.Mark);
    }

    /// <summary>
    /// Verifies that the computer chooses an in-range position on an empty board.
    /// </summary>
    [Fact]
    public void GetMove_ReturnsValidMove()
    {
        var board = new Board();
        var player = new ComputerPlayer(Mark.X);
        
        // Should return a valid move (0-8) for an empty board
        var move = player.GetMove(board);
        
        Assert.InRange(move, 0, 8);
    }

    /// <summary>
    /// Verifies that the computer chooses an empty position rather than an occupied one.
    /// </summary>
    [Fact]
    public void GetMove_ReturnsAvailableMove()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        
        var player = new ComputerPlayer(Mark.O);
        var move = player.GetMove(board);
        
        // Should return an available move (not 0)
        Assert.Equal(Mark.None, board.GetSquare(move));
        Assert.NotEqual(0, move);
    }

    /// <summary>Verifies that winning takes priority over blocking and the center.</summary>
    [Fact]
    public void GetMove_TakesImmediateWin()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        board.ApplyMove(1, Mark.X);
        board.ApplyMove(3, Mark.O);
        board.ApplyMove(5, Mark.O);

        Assert.Equal(2, new ComputerPlayer(Mark.X).GetMove(board));
        Assert.Equal(Mark.None, board.GetSquare(2));
    }

    /// <summary>Verifies that the computer blocks an immediate win before taking the center.</summary>
    [Fact]
    public void GetMove_BlocksImmediateWin()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        board.ApplyMove(1, Mark.X);
        board.ApplyMove(3, Mark.O);

        Assert.Equal(2, new ComputerPlayer(Mark.O).GetMove(board));
        Assert.Equal(Mark.None, board.GetSquare(2));
    }
}