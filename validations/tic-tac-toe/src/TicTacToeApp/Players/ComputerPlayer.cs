using TicTacToeApp.Engine;

namespace TicTacToeApp.Players;

/// <summary>
/// Selects a legal move, prioritizing immediate wins and blocks.
/// </summary>
public class ComputerPlayer : IPlayer
{
    private readonly Mark _mark;

    /// <summary>
    /// Creates a computer player with the specified mark.
    /// </summary>
    /// <param name="mark">The mark this player will place.</param>
    public ComputerPlayer(Mark mark)
    {
        _mark = mark;
    }

    /// <summary>
    /// Gets the mark this player places.
    /// </summary>
    public Mark Mark => _mark;

    /// <summary>
    /// Selects an immediate win or block, then the center or the first available position.
    /// </summary>
    /// <param name="board">The current board state.</param>
    /// <returns>A zero-based available position.</returns>
    public int GetMove(Board board)
    {
        var availableMoves = board.GetAvailableMoves();
        if (availableMoves.Length == 0)
            throw new InvalidOperationException("No moves are available.");

        var opponent = _mark == Mark.X ? Mark.O : Mark.X;
        foreach (var mark in new[] { _mark, opponent })
        {
            foreach (var move in availableMoves)
            {
                // Simulate on a copy so move selection never changes the live board.
                var simulation = new Board();
                for (int i = 0; i < 9; i++)
                {
                    var square = board.GetSquare(i);
                    if (square != Mark.None)
                        simulation.ApplyMove(i, square);
                }
                simulation.ApplyMove(move, mark);
                if (simulation.GetWinner() == mark)
                    return move;
            }
        }

        return board.IsSquareAvailable(4) ? 4 : availableMoves[0];
    }
}