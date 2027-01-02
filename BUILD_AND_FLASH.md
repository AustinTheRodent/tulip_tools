# Building and flashing the dab K26 carrier

How to build the FPGA design and the Linux image (Yocto, AMD EDF 2025.2), and put them on the board.

- **On the PC** means the development machine.
- **In the container** means the Yocto container, where `~/yocto/edf` appears as `/home/amd-edf/edf`.

| What changed | Steps to follow |
|---|---|
| FPGA logic only (same blocks, addresses, interrupts and clocks) | 1, 7 |
| FPGA blocks, addresses, interrupts or clocks | 1, 2, 7 |
| PS settings (the Zynq block: DDR, MIO, UART, USB, eMMC, clocks) | 1, 2, 3, 4, 5, 6, 7 |
| Board overrides (`dab_4_0_6_user.dtsi`) | 2, 3, 4, 5, 6 |
| Linux only (packages, services, settings) | 3, 4, 6 |
| FSBL or U-Boot | 3, 4, 5, 6 |

FPGA-only changes need no flashing: the FPGA is loaded from Linux after every boot (step 7).

If only `boot.bin` changed, step 4 can probably be skipped by writing QSPI over JTAG, which keeps the files on the eMMC. Not tried yet.

## Where things live

| Item | Location |
|---|---|
| Block design and pins | `~/tulip/tulip_vivado/recreate_bd.tcl`, `dab_4_0_6_pinout.xdc` |
| HDL sources | `~/tulip/tulip_ip_repo` |
| XSA and timing report | `~/tulip/tulip_vivado/output_products/<timestamp>/` |
| FPGA device tree overlay (saved copy) | `~/tulip/tulip_tools/dab_pl.dtsi` |
| Lopper, used to make the overlay (version in `README.dab`) | `~/tulip/tulip_tools/third_party/lopper` |
| Blocks handed to UIO | `~/tulip/tulip_tools/dab_uio_interrupts.txt` |
| Files for loading the FPGA | `~/tulip/tulip_tools/scripts/outputs/fpga_out/` |
| Linux customizations | `~/yocto/edf/sources/meta-dab` |
| Device tree script and board overrides | `~/tulip/tulip_tools/scripts/generate_device_tree.sh`, `dab_4_0_6_user.dtsi` |
| Generated device tree (deleted and remade on every run) | `~/yocto/edf/sdt_dab` |
| Build output | `~/yocto/edf/build/tmp/deploy/images/k26-dab-sdt` |
| Yocto machine name | `k26-dab-sdt` |

The board starts from QSPI (`boot.bin`: FSBL, PMU firmware, TF-A, device tree, U-Boot), then loads Linux from the eMMC.

## Starting the container

Only needed for steps 2B and 3. On the PC:

```bash
docker run --rm -it --name edf-build -v ~/yocto/edf:/home/amd-edf/edf \
    -w /home/amd-edf/edf xilinx/edf:ubuntu2204-25.11
```

Then, once per container session:

```bash
cd /home/amd-edf/edf
source ./edf-init-build-env
```

This sets up `bitbake` and `gen-machine-conf`, and moves you into `build/`.

## 1. Build the FPGA design (XSA)

**Save your work to the repo first.** `generate_xsa.py` deletes `proj_dir` and rebuilds it from `recreate_bd.tcl`, so changes made only in the Vivado GUI are lost.

1. Save the design:

   - **Block design:** validate it (F6), then run this in Vivado's Tcl console with the block design open:

     ```tcl
     write_bd_tcl -force ~/tulip/tulip_vivado/recreate_bd.tcl
     ```

   - **New HDL modules:** put them in `tulip_ip_repo`. A module that uses more than one file needs a `<module>_files.f`.
   - **New pins:** add them to `dab_4_0_6_pinout.xdc`.

2. Check `git diff`, commit, and close Vivado.

3. Build:

   ```bash
   source /tools/Xilinx/2025.2/Vivado/settings64.sh
   python3 ~/tulip/tulip_vivado/generate_xsa.py
   ```

4. Open the `_timing.rpt` next to the new `.xsa`. WNS and WHS must not be negative. The script only warns about failed timing and still writes the `.xsa`.

## 2. Regenerate the device tree

Skip this if only the logic inside existing blocks changed.

1. On the PC, turn the `.xsa` into a system device tree:

   ```bash
   ~/tulip/tulip_tools/scripts/generate_device_tree.sh <path to the new .xsa>
   ```

2. Make the new overlay, `dab_pl.dtsi`. Use one of these:

   **A. Only the FPGA changed: no container needed.** On the PC:

   ```bash
   ~/tulip/tulip_tools/scripts/update_pl_overlay.sh
   ```

   The first time on a new PC, install what it needs:

   ```bash
   sudo apt install python3-libfdt python3-yaml device-tree-compiler cpp
   ```

   **B. PS settings or board overrides changed, or you are about to do step 3.** In the container, from `build/`:

   ```bash
   rm -f output/k26-dab-sdt/.statistics
   gen-machine-conf parse-sdt --hw-description /home/amd-edf/edf/sdt_dab -c conf -g full --machine-name k26-dab-sdt
   ```

   Deleting `.statistics` matters: without it, the tool can skip changes that only affect the PL. `-g full` keeps the PL in its own device tree overlay. Then, on the PC:

   ```bash
   cp ~/yocto/edf/build/conf/dts/k26-dab-sdt/pl-overlay-full/pl.dtsi ~/tulip/tulip_tools/dab_pl.dtsi
   ```

   If you have used A since the last image build, do B once before building again.

3. Don't edit `dab_pl.dtsi` by hand or leave an old one in place. An overlay that doesn't match the bitstream can hang the board.

4. Run `git diff` in `tulip_tools` and check that the new blocks, addresses and interrupts are there.

5. If a program waits on a new interrupt, add that block to `dab_uio_interrupts.txt`. Leave out blocks that have a Linux driver.

## 3. Build Linux and boot.bin

In the container:

```bash
bitbake xilinx-bootbin edf-linux-disk-image
```

The build is good if it ends with "all succeeded". Warnings that the image is "not supported on k26-dab-sdt" or about "deferred tasks" are harmless.

## 4. Flash Linux to the eMMC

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

## 5. Update QSPI, only if `boot.bin` changed

Needed after changing the PS settings, board overrides, FSBL or U-Boot. Linux gets its base device tree from `boot.bin`, so flashing only the eMMC does not update it. The FPGA overlay is separate (step 7).

### From U-Boot (no JTAG)

> Not tried on the board yet. The JTAG method below is the proven one.

The new image has a copy of `boot.bin` in its boot partition. After step 4, at the `ZynqMP>` prompt:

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
   - **To flash a new build:** copy its files in first. This overwrites the known-good set, so make sure it is committed to Git:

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

## 6. First boot after flashing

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

## 7. Load the FPGA from Linux

`boot.bin` leaves the bitstream out, so the FPGA is empty after every boot and has to be loaded again.

1. On the PC, make the files. Do this once for each new `.xsa`:

   ```bash
   ~/tulip/tulip_tools/scripts/make_fpga_files.sh -x <path to the new .xsa>
   ```

   Run it with `-h` for the other options.

2. If an FPGA design is already loaded, reboot the board to clear it and its overlay.

3. Copy the files to the board:

   ```bash
   scp ~/tulip/tulip_tools/scripts/outputs/fpga_out/dab.{bit.bin,dtbo} amd-edf@192.168.7.2:
   ```

4. Load them. After later boots, this is the only step needed:

   ```bash
   ssh -t amd-edf@192.168.7.2 'sudo modprobe uio_pdrv_genirq of_id=generic-uio; sudo fpgautil -b dab.bit.bin -o dab.dtbo'
   ```

5. Check it:

   ```bash
   ssh amd-edf@192.168.7.2 'cat /sys/class/fpga_manager/fpga0/state /sys/class/uio/uio*/name'
   ```

   It should print `operating`, then the names from `dab_uio_interrupts.txt`.

If any addresses changed, update the programs that use them (such as `peripheral_addresses.h`) before running them. Accessing an address with no block behind it can hang the board.

Flashing the eMMC erases the copied files, so repeat step 3 here after that.

## Not covered yet

Loading the FPGA automatically at boot.
