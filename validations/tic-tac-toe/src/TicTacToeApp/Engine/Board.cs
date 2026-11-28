using System;
using System.Linq;

namespace TicTacToeApp.Engine;

/// <summary>
/// Owns the nine-square board state and enforces board-level move and outcome rules.
/// </summary>
public class Board
{
    private readonly Mark[] _squares = new Mark[9];

    /// <summary>
    /// Returns the mark stored at a zero-based board position.
    /// </summary>
    /// <param name="index">A board position from 0 through 8.</param>
    /// <exception cref="ArgumentOutOfRangeException">The position is outside the board.</exception>
    public Mark GetSquare(int index)
    {
        if (index < 0 || index > 8)
            throw new ArgumentOutOfRangeException(nameof(index));
        
        return _squares[index];
    }

    /// <summary>
    /// Determines whether a zero-based board position is empty.
    /// </summary>
    /// <param name="index">A board position from 0 through 8.</param>
    /// <returns><see langword="true"/> if the position is empty; otherwise, <see langword="false"/>.</returns>
    /// <exception cref="ArgumentOutOfRangeException">The position is outside the board.</exception>
    public bool IsSquareAvailable(int index)
    {
        if (index < 0 || index > 8)
            throw new ArgumentOutOfRangeException(nameof(index));
        
        return _squares[index] == Mark.None;
    }

    /// <summary>
    /// Places a player's mark in an empty board position.
    /// </summary>
    /// <param name="index">The zero-based position to occupy, from 0 through 8.</param>
    /// <param name="mark">The mark to place; <see cref="Mark.None"/> is not valid.</param>
    /// <exception cref="ArgumentOutOfRangeException">The position is outside the board.</exception>
    /// <exception cref="ArgumentException"><paramref name="mark"/> is <see cref="Mark.None"/>.</exception>
    /// <exception cref="InvalidOperationException">The position is already occupied.</exception>
    public void ApplyMove(int index, Mark mark)
    {
        if (index < 0 || index > 8)
            throw new ArgumentOutOfRangeException(nameof(index));
        
        if (mark == Mark.None)
            throw new ArgumentException("Cannot apply a 'None' mark to the board", nameof(mark));
        
        if (_squares[index] != Mark.None)
            throw new InvalidOperationException("Cannot apply a move to an occupied square");
        
        _squares[index] = mark;
    }

    /// <summary>
    /// Determines whether every position is occupied and neither player has won.
    /// </summary>
    /// <returns><see langword="true"/> if the board is a draw; otherwise, <see langword="false"/>.</returns>
    public bool IsDraw()
    {
        return _squares.All(square => square != Mark.None) && !HasWinner();
    }

    /// <summary>
    /// Determines whether either player has a winning line.
    /// </summary>
    /// <returns><see langword="true"/> if a winner exists; otherwise, <see langword="false"/>.</returns>
    public bool HasWinner()
    {
        return GetWinner() != Mark.None;
    }

    /// <summary>
    /// Returns the mark that has a winning line, or <see cref="Mark.None"/> if there is no winner.
    /// </summary>
    public Mark GetWinner()
    {
        // Check rows
        for (int i = 0; i < 3; i++)
        {
            if (_squares[i * 3] != Mark.None && 
                _squares[i * 3] == _squares[i * 3 + 1] && 
                _squares[i * 3] == _squares[i * 3 + 2])
            {
                return _squares[i * 3];
            }
        }

        // Check columns
        for (int i = 0; i < 3; i++)
        {
            if (_squares[i] != Mark.None && 
                _squares[i] == _squares[i + 3] && 
                _squares[i] == _squares[i + 6])
            {
                return _squares[i];
            }
        }

        // Check diagonals
        if (_squares[0] != Mark.None && 
            _squares[0] == _squares[4] && 
            _squares[0] == _squares[8])
        {
            return _squares[0];
        }

        if (_squares[2] != Mark.None && 
            _squares[2] == _squares[4] && 
            _squares[2] == _squares[6])
        {
            return _squares[2];
        }

        return Mark.None;
    }

    /// <summary>
    /// Returns the zero-based positions that are currently empty.
    /// </summary>
    /// <returns>An array of available positions, in ascending order.</returns>
    public int[] GetAvailableMoves()
    {
        var available = new List<int>();
        for (int i = 0; i < 9; i++)
        {
            if (_squares[i] == Mark.None)
            {
                available.Add(i);
            }
        }
        return available.ToArray();
    }

    /// <summary>
    /// Clears all marks from the board.
    /// </summary>
    public void Reset()
    {
        Array.Clear(_squares, 0, _squares.Length);
    }
}