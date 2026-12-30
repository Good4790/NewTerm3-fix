#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
NewTerm 键盘地球键修复补丁
==========================
原理：
  NewTerm 的 TextInputBase（UITextInputTraits 的 Swift 实现）把 keyboardType
  的默认值写死成了 UIKeyboardTypeASCIICapable（原始指令 `mov w8, #1`）。
  iOS 在 asciiCapable 下只允许 ASCII 输入模式，中文拼音 / 表情键盘都不算
  ASCII-capable，于是系统直接把键盘左下角的地球/表情切换键藏起来。
  点击右上角“钥匙”（密码管理器 key.fill）时，弹出的 SwiftUI 文本框用的是
  .default，键盘地球键才出现——这就是用户看到的现��。

修复：
  定位默认值初始化函数
     _$s7NewTerm13TextInputBaseC12keyboardTypeSo010UIKeyboardG0Vvpfi
  把开头的 `mov w8, #1` 改成 `mov w8, #0`（.default），
  终端输入不再被限制为纯 ASCII，地球/表情键常驻。
  修改后必须重新签名：ldid -S<entitlements> NewTerm

用法：
  python3 patch_keyboard_globe.py /path/to/NewTerm.app            # 就地打补丁
  python3 patch_keyboard_globe.py /path/to/NewTerm.app --dry-run  # 只看不写
"""
import struct
import sys

SYM = "_$s7NewTerm13TextInputBaseC12keyboardTypeSo010UIKeyboardG0Vvpfi"
OLD = bytes([0x28, 0x00, 0x80, 0x52])   # mov w8, #1  (asciiCapable)
NEW = bytes([0x08, 0x00, 0x80, 0x52])   # mov w8, #0  (default)


def parse(path):
    data = bytearray(open(path, "rb").read())
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != 0xFEEDFACF:
        raise SystemExit("不是 64 位 Mach-O：%s" % hex(magic))
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off = 32
    segs, symtab = [], None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == 0x19:  # LC_SEGMENT_64
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", data, off + 24)
            segs.append((vmaddr, vmsize, fileoff, filesize))
        elif cmd == 0x2:  # LC_SYMTAB
            symtab = struct.unpack_from("<IIII", data, off + 8)
        off += cmdsize
    if not symtab:
        raise SystemExit("没有符号表，无法定位函数")
    return data, segs, symtab


def find_symbol(data, segs, symtab, name):
    symoff, nsyms, stroff, _ = symtab
    for i in range(nsyms):
        n_strx, n_type, n_sect, n_desc, n_value = struct.unpack_from("<IBBHQ", data, symoff + i * 16)
        if not n_strx or not n_value:
            continue
        end = data.find(b"\0", stroff + n_strx)
        if data[stroff + n_strx:end].decode("utf-8", "replace") == name:
            return n_value
    return None


def vm2off(segs, vm):
    for vmaddr, vmsize, fileoff, filesize in segs:
        if vmaddr <= vm < vmaddr + vmsize:
            return fileoff + (vm - vmaddr)
    return None


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    path = sys.argv[1]
    dry = "--dry-run" in sys.argv
    data, segs, symtab = parse(path)
    vm = find_symbol(data, segs, symtab, SYM)
    if vm is None:
        raise SystemExit("没找到符号 %s（可能是别的版本/已被优化掉）" % SYM)
    fo = vm2off(segs, vm)
    cur = bytes(data[fo:fo + 4])
    print("符号 %s\n  vmaddr=%#x file_off=%#x 当前指令=%s" % (SYM, vm, fo, cur.hex()))
    if cur == NEW:
        print("已经是修复后的指令，无需修改。")
        return
    if cur != OLD:
        raise SystemExit("指令不符合预期（%s），为安全起见中止。请人工确认。" % cur.hex())
    if dry:
        print("dry-run：将写入 %s" % NEW.hex())
        return
    data[fo:fo + 4] = NEW
    open(path, "wb").write(data)
    print("已写入 %s —— 记得 ldid -S<entitlements> %s" % (NEW.hex(), path))


if __name__ == "__main__":
    main()
