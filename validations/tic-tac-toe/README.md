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

The macOS process has been observed running; interactive testing on macOS and
Windows is still pending.

## Compiled applications

Download the preview builds from the
[Tic-Tac-Toe release](https://github.com/Josh-Duncan/Aetheris-Workshop/releases/tag/tic-tac-toe-v2.0.0-preview).
Choose the macOS Apple silicon, macOS Intel, or Windows x64 ZIP. Extract the
entire archive, then open `TicTacToe.app` on macOS or `TicTacToeApp.exe` on
Windows; the Windows executable needs the accompanying files.

These are preview builds: interactive gameplay has not been verified on either
platform. The macOS apps are not Developer ID signed or notarized, so macOS
may block them. Windows runtime behavior has not been tested.

Local `bin`, `obj`, and publish folders contain generated files and are not
included in source checkouts.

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
