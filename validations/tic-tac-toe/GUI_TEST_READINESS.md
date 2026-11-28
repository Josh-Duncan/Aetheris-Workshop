# GUI Test Readiness

The game has an Avalonia desktop interface and automated tests. The recorded
build, test, publish, and launch evidence is in [status.json](status.json).

## Outstanding runtime checks

- Verify the window and interactive gameplay on macOS.
- Verify launch and interactive gameplay on Windows.
- Exercise all three player modes, completed games, and starting a new game.

A successful build or an observed running process does not establish that the
window displays correctly or that interactive behavior works. Cross-platform
runtime compatibility remains unverified until the checks above are performed.
