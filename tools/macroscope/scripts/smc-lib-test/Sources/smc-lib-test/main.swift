#!/usr/bin/env swift
import Foundation
import IOKit
import IOKit.hid

func machErrorName(_ kr: kern_return_t) -> String {
    switch kr {
    case KERN_SUCCESS: return "KERN_SUCCESS"
    case KERN_NOT_FOUND: return "KERN_NOT_FOUND"
    case KERN_FAILURE: return "KERN_FAILURE"
    case KERN_INVALID_ARGUMENT: return "KERN_INVALID_ARGUMENT"
    case KERN_INVALID_RIGHT: return "KERN_INVALID_RIGHT"
    case KERN_INVALID_VALUE: return "KERN_INVALID_VALUE"
    default: return "ERR_" + String(kr)
    }
}

func jsonl(_ dict: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: dict),
       let json = String(data: data, encoding: .utf8) {
        print(json, terminator: "\n")
    }
}

func testLibSMC() {
    print("## libSMC Library Test")
    let libPath = "/usr/lib/libSMC.dylib"
    let handle = dlopen(libPath, RTLD_LAZY)
    var result: [String: Any] = [
        "test": "libsmc_library",
        "path": libPath,
        "dlopen_success": handle != nil,
        "symbols": [] as [[String: Any]]
    ]
    if handle != nil {
        let syms = [
            "SMCOpenAppleSMC", "SMCCloseAppleSMC", "SMCReadKey",
            "SMCReadKeyAsNumeric", "SMCGetKeyInfo", "SMCMakeUInt32Key",
            "SMCGetKeyFromIndex", "SMCReadKeyWithKnownSize"
        ]
        var symbols: [[String: Any]] = []
        for sym in syms {
            let ptr = dlsym(handle, sym)
            symbols.append(["name": sym, "resolved": ptr != nil])
        }
        result["symbols"] = symbols
        dlclose(handle)
    } else {
        let dErr = dlerror()
        result["dlopen_error"] = dErr != nil && dErr!.pointee != 0 ? String(cString: dErr!) : "unknown"
    }
    jsonl(result)
}

func testAppleSMCAllSelectors() {
    print("## AppleSMC All Selectors")
    var result: [String: Any] = [
        "test": "apple_smc_all_selectors",
        "service_found": false,
        "open_attempted": false,
        "open_code": nil as Int?,
        "open_name": nil as String?,
        "selector_results": [] as [[String: Any]],
        "error": nil as String?
    ]
    let match = IOServiceMatching("AppleSMCKeysEndpoint")
    var iter: io_iterator_t = 0
    let findR = IOServiceGetMatchingServices(kIOMasterPortDefault, match, &iter)
    if findR != KERN_SUCCESS {
        result["error"] = "find: " + machErrorName(findR)
        jsonl(result)
        return
    }
    result["service_found"] = true
    let svc = IOIteratorNext(iter)
    IOObjectRelease(iter)
    if svc == 0 {
        result["error"] = "no service"
        jsonl(result)
        return
    }
    var port: io_connect_t = 0
    let openR = IOServiceOpen(svc, mach_task_self_, 0, &port)
    result["open_attempted"] = true
    result["open_code"] = Int(openR)
    result["open_name"] = machErrorName(openR)
    if openR != KERN_SUCCESS {
        result["error"] = "open: " + machErrorName(openR)
        IOObjectRelease(svc)
        jsonl(result)
        return
    }
    print("  IOServiceOpen OK port=\(port)")
    let testKeyBytes: [UInt8] = [0x4D, 0x53, 0x53, 0x54]
    var keyUInt: UInt32 = 0
    for i in 0..<4 { keyUInt = (keyUInt << 8) | UInt32(testKeyBytes[i]) }
    for selector in 0...7 {
        var giIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var giOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var giSize = MemoryLayout.size(ofValue: giOut)
        let giR = IOConnectCallStructMethod(port, UInt32(selector), &giIn, MemoryLayout.size(ofValue: giIn), &giOut, &giSize)
        var rdIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var rdOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var rdSize = MemoryLayout.size(ofValue: rdOut)
        let rdR = IOConnectCallStructMethod(port, UInt32(selector), &rdIn, MemoryLayout.size(ofValue: rdIn), &rdOut, &rdSize)
        var setIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var setOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var setSize = MemoryLayout.size(ofValue: setOut)
        let setR = IOConnectCallStructMethod(port, UInt32(selector), &setIn, MemoryLayout.size(ofValue: setIn), &setOut, &setSize)
        var verIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var verOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var verSize = MemoryLayout.size(ofValue: verOut)
        let verR = IOConnectCallStructMethod(port, UInt32(selector), &verIn, MemoryLayout.size(ofValue: verIn), &verOut, &verSize)
        var accIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var accOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var accSize = MemoryLayout.size(ofValue: accOut)
        let accR = IOConnectCallStructMethod(port, UInt32(selector), &accIn, MemoryLayout.size(ofValue: accIn), &accOut, &accSize)
        var regIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, UInt8(selector), 0, 0, 0)
        var regOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var regSize = MemoryLayout.size(ofValue: regOut)
        let regR = IOConnectCallStructMethod(port, UInt32(selector), &regIn, MemoryLayout.size(ofValue: regIn), &regOut, &regSize)
        let selRow: [String: Any] = [
            "selector": selector,
            "get_info": ["rc": Int(giR), "rn": machErrorName(giR), "d8": Int(giOut.d8), "d32": Int(giOut.d32)],
            "read": ["rc": Int(rdR), "rn": machErrorName(rdR), "d8": Int(rdOut.d8), "d32": Int(rdOut.d32)],
            "set": ["rc": Int(setR), "rn": machErrorName(setR), "d8": Int(setOut.d8), "d32": Int(setOut.d32)],
            "version": ["rc": Int(verR), "rn": machErrorName(verR), "d8": Int(verOut.d8), "d32": Int(verOut.d32)],
            "accumulator": ["rc": Int(accR), "rn": machErrorName(accR), "d8": Int(accOut.d8), "d32": Int(accOut.d32)],
            "register": ["rc": Int(regR), "rn": machErrorName(regR), "d8": Int(regOut.d8), "d32": Int(regOut.d32)],
        ]
        var selResults = result["selector_results"] as? [[String: Any]] ?? []
        selResults.append(selRow)
        result["selector_results"] = selResults
        print("  Selector \(selector): gi=\(machErrorName(giR)) rd=\(machErrorName(rdR)) set=\(machErrorName(setR)) ver=\(machErrorName(verR)) acc=\(machErrorName(accR)) reg=\(machErrorName(regR))")
    }
    IOServiceClose(port)
    IOObjectRelease(svc)
    jsonl(result)
}

func testLibSMCDirect() {
    print("## libSMC Direct API Test")
    let libPath = "/usr/lib/libSMC.dylib"
    let handle = dlopen(libPath, RTLD_LAZY)
    var result: [String: Any] = [
        "test": "libsmc_direct",
        "dlopen_success": handle != nil,
        "open_result": nil as Int?,
        "open_name": nil as String?,
        "read_results": [] as [[String: Any]],
        "error": nil as String?
    ]
    if handle == nil {
        result["error"] = "libSMC not loadable"
        jsonl(result)
        return
    }
    typealias SMCOpenFunc = @convention(c) () -> Int32
    let smcOpen = unsafeBitCast(dlsym(handle, "SMCOpenAppleSMC"), to: SMCOpenFunc.self)
    let openStatus = smcOpen()
    result["open_result"] = Int(openStatus)
    result["open_name"] = openStatus == 0 ? "SMC_STATUS_SUCCESS" : "SMC_STATUS_\(openStatus)"
    print("  SMCOpenAppleSMC: \(openStatus)")
    if openStatus != 0 {
        result["error"] = "SMCOpenAppleSMC failed: \(openStatus)"
        dlclose(handle)
        jsonl(result)
        return
    }
    let tempKeys = ["MSST", "TS0C", "TS1C", "TS2C", "Temp", "HTP ", "CPU0", "GPU0"]
    typealias SMCReadKeyFunc = @convention(c) (UnsafePointer<Int8>, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<UInt8>, UnsafeMutablePointer<UInt32>) -> Int32
    let smcReadKey = unsafeBitCast(dlsym(handle, "SMCReadKey"), to: SMCReadKeyFunc.self)
    var keyInfoType: Int32 = 0
    var keyDataSize: UInt32 = 32
    var keyData: [UInt8] = [UInt8](repeating: 0, count: 32)
    for keyStr in tempKeys {
        var keyBytes = [Int8](keyStr.utf8.map { Int8($0) })
        keyBytes.append(0)
        var ds = keyDataSize
        var kd = keyData
        let status = smcReadKey(&keyBytes[0], &keyInfoType, &kd[0], &ds)
        let hex = kd.prefix(Int(ds)).map { String(format: "%02x", $0) }.joined()
        var rr = result["read_results"] as? [[String: Any]] ?? []
        rr.append(["key": keyStr, "status": Int(status), "type": Int(keyInfoType), "size": Int(ds), "hex": hex])
        result["read_results"] = rr
        print("  SMCReadKey('\(keyStr)'): status=\(status) type=\(keyInfoType) size=\(ds) hex=\(hex)")
    }
    typealias SMCCloseFunc = @convention(c) () -> Int32
    let smcClose = unsafeBitCast(dlsym(handle, "SMCCloseAppleSMC"), to: SMCCloseFunc.self)
    let closeStatus = smcClose()
    print("  SMCCloseAppleSMC: \(closeStatus)")
    dlclose(handle)
    jsonl(result)
}

func testIOHIDElementBased() {
    print("## IOHID Element-Based Access")
    var result: [String: Any] = [
        "test": "iohid_element_based",
        "btm_opened": false,
        "btm_element_count": nil as Int?,
        "btm_open_rc": nil as Int?,
        "btm_open_name": nil as String?,
        "nvme_opened": false,
        "temp_opened": false,
        "error": nil as String?
    ]
    let btmMatch = IOServiceMatching("AppleBTM")
    var btmIter: io_iterator_t = 0
    let btmFind = IOServiceGetMatchingServices(kIOMasterPortDefault, btmMatch, &btmIter)
    if btmFind == KERN_SUCCESS {
        let btmSvc = IOIteratorNext(btmIter)
        IOObjectRelease(btmIter)
        if btmSvc != 0 {
            let btmHid = IOHIDDeviceCreate(kCFAllocatorDefault, btmSvc)
            if btmHid != nil {
                let h = btmHid!
                let btmOpenR = IOHIDDeviceOpen(h, IOOptionBits(0))
                result["btm_opened"] = true
                result["btm_open_rc"] = Int(btmOpenR)
                result["btm_open_name"] = machErrorName(btmOpenR)
                if btmOpenR == KERN_SUCCESS {
                    print("  AppleBTM open OK")
                    result["btm_element_count"] = -1
                    for reportID in [1, 2] {
                        var buf = [UInt8](repeating: 0, count: 2048)
                        var len: CFIndex = 2048
                        let r = IOHIDDeviceGetReport(h, kIOHIDReportTypeInput, CFIndex(reportID), &buf, &len)
                        let hex = buf.prefix(Int(len)).map { String(format: "%02x", $0) }.joined()
                        result["report_\(reportID)"] = ["rc": Int(r), "len": Int(len), "hex": String(hex.prefix(48))]
                        print("  Report \(reportID): rc=\(r) len=\(len) hex=\(String(hex.prefix(48)))")
                    }
                    IOHIDDeviceClose(h, IOOptionBits(0))
                } else {
                    print("  AppleBTM open FAIL: " + machErrorName(btmOpenR))
                }
            }
            IOObjectRelease(btmSvc)
        }
    }
    jsonl(result)
}

func testBatteryTempBaseline() {
    print("## Battery Temperature Baseline")
    let batMatch = IOServiceMatching("AppleSmartBattery")
    var batIter: io_iterator_t = 0
    let batFind = IOServiceGetMatchingServices(kIOMainPortDefault, batMatch, &batIter)
    var temps: [Double] = []
    if batFind == KERN_SUCCESS {
        for _ in 0..<5 {
            let batSvc = IOIteratorNext(batIter)
            if batSvc != 0 {
                if let prop = IORegistryEntryCreateCFProperty(batSvc, "Temperature" as CFString, kCFAllocatorDefault, 0) {
                    if let num = prop.takeRetainedValue() as? Int {
                        temps.append(Double(num) / 100.0)
                    }
                }
                IOObjectRelease(batSvc)
            }
        }
        IOObjectRelease(batIter)
    }
    let avg = temps.count > 0 ? temps.reduce(0, +) / Double(temps.count) : 0.0
    var result: [String: Any] = [
        "test": "battery_temp_baseline",
        "readings_celsius": temps as [Any],
        "avg": avg.isFinite ? avg : -999.0,
        "count": temps.count
    ]
    if temps.count > 0, let mn = temps.min(), let mx = temps.max() {
        result["min"] = mn
        result["max"] = mx
    }
    jsonl(result)
}

print("=== Gate 5D Diagnostic ===")
jsonl(["session": "gate_5d", "hw": "Mac17,9 M5 Pro", "ts": Date().ISO8601Format()])
testLibSMC()
print("")
testAppleSMCAllSelectors()
print("")
testIOHIDElementBased()
print("")
testLibSMCDirect()
print("")
testBatteryTempBaseline()
print("=== Gate 5D Complete ===")