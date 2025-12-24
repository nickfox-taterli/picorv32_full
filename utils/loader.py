#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
UART BRAM Loader (for your bridge protocol)

WRITE:
  CMD(1) + LEN(1) + ADDR(4, BE32) + DATA(LEN bytes, multiple of 4)
READ:
  CMD(1) + LEN(1) + ADDR(4, BE32)
  Device returns LEN bytes (payload only).

Memory map:
  BRAM: base 0x00000000, size 64 KiB
  GPIO: base 0x00010000, size 4 KiB
    GPIO0 @ +0 : PicoRV32 reset (active-low)
"""

import argparse
import struct
import time
import sys
from pathlib import Path

import serial

CMD_W = 0x10
CMD_R = 0x11

BRAM_BASE = 0x00000000
BRAM_SIZE = 64 * 1024

GPIO_BASE = 0x00010000
GPIO_STRIDE = 4

def be32(x: int) -> bytes:
    return struct.pack(">I", x & 0xFFFFFFFF)

def le32(x: int) -> bytes:
    return struct.pack("<I", x & 0xFFFFFFFF)

def hexdump(b: bytes, max_len=64) -> str:
    b2 = b[:max_len]
    s = " ".join(f"{x:02X}" for x in b2)
    if len(b) > max_len:
        s += f" ...(+{len(b)-max_len}B)"
    return s

def read_exact(ser: serial.Serial, n: int, timeout_s: float) -> bytes:
    """Read exactly n bytes or return fewer if timeout."""
    end = time.time() + timeout_s
    buf = bytearray()
    while len(buf) < n and time.time() < end:
        chunk = ser.read(n - len(buf))
        if chunk:
            buf += chunk
        else:
            time.sleep(0.001)
    return bytes(buf)

def send_write(ser: serial.Serial, addr: int, data: bytes, verbose=False):
    """
    addr: byte address
    data: bytes, len must be 1..255 and multiple of 4
    """
    if not (1 <= len(data) <= 255):
        raise ValueError(f"LEN must be 1..255, got {len(data)}")
    if (len(data) % 4) != 0:
        raise ValueError(f"DATA length must be multiple of 4, got {len(data)}")

    pkt = bytes([CMD_W, len(data)]) + be32(addr) + data
    if verbose:
        print(f"[W] addr=0x{addr:08X} len={len(data)}  pkt={hexdump(pkt)}")
    ser.write(pkt)
    ser.flush()

def send_read(ser: serial.Serial, addr: int, length: int, verbose=False) -> bytes:
    """
    Read 'length' bytes from addr. length must be 1..255 and multiple of 4.
    Assumes device returns payload only (length bytes).
    """
    if not (1 <= length <= 255):
        raise ValueError(f"LEN must be 1..255, got {length}")
    if (length % 4) != 0:
        raise ValueError(f"LEN must be multiple of 4, got {length}")

    pkt = bytes([CMD_R, length]) + be32(addr)
    if verbose:
        print(f"[R] addr=0x{addr:08X} len={length}  pkt={hexdump(pkt)}")

    # 清掉可能的残留
    ser.reset_input_buffer()
    ser.write(pkt)
    ser.flush()

    # 115200 下回包可能慢一点，给足时间
    data = read_exact(ser, length, timeout_s=1.0)
    if len(data) < length:
        # 再补一次
        data += read_exact(ser, length - len(data), timeout_s=1.0)

    if verbose:
        print(f"[RSP] got={len(data)} bytes  data={hexdump(data)}")

    return data

def gpio_write32(ser: serial.Serial, index: int, value: int, verbose=False):
    addr = GPIO_BASE + index * GPIO_STRIDE
    send_write(ser, addr, le32(value), verbose=verbose)

def load_file(path: Path) -> bytes:
    data = path.read_bytes()
    return data

def pad_to_word(data: bytes) -> tuple[bytes, int]:
    """Pad to 4-byte boundary with 0x00."""
    rem = len(data) % 4
    if rem == 0:
        return data, 0
    pad = 4 - rem
    return data + b"\x00" * pad, pad

def main():
    ap = argparse.ArgumentParser(description="Load .bin into BRAM over UART, with optional verify.")
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--bin", required=True, help="Path to binary file")
    ap.add_argument("--addr", type=lambda x: int(x, 0), default=0x0, help="BRAM start address (default 0)")
    ap.add_argument("--verify", action="store_true", help="Read back and verify")
    ap.add_argument("--chunk", type=int, default=252, help="Bytes per packet (must be multiple of 4, <=255). Default 252 (=63 words)")
    ap.add_argument("--hold-ms", type=int, default=100, help="Reset hold time before write (ms)")
    ap.add_argument("--after-ms", type=int, default=50, help="Delay after writing before verify/release (ms)")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()

    bin_path = Path(args.bin)
    if not bin_path.exists():
        print(f"ERROR: file not found: {bin_path}", file=sys.stderr)
        sys.exit(1)

    raw = load_file(bin_path)
    padded, pad_n = pad_to_word(raw)

    # 一点“计算过程”给你对齐逻辑：
    # - 协议要求 N*4B，所以长度要能被4整除
    # - pad_n = (4 - (len % 4)) % 4
    #   例如 len=1001 => 1001%4=1 => pad=3 => 写入1004字节
    if args.verbose:
        print(f"File: {bin_path} raw={len(raw)} bytes")
        if pad_n:
            print(f"Padded: +{pad_n} bytes -> total={len(padded)} bytes (word aligned)")

    start = args.addr
    if start < 0 or start >= BRAM_SIZE:
        print(f"ERROR: start addr out of BRAM range: 0x{start:X}", file=sys.stderr)
        sys.exit(1)

    end_addr = start + len(padded)
    if end_addr > BRAM_BASE + BRAM_SIZE:
        print(f"ERROR: image too large for BRAM: end=0x{end_addr:X} > 0x{BRAM_SIZE:X}", file=sys.stderr)
        sys.exit(1)

    chunk = args.chunk
    if chunk > 255:
        print("ERROR: --chunk must be <=255", file=sys.stderr)
        sys.exit(1)
    if chunk % 4 != 0:
        print("ERROR: --chunk must be multiple of 4", file=sys.stderr)
        sys.exit(1)
    if chunk == 0:
        print("ERROR: --chunk must be >0", file=sys.stderr)
        sys.exit(1)

    ser = serial.Serial(args.port, args.baud, timeout=0.05)
    print(f"Opened {args.port} @ {args.baud}")
    try:
        # 1) 拉住复位：GPIO0 低有效 -> 写 0 断言复位
        print("\n== Assert PicoRV32 reset (GPIO0 active-low) ==")
        gpio_write32(ser, 0, 0, verbose=args.verbose)
        time.sleep(args.hold_ms / 1000.0)

        # 2) 写 BRAM
        print(f"\n== Write BRAM: addr=0x{start:08X}, size={len(padded)} bytes ==")
        total = len(padded)
        sent = 0
        t0 = time.time()

        # 252B/包：原因是 LEN 1B 最大255，但要4对齐，252=63*4最舒服
        while sent < total:
            n = min(chunk, total - sent)
            payload = padded[sent:sent+n]
            send_write(ser, BRAM_BASE + start + sent, payload, verbose=args.verbose)
            sent += n

            # 可选：打印进度（别太吵）
            if not args.verbose:
                if sent == total or (sent % (16*1024) == 0):
                    print(f"  progress: {sent}/{total} bytes")

        t1 = time.time()
        dt = t1 - t0

        # 速度随 UART 实际开销变化很大，这里给个粗算：
        # 115200 bps，串口一般 10bit/byte => 理论最大 11520 B/s
        # 实际还要加命令头（每包 6B）、回包/等待等，通常会更低
        if dt > 0:
            print(f"Write done: {total} bytes in {dt:.3f}s (~{total/dt:.1f} B/s)")

        time.sleep(args.after_ms / 1000.0)

        # 3) 可选校验
        if args.verify:
            print("\n== Verify (readback compare) ==")
            verified = 0
            while verified < total:
                n = min(chunk, total - verified)
                rb = send_read(ser, BRAM_BASE + start + verified, n, verbose=args.verbose)
                if len(rb) != n:
                    print(f"ERROR: short read at +0x{verified:X}: got {len(rb)} expected {n}")
                    sys.exit(2)

                exp = padded[verified:verified+n]
                if rb != exp:
                    # 找第一个不匹配的位置
                    for i in range(n):
                        if rb[i] != exp[i]:
                            off = verified + i
                            print(f"MISMATCH at offset 0x{off:X} (addr=0x{(BRAM_BASE+start+off):08X})")
                            print(f"  expected: {exp[i]:02X}")
                            print(f"  got     : {rb[i]:02X}")
                            # 打一段上下文
                            s = max(0, i-16)
                            e = min(n, i+16)
                            print(f"  exp[{s}:{e}]: {hexdump(exp[s:e], max_len=999)}")
                            print(f"  rb [{s}:{e}]: {hexdump(rb[s:e],  max_len=999)}")
                            break
                    sys.exit(3)

                verified += n
                if not args.verbose:
                    if verified == total or (verified % (16*1024) == 0):
                        print(f"  verify: {verified}/{total} bytes")

            # 如果你只想校验“原始文件长度”（不包含 pad 的 0），也可以在这里改成对 raw 比较
            print("VERIFY: OK ✅")

        # 4) 释放复位：GPIO0 写 1
        print("\n== Release PicoRV32 reset ==")
        gpio_write32(ser, 0, 1, verbose=args.verbose)

        print("\nAll done.")

    finally:
        ser.close()
        print("Closed.")

if __name__ == "__main__":
    main()
