# Tic-Tac-Toe

A small C# project used to validate the Aetheris local development-agent harness.
Version 2.0.0 is designed as a cross-platform desktop game.

- [design.md](design.md) defines requirements and architecture.
- [status.json](status.json) records observed implementation and validation state.
- [bootstrap.json](bootstrap.json) provides agent orientation.
- [AGENTS.md](AGENTS.md) defines agent behavior.
- [LESSONS.md](LESSONS.md) preserves durable lessons.

## Run from source

Install the .NET 11 SDK, then run from this directory:

```sh
dotnet run --project src/TicTacToeApp/TicTacToeApp.csproj
```

The command has been checked on macOS; Windows runtime testing is still pending.

## Compiled applications

The paths below are local build outputs, not hosted downloads. They are not
included in a source-only checkout. For distribution, attach packaged builds
to a GitHub Release rather than committing generated files to the repository.
No release downloads have been published yet.

- **macOS, Apple silicon:** [TicTacToe.app](src/TicTacToeApp/bin/Release/net11.0/osx-arm64/TicTacToe.app).
  Double-click the app bundle; publishing again does not automatically update it.
- **Windows, x64:** [TicTacToeApp.exe](publish-windows/TicTacToeApp.exe).
  Copy the entire [publish-windows folder](publish-windows/) to Windows, not
  just the executable.

An [Intel macOS executable](publish-macos/TicTacToeApp) is also available, but
it is not packaged as a macOS app and may open through Terminal. Copy its
entire publish directory when moving it.

`bin` and `obj` contain generated files, not duplicate source. The local macOS
app bundle is inside `bin`, so cleaning build outputs can remove it.

## Validated command

The following command restored and built the projects and passed the automated
tests on macOS:

```sh
dotnet test tests/TicTacToeApp.Tests/TicTacToeApp.Tests.csproj
```

Interactive desktop behavior has not yet been verified. See `status.json` for
current validation evidence.

To publish a self-contained Apple-silicon build:

```sh
dotnet publish src/TicTacToeApp/TicTacToeApp.csproj -c Release -r osx-arm64 --self-contained true
```

This creates a raw executable in
`src/TicTacToeApp/bin/Release/net11.0/osx-arm64/publish/`; it does not create
or update the app bundle.
