#!/bin/bash

for d in /sys/bus/usb/drivers/ftdi_sio/*:*; do
  if [ "$(cat $d/../manufacturer)" = "Xilinx" ]; then
    echo "Detaching $(basename $d)"
    echo -n "$(basename $d)" | sudo tee /sys/bus/usb/drivers/ftdi_sio/unbind >/dev/null
  fi
done
