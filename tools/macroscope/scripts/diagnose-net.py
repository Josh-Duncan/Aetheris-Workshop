#!/usr/bin/env python3
"""Diagnostic: inspect getifaddrs() raw data and compare with netstat."""
import ctypes
import ctypes.util
import subprocess
import struct

libc = ctypes.CDLL(ctypes.util.find_library('c'))

# Define C structures
class sockaddr(ctypes.Structure):
    _fields_ = [('sa_len', ctypes.c_ubyte), ('sa_family', ctypes.c_ushort)]

class _ifaddrs(ctypes.Structure):
    pass
_ifaddrs._fields_ = [
    ('ifa_next', ctypes.POINTER(_ifaddrs)),
    ('ifa_name', ctypes.c_char_p),
    ('ifa_flags', ctypes.c_uint),
    ('ifa_addr', ctypes.POINTER(sockaddr)),
    ('ifa_netmask', ctypes.POINTER(sockaddr)),
    ('ifa_dstaddr', ctypes.POINTER(sockaddr)),
    ('ifa_data', ctypes.c_void_p),
]
ifaddrs = _ifaddrs

class if_data(ctypes.Structure):
    _fields_ = [
        ('ifi_type', ctypes.c_ubyte), ('ifi_typelen', ctypes.c_ubyte),
        ('ifi_physical', ctypes.c_ubyte), ('ifi_addrlen', ctypes.c_ubyte),
        ('ifi_hdrlen', ctypes.c_ubyte), ('ifi_recvquota', ctypes.c_ubyte),
        ('ifi_xmitquota', ctypes.c_ubyte), ('ifi_unused1', ctypes.c_ubyte),
        ('ifi_mtu', ctypes.c_uint32), ('ifi_metric', ctypes.c_uint32),
        ('ifi_baudrate', ctypes.c_uint32),
        ('ifi_ipackets', ctypes.c_uint32), ('ifi_ierrors', ctypes.c_uint32),
        ('ifi_opackets', ctypes.c_uint32), ('ifi_oerrors', ctypes.c_uint32),
        ('ifi_collisions', ctypes.c_uint32),
        ('ifi_ibytes', ctypes.c_uint32), ('ifi_obytes', ctypes.c_uint32),
        ('ifi_imcasts', ctypes.c_uint32), ('ifi_omcasts', ctypes.c_uint32),
        ('ifi_iqdrops', ctypes.c_uint32), ('ifi_noproto', ctypes.c_uint32),
        ('ifi_recvtiming', ctypes.c_uint32), ('ifi_xmittiming', ctypes.c_uint32),
    ]

class if_data64(ctypes.Structure):
    _pack_ = 1
    _fields_ = [
        ('ifi_type', ctypes.c_ubyte), ('ifi_typelen', ctypes.c_ubyte),
        ('ifi_physical', ctypes.c_ubyte), ('ifi_addrlen', ctypes.c_ubyte),
        ('ifi_hdrlen', ctypes.c_ubyte), ('ifi_recvquota', ctypes.c_ubyte),
        ('ifi_xmitquota', ctypes.c_ubyte), ('ifi_unused1', ctypes.c_ubyte),
        ('ifi_mtu', ctypes.c_uint32), ('ifi_metric', ctypes.c_uint32),
        ('ifi_baudrate', ctypes.c_uint64),
        ('ifi_ipackets', ctypes.c_uint64), ('ifi_ierrors', ctypes.c_uint64),
        ('ifi_opackets', ctypes.c_uint64), ('ifi_oerrors', ctypes.c_uint64),
        ('ifi_collisions', ctypes.c_uint64),
        ('ifi_ibytes', ctypes.c_uint64), ('ifi_obytes', ctypes.c_uint64),
        ('ifi_imcasts', ctypes.c_uint64), ('ifi_omcasts', ctypes.c_uint64),
        ('ifi_iqdrops', ctypes.c_uint64), ('ifi_noproto', ctypes.c_uint64),
        ('ifi_recvtiming', ctypes.c_uint32), ('ifi_xmittiming', ctypes.c_uint32),
    ]

class sockaddr_dl(ctypes.Structure):
    _fields_ = [
        ('sdl_len', ctypes.c_ubyte), ('sdl_family', ctypes.c_ubyte),
        ('sdl_index', ctypes.c_ushort), ('sdl_type', ctypes.c_ubyte),
        ('sdl_nlen', ctypes.c_ubyte), ('sdl_alen', ctypes.c_ubyte),
        ('sdl_slen', ctypes.c_ubyte), ('sdl_data', ctypes.c_char * 12),
    ]

AF_LINK = 18
IFF_UP = 0x1
IFF_RUNNING = 0x2
IFF_LOOPBACK = 0x8
IFF_POINTOPOINT = 0x10
IFF_BROADCAST = 0x20
IFF_MULTICAST = 0x1000

getifaddrs = libc.getifaddrs
getifaddrs.argtypes = [ctypes.POINTER(ctypes.POINTER(ifaddrs))]
getifaddrs.restype = ctypes.c_int
freeifaddrs = libc.freeifaddrs
freeifaddrs.argtypes = [ctypes.POINTER(ifaddrs)]
freeifaddrs.restype = None

# Build struct_sizes program
import subprocess as sp
c_code = '''#include <stdio.h>
#include <net/if.h>
#include <net/if_var.h>
#include <net/if_dl.h>
int main() {
    printf("if_data size: %zu\\n", sizeof(struct if_data));
    printf("if_data64 size: %zu\\n", sizeof(struct if_data64));
    printf("sockaddr_dl size: %zu\\n", sizeof(struct sockaddr_dl));
    printf("if_data ifi_ibytes offset: %zu\\n", __builtin_offsetof(struct if_data, ifi_ibytes));
    printf("if_data64 ifi_ibytes offset: %zu\\n", __builtin_offsetof(struct if_data64, ifi_ibytes));
    printf("if_data64 ifi_obytes offset: %zu\\n", __builtin_offsetof(struct if_data64, ifi_obytes));
    printf("sockaddr_dl sdl_len offset: %zu\\n", __builtin_offsetof(struct sockaddr_dl, sdl_len));
    printf("sockaddr_dl sdl_family offset: %zu\\n", __builtin_offsetof(struct sockaddr_dl, sdl_family));
    return 0;
}'''
with open('/tmp/struct_sizes.c', 'w') as f:
    f.write(c_code)
sp.run(['gcc', '-o', '/tmp/struct_sizes', '/tmp/struct_sizes.c'])
result = sp.run(['/tmp/struct_sizes'], capture_output=True, text=True)
print(result.stdout)

print(f"sizeof(if_data)={ctypes.sizeof(if_data)}, sizeof(if_data64)={ctypes.sizeof(if_data64)}, sizeof(sockaddr_dl)={ctypes.sizeof(sockaddr_dl)}")

addrs = ctypes.POINTER(ifaddrs)()
ret = getifaddrs(ctypes.byref(addrs))
if ret != 0:
    print("getifaddrs failed")
    exit(1)

cur = addrs
count = 0
print(f"\n{'Name':<12} {'AF':>4} {'Flags':>8} {'UP':>3} {'RUN':>4} {'ifa_data':>18} {'sdl_len':>8} {'ifd64_ib':>15} {'ifd64_ob':>15} {'ifd_ib':>15} {'ifd_ob':>15}")
print("-" * 120)

while cur and count < 60:
    name = cur.contents.ifa_name.decode('utf-8', errors='replace') if cur.contents.ifa_name else '?'
    af = cur.contents.ifa_addr.contents.sa_family if cur.contents.ifa_addr else -1
    flags = cur.contents.ifa_flags
    data_ptr = cur.contents.ifa_data

    ibytes64 = 0; obytes64 = 0
    ibytes32 = 0; obytes32 = 0
    sdl_len = 0; sdl_family = 0

    if data_ptr:
        sdl = ctypes.cast(data_ptr, ctypes.POINTER(sockaddr_dl)).contents
        sdl_len = sdl.sdl_len
        sdl_family = sdl.sdl_family

        ifd64 = ctypes.cast(data_ptr, ctypes.POINTER(if_data64)).contents
        ibytes64 = ifd64.ifi_ibytes
        obytes64 = ifd64.ifi_obytes

        ifd = ctypes.cast(data_ptr, ctypes.POINTER(if_data)).contents
        ibytes32 = ifd.ifi_ibytes
        obytes32 = ifd.ifi_obytes

    up = 'Y' if flags & IFF_UP else '-'
    run = 'Y' if flags & IFF_RUNNING else '-'
    af_str = 'LINK' if af == AF_LINK else str(af)
    print(f"{name:<12} {af_str:>4} 0x{flags:04x}   {up:>2}  {run:>3} 0x{data_ptr or 0:016x} {sdl_len:>8} {ibytes64:>15} {obytes64:>15} {ibytes32:>15} {obytes32:>15}")

    cur = cur.contents.ifa_next
    count += 1

freeifaddrs(addrs)
print(f"\nTotal: {count} interface entries")