# Building and flashing Linux for the dab K26 carrier

How to build a new Linux image with Yocto (AMD EDF 2025.2) and put it on the board.

- **On the PC** means the development machine.
- **In the container** means the Yocto container, where `~/yocto/edf` appears as `/home/amd-edf/edf`.

| What changed | Steps to follow |
|---|---|
| Linux only (packages, services, settings) | 2, 3, 5 |
| FPGA design, PS settings or device tree | 1, 2, 3, 4, 5 |
| FSBL or U-Boot | 2, 3, 4, 5 |

## Where things live

| Item | Location |
|---|---|
| Linux customizations | `~/yocto/edf/sources/meta-dab` |
| Device tree script and board overrides | `~/tulip/tulip_tools/scripts/generate_device_tree.sh`, `dab_4_0_6_user.dtsi` |
| Generated device tree (deleted and remade on every run) | `~/yocto/edf/sdt_dab` |
| Build output | `~/yocto/edf/build/tmp/deploy/images/k26-dab-sdt` |
| Yocto machine name | `k26-dab-sdt` |

The board starts from QSPI (`boot.bin`: FSBL, PMU firmware, TF-A, device tree, U-Boot), then loads Linux from the eMMC.

## 1. If the FPGA design (XSA) changed

On the PC, regenerate the device tree:

```bash
cd ~/tulip/tulip_tools/scripts
./generate_device_tree.sh <path to the new .xsa>
```

In the container, update the machine:

```bash
cd /home/amd-edf/edf
source ./edf-init-build-env
rm -f output/k26-dab-sdt/.statistics
gen-machine-conf parse-sdt --hw-description /home/amd-edf/edf/sdt_dab -c conf -g full --machine-name k26-dab-sdt
```

Deleting `.statistics` matters: without it, the tool can skip changes that only affect the PL. `-g full` keeps the PL in its own device tree overlay.

## 2. Build

In the container:

```bash
cd /home/amd-edf/edf
source ./edf-init-build-env
bitbake xilinx-bootbin edf-linux-disk-image
```

The build is good if it ends with "all succeeded". Warnings that the image is "not supported on k26-dab-sdt" or about "deferred tasks" are harmless.

## 3. Flash Linux to the eMMC

**This erases everything on the eMMC**, including passwords and files. Copy off anything you want to keep first.

1. Connect the PC to the board's Type-C port and open the serial console (115200 baud):

   ```bash
   picocom -b 115200 /dev/ttyUSB1
   ```

   Use whichever port is the board's UART.

2. Reboot the board, press a key to stop autoboot, and run this at the `ZynqMP>` prompt:

   ```
   ums 0 mmc 0
   ```

3. On the PC, find the disk called `UMS disk 0` (about 14.8 GB):

   ```bash
   lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS
   ```

4. Write the image. **Replace `sdX` with that disk's name, and check it before pressing Enter:**

   ```bash
   cd ~/yocto/edf/build/tmp/deploy/images/k26-dab-sdt
   sudo umount /dev/sdX?*
   sudo bmaptool copy --bmap edf-linux-disk-image-k26-dab-sdt.rootfs.wic.bmap edf-linux-disk-image-k26-dab-sdt.rootfs.wic.xz /dev/sdX
   sync
   sudo umount /dev/sdX?*
   ```

   "Not mounted" messages are fine. If `bmaptool` says the device is busy, the PC has mounted the partitions again: unmount them and retry.

5. Press Ctrl+C in the serial console to stop `ums`.

## 4. Update QSPI, only if `boot.bin` changed

Needed after changing the PS settings, device tree, FSBL or U-Boot. Linux gets its device tree from `boot.bin`, so flashing only the eMMC does not update it.

### From U-Boot (no JTAG)

> Not tried on the board yet. The JTAG method below is the proven one.

The new image has a copy of `boot.bin` in its boot partition. After step 3, at the `ZynqMP>` prompt:

```
mmc rescan
ext4load mmc 0:2 0x10000000 BOOT.bin
sf probe
sf update 0x10000000 0 ${filesize}
sf read 0x18000000 0 ${filesize}
cmp.b 0x10000000 0x18000000 ${filesize}
```

Stop if any command gives an error. The last one should say all the bytes were the same.

### Over JTAG

Use this if the board no longer boots, or if the method above fails. Vivado's own flash programmer stalls on this board, so use the script instead.

1. Choose which boot files to flash. `dab_boot` holds the last set known to boot.

   - **To recover a board that no longer boots:** skip the copy and use the files already there.
   - **To flash a new build:** copy its files in first:

   ```bash
   cd ~/yocto/edf/build/tmp/deploy/images/k26-dab-sdt
   cp -L boot.bin fsbl-k26-dab-sdt.elf pmu-firmware-k26-dab-sdt.elf u-boot.elf arm-trusted-firmware.elf system.dtb ~/tulip/tulip_tools/scripts/dab_boot/
   ```

2. Close Vivado. Power off, set the boot jumpers to JTAG (`0000`), power on, and open the serial console.
3. Start U-Boot over JTAG:

   ```bash
   sudo /tools/Xilinx/2025.2/Vivado/bin/xsdb ~/tulip/tulip_tools/scripts/dab_boot/jtag_uboot.tcl
   ```

4. Press a key in the serial console to stop autoboot, then run the `sf` and `cmp.b` commands that the script printed.
5. Power off, set the jumpers back to QSPI (`0010`, only MODE1 high), and power on.

## 5. First boot

1. Run `reset` at the `ZynqMP>` prompt.
2. Log in over serial as `amd-edf`. There is no password at first, and it asks you to set one. SSH does not work until you do.
3. On the PC, clear the board's old SSH identity and connect:

   ```bash
   ssh-keygen -R 192.168.7.2
   ssh amd-edf@192.168.7.2
   ```

4. Optional: log in without a password from now on:

   ```bash
   ssh-copy-id amd-edf@192.168.7.2
   ```

Quick check on the board:

```bash
systemctl --failed
findmnt /boot
ip -br addr
```

There should be no failed services, `/boot` should be on `/dev/mmcblk0p2`, and one interface should have `192.168.7.2/24`.

## Not covered yet

None of this loads the FPGA bitstream. `boot.bin` is built without it, so the PL stays empty until it is loaded from Linux.
