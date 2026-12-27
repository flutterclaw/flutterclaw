"""alone.py COMMAND...: runs a command in a network of its own.

Only this machine exists there: loopback, and `wlan0` with the address
192.168.1.20 as on a home network. The standard ports are always free, and
nothing the clients try to reach outside can be reached. Needs root.
"""
import ctypes, fcntl, os, socket, struct, sys

CLONE_NEWNET = 0x40000000
SIOCSIFADDR, SIOCSIFNETMASK, SIOCSIFFLAGS = 0x8916, 0x891C, 0x8914
TUNSETIFF, TUNSETPERSIST = 0x400454CA, 0x400454CB
IFF_UP, IFF_TUN, IFF_NO_PI = 1, 1, 0x1000

if ctypes.CDLL(None, use_errno=True).unshare(CLONE_NEWNET):
    sys.exit(f"no network of its own: {os.strerror(ctypes.get_errno())}")

control = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def address(name, request, value):
    data = struct.pack("16sHH4s8x", name, socket.AF_INET, 0, socket.inet_aton(value))
    fcntl.ioctl(control, request, data)


def up(name):
    fcntl.ioctl(control, SIOCSIFFLAGS, struct.pack("16sH14x", name, IFF_UP))


up(b"lo")
tunnel = os.open("/dev/net/tun", os.O_RDWR)
fcntl.ioctl(tunnel, TUNSETIFF, struct.pack("16sH14x", b"wlan0", IFF_TUN | IFF_NO_PI))
fcntl.ioctl(tunnel, TUNSETPERSIST, 1)
address(b"wlan0", SIOCSIFADDR, "192.168.1.20")
address(b"wlan0", SIOCSIFNETMASK, "255.255.255.0")
up(b"wlan0")
os.execvp(sys.argv[1], sys.argv[1:])
