#!/bin/sh
# Make the dab carrier's Type-C port (USB0) show up on a PC as a USB network
# adapter, using the kernel's USB gadget framework (CDC ECM).
#   dab-usb-network.sh start|stop

G=/sys/kernel/config/usb_gadget/dab

# Fixed addresses, so the PC always gives the link the same interface name.
# DEV_MAC must match MACAddress= in 10-dab-usb.network.
DEV_MAC=02:da:b0:00:00:02
HOST_MAC=02:da:b0:00:00:01

stop() {
    [ -d "$G" ] || return 0
    echo "" > "$G/UDC" 2>/dev/null
    rm -f "$G/configs/c.1/ecm.usb0"
    rmdir "$G/configs/c.1/strings/0x409" "$G/configs/c.1" \
          "$G/functions/ecm.usb0" "$G/strings/0x409" "$G" 2>/dev/null
    return 0
}

start() {
    # Wait up to 10 s for the USB device controller
    n=0
    while [ -z "$(ls /sys/class/udc 2>/dev/null)" ]; do
        n=$((n + 1))
        if [ "$n" -gt 10 ]; then
            echo "No USB device controller found (is USB0 set to peripheral?)" >&2
            exit 1
        fi
        sleep 1
    done
    udc=$(ls /sys/class/udc | head -n 1)

    stop
    set -e
    mkdir -p "$G"
    echo 0x1d6b > "$G/idVendor"     # Linux Foundation
    echo 0x0104 > "$G/idProduct"    # Multifunction composite gadget
    echo 0x0200 > "$G/bcdUSB"

    mkdir -p "$G/strings/0x409"
    echo "dab"             > "$G/strings/0x409/manufacturer"
    echo "dab K26 carrier" > "$G/strings/0x409/product"
    cut -c1-16 /etc/machine-id > "$G/strings/0x409/serialnumber"

    mkdir -p "$G/functions/ecm.usb0"
    echo "$DEV_MAC"  > "$G/functions/ecm.usb0/dev_addr"
    echo "$HOST_MAC" > "$G/functions/ecm.usb0/host_addr"

    mkdir -p "$G/configs/c.1/strings/0x409"
    echo "USB network" > "$G/configs/c.1/strings/0x409/configuration"
    echo 0xc0 > "$G/configs/c.1/bmAttributes"   # self-powered
    echo 2    > "$G/configs/c.1/MaxPower"
    ln -s "$G/functions/ecm.usb0" "$G/configs/c.1/ecm.usb0"

    echo "$udc" > "$G/UDC"
    echo "USB network adapter started on $udc"
}

case "$1" in
    start) start ;;
    stop)  stop ;;
    *) echo "Usage: $0 start|stop" >&2; exit 2 ;;
esac
