#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
inject_dylib.py —— 给 Mach-O 可执行文件添加一条 LC_LOAD_WEAK_DYLIB（弱链接：dylib 加载失败也不影响 App 启动）
（用于把 NewTermGlobeFix.dylib 挂进 NewTerm.app，无需任何注入器/越狱插件加载器）

用法: python3 inject_dylib.py <Mach-O 文件> <dylib 加载路径>
例:   python3 inject_dylib.py NewTerm @executable_path/NewTermGlobeFix.dylib
"""
import struct
import sys

LC_LOAD_WEAK_DYLIB = 0x80000018
LC_LOAD_DYLIB = 0xC


def align8(n):
    return (n + 7) & ~7


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    path, dylib_path = sys.argv[1], sys.argv[2]

    data = bytearray(open(path, "rb").read())
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != 0xFEEDFACF:
        raise SystemExit("只支持 64 位 Mach-O")

    ncmds, sizeofcmds = struct.unpack_from("<II", data, 16)

    # 已经存在就跳过（幂等）
    off = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB):
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            if data[off + name_off:off + cmdsize].split(b"\0")[0].decode("utf-8", "replace") == dylib_path:
                print("已存在同名 load command，跳过")
                return
        off += cmdsize

    # 计算第一条 section 的起始文件偏移，确认头部空隙够用
    limit = None
    off = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            so = off + 72
            for _ in range(nsects):
                addr, size, offset = struct.unpack_from("<QQI", data, so + 32)
                if offset and (limit is None or offset < limit):
                    limit = offset
                so += 80
        off += cmdsize
    limit = limit or 4096

    raw = dylib_path.encode() + b"\0"
    cmdsize = align8(24 + len(raw))
    insert_at = 32 + sizeofcmds
    if insert_at + cmdsize > limit:
        raise SystemExit("头部空隙不足：需要 %d 字节，可用 %d" % (cmdsize, limit - insert_at))

    lc = struct.pack("<IIIIII", LC_LOAD_WEAK_DYLIB, cmdsize, 24, 2, 0x10000, 0x10000)
    lc += raw + b"\0" * (cmdsize - 24 - len(raw))
    data[insert_at:insert_at + cmdsize] = lc

    struct.pack_into("<II", data, 16, ncmds + 1, sizeofcmds + cmdsize)
    open(path, "wb").write(data)
    print("已注入 %s（ncmds=%d, sizeofcmds=%d）" % (dylib_path, ncmds + 1, sizeofcmds + cmdsize))


if __name__ == "__main__":
    main()
