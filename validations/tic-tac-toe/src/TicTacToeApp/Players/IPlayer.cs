using TicTacToeApp.Engine;

namespace TicTacToeApp.Players;

/// <summary>
/// Defines a player that selects a zero-based move for the current board.
/// </summary>
public interface IPlayer
{
    /// <summary>
    /// Gets the mark this player places on the board.
    /// </summary>
    Mark Mark { get; }

    /// <summary>
    /// Selects a move for the supplied board.
    /// </summary>
    /// <param name="board">The current board state.</param>
    /// <returns>A zero-based position to play.</returns>
    int GetMove(Board board);
}