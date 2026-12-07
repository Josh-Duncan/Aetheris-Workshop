import Darwin
import Foundation

/// Diagnostic tool: enumerates all network interfaces from getifaddrs()
/// and prints raw counter values for investigation.
/// Also inspects the actual structure type behind ifa_data.

func main() {
    var addrList: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addrList) == 0, let addrList = addrList else {
        print("ERROR: getifaddrs failed")
        exit(1)
    }
    defer { freeifaddrs(addrList) }

    print("=== Inspecting ifa_data for each interface ===")
    print("Name            AF    ifa_data ptr    ifa_addr ptr   Type hint")
    print("---             ---   -------------   -------------  -----------")

    var ptr: UnsafeMutablePointer<ifaddrs>? = addrList
    while let current = ptr {
        let name = String(cString: current.pointee.ifa_name)
        let af = Int32(current.pointee.ifa_addr.pointee.sa_family)
        let ifaDataPtr = current.pointee.ifa_data
        let ifaAddrPtr = current.pointee.ifa_addr

        let afStr: String
        if af == AF_LINK { afStr = "LINK" }
        else if af == AF_INET { afStr = "INET" }
        else if af == AF_INET6 { afStr = "INET6" }
        else { afStr = String(af) }

        // For LINK family, check what structure ifa_data points to
        var typeHint = ""
        if af == AF_LINK, let rawPtr = ifaDataPtr {
            // Check first few bytes to identify the structure
            let bytes = rawPtr.assumingMemoryBound(to: UInt8.self)
            // sockaddr_dl starts with: u_char sdl_len, u_char sdl_family, u_int16_t sdl_index
            let sdlLen = Int(bytes.pointee)
            let sdlFamily = Int(bytes.advanced(by: 1).pointee)
            typeHint = "sdl_len=\(sdlLen) sdl_family=\(sdlFamily)"

            // Also try interpreting as if_data64
            let ifd64 = rawPtr.assumingMemoryBound(to: if_data64.self)
            let ibytes64 = ifd64.pointee.ifi_ibytes
            let obytes64 = ifd64.pointee.ifi_obytes

            // Try interpreting as if_data
            let ifd = rawPtr.assumingMemoryBound(to: if_data.self)
            let ibytes = ifd.pointee.ifi_ibytes
            let obytes = ifd.pointee.ifi_obytes

            print("\(name.prefix(15))  \(afStr)  \(String(format: "0x%016X", UInt(bitPattern: rawPtr)))  \(String(format: "0x%016X", UInt(bitPattern: ifaAddrPtr)))  if_data64:ibytes=%llu obytes=%llu  if_data:ibytes=%llu obytes=%llu  \(typeHint)")
        } else {
            print("\(name.prefix(15))  \(afStr)  \(ifaDataPtr.map { String(format: "0x%016X", UInt(bitPattern: $0)) } ?? "nil")  \(String(format: "0x%016X", UInt(bitPattern: ifaAddrPtr)))  \(typeHint)")
        }

        ptr = current.pointee.ifa_next
    }

    print("")
    print("=== Struct sizes ===")
    print("MemoryLayout<if_data>.stride = \(MemoryLayout<if_data>.stride)")
    print("MemoryLayout<if_data64>.stride = \(MemoryLayout<if_data64>.stride)")
    print("MemoryLayout<sockaddr_dl>.stride = \(MemoryLayout<sockaddr_dl>.stride)")
    print("MemoryLayout<ifaddrs>.stride = \(MemoryLayout<ifaddrs>.stride)")
}

main()