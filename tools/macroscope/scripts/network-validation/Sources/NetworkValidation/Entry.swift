import Foundation

/// Application entry point. Parses CLI arguments and launches the experiment.
@main
struct NetworkValidationMain {
    static func main() {
        var projectRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while projectRoot.path != "/" {
            if FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("Sources/Macroscope").path) {
                break
            }
            projectRoot.deleteLastPathComponent()
        }
        guard let args = Arguments.parse(CommandLine.arguments, projectRoot: projectRoot) else { return }
        do {
            let status = try Experiment.run(args: args, projectRoot: projectRoot)
            if status != 0 { exit(status) }
        } catch {
            fputs("Harness failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
