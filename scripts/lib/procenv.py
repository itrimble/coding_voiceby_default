#!/usr/bin/env python3
"""Print one environment variable of a running process (same user), exactly.

Usage: procenv.py PID NAME   -> prints the value, exit 1 if unset/unreadable.
`ps eww` joins the environment with spaces, so values containing spaces
(e.g. "Application Support") can't be recovered from it; KERN_PROCARGS2 can.
"""
import ctypes
import ctypes.util
import struct
import sys

CTL_KERN, KERN_ARGMAX, KERN_PROCARGS2 = 1, 8, 49


def proc_env(pid):
    libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
    argmax = ctypes.c_int()
    size = ctypes.c_size_t(ctypes.sizeof(argmax))
    mib = (ctypes.c_int * 2)(CTL_KERN, KERN_ARGMAX)
    if libc.sysctl(mib, 2, ctypes.byref(argmax), ctypes.byref(size), None, 0):
        return None
    buf = ctypes.create_string_buffer(argmax.value)
    size = ctypes.c_size_t(argmax.value)
    mib = (ctypes.c_int * 3)(CTL_KERN, KERN_PROCARGS2, pid)
    if libc.sysctl(mib, 3, buf, ctypes.byref(size), None, 0):
        return None
    raw = buf.raw[: size.value]
    argc = struct.unpack("i", raw[:4])[0]
    parts = [p for p in raw[4:].split(b"\0") if p]
    # parts[0] is the executable path, then argc args, then the environment.
    env = {}
    for item in parts[1 + argc:]:
        key, sep, value = item.partition(b"=")
        if sep:
            env.setdefault(key.decode(errors="replace"), value.decode(errors="replace"))
    return env


if __name__ == "__main__":
    env = proc_env(int(sys.argv[1]))
    if not env or sys.argv[2] not in env:
        sys.exit(1)
    print(env[sys.argv[2]])
