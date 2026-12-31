# Lay the image out for the dab carrier's eMMC (see wic/dab-emmc.wks)
WKS_FILES:k26-dab-sdt = "dab-emmc.wks"

# python3-modules is the whole Python standard library.
# dab-usb-network is the network link for SSH over the Type-C port.
IMAGE_INSTALL:append:k26-dab-sdt = " python3 python3-modules dab-usb-network packagegroup-core-buildessential"
