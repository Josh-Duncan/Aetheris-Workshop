// Tic-Tac-Toe Game Engine - Mark Enum
// This enum represents the three possible marks that can be placed on the board:
// None - An empty square
// X - Player X's mark  
// O - Player O's mark

namespace TicTacToeApp.Engine;

/// <summary>
/// Represents the possible marks that can be placed on a Tic-Tac-Toe board.
/// This enum defines three states: None (empty square), X (Player X's mark), 
/// and O (Player O's mark).
/// </summary>
public enum Mark
{
    /// <summary>
    /// Represents an empty square on the board - no mark has been placed.
    /// </summary>
    None,
    
    /// <summary>
    /// Represents Player X's mark on the board.
    /// </summary>
    X,
    
    /// <summary>
    /// Represents Player O's mark on the board.
    /// </summary>
    O
}