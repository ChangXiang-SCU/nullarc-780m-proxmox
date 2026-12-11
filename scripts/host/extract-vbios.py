#!/usr/bin/env python3
# Extract the GPU VBIOS images from the ACPI VFCT table (where the firmware keeps the iGPU's VBIOS) into the
# current directory, e.g. vbios_1002_1900.bin for the 780M. Copy that file to /usr/share/kvm/.
import hashlib, struct
d = open('/sys/firmware/acpi/tables/VFCT', 'rb').read()
print('VFCT', d[:4], 'length', struct.unpack('<I', d[4:8])[0])
# ACPI header (36 bytes), then TableUUID[16], VBIOSImageOffset (u32), Lib1ImageOffset (u32), Reserved
off = struct.unpack('<I', d[36 + 16:36 + 20])[0]
n = 0
while off + 28 < len(d):
    # VFCT_IMAGE_HEADER: PCIBus, PCIDevice, PCIFunction (u32), VendorID, DeviceID, SSVID, SSID (u16),
    # Revision, ImageLength (u32), then the image
    bus, dev, fn, vid, did, ssvid, ssid, rev, ilen = struct.unpack('<IIIHHHHII', d[off:off + 28])
    if ilen == 0:
        break
    img = d[off + 28:off + 28 + ilen]
    name = 'vbios_%04x_%04x.bin' % (vid, did)
    open(name, 'wb').write(img)
    print('image %d: %02x:%02x.%x %04x:%04x subsystem %04x:%04x, %d bytes, signature %s -> %s (sha256 %s)'
          % (n, bus, dev, fn, vid, did, ssvid, ssid, ilen, img[:2].hex(), name, hashlib.sha256(img).hexdigest()[:16]))
    off += 28 + ilen
    n += 1
