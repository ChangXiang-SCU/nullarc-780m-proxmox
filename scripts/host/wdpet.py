#!/usr/bin/env python3
# Pet a hardware watchdog every 10 s; on SIGTERM (systemctl stop) write the magic 'V' so it is disarmed cleanly.
# If the host hangs, the petting stops and the watchdog reboots the machine (SP5100 TCO: about 60 s).
import os, signal, sys, time
dev = sys.argv[1] if len(sys.argv) > 1 else '/dev/watchdog1'
fd = os.open(dev, os.O_WRONLY)
def stop(*_):
    os.write(fd, b'V'); os.close(fd); sys.exit(0)
signal.signal(signal.SIGTERM, stop); signal.signal(signal.SIGINT, stop)
while True:
    os.write(fd, b'1'); time.sleep(10)
