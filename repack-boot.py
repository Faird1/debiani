#!/usr/bin/env python3
"""
Repacks an Android Boot Image v2 (e.g., from Alpican) with a new kernel/DTB
and patches initramfs /init so switch_init points to /sbin/init (systemd).
"""
import argparse
import gzip
import hashlib
import os
import struct
import sys


def align(val: int, page_size: int) -> int:
    return ((val + page_size - 1) // page_size) * page_size


def patch_cpio_init(ramdisk_gz: bytes, old_str: bytes, new_str: bytes) -> bytes:
    raw = gzip.decompress(ramdisk_gz)
    pos = 0
    out = bytearray()
    patched = False

    while pos < len(raw):
        if raw[pos : pos + 6] != b"070701":
            raise ValueError(f"Unexpected cpio magic at offset {pos}: {raw[pos:pos+6]!r}")

        hdr = raw[pos : pos + 110]
        filesize = int(hdr[54:62], 16)
        namesize = int(hdr[94:102], 16)
        name_start = pos + 110
        name_padded_end = align(name_start + namesize, 4)
        name_bytes = raw[name_start : name_start + namesize - 1]
        file_start = name_padded_end
        file_end = file_start + filesize
        next_pos = align(file_end, 4)

        file_data = raw[file_start:file_end]

        if name_bytes == b"init" and old_str in file_data:
            file_data = file_data.replace(old_str, new_str)
            patched = True
            new_hdr = bytearray(hdr)
            new_hdr[54:62] = f"{len(file_data):08x}".encode("ascii")
            out.extend(new_hdr)
            out.extend(raw[name_start:name_padded_end])
            out.extend(file_data)
            pad = (-len(file_data)) & 3
            out.extend(b"\x00" * pad)
        else:
            out.extend(raw[pos:next_pos])

        pos = next_pos
        if name_bytes == b"TRAILER!!!":
            # Preserve any trailing padding
            out.extend(raw[pos:])
            break

    if not patched:
        print("Warning: switch_init target string not found in ramdisk /init", file=sys.stderr)

    return gzip.compress(bytes(out), mtime=0)


def main() -> int:
    parser = argparse.ArgumentParser(description="Repack Android boot.img v2 for Debian")
    parser.add_argument("--base-boot", required=True, help="Path to base Alpican boot.img")
    parser.add_argument("--kernel", required=True, help="Path to new kernel (Image.gz-dtb)")
    parser.add_argument("--dtb", default=None, help="Optional path to new DTB (mt6765.dtb)")
    parser.add_argument("--output", required=True, help="Path to output boot.img")
    parser.add_argument("--skip-init-patch", action="store_true", help="Do not patch /init in ramdisk")
    args = parser.parse_args()

    with open(args.base_boot, "rb") as f:
        data = f.read()

    if data[:8] != b"ANDROID!":
        raise ValueError("Not a valid Android boot image")

    (
        kernel_size,
        kernel_addr,
        ramdisk_size,
        ramdisk_addr,
        second_size,
        second_addr,
        tags_addr,
        page_size,
        header_version,
        os_version,
    ) = struct.unpack("<10I", data[8:48])

    if header_version != 2:
        raise ValueError(f"Expected boot image header v2, got v{header_version}")

    rec_size, rec_off, hdr_size, dtb_size, dtb_addr = struct.unpack("<IQIIQ", data[1632:1660])

    k_off = page_size
    r_off = k_off + align(kernel_size, page_size)
    s_off = r_off + align(ramdisk_size, page_size)
    rec_img_off = s_off + align(second_size, page_size)
    dtb_img_off = rec_img_off + align(rec_size, page_size)

    ramdisk = data[r_off : r_off + ramdisk_size]
    second = data[s_off : s_off + second_size]
    rec = data[rec_img_off : rec_img_off + rec_size]
    dtb = data[dtb_img_off : dtb_img_off + dtb_size]

    with open(args.kernel, "rb") as f:
        kernel = f.read()

    if args.dtb:
        with open(args.dtb, "rb") as f:
            dtb = f.read()

    if not args.skip_init_patch:
        ramdisk = patch_cpio_init(
            ramdisk,
            b'switch_init="/sbin/openrc-init"',
            b'switch_init="/sbin/init"',
        )

    h = hashlib.sha1()
    for buf in (kernel, ramdisk, second, rec, dtb):
        h.update(buf)
        h.update(struct.pack("<I", len(buf)))
    id_bytes = h.digest() + b"\x00" * 12

    header = bytearray(data[:page_size])
    struct.pack_into(
        "<10I",
        header,
        8,
        len(kernel),
        kernel_addr,
        len(ramdisk),
        ramdisk_addr,
        len(second),
        second_addr,
        tags_addr,
        page_size,
        header_version,
        os_version,
    )
    header[576:608] = id_bytes
    struct.pack_into("<IQIIQ", header, 1632, rec_size, rec_off, hdr_size, len(dtb), dtb_addr)

    out_dir = os.path.dirname(os.path.abspath(args.output))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    with open(args.output, "wb") as f:
        f.write(header)
        for buf in (kernel, ramdisk, second, rec, dtb):
            if len(buf) == 0:
                continue
            f.write(buf)
            pad = align(len(buf), page_size) - len(buf)
            if pad:
                f.write(b"\x00" * pad)

    print(
        f"Wrote {args.output}: kernel={len(kernel)} bytes, "
        f"ramdisk={len(ramdisk)} bytes, dtb={len(dtb)} bytes"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
