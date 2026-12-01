"""Synthetic EXIF/XMP file builders for the mounted-image sandbox."""

import struct


XMP = ('<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF><rdf:Description tiff:Model="Test_Pro" '
       'drone-dji:RelativeAltitude="+45.10" drone-dji:GimbalPitchDegree="-89.90" '
       'drone-dji:FlightYawDegree="-100.40"/></rdf:RDF></x:xmpmeta>')


def _ascii(tag, text):
    payload = text.encode() + b'\x00'
    return (tag, 2, payload, len(payload))


def _rationals(tag, values):
    return (tag, 5, b''.join(struct.pack('<II', int(v * 100), 100) for v in values), len(values))


def tiff(make, model, serial=None, when='2026:11:04 16:32:12', camera_serial=False, xmp=None, gps=True):
    ifd0 = [_ascii(0x010F, make), _ascii(0x0110, model)]
    if serial and camera_serial:
        ifd0.append(_ascii(0xC62F, serial))
    if xmp:
        ifd0.append((0x02BC, 1, xmp.encode(), len(xmp.encode())))
    exif = [_ascii(0x9003, when)] + ([_ascii(0xA431, serial)] if serial and not camera_serial else [])
    gps_ifd = [_ascii(1, 'N'), _rationals(2, (29, 5, 54.29)), _ascii(3, 'W'), _rationals(4, (110, 57, 44.18))] if gps else None
    ifd0.append((0x8769, 4, None, 1))
    if gps_ifd:
        ifd0.append((0x8825, 4, None, 1))
    ifd0.sort(key=lambda e: e[0])
    size = lambda entries: 2 + 12 * len(entries) + 4
    exif_at = 8 + size(ifd0)
    gps_at = exif_at + size(exif)
    data_at = gps_at + (size(gps_ifd) if gps_ifd else 0)
    data = bytearray()

    def encode(entries):
        out = struct.pack('<H', len(entries))
        for tag, kind, payload, count in entries:
            payload = struct.pack('<I', exif_at if tag == 0x8769 else gps_at) if payload is None else payload
            if len(payload) <= 4:
                field = payload.ljust(4, b'\x00')
            else:
                field = struct.pack('<I', data_at + len(data))
                data.extend(payload)
            out += struct.pack('<HHI', tag, kind, count) + field
        return out + b'\x00' * 4

    body = encode(ifd0) + encode(exif) + (encode(gps_ifd) if gps_ifd else b'')
    return b'II*\x00' + struct.pack('<I', 8) + body + bytes(data)


def segment(marker, body):
    return b'\xff' + bytes([marker]) + struct.pack('>H', len(body) + 2) + body


def jpeg(make='DJI', model='FC3170', serial='1TCLH9N03BJ5N9', when='2026:11:04 16:32:12', flight=True):
    out = b'\xff\xd8' + segment(0xE1, b'Exif\x00\x00' + tiff(make, model, serial, when))
    if flight:
        out += segment(0xE1, b'http://ns.adobe.com/xap/1.0/\x00' + XMP.encode())
    return out + segment(0xDA, b'\x00' * 8) + b'pixels' + b'\xff\xd9'


def dng(make='DJI', model='FC3170', serial='1TCLH9N03BJ5N9', when='2026:11:04 16:32:12', flight=True):
    return tiff(make, model, serial, when, camera_serial=True, xmp=XMP if flight else None) + b'raw-pixels'
