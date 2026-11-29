#!/bin/bash
# Test-mode PID 1, supplied on the disposable work disk.
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
verify() (
    set -eu
    for b in /sys/block/vd*; do
        if [ "$(cat "$b/serial")" = wscompute-desk ]; then disk=/dev/${b##*/}; fi
    done
    R=/run/desk-test
    mkdir -p "$R"
    mount -t squashfs -o ro "$disk" "$R"
    # Reuse the released layer's cold launch, proxy, sandbox and screenshot checks.
    bash "$R/usr/local/lib/wscompute/desk-smoke.sh" "$R" >/tmp/initial.log 2>&1
    grep '^SMOKE [-a-z_A-Z0-9]*=' /tmp/initial.log
    grep -qx 'SMOKE page_loaded=yes' /tmp/initial.log
    grep -qx 'SMOKE url_opened=yes' /tmp/initial.log
    grep -qx 'SMOKE run_fcitx5=yes' /tmp/initial.log
    setpriv --reuid=1000 --regid=1000 --clear-groups python3 -u -m http.server 3049 \
        --bind 127.0.0.1 --directory /opt/input-check >/tmp/keys-http.log 2>&1 &
    timeout 150 python3 -u /opt/input-check/keys.py
)
verify
if [ "$?" = 0 ]; then result=pass; else result=fail; fi
echo "KEYS=$result"
tail -30 /tmp/keys-http.log
# Save the actual desktop pixels in either case for diagnosis.
if [ "$result" = pass ] && [ -s /tmp/typed.png ]; then
    mv /tmp/typed.png /tmp/result.png
else
    timeout 30 python3 /run/desk-test/usr/local/lib/wscompute/rfbshot.py /run/desk/vnc.sock /tmp/result.png
fi
if [ -s /tmp/result.png ]; then
    echo PNG-BEGIN
    base64 -w 76 /tmp/result.png
    echo PNG-END
fi
sync
busybox poweroff -f
sleep 9999
