using System;
using TicTacToeApp.Engine;
using Xunit;

namespace TicTacToeApp.Tests;

/// <summary>
/// Verifies board state, move validation, and outcome detection.
/// </summary>
public class BoardTests
{
    /// <summary>
    /// Verifies that square reads return the mark at the requested position.
    /// </summary>
    [Fact]
    public void GetSquare_ReturnsCorrectMark()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        
        Assert.Equal(Mark.X, board.GetSquare(0));
        Assert.Equal(Mark.None, board.GetSquare(1));
    }

    /// <summary>
    /// Verifies that empty positions are reported as available.
    /// </summary>
    [Fact]
    public void IsSquareAvailable_ReturnsTrueForEmptySquare()
    {
        var board = new Board();
        
        Assert.True(board.IsSquareAvailable(0));
        Assert.True(board.IsSquareAvailable(8));
    }

    /// <summary>
    /// Verifies that occupied positions are unavailable and empty ones remain available.
    /// </summary>
    [Fact]
    public void IsSquareAvailable_ReturnsFalseForOccupiedSquare()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        
        Assert.False(board.IsSquareAvailable(0));
        Assert.True(board.IsSquareAvailable(1));
    }

    /// <summary>
    /// Verifies that moves outside the board are rejected.
    /// </summary>
    [Fact]
    public void ApplyMove_ThrowsForInvalidIndex()
    {
        var board = new Board();
        
        Assert.Throws<ArgumentOutOfRangeException>(() => board.ApplyMove(-1, Mark.X));
        Assert.Throws<ArgumentOutOfRangeException>(() => board.ApplyMove(9, Mark.X));
    }

    /// <summary>
    /// Verifies that the empty mark cannot be placed as a move.
    /// </summary>
    [Fact]
    public void ApplyMove_ThrowsForInvalidMark()
    {
        var board = new Board();
        
        Assert.Throws<ArgumentException>(() => board.ApplyMove(0, Mark.None));
    }

    /// <summary>
    /// Verifies that a move cannot overwrite an occupied position.
    /// </summary>
    [Fact]
    public void ApplyMove_ThrowsForOccupiedSquare()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        
        Assert.Throws<InvalidOperationException>(() => board.ApplyMove(0, Mark.O));
    }

    /// <summary>
    /// Verifies that a full board without a winning line is recognized as a draw.
    /// </summary>
    [Fact]
    public void IsDraw_ReturnsTrueForFullBoardWithNoWinner()
    {
        var board = new Board();
        // Setup a draw scenario
        board.ApplyMove(0, Mark.X); // X in position 1 (index 0)
        board.ApplyMove(1, Mark.O); // O in position 2 (index 1)
        board.ApplyMove(2, Mark.X); // X in position 3 (index 2)
        board.ApplyMove(3, Mark.X); // X in position 4 (index 3)
        board.ApplyMove(4, Mark.O); // O in position 5 (index 4)
        board.ApplyMove(5, Mark.O); // O in position 6 (index 5)
        board.ApplyMove(6, Mark.O); // O in position 7 (index 6)
        board.ApplyMove(7, Mark.X); // X in position 8 (index 7)
        board.ApplyMove(8, Mark.X); // X in position 9 (index 8)
        
        Assert.True(board.IsDraw());
    }

    /// <summary>
    /// Verifies that a newly created board has no winner.
    /// </summary>
    [Fact]
    public void HasWinner_ReturnsFalseWhenNoWinner()
    {
        var board = new Board();
        
        Assert.False(board.HasWinner());
    }

    /// <summary>
    /// Verifies that a board with a winning line reports a winner.
    /// </summary>
    [Fact]
    public void HasWinner_ReturnsTrueWhenWinnerExists()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        board.ApplyMove(1, Mark.X);
        board.ApplyMove(2, Mark.X);
        
        Assert.True(board.HasWinner());
    }

    /// <summary>
    /// Verifies that the winning mark is returned for a completed winning line.
    /// </summary>
    [Fact]
    public void GetWinner_ReturnsCorrectWinner()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        board.ApplyMove(1, Mark.X);
        board.ApplyMove(2, Mark.X);
        
        Assert.Equal(Mark.X, board.GetWinner());
    }

    /// <summary>
    /// Verifies that available-move results include empty positions and exclude occupied ones.
    /// </summary>
    [Fact]
    public void GetAvailableMoves_ReturnsCorrectMoves()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        
        var moves = board.GetAvailableMoves();
        Assert.Contains(1, moves);
        Assert.Contains(2, moves);
        Assert.DoesNotContain(0, moves);
    }

    /// <summary>
    /// Verifies that resetting a board empties its positions.
    /// </summary>
    [Fact]
    public void Reset_ClearsBoard()
    {
        var board = new Board();
        board.ApplyMove(0, Mark.X);
        board.Reset();
        
        Assert.Equal(Mark.None, board.GetSquare(0));
        Assert.True(board.IsSquareAvailable(0));
    }
}