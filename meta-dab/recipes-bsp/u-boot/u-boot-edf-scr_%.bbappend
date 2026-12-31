# Use our edf-linux-mmc-boot.cmd, which finds the root filesystem on whichever
# disk U-Boot booted from (the dab carrier's SD card is a USB disk).
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
