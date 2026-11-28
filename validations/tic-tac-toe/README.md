# Tic-Tac-Toe

A small C# project used to validate the Aetheris local development-agent harness.
Version 2.0.0 is designed as a cross-platform desktop game.

## Why this project exists

Tic-Tac-Toe is a deliberately small **validation fixture**, not the primary
product. Its simple rules make it easier to investigate how a coding agent,
its harness, and the project documentation work together without a large
application obscuring the results.

The fixture exercises whether an agent can orient itself from repository
documents, understand the project's requirements and current state, make
changes, run and interpret validation, and hand off work with evidence another
person or agent can use. It also helps distinguish problems in the project
itself from problems in the model, harness, tools, or execution environment.

The project evolved from a console game into a cross-platform desktop GUI. That
change also tested whether architectural decisions could be recorded and
reconciled across the project rather than left only in conversation.

## Repository as project context

The files below separate what the project should be from what has actually been
observed:

- [design.md](design.md) defines requirements and architecture.
- [status.json](status.json) records observed implementation and validation state.
- [bootstrap.json](bootstrap.json) provides agent orientation.
- [AGENTS.md](AGENTS.md) defines agent behavior.
- [LESSONS.md](LESSONS.md) preserves durable lessons.

The central lesson is that a decision or intended edit is not repository state
until it is persisted and checked. Likewise, a successful build does not prove
tests passed, and passing tests do not establish that the desktop GUI works
interactively.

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

- [macOS, Apple silicon (M1 and newer)](https://github.com/Josh-Duncan/Aetheris-Workshop/releases/download/tic-tac-toe-v2.0.0-preview/TicTacToe-osx-arm64.zip)
- [macOS, Intel](https://github.com/Josh-Duncan/Aetheris-Workshop/releases/download/tic-tac-toe-v2.0.0-preview/TicTacToe-osx-x64.zip)
- [Windows, x64](https://github.com/Josh-Duncan/Aetheris-Workshop/releases/download/tic-tac-toe-v2.0.0-preview/TicTacToe-win-x64.zip)

Extract the entire archive, then open `TicTacToe.app` on macOS or
`TicTacToeApp.exe` on Windows; the Windows executable needs the accompanying
files. On macOS, use Finder's Archive Utility to preserve the app's signature
metadata.

These are preview builds: interactive gameplay has not been verified on either
platform. The macOS apps have an ad hoc signature but are not Developer ID
signed or notarized, so macOS may block them. Windows runtime behavior has not
been tested.

If macOS reports that the extracted app is damaged, first verify that the
download came from the release above and matches its SHA-256 checksum. If you
trust the download, you can remove quarantine from that app only:

```sh
xattr -dr com.apple.quarantine /path/to/TicTacToe.app
```

Replace the path with the extracted app's path. This bypasses Gatekeeper's
download check for that app; it does not make the app notarized.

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
