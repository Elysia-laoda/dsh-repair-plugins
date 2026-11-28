# Runs the QR decoder (python source kept inline, piped to the interpreter)
# against the captured VM-window screenshot of the systemd-bsod panic screen.
$py = @'
import sys
sys.set_int_max_str_digits(0)  # the z= payload is a ~7000-digit decimal bignum
from PIL import Image
from pyzbar.pyzbar import decode

def fido_decode(z):
    # Kernel panic QR numeric segment (drivers/gpu/drm/drm_panic_qr.rs):
    # 7 input bytes -> 17 decimal digits, groups from the START, integer is
    # LITTLE-endian; the final partial group of k bytes (k = 1..6) is emitted
    # with BYTES_TO_DIGITS[k] digits: [0,3,5,8,10,13,15,17].
    BYTES_TO_DIGITS = [0, 3, 5, 8, 10, 13, 15, 17]
    n = len(z)
    out = bytearray()
    i = 0
    while i < n:
        take = min(17, n - i)
        v = int(z[i:i + take])
        if take == 17:
            blen = 7
        elif take in BYTES_TO_DIGITS:
            blen = BYTES_TO_DIGITS.index(take)
        else:
            blen = max(1, (v.bit_length() + 7) // 8)
        out += v.to_bytes(blen, 'little')
        i += take
    return bytes(out)


def unz(payload):
    import base64, zlib, gzip, lzma, urllib.parse
    qs = dict(urllib.parse.parse_qsl(payload.split('#', 1)[-1].lstrip('?')))
    z = qs.get('z', '')
    if not z:
        print('[debug] no z= found; keys:', list(qs.keys())[:6])
        return None
    print(f'[debug] len(z)={len(z)} head={z[:20]!r} tail={z[-14:]!r}')
    cands = [('fido', fido_decode(z))]
    try:
        n = int(z)
        cands.append(('decimal-bignum', n.to_bytes((n.bit_length() + 7) // 8, 'big')))
    except Exception as e:
        print('[debug] int(z) failed:', e)
    for name, dec in (('b64url', base64.urlsafe_b64decode), ('b64std', base64.b64decode)):
        try:
            cands.append((name, dec(z + '=' * (-len(z) % 4))))
        except Exception:
            pass
    print('candidate magics:', [(nm, c[:4].hex()) for nm, c in cands])
    for nm, raw in cands:
        for cname, fn in (('zlib', zlib.decompress), ('gzip', gzip.decompress), ('lzma', lzma.decompress),
                          ('raw-deflate', lambda b: zlib.decompressobj(-15).decompress(b))):
            try:
                out = fn(raw)
                return f'[{nm}/{cname}] ' + out.decode('utf-8', errors='replace')
            except Exception:
                pass
        try:
            import zstandard
            return f'[{nm}/zstd] ' + zstandard.ZstdDecompressor().decompress(raw, max_output_size=20_000_000).decode('utf-8', errors='replace')
        except Exception:
            pass
    return None

def try_decode(img, label):
    res = decode(img)
    if res:
        for r in res:
            d = r.data.decode('utf-8', errors='replace')
            print(f'[{label}] decoded ({len(d)} chars)')
            if 'panic_report' in d:
                log = unz(d)
                if log:
                    print('=== PANIC LOG ===')
                    print(log)
                else:
                    print('[warning] could not decompress the z= payload')
                    print(d[:400])
            else:
                print(d)
        return True
    print(f'[{label}] no QR found')
    return False

path = sys.argv[1]
img = Image.open(path)
print(f'image: {path} {img.size}')
if not try_decode(img, 'original'):
    for s in (2, 3, 4):
        up = img.convert('L').resize((img.width * s, img.height * s), Image.LANCZOS)
        if try_decode(up, f'upscale x{s}'):
            break
'@
$py | & 'C:\Users\27096\AppData\Local\Python\pythoncore-3.14-64\python.exe' - "D:\VMs\arch-vm\vm-window.png"
