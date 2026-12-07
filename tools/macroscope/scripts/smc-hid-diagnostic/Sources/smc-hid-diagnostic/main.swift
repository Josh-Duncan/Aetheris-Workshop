#!/usr/bin/env swift
import Foundation
import IOKit
import IOKit.hid

func jsonl(_ dict: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: dict),
       let json = String(data: data, encoding: .utf8) {
        print(json, terminator: "\n")
    }
}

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

func getReportHex(_ h: IOHIDDevice, _ type: IOHIDReportType, _ id: CFIndex) -> (Int, String, String, Int) {
    var buf = [UInt8](repeating: 0, count: 256)
    var len: CFIndex = 256
    let r = IOHIDDeviceGetReport(h, type, id, &buf, &len)
    let hex = buf.prefix(Int(len)).map { String(format: "%02x", $0) }.joined()
    return (Int(r), machErrorName(r), hex, Int(len))
}

func testAppleSMC() {
    print("## AppleSMC")
    var result: [String: Any] = [
        "test": "apple_smc",
        "service_found": false,
        "find_result_code": nil as Int?,
        "find_result_name": nil as String?,
        "client_open_attempted": false,
        "client_open_code": nil as Int?,
        "client_open_name": nil as String?,
        "key_tests": [] as [[String: Any]],
        "error": nil as String?
    ]
    let match = IOServiceMatching("AppleSMCKeysEndpoint")
    var iter: io_iterator_t = 0
    let findR = IOServiceGetMatchingServices(kIOMasterPortDefault, match, &iter)
    result["find_result_code"] = Int(findR)
    result["find_result_name"] = machErrorName(findR)
    if findR != KERN_SUCCESS {
        result["error"] = "IOServiceGetMatchingServices: " + machErrorName(findR)
        print("  FAIL find: " + machErrorName(findR))
        jsonl(result)
        return
    }
    result["service_found"] = true
    let svc = IOIteratorNext(iter)
    IOObjectRelease(iter)
    if svc == 0 {
        result["error"] = "IOIteratorNext returned NULL"
        print("  FAIL: no service")
        jsonl(result)
        return
    }
    var port: io_connect_t = 0
    let openR = IOServiceOpen(svc, mach_task_self_, 0, &port)
    result["client_open_attempted"] = true
    result["client_open_code"] = Int(openR)
    result["client_open_name"] = machErrorName(openR)
    if openR != KERN_SUCCESS {
        result["error"] = "IOServiceOpen: " + machErrorName(openR)
        print("  FAIL open: " + machErrorName(openR))
        IOObjectRelease(svc)
        jsonl(result)
        return
    }
    print("  IOServiceOpen OK port=" + String(port))
    let testKeys = ["MSST", "ASIC%", "F0SN", "F1SN", "XXTc", "pSg ", "CM ", "KEd "]
    var keyTests: [[String: Any]] = []
    for keyStr in testKeys {
        var kb = [UInt8](repeating: 0, count: 5)
        keyStr.data(using: .ascii)!.copyBytes(to: UnsafeMutableRawBufferPointer(start: &kb, count: kb.count))
        let keyUInt = UInt32(kb[0]) << 24 | UInt32(kb[1]) << 16 | UInt32(kb[2]) << 8 | UInt32(kb[3])
        var giIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, 4, 0, 0, 0)
        var giOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var giSize = MemoryLayout.size(ofValue: giOut)
        let giR = IOConnectCallStructMethod(port, 4, &giIn, MemoryLayout.size(ofValue: giIn), &giOut, &giSize)
        var rdIn: (key: UInt32, d8: UInt8, d32: UInt32, cmd: UInt8, r: UInt8, s: UInt8, sp: UInt8) = (keyUInt, 0, 0, 2, 0, 0, 0)
        var rdOut: (d8: UInt8, d32: UInt32, r: UInt8, s: UInt8, sp: UInt8) = (0, 0, 0, 0, 0)
        var rdSize = MemoryLayout.size(ofValue: rdOut)
        let rdR = IOConnectCallStructMethod(port, 2, &rdIn, MemoryLayout.size(ofValue: rdIn), &rdOut, &rdSize)
        keyTests.append(["key": keyStr, "get_info_rc": Int(giR), "get_info_rn": machErrorName(giR), "read_rc": Int(rdR), "read_rn": machErrorName(rdR), "info_d8": Int(giOut.d8), "info_d32": Int(giOut.d32), "read_d32": Int(rdOut.d32), "read_r": Int(rdOut.r), "read_s": Int(rdOut.s)])
    }
    result["key_tests"] = keyTests
    IOServiceClose(port)
    IOObjectRelease(svc)
    jsonl(result)
}
func testIOHID() {
    print("## IOHID")
    var tempReports: [[String: Any]] = []
    var btmReports: [[String: Any]] = []
    var result: [String: Any] = [
        "test": "iohid",
        "temp_sensors_found": 0,
        "btm_found": false,
        "temp_open_attempted": false,
        "temp_open_code": nil as Int?,
        "temp_open_name": nil as String?,
        "temp_reports": tempReports,
        "btm_open_attempted": false,
        "btm_open_code": nil as Int?,
        "btm_open_name": nil as String?,
        "btm_reports": btmReports,
        "error": nil as String?
    ]
    let tempMatch = IOServiceMatching("AppleARMPMUTempSensor")
    var tempIter: io_iterator_t = 0
    let tempFind = IOServiceGetMatchingServices(kIOMasterPortDefault, tempMatch, &tempIter)
    var tempCount = 0
    if tempFind == KERN_SUCCESS {
        while true {
            let svc = IOIteratorNext(tempIter)
            if svc == 0 { break }
            tempCount += 1
            let hidDev = IOHIDDeviceCreate(kCFAllocatorDefault, svc)
            if hidDev != nil {
                let h = hidDev!
                let ioOpenR = IOHIDDeviceOpen(h, IOOptionBits(0))
                var reportEntry: [String: Any] = ["sensor_index": tempCount, "open_rc": Int(ioOpenR), "open_rn": machErrorName(ioOpenR)]
                if ioOpenR == KERN_SUCCESS {
                    print("  Temp sensor \(tempCount) open OK")
                    let feat = getReportHex(h, kIOHIDReportTypeFeature, 0)
                    reportEntry["feature_rc"] = feat.0
                    reportEntry["feature_rn"] = feat.1
                    reportEntry["feature_hex"] = feat.2
                    reportEntry["feature_len"] = feat.3
                    let inp = getReportHex(h, kIOHIDReportTypeInput, 0)
                    reportEntry["input_rc"] = inp.0
                    reportEntry["input_rn"] = inp.1
                    reportEntry["input_hex"] = inp.2
                    reportEntry["input_len"] = inp.3
                    IOHIDDeviceClose(h, IOOptionBits(0))
                } else {
                    print("  Temp sensor \(tempCount) open FAIL: " + machErrorName(ioOpenR))
                    reportEntry["error"] = "IOHIDDeviceOpen: " + machErrorName(ioOpenR)
                }
                tempReports.append(reportEntry)
                if tempCount >= 2 { break }
            } else {
                print("  Temp sensor \(tempCount) hid create FAIL")
            }
            IOObjectRelease(svc)
        }
        IOObjectRelease(tempIter)
    }
    result["temp_sensors_found"] = tempCount
    result["temp_find_rc"] = Int(tempFind)
    result["temp_open_attempted"] = tempCount > 0
    let btmMatch = IOServiceMatching("AppleBTM")
    var btmIter: io_iterator_t = 0
    let btmFind = IOServiceGetMatchingServices(kIOMasterPortDefault, btmMatch, &btmIter)
    if btmFind == KERN_SUCCESS {
        let btmSvc = IOIteratorNext(btmIter)
        IOObjectRelease(btmIter)
        if btmSvc != 0 {
            result["btm_found"] = true
            let btmHid = IOHIDDeviceCreate(kCFAllocatorDefault, btmSvc)
            if btmHid != nil {
                let h = btmHid!
                let btmOpenR = IOHIDDeviceOpen(h, IOOptionBits(0))
                result["btm_open_attempted"] = true
                result["btm_open_code"] = Int(btmOpenR)
                result["btm_open_name"] = machErrorName(btmOpenR)
                if btmOpenR == KERN_SUCCESS {
                    print("  AppleBTM open OK")
                    let feat = getReportHex(h, kIOHIDReportTypeFeature, 0)
                    var btmReport: [String: Any] = ["feature_rc": feat.0, "feature_rn": feat.1, "feature_hex": feat.2, "feature_len": feat.3]
                    let inp = getReportHex(h, kIOHIDReportTypeInput, 0)
                    btmReport["input_rc"] = inp.0
                    btmReport["input_rn"] = inp.1
                    btmReport["input_hex"] = inp.2
                    btmReport["input_len"] = inp.3
                    btmReports.append(btmReport)
                    IOHIDDeviceClose(h, IOOptionBits(0))
                } else {
                    print("  AppleBTM open FAIL: " + machErrorName(btmOpenR))
                    result["error"] = "AppleBTM IOHIDDeviceOpen: " + machErrorName(btmOpenR)
                }
            } else {
                print("  AppleBTM hid create FAIL")
                result["error"] = "AppleBTM IOHIDDeviceCreate failed"
            }
            IOObjectRelease(btmSvc)
        }
    }
    jsonl(result)
}

print("=== Gate 5C Diagnostic ===")
jsonl(["session": "gate_5c", "hw": "Mac17,9 M5 Pro", "ts": Date().ISO8601Format()])
testAppleSMC()
print("")
testIOHID()
print("=== Gate 5C Complete ===")
