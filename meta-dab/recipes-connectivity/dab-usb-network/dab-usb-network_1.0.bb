SUMMARY = "Network connection over the dab carrier's Type-C port"
DESCRIPTION = "Makes USB0 appear on a PC as a USB network adapter, for SSH over USB"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://dab-usb-network.sh \
    file://dab-usb-network.service \
    file://10-dab-usb.network \
    "

S = "${WORKDIR}"

inherit systemd

SYSTEMD_SERVICE:${PN} = "dab-usb-network.service"

do_install() {
    install -D -m 0755 ${WORKDIR}/dab-usb-network.sh ${D}${libexecdir}/dab-usb-network.sh
    install -D -m 0644 ${WORKDIR}/dab-usb-network.service ${D}${systemd_system_unitdir}/dab-usb-network.service
    install -D -m 0644 ${WORKDIR}/10-dab-usb.network ${D}${systemd_unitdir}/network/10-dab-usb.network
}

FILES:${PN} += "${systemd_unitdir}/network"
