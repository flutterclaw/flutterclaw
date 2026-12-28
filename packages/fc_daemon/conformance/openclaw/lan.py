"""Runs a command in a network of its own, which has only this computer in it.

There the phone has the address of a home network, so clients are treated as on
another computer, and nothing that is tested reaches the internet.
"""

import fcntl
import os
import socket
import struct
import sys

ADDRESS = '192.168.77.1'
SIOCSIFADDR, SIOCSIFNETMASK, SIOCSIFFLAGS = 0x8916, 0x891C, 0x8914
IFF_UP = 1
TUNSETIFF, IFF_TUN, IFF_NO_PI = 0x400454CA, 0x0001, 0x1000


def address(name, value):
    return struct.pack('16sH2s4s8x', name, socket.AF_INET, b'\0\0', socket.inet_aton(value))


os.unshare(os.CLONE_NEWNET)
# A network card without a cable. It is there as long as somebody has it open,
# so the command inherits it.
card = os.open('/dev/net/tun', os.O_RDWR)
fcntl.ioctl(card, TUNSETIFF, struct.pack('16sH22x', b'home0', IFF_TUN | IFF_NO_PI))
os.set_inheritable(card, True)
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as control:
    fcntl.ioctl(control, SIOCSIFFLAGS, struct.pack('16sH', b'lo', IFF_UP))
    fcntl.ioctl(control, SIOCSIFADDR, address(b'home0', ADDRESS))
    fcntl.ioctl(control, SIOCSIFNETMASK, address(b'home0', '255.255.255.0'))
    fcntl.ioctl(control, SIOCSIFFLAGS, struct.pack('16sH', b'home0', IFF_UP))
os.environ['CONFORMANCE_ADDRESS'] = ADDRESS
os.execvp(sys.argv[1], sys.argv[1:])
