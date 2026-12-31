# Mount the SD card (an ext4 partition named "sdcard") at /mnt/sdcard.
# "nofail" lets the board boot normally when the card is missing.
do_install:append:k26-dab-sdt() {
    install -d ${D}/mnt/sdcard
    echo "LABEL=sdcard  /mnt/sdcard  ext4  defaults,noatime,nofail,x-systemd.device-timeout=10s  0  2" >> ${D}${sysconfdir}/fstab
}
