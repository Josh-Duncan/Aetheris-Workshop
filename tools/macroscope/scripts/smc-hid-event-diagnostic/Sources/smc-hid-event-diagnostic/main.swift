#!/usr/bin/env swift
import Foundation
import IOKit
import IOKit.hid
import CIOHIDShim

func jsonl(_ dict: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: dict), let json = String(data: data, encoding: .utf8) { print(json, terminator: "\n") }
}

func machErrorName(_ kr: kern_return_t) -> String {
    switch kr {
    case KERN_SUCCESS: return "KERN_SUCCESS"
    case KERN_NOT_FOUND: return "KERN_NOT_FOUND"
    case KERN_FAILURE: return "KERN_FAILURE"
    case KERN_INVALID_ARGUMENT: return "KERN_INVALID_ARGUMENT"
    case KERN_INVALID_RIGHT: return "KERN_INVALID_RIGHT"
    default: return "ERR_" + String(kr)
    }
}

func fourCharCode(_ key: String) -> UInt32? {
    let c = Array(key.utf8); guard c.count == 4 else { return nil }
    return UInt32(c[0])<<24|UInt32(c[1])<<16|UInt32(c[2])<<8|UInt32(c[3])
}

func string(from code: UInt32) -> String {
    let b = [UInt8((code>>24)&0xff),UInt8((code>>16)&0xff),UInt8((code>>8)&0xff),UInt8(code&0xff)]
    return String(decoding: b, as: UTF8.self)
}
struct SMCBytes32 {
    var b:(UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8)
    init() { b=(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0) }
    subscript(i:Int)->UInt8 { get { switch i { case 0:return b.0;case 1:return b.1;case 2:return b.2;case 3:return b.3;case 4:return b.4;case 5:return b.5;case 6:return b.6;case 7:return b.7;case 8:return b.8;case 9:return b.9;case 10:return b.10;case 11:return b.11;case 12:return b.12;case 13:return b.13;case 14:return b.14;case 15:return b.15;case 16:return b.16;case 17:return b.17;case 18:return b.18;case 19:return b.19;case 20:return b.20;case 21:return b.21;case 22:return b.22;case 23:return b.23;case 24:return b.24;case 25:return b.25;case 26:return b.26;case 27:return b.27;case 28:return b.28;case 29:return b.29;case 30:return b.30;case 31:return b.31;default:return 0}} set { switch i { case 0:b.0=newValue;case 1:b.1=newValue;case 2:b.2=newValue;case 3:b.3=newValue;case 4:b.4=newValue;case 5:b.5=newValue;case 6:b.6=newValue;case 7:b.7=newValue;case 8:b.8=newValue;case 9:b.9=newValue;case 10:b.10=newValue;case 11:b.11=newValue;case 12:b.12=newValue;case 13:b.13=newValue;case 14:b.14=newValue;case 15:b.15=newValue;case 16:b.16=newValue;case 17:b.17=newValue;case 18:b.18=newValue;case 19:b.19=newValue;case 20:b.20=newValue;case 21:b.21=newValue;case 22:b.22=newValue;case 23:b.23=newValue;case 24:b.24=newValue;case 25:b.25=newValue;case 26:b.26=newValue;case 27:b.27=newValue;case 28:b.28=newValue;case 29:b.29=newValue;case 30:b.30=newValue;case 31:b.31=newValue;default:break}}} }
struct SMCVersion { var major:UInt8=0;var minor:UInt8=0;var build:UInt8=0;var reserved:UInt8=0;var release:UInt16=0 }
struct SMCPLimitData { var version:UInt16=0;var length:UInt16=0;var cpuPLimit:UInt32=0;var gpuPLimit:UInt32=0;var memPLimit:UInt32=0 }
struct SMCKeyInfoData { var dataSize:UInt32=0;var dataType:UInt32=0;var dataAttributes:UInt8=0;private var reserved:(UInt8,UInt8,UInt8)=(0,0,0) }
struct SMCParamStruct { var key:UInt32=0;var vers=SMCVersion();var pLimitData=SMCPLimitData();var keyInfo=SMCKeyInfoData();var result:UInt8=0;var status:UInt8=0;var data8:UInt8=0;var data32:UInt32=0;var bytes=SMCBytes32() }

private func callSMC(_ request: inout SMCParamStruct, _ port: io_connect_t) -> kern_return_t {
    var output:SMCParamStruct=request; var outputSize=MemoryLayout<SMCParamStruct>.size
    return IOConnectCallStructMethod(port,2,&request,MemoryLayout<SMCParamStruct>.size,&output,&outputSize)
}
func testSMCTemperatureKeys() {
    print("## SMC Temperature Keys (Tp*, Te*, Tg*, MSST, etc.)")
    var result: [String: Any] = ["test":"smc_temperature_keys","research_lead":"Tp*/Te*/Tg*","source":"Independent research","protocol":"Gen 4 AppleSMC expanded","keys_tested":[] as [[String:Any]],"error":nil as String?]
    let match = IOServiceMatching("AppleSMCKeysEndpoint")
    var iter: io_iterator_t = 0
    let findR = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter)
    if findR != KERN_SUCCESS { result["error"]="find: "+machErrorName(findR); jsonl(result); return }
    let svc = IOIteratorNext(iter); IOObjectRelease(iter)
    if svc == 0 { result["error"]="no service"; jsonl(result); return }
    var port: io_connect_t = 0
    let openR = IOServiceOpen(svc, mach_task_self_, 0, &port)
    if openR != KERN_SUCCESS { result["error"]="open: "+machErrorName(openR); IOObjectRelease(svc); jsonl(result); return }
    print("  IOServiceOpen OK port="+String(port))
    let tempKeys = ["MSST","TS0C","TS1C","TS2C","TP0b","TP1b","TP2b","TE0b","TE1b","TG0b","TG1b","Temp","HTP ","CPU0","GPU0","Tc0 ","Tg0 ","Te0 ","TH0P","TM0P","TB0T","TA0P","AS2C","ASTC","PRT ","SC0C","SP0 ","VTce","WaA0","sP72"]
    var tested: [[String: Any]] = []
    for keyStr in tempKeys {
        guard let keyCode = fourCharCode(keyStr) else { continue }
        var ir = SMCParamStruct(); ir.key = keyCode; ir.data8 = 9
        let iR = callSMC(&ir, port)
        var rr = SMCParamStruct(); rr.key = keyCode; rr.data8 = 5
        let rR = callSMC(&rr, port)
        let dt = ir.keyInfo.dataSize>0 ? string(from:ir.keyInfo.dataType) : "N/A"
        var e: [String: Any] = ["key":keyStr,"gi_rc":Int(iR),"gi_rn":machErrorName(iR),"gi_result":Int(ir.result),"rd_rc":Int(rR),"rd_rn":machErrorName(rR),"rd_result":Int(rr.result),"data_size":Int(ir.keyInfo.dataSize),"data_type":dt,"data_attr":Int(ir.keyInfo.dataAttributes),"raw_hex":"N/A","raw_val":nil as Int?,"dec_c100":nil as Double?]
        if iR == 0 && ir.result == 0 && ir.keyInfo.dataSize > 0 {
            let hex = (0..<min(Int(ir.keyInfo.dataSize),32)).map{String(format:"%02x",rr.bytes[$0])}.joined()
            e["raw_hex"] = hex
            if ir.keyInfo.dataSize >= 2 { let r16 = UInt16(rr.bytes[0])<<8|UInt16(rr.bytes[1]); e["raw_val"]=Int(r16); e["dec_c100"]=Double(Int16(r16))/100.0 }
            print("  "+keyStr+": size="+String(ir.keyInfo.dataSize)+" raw="+hex)
        } else { print("  "+keyStr+": unavailable gi_res="+String(ir.result)+" rd_res="+String(rr.result)) }
        tested.append(e)
    }
    result["keys_tested"] = tested
    print("  -- Enumerating all SMC keys --")
    var enumKeys: [[String: Any]] = []
    for idx in 0..<256 {
        var er = SMCParamStruct(); er.data8 = 8; er.data32 = UInt32(idx)
        let eR = callSMC(&er, port)
        if eR == 0 && er.result == 0 {
            let kn = string(from: er.key)
            let bs = [UInt8((er.key>>24)&0xff),UInt8((er.key>>16)&0xff),UInt8((er.key>>8)&0xff),UInt8(er.key&0xff)]
            if bs.allSatisfy({$0>=32 && $0<127}) { enumKeys.append(["index":idx,"name":kn]) }
        }
    }
    result["total_keys"] = enumKeys.count; result["sample_keys"] = Array(enumKeys.prefix(20))
    print("  Total SMC keys: "+String(enumKeys.count))
    let fanKR = enumKeys.filter{let n=$0["name"] as? String ?? ""; return n.hasPrefix("F")||n.hasPrefix("f")}
    let tempKR = enumKeys.filter{let n=$0["name"] as? String ?? ""; return n.hasPrefix("T")||n.hasPrefix("t")}
    _ = fanKR
    _ = tempKR
    result["fan_keys"] = fanKR; result["temp_keys"] = tempKR
    print("  Fan-related: "+String(fanKR.count)+", Temp-related: "+String(tempKR.count))
    IOServiceClose(port); IOObjectRelease(svc); jsonl(result)
}
func testFanRPM() {
    print("## Fan RPM Access (SMC Keys F0Ac, F1Ac, etc.)")
    var result: [String: Any] = ["test":"fan_rpm","research_lead":"F0Ac/F1Ac fan RPM keys","source":"bradr23/mac-fan-speed (MIT)","protocol":"Gen 4 AppleSMC expanded struct","fan_count":0,"fans":[] as [[String:Any]],"error":nil as String?]
    let match = IOServiceMatching("AppleSMCKeysEndpoint")
    var iter: io_iterator_t = 0
    let findR = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter)
    if findR != KERN_SUCCESS { result["error"]="find: "+machErrorName(findR); jsonl(result); return }
    let svc = IOIteratorNext(iter); IOObjectRelease(iter)
    if svc == 0 { result["error"]="no service"; jsonl(result); return }
    var port: io_connect_t = 0
    let openR = IOServiceOpen(svc, mach_task_self_, 0, &port)
    if openR != KERN_SUCCESS { result["error"]="open: "+machErrorName(openR); IOObjectRelease(svc); jsonl(result); return }
    print("  IOServiceOpen OK port="+String(port))
    var fnumReq = SMCParamStruct(); fnumReq.key = fourCharCode("FNum")!; fnumReq.data8 = 5
    let fnumR = callSMC(&fnumReq, port)
    var fanCount = 0
    if fnumR == 0 && fnumReq.result == 0 { fanCount = Int(fnumReq.data8); print("  FNum: "+String(fanCount)+" fans") }
    else { print("  FNum failed: result="+String(fnumReq.result)) }
    result["fan_count"] = fanCount
    var fans: [[String: Any]] = []
    let fanLimit = min(fanCount, 10)
    for i in 0..<fanLimit {
        let kp = "F"+String(i)
        var fd: [String: Any] = ["index":i,"key_prefix":kp]
        guard let acKey = fourCharCode(kp+"Ac") else { continue }
        var ar = SMCParamStruct(); ar.key = acKey; ar.data8 = 5
        let aR = callSMC(&ar, port)
        if aR == 0 && ar.result == 0 && ar.keyInfo.dataSize > 0 {
            fd["actualRPM"] = Double(ar.data32); fd["actualRPMType"] = string(from: ar.keyInfo.dataType); fd["actualRPMRaw"] = Int(ar.data32); print("  F"+String(i)+"Ac: "+String(ar.data32)+" RPM")
        } else { fd["actualRPM"] = nil; print("  F"+String(i)+"Ac: unavailable res="+String(ar.result)) }
        if let mnKey = fourCharCode(kp+"Mn") { var mr = SMCParamStruct(); mr.key = mnKey; mr.data8 = 5; let mR = callSMC(&mr, port); if mR == 0 && mr.result == 0 && mr.keyInfo.dataSize > 0 { fd["minRPM"] = Double(mr.data32); print("  F"+String(i)+"Mn: "+String(mr.data32)) } else { fd["minRPM"] = nil } } else { fd["minRPM"] = nil }
        if let mxKey = fourCharCode(kp+"Mx") { var xr = SMCParamStruct(); xr.key = mxKey; xr.data8 = 5; let xR = callSMC(&xr, port); if xR == 0 && xr.result == 0 && xr.keyInfo.dataSize > 0 { fd["maxRPM"] = Double(xr.data32); print("  F"+String(i)+"Mx: "+String(xr.data32)) } else { fd["maxRPM"] = nil } } else { fd["maxRPM"] = nil }
        if let tgKey = fourCharCode(kp+"Tg") { var tr = SMCParamStruct(); tr.key = tgKey; tr.data8 = 5; let tR = callSMC(&tr, port); if tR == 0 && tr.result == 0 && tr.keyInfo.dataSize > 0 { fd["targetRPM"] = Double(tr.data32); print("  F"+String(i)+"Tg: "+String(tr.data32)) } else { fd["targetRPM"] = nil } } else { fd["targetRPM"] = nil }
        if let mdKey = fourCharCode(kp+"Md") { var md = SMCParamStruct(); md.key = mdKey; md.data8 = 5; let dR = callSMC(&md, port); if dR == 0 && md.result == 0 && md.keyInfo.dataSize > 0 { fd["modeRaw"] = Double(md.data8); print("  F"+String(i)+"Md: "+String(md.data8)) } else { if let md2Key = fourCharCode(kp+"md") { var md2 = SMCParamStruct(); md2.key = md2Key; md2.data8 = 5; let d2R = callSMC(&md2, port); if d2R == 0 && md2.result == 0 && md2.keyInfo.dataSize > 0 { fd["modeRaw"] = Double(md2.data8); fd["modeKeyVariant"] = kp+"md" } else { fd["modeRaw"] = nil } } else { fd["modeRaw"] = nil } } } else { fd["modeRaw"] = nil }
        if fd["actualRPM"] != nil { fans.append(fd) }
    }
    result["fans"] = fans; IOServiceClose(port); IOObjectRelease(svc); jsonl(result)
}
func testIOHIDEventSystem() {
    print("## IOHID Event System Temperature Access")
    var result: [String: Any] = ["test":"iohid_event_system","research_lead":"IOHID event-system","source":"bradr23/mac-fan-speed (MIT)","protocol":"IOHIDEventSystemClient -> CopyEvent","client_created":false,"services_found":0,"services":[] as [[String:Any]],"error":nil as String?]
    let clientOpt = IOHIDEventSystemClientCreate(kCFAllocatorDefault)
    guard let client = clientOpt else { result["error"]="ClientCreate NULL"; jsonl(result); return }
    result["client_created"] = true; print("  IOHIDEventSystemClientCreate: OK")
    let services = IOHIDEventSystemClientCopyServices(client)
    if services == nil { result["error"]="CopyServices NULL"; CIOHIDReleaseClient(client); jsonl(result); return }
    let count = CFArrayGetCount(services)
    result["services_found"] = count; print("  Services found: "+String(count))
    let ignored = ["keyboard","mouse","cursor","trackpad","button","volume","display","ambient","light","accelerometer","gyroscope","magnetometer","proximity","lid","power","fan","placeholder","null"]
    var entries: [[String: Any]] = []
    for i in 0..<count {
        guard let raw = CFArrayGetValueAtIndex(services, i) else { continue }
        let svc = CIOHIDServiceClientRef(raw)
        var nb = [CChar](repeating:0,count:256)
        guard CIOHIDCopySensorName(svc, &nb, 256) == 1 else { continue }
        let trimmed = nb.prefix { $0 != 0 }
        let name = String(decoding: trimmed.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let nl = name.lowercased()
        if ignored.contains(where:{nl.contains($0)}) && !nl.contains("temp") && !nl.contains("tdie") && !nl.contains("tdev") && !nl.contains("tcal") && !nl.contains("pmu") && !nl.contains("soc") { continue }
        let kc = CIOHIDCopySensorKey(svc)
        let sk = kc == 0 ? nil : string(from: kc)
        var tc: Double = 0; let tok = CIOHIDReadTemperature(svc, &tc)
        let skr = kc==0 ? nil : Int(kc)
        let tcv = tok==1 ? tc : nil
        var e: [String: Any] = ["name":name,"smc_key":sk,"smc_key_raw":skr,"temp_ok":tok==1,"temp_celsius":tcv]
        let sn = sk ?? "no-key"
        if tok == 1 { print("  "+name+" ["+sn+"]: "+String(tc)+"C") }
        else { print("  "+name+" ["+sn+"]: no reading") }
        entries.append(e)
    }
    result["services"] = entries; CIOHIDReleaseClient(client); jsonl(result)
}

func testBatteryTempBaseline() {
    print("## Battery Temperature Baseline")
    let bm = IOServiceMatching("AppleSmartBattery")
    var bi: io_iterator_t = 0
    let bf = IOServiceGetMatchingServices(kIOMainPortDefault, bm, &bi)
    var temps: [Double] = []
    if bf == KERN_SUCCESS {
        for _ in 0..<5 {
            let bs = IOIteratorNext(bi)
            if bs != 0 {
                if let p = IORegistryEntryCreateCFProperty(bs, "Temperature" as CFString, kCFAllocatorDefault, 0) {
                    if let n = p.takeRetainedValue() as? Int { temps.append(Double(n)/100.0) }
                }
                IOObjectRelease(bs)
            }
        }
        IOObjectRelease(bi)
    }
    let avg = temps.count > 0 ? temps.reduce(0,+)/Double(temps.count) : 0.0
    let av = avg.isFinite ? avg : -999.0
    var r: [String: Any] = ["test":"battery_temp_baseline","readings":temps as [Any],"avg":av,"count":temps.count]
    if temps.count > 0, let mn = temps.min(), let mx = temps.max() { r["min"]=mn; r["max"]=mx }
    jsonl(r)
}

print("=== Gate 5E Independent Sensor-Access Lead Validation ===")
jsonl(["session":"gate_5e","hw":"Mac17,9 M5 Pro","ts":Date().ISO8601Format()])
testFanRPM(); print("")
testSMCTemperatureKeys(); print("")
testIOHIDEventSystem(); print("")
testBatteryTempBaseline()
print("=== Gate 5E Complete ===")