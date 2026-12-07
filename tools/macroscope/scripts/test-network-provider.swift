import Foundation
import Darwin

// Minimal test of netstat parsing without full Macroscope dependencies

func runNetstat() -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
    process.arguments = ["-nib"]
    let pipe = Pipe()
    process.standardOutput = pipe
    do {
        try process.run()
    } catch {
        print("ERROR: failed to run netstat: \(error)")
        return ""
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        print("ERROR: netstat exit status \(process.terminationStatus)")
        return ""
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard let output = String(data: data, encoding: .utf8) else { return "" }
    return output
}

func parseNetstatCounters(from output: String) -> [String: UInt64] {
    var result: [String: UInt64] = [:]
    let lines = output.components(separatedBy: .newlines)
    for line in lines {
        // Collapse whitespace: split on any whitespace run, discard empties.
        let fields = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if fields.count < 10 {
            print("DEBUG: short line (count=\(fields.count)): '\(line)'")
            continue
        }
        let name = fields[0]
        let network = fields[2]
        print("DEBUG: name='\(name)' network='\(network)' ibytes='\(fields[6])' obytes='\(fields[9])'")
        guard network.hasPrefix("<Link#") else { continue }
        if let ibytes = UInt64(fields[6]), let obytes = UInt64(fields[9]) {
            result[name] = ibytes
            result[name + "_tx"] = obytes
        }
    }
    return result
}

print("=== Testing netstat -nib ===")
let output = runNetstat()
print("Output length: \(output.count) chars")
print("First 500 chars:")
print(String(output.prefix(500)))
print("")

let counters = parseNetstatCounters(from: output)
print("=== Parsed counters ===")
for (name, ibytes) in counters.sorted(by: { $0.key < $1.key }) {
    if name.hasPrefix("en") || name == "lo0" || name == "awdl0" {
        let obytes = counters[name + "_tx"] ?? 0
        print("\(name): RX=\(ibytes) TX=\(obytes) \(name.hasPrefix("en") ? "ELIGIBLE" : "excluded")")
    }
}