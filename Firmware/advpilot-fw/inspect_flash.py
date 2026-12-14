"""Prints only layout metadata of an ESP32 flash image: partition table rows, app descriptors and NVS namespace
names with entry counts. Never prints NVS values (they can hold credentials and bond keys)."""
import struct, sys, hashlib

def parts(img, off):
    out = []
    for i in range(0, 0xC00, 32):
        e = img[off + i: off + i + 32]
        if e[:2] != b"\xaa\x50":
            break
        typ, sub, o, size = e[2], e[3], *struct.unpack("<II", e[4:12])
        name = e[12:28].split(b"\0")[0].decode("ascii", "replace")
        out.append((name, typ, sub, o, size))
    return out

def app_desc(img, off):
    # esp_app_desc_t follows the image header (24 bytes) and the first segment header (8 bytes).
    d = img[off + 32: off + 32 + 256]
    if struct.unpack("<I", d[:4])[0] != 0xABCD5432:
        return None
    version = d[16:48].split(b"\0")[0].decode("ascii", "replace")
    project = d[48:80].split(b"\0")[0].decode("ascii", "replace")
    time_ = d[80:96].split(b"\0")[0].decode("ascii", "replace")
    date = d[96:112].split(b"\0")[0].decode("ascii", "replace")
    idf = d[112:144].split(b"\0")[0].decode("ascii", "replace")
    return project, version, date, time_, idf

def nvs_summary(img, off, size):
    """Namespace names and, per namespace, key names with their type and data length (no values)."""
    ns = {}
    rows = []
    for page in range(off, off + size, 4096):
        hdr = img[page: page + 32]
        state = struct.unpack("<I", hdr[:4])[0]
        if state == 0xFFFFFFFF:
            continue
        bitmap = img[page + 32: page + 64]
        i = 0
        while i < 126:
            st = (bitmap[i // 4] >> ((i % 4) * 2)) & 3
            e = img[page + 64 + i * 32: page + 64 + (i + 1) * 32]
            if st != 2:  # 2 = written
                i += 1
                continue
            nsi, typ, span, chunk = e[0], e[1], e[2], e[3]
            key = e[8:24].split(b"\0")[0].decode("ascii", "replace")
            if nsi == 0 and typ == 0x01:
                ns[e[24]] = key
            else:
                length = None
                if typ in (0x21, 0x41, 0x42):  # str, blob (legacy), blob data
                    length = struct.unpack("<H", e[24:26])[0]
                elif typ == 0x48:  # blob index
                    length = struct.unpack("<I", e[24:28])[0]
                rows.append((nsi, key, typ, length))
            i += max(span, 1)
    return ns, rows

def main(path):
    img = open(path, "rb").read()
    print("size", len(img), "sha256", hashlib.sha256(img).hexdigest()[:16] + "...")
    for table_off in (0x8000, 0x10000):
        p = parts(img, table_off)
        if not p:
            continue
        print(f"partition table at {table_off:#x}:")
        for name, typ, sub, o, size in p:
            print(f"  {name:<12} type={typ:#04x} sub={sub:#04x} off={o:#08x} size={size:#08x}")
            if typ == 0:
                d = app_desc(img, o)
                if d:
                    print("     app:", d)
            if typ == 1 and sub == 2:
                ns, rows = nvs_summary(img, o, size)
                print("     nvs namespaces:", sorted(ns.values()))
                by = {}
                for nsi, key, t, length in rows:
                    by.setdefault(ns.get(nsi, f"#{nsi}"), []).append((key, f"{t:#04x}", length))
                for name_, items in sorted(by.items()):
                    print(f"       [{name_}] {len(items)} entries:", ", ".join(f"{k}({t},{l})" for k, t, l in items[:40]))
        break

main(sys.argv[1])
