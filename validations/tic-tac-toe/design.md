# Tic-Tac-Toe — Version 2.0.0 Design

## Purpose

A small C# Tic-Tac-Toe application used to validate the Aetheris local
development-agent harness. Keep the implementation intentionally simple.

## Platform and runtime

- C# and .NET 11, targeting `net11.0`.
- An Avalonia desktop GUI supporting macOS and Windows from the same source.
- The GUI replaces the console interface. A Windows-specific target is not used.
- Restore, build, and automated tests run from the command line.
- Use XML documentation comments (`///`) on every public type and public member,
  as required by the C# language profile and the documentation floor in
  `AGENTS.md`.

## Game behavior

- Support 0, 1, or 2 human players: computer versus computer, human X versus
  computer O, or two humans sharing the screen.
- X always moves first. A player selects an empty square by clicking it.
- Display the board, current turn, and the winner or draw.
- Reject moves on occupied squares, during computer turns, and after the game ends.
- Allow the player mode to be selected and a new game to be started.
- Computer turns must not block the GUI event loop, including in auto-play mode.
- The computer selects an immediate winning move, otherwise blocks an immediate
  opposing win, otherwise takes the center, otherwise takes another legal move.
  The computer does not need to be unbeatable.

## Architecture

- **Engine:** `Mark` and `Board` own board state, legal-move checks, available
  moves, wins, and draws without GUI dependencies.
- **Computer player:** selects moves using the engine without GUI dependencies.
- **Game:** coordinates turns and outcomes using the engine and computer player.
  Its state transitions are independent of GUI controls and independently testable.
- **Application and presentation:** Avalonia starts the desktop application,
  displays game state, receives player actions, and schedules computer turns.
  It does not duplicate board rules or computer strategy.

Maintain one authoritative implementation tree under `src/TicTacToeApp` and one
test tree under `tests/TicTacToeApp.Tests`. No persistent saves or network play.

## Validation requirements

Use current execution evidence, not generated artifacts or expected behavior:

- Restore and build the application and test projects.
- Automated tests pass, including board rules, computer strategy, and game
  transitions for all three player modes.
- Run the desktop application and verify its interactive behavior on macOS and
  Windows separately. A build or automated tests alone do not prove either GUI
  runtime works.
