import Darwin
import Foundation
import os.log

// MARK: - CIOHIDShim runtime bridge

// The private IOKit HID event-system symbols used to read Apple Silicon
// temperature sensors. These are exported by IOKit but absent from public
// headers. We resolve them at runtime via dlopen to avoid requiring a C
// build target in the Xcode project.
private typealias IOHIDEventSystemClientCreateFn = (@convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?)
private typealias IOHIDEventSystemClientCopyServicesFn = (@convention(c) (UnsafeMutableRawPointer?) -> CFArray?)
// The dynamically resolved function pointer does not convey Copy ownership to Swift.
private typealias IOHIDServiceClientCopyPropertyFn = (@convention(c) (UnsafeMutableRawPointer?, CFString) -> Unmanaged<CFTypeRef>?)
private typealias IOHIDServiceClientCopyEventFn = (@convention(c) (UnsafeMutableRawPointer?, Int64, Int32, Int64) -> UnsafeMutableRawPointer?)
private typealias IOHIDEventGetFloatValueFn = (@convention(c) (UnsafeMutableRawPointer?, Int32) -> Double)
// CFRelease takes a CFTypeRef (opaque pointer). We resolve it at runtime
// so we can properly release CFObjects created by the IOKit HID event system.
private typealias CFReleaseFn = (@convention(c) (UnsafeRawPointer) -> Void)

private let kCIOHIDEventTypeTemperature: Int32 = 15
private let kCIOHIDEventFieldTemperature: Int32 = kCIOHIDEventTypeTemperature << 16

// MARK: - Reading model

/// A single validated die-temperature sensor reading.
///
/// Each reading preserves the sensor's literal identity (e.g. "PMU tdie1")
/// and reports degrees Celsius. Unavailable sensors retain their identity
/// but report `isAvailable = false` with `celsius = nil`.
struct TemperatureSensorReading: Sendable {
    /// The literal sensor identifier, e.g. "PMU tdie1".
    let name: String
    /// The SMC key code backing this sensor (for diagnostic reference).
    let smcKey: String?
    /// Temperature in degrees Celsius, or nil if unavailable.
    let celsius: Double?
    /// Whether a valid reading was obtained this sample.
    let isAvailable: Bool
    /// Timestamp of when this reading was captured.
    let timestamp: Date
}

// MARK: - Symbol resolution

/// Lazy-resolved IOKit HID event-system function pointers.
///
/// Resolved once on first use via dlopen + dlsym.
/// Only the 5 core IOKit symbols are resolved here; CIOHID wrapper
/// logic is inlined directly in the provider below.
/// If resolution fails, all reads return unavailable.
private struct IOHIDSymbols {
    let clientCreate: IOHIDEventSystemClientCreateFn?
    let clientCopyServices: IOHIDEventSystemClientCopyServicesFn?
    let serviceCopyProperty: IOHIDServiceClientCopyPropertyFn?
    let serviceCopyEvent: IOHIDServiceClientCopyEventFn?
    let eventGetFloatValue: IOHIDEventGetFloatValueFn?
    // Resolved at runtime so CFObjects can be properly released.
    let cfRelease: CFReleaseFn?

    var isAvailable: Bool {
        return clientCreate != nil
            && clientCopyServices != nil
            && serviceCopyProperty != nil
            && serviceCopyEvent != nil
            && eventGetFloatValue != nil
            && cfRelease != nil
    }

    static let shared = IOHIDSymbols.resolve()

    static func resolve() -> IOHIDSymbols {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        guard handle != nil else {
            return IOHIDSymbols(
                clientCreate: nil, clientCopyServices: nil,
                serviceCopyProperty: nil, serviceCopyEvent: nil,
                eventGetFloatValue: nil, cfRelease: nil
            )
        }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }
        return IOHIDSymbols(
            clientCreate: sym("IOHIDEventSystemClientCreate", IOHIDEventSystemClientCreateFn.self),
            clientCopyServices: sym("IOHIDEventSystemClientCopyServices", IOHIDEventSystemClientCopyServicesFn.self),
            serviceCopyProperty: sym("IOHIDServiceClientCopyProperty", IOHIDServiceClientCopyPropertyFn.self),
            serviceCopyEvent: sym("IOHIDServiceClientCopyEvent", IOHIDServiceClientCopyEventFn.self),
            eventGetFloatValue: sym("IOHIDEventGetFloatValue", IOHIDEventGetFloatValueFn.self),
            cfRelease: sym("CFRelease", CFReleaseFn.self)
        )
    }
}

// MARK: - Inline CIOHID wrappers

// The CIOHIDShim header defines these as static inline functions.
// We inline the logic here so no C build target is needed.

/// Reads a sensor's temperature in Celsius using the raw IOKit symbols.
/// Returns 1 on success, 0 on failure.
private func ciohidReadTemperature(
    _ service: UnsafeMutableRawPointer?,
    _ outCelsius: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard let service = service, let sym = IOHIDSymbols.shared.serviceCopyEvent,
          let eventGet = IOHIDSymbols.shared.eventGetFloatValue,
          let release = IOHIDSymbols.shared.cfRelease,
          let out = outCelsius else { return 0 }
    guard let event = sym(service, Int64(kCIOHIDEventTypeTemperature), 0, 0) else { return 0 }
    defer { release(event) }
    let value = eventGet(event, kCIOHIDEventFieldTemperature)
    out.pointee = value
    return 1
}

/// Copies a sensor's product name into buffer. Returns 1 on success.
private func ciohidCopySensorName(
    _ service: UnsafeMutableRawPointer?,
    _ buffer: UnsafeMutablePointer<Int8>?,
    _ bufferSize: Int
) -> Int32 {
    guard let service = service, let buffer = buffer,
          let sym = IOHIDSymbols.shared.serviceCopyProperty else { return 0 }
    guard let property = sym(service, NSString("Product") as CFString)?.takeRetainedValue() else { return 0 }
    guard CFGetTypeID(property) == CFStringGetTypeID() else { return 0 }
    return CFStringGetCString(property as! CFString, buffer, bufferSize, UInt32(String.Encoding.utf8.rawValue)) ? 1 : 0
}

/// Returns the sensor's SMC key as a 4-char code, or 0 if unavailable.
private func ciohidCopySensorKey(_ service: UnsafeMutableRawPointer?) -> UInt32 {
    guard let service = service, let sym = IOHIDSymbols.shared.serviceCopyProperty else { return 0 }
    guard let property = sym(service, NSString("LocationID") as CFString)?.takeRetainedValue() else { return 0 }
    guard CFGetTypeID(property) == CFNumberGetTypeID() else { return 0 }
    var value: Int32 = 0
    CFNumberGetValue(property as! CFNumber, .sInt32Type, &value)
    return UInt32(value)
}

/// Releases an IOHID event system client created by IOHIDEventSystemClientCreate.
///
/// IOHIDEventSystemClientCreate returns a +1 retained CFTypeRef. Per Core
/// Foundation ownership rules, the caller must release it when done.
/// Uses the dlopen-resolved CFRelease pointer because the Swift SDK marks
/// CFRelease unavailable on macOS 27.
private func ciohidReleaseClient(_ client: UnsafeMutableRawPointer?) {
    guard let client = client, let release = IOHIDSymbols.shared.cfRelease else { return }
    release(client)
}


// MARK: - Provider

/// Reads validated PMU tdie die-temperature sensors via the IOHID event system.
///
/// **Source:** `IOHIDEventSystemClientCreate` + `IOHIDServiceClientCopyEvent` +
/// `IOHIDEventGetFloatValue`. Validated in Gate 5E against actual hardware.
///
/// **Exclusions:**
/// - PMU tcal (calibration reference) is excluded.
/// - PMU tdev (invalid/garbage values) is excluded.
/// - Non-temperature HID services are skipped.
///
/// **Important:** These are raw die-temperature sensors. Their exact CPU/GPU
/// hardware associations are NOT established. Do not label them as CPU or GPU
/// temperatures until proven.
final class TemperatureProvider {

    private let log = OSLog(subsystem: "com.aetheris.Macroscope", category: "TemperatureProvider")

    /// Ordered list of currently discovered sensor identities.
    private var discoveredSensors: [(name: String, smcKey: String?)] = []

    /// Samples all validated PMU tdie sensors in a single collection pass.
    func sample() -> [TemperatureSensorReading] {
        let sym = IOHIDSymbols.shared
        guard sym.isAvailable,
              let clientCreate = sym.clientCreate,
              let clientCopyServices = sym.clientCopyServices,
              let serviceCopyProperty = sym.serviceCopyProperty,
              let serviceCopyEvent = sym.serviceCopyEvent,
              let eventGetFloatValue = sym.eventGetFloatValue else {
            os_log(.debug, log: log, "TemperatureProvider.sample - symbols not available")
            return missingReadings()
        }

        guard let clientPtr = clientCreate(nil) else {
            os_log(.debug, log: log, "TemperatureProvider.sample - client create failed")
            return missingReadings()
        }
        defer { ciohidReleaseClient(clientPtr) }

        guard let servicesRaw = clientCopyServices(clientPtr) else {
            os_log(.debug, log: log, "TemperatureProvider.sample - copy services failed")
            return missingReadings()
        }
        // IOHIDEventSystemClientCopyServices returns a +1 retained CFArray.
        // Release it via the dlopen-resolved CFRelease pointer since the
        // Swift SDK marks CFRelease unavailable on macOS 27.
        defer { IOHIDSymbols.shared.cfRelease?(unsafeBitCast(servicesRaw, to: UnsafeRawPointer.self)) }

        let cfArray = servicesRaw as CFArray
        let count = CFArrayGetCount(cfArray)
        os_log(.debug, log: log, "TemperatureProvider.sample - scanning %d HID services", count)

        var readings: [TemperatureSensorReading] = []
        var newSensors: [(name: String, smcKey: String?)] = []
        var seenNames: Set<String> = []

        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(cfArray, i) else { continue }
            let service = UnsafeMutableRawPointer(mutating: raw)

            var nameBuf = [Int8](repeating: 0, count: 256)
            guard ciohidCopySensorName(service, &nameBuf, 256) == 1 else { continue }
            let nameBytes = nameBuf.prefix { $0 != 0 }
            let name = String(decoding: nameBytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)

            // Only accept PMU tdie sensors.
            // Excludes: PMU tcal (calibration), PMU tdev (garbage), all others.
            guard name.hasPrefix("PMU tdie") else { continue }
            // Skip duplicate service entries for the same sensor.
            guard !seenNames.contains(name) else { continue }
            seenNames.insert(name)

            let keyCode = ciohidCopySensorKey(service)
            let smcKey: String? = keyCode > 0 ? string(from: keyCode) : nil

            var celsius: Double = 0
            let ok = ciohidReadTemperature(service, &celsius) == 1

            let validReading = ok && celsius.isFinite
                            && celsius > -50.0
                            && celsius < 150.0

            os_log(.debug, log: log, "TemperatureProvider.sample - %s [%@] = %@C valid=%d",
                   name, smcKey ?? "none",
                   validReading ? String(format: "%.2f", celsius) : "N/A",
                   validReading ? 1 : 0)

            if validReading {
                readings.append(TemperatureSensorReading(
                    name: name, smcKey: smcKey,
                    celsius: celsius, isAvailable: true,
                    timestamp: Date()
                ))
                if !discoveredSensors.contains(where: { $0.name == name }) {
                    newSensors.append((name: name, smcKey: smcKey))
                }
            }
        }

        if !newSensors.isEmpty {
            discoveredSensors.append(contentsOf: newSensors)
            os_log(.debug, log: log, "TemperatureProvider.sample - discovered %d new sensors, total=%d",
                   newSensors.count, discoveredSensors.count)
        }

        // Add entries for previously discovered sensors that disappeared.
        let presentNames = Set(readings.map { $0.name })
        for sensor in discoveredSensors {
            if !presentNames.contains(sensor.name) {
                os_log(.debug, log: log, "TemperatureProvider.sample - sensor %s disappeared", sensor.name)
                readings.append(TemperatureSensorReading(
                    name: sensor.name, smcKey: sensor.smcKey,
                    celsius: nil, isAvailable: false,
                    timestamp: Date()
                ))
            }
        }

        readings.sort { parseIntSuffix($0.name) < parseIntSuffix($1.name) }

        os_log(.debug, log: log, "TemperatureProvider.sample - returning %d readings (%d available)",
               readings.count, readings.filter { $0.isAvailable }.count)
        return readings
    }

    func discoveredSensorNames() -> [String] {
        return discoveredSensors.map { $0.name }
    }

    private func missingReadings() -> [TemperatureSensorReading] {
        return discoveredSensors.map {
            TemperatureSensorReading(name: $0.name, smcKey: $0.smcKey,
                                     celsius: nil, isAvailable: false,
                                     timestamp: Date())
        }
    }

    private func string(from code: UInt32) -> String {
        let b = [UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff),
                 UInt8((code >> 8) & 0xff), UInt8(code & 0xff)]
        return String(decoding: b, as: UTF8.self)
    }

    private func parseIntSuffix(_ name: String) -> Int {
        let s = name.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
        return Int(s) ?? 0
    }
}
