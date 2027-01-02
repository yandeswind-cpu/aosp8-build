#!/usr/bin/env python3
"""Extract kernel and ramdisk from an Android boot image (v0 header).

Usage: python unpack_boot.py boot.img [out_dir]

Writes kernel-ranchu and ramdisk.cpio (ramdisk is decompressed).
Works on Windows, Linux, macOS and Termux with standard Python 3.
"""
import gzip
import os
import stat
import struct
import sys


def main():
    if len(sys.argv) < 2:
        print("Usage: python unpack_boot.py boot.img [out_dir]")
        sys.exit(1)
    img = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else "."
    os.makedirs(out, exist_ok=True)

    d = open(img, "rb").read()
    if d[:8] != b"ANDROID!":
        print("Not an Android boot image: " + img)
        sys.exit(1)

    fields = struct.unpack("<8sIIIIIIIIII", d[:48])
    magic, ksize, kaddr, rsize, raddr, ssize, saddr, tags, pagesize, ver, osv = fields
    if ver != 0:
        print("Only boot image header v0 is supported (this file has v%d)." % ver)
        sys.exit(1)

    def pad(x):
        return (x + pagesize - 1) // pagesize * pagesize

    koff = pagesize
    kernel = d[koff:koff + ksize]
    roff = koff + pad(ksize)
    ramdisk = d[roff:roff + rsize]

    if ramdisk[:2] == b"\x1f\x8b":
        ramdisk = gzip.decompress(ramdisk)

    kpath = os.path.join(out, "kernel-ranchu")
    rpath = os.path.join(out, "ramdisk.cpio")
    open(kpath, "wb").write(kernel)
    open(rpath, "wb").write(ramdisk)
    print("kernel  -> %s (%d bytes)" % (kpath, len(kernel)))
    print("ramdisk -> %s (%d bytes)" % (rpath, len(ramdisk)))


if __name__ == "__main__":
    main()
