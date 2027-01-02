#!/bin/bash
# Build the files that load the FPGA from Linux on the dab K26 carrier.
# Run with -h for how, when and why to use it.
set -e

SCRIPT_DIR=$(dirname "$(realpath "$0")")
OUT=$SCRIPT_DIR/outputs/fpga_out
IRQ_FILE=$(dirname "$SCRIPT_DIR")/dab_device_tree_info/dab_uio_interrupts.txt
DEFAULT_PL=$(dirname "$SCRIPT_DIR")/dab_device_tree_info/dab_pl.dtsi

die() { echo "ERROR: $*" >&2; exit 1; }

usage() {
  cat <<EOF
Usage: $(basename "$0") -x file.xsa [-d pl.dtsi] [-i interrupts.txt]
       $(basename "$0") -h

Makes the two files Linux needs to load the FPGA on the dab K26 carrier:
  dab.bit.bin   the FPGA design, in the format the kernel can load
  dab.dtbo      the device tree overlay: addresses, interrupts and clocks

WHY
  boot.bin leaves the bitstream out, so the FPGA is empty after every boot and
  has to be loaded from Linux. The kernel can't use Vivado's .bit directly, and
  the overlay needs the right bitstream name. The script also hands the
  blocks listed in the interrupts file to UIO, so programs can wait for their
  interrupts. Programs find each one by its name in /sys/class/uio/uioN/name.

WHEN
  After every Vivado build that makes a new .xsa.
  - Only logic changed: just run this script.
  - Blocks, addresses, interrupts or clocks changed: first run
    generate_device_tree.sh and gen-machine-conf (see BUILD_AND_FLASH.md), then
    copy the new pl-overlay-full/pl.dtsi over dab_pl.dtsi, so the overlay
    matches the new design. A mismatch can hang the board.
  - PS settings changed: boot.bin also has to be rebuilt and flashed.

HOW
  -x FILE    the .xsa made by generate_xsa.py. It must include the bitstream.
  -d FILE    optional: the generated device tree overlay (pl.dtsi) to start
             from. Use the one in pl-overlay-full, not the one in sdt_dab.
             Default:
             $DEFAULT_PL
  -i FILE    optional: text file of blocks to hand to UIO. Each line has a
             block's instance name from the block design, then optionally the
             name programs look for. Anything after a # is ignored. Default:
             $IRQ_FILE

  1. Make the files:
       $(basename "$0") -x file.xsa
  2. Copy them to the board:
       scp $OUT/dab.{bit.bin,dtbo} amd-edf@192.168.7.2:
  3. Load them (repeat after every boot):
       ssh -t amd-edf@192.168.7.2 'sudo modprobe uio_pdrv_genirq of_id=generic-uio; sudo fpgautil -b dab.bit.bin -o dab.dtbo'

ADDING AN INTERRUPT
  1. In the block design, connect it to the next xlconcat_irq input. In0 is
     interrupt 89, In1 is 90, In2 is 91, and so on.
  2. Build a new .xsa, run generate_device_tree.sh and gen-machine-conf, then
     copy the new pl-overlay-full/pl.dtsi over dab_pl.dtsi.
  3. Add the block's instance name to the interrupts file. Two copies of the
     same module have different instance names, so each gets its own line.
  Skip step 3 for blocks that have a Linux driver, such as axi_quad_spi_0.

  Needs bootgen (comes with Vivado), dtc and unzip.
  Output goes to $OUT
  Nothing on the board or in the Yocto folders is changed.
EOF
}

[ $# -gt 0 ] || { usage >&2; exit 1; }

XSA=
PL=$DEFAULT_PL
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    -x|-d|-i)  [ -n "$2" ] || die "$1 needs a file name"
               case "$1" in
                 -x) XSA=$2 ;;
                 -d) PL=$2 ;;
                 -i) IRQ_FILE=$2 ;;
               esac
               shift 2 ;;
    *)         die "unexpected argument $1 (run with -h for help)" ;;
  esac
done

[ -n "$XSA" ] || die "give the .xsa with -x (run with -h for help)"
[ -f "$XSA" ] || die "missing $XSA (run with -h for help)"
[ -f "$PL" ]  || die "missing $PL"
[ -f "$IRQ_FILE" ] || die "missing $IRQ_FILE"

# Read the interrupts file: drop comments, blank lines and Windows line endings
BLOCKS=()   # instance names
NAMES=()    # matching UIO names
while read -r b n extra; do
  [ -n "$b" ] || continue
  n=${n:-$b}
  [[ -z "$extra" && "$b" =~ ^[A-Za-z0-9_]+$ && "$n" =~ ^[A-Za-z0-9_-]+$ ]] || die "bad line in $IRQ_FILE: $b $n $extra"
  [[ " ${BLOCKS[*]} " != *" $b "* ]] || die "block $b is in $IRQ_FILE twice"
  [[ " ${NAMES[*]} " != *" $n "* ]]  || die "name $n is used twice in $IRQ_FILE"
  BLOCKS+=("$b")
  NAMES+=("$n")
done < <(sed -e 's/#.*//' -e 's/\r$//' "$IRQ_FILE"; echo)

if ! command -v bootgen >/dev/null; then
  source /tools/Xilinx/2025.2/Vivado/settings64.sh
fi
for t in bootgen dtc unzip; do
  command -v $t >/dev/null || die "$t not found (for dtc: sudo apt install device-tree-compiler)"
done

mkdir -p "$OUT"
rm -f "$OUT"/dab.{bit,bif,bit.bin,dtso,dtbo}

# 1. Bitstream, in the format the kernel needs
[ "$(unzip -Z1 "$XSA" | grep -c '\.bit$')" = 1 ] || die "expected exactly one .bit in $XSA"
unzip -p "$XSA" '*.bit' > "$OUT/dab.bit"
echo 'all: { [destination_device = pl] dab.bit }' > "$OUT/dab.bif"
(cd "$OUT" && bootgen -image dab.bif -arch zynqmp -process_bitstream bin -w)
[ -s "$OUT/dab.bit.bin" ] || die "bootgen did not make dab.bit.bin"

# 2. Overlay: new bitstream name, and the listed blocks handed to UIO
sed 's|firmware-name = "[^"]*"|firmware-name = "dab.bit.bin"|' "$PL" > "$OUT/dab.dtso"
grep -q 'firmware-name = "dab.bit.bin"' "$OUT/dab.dtso" || die "firmware-name not found in $PL"
for i in "${!BLOCKS[@]}"; do
  b=${BLOCKS[$i]}
  range="/^[[:space:]]*$b: .*{/,/};/"     # this block's entry in the overlay
  node=$(sed -n "${range}p" "$OUT/dab.dtso")
  if [ -z "$node" ]; then
    echo "Blocks with an interrupt in $PL:" >&2
    awk '/^[ \t]*[A-Za-z0-9_]+: .*\{/ {n=$1; sub(":","",n)} /^[ \t]*interrupts = / {print "  " n}' "$PL" >&2
    die "instance $b not found in $PL"
  fi
  grep -q 'interrupts = ' <<< "$node" || die "instance $b has no interrupt in $PL"
  sed -i "$range s|compatible = .*;|compatible = \"generic-uio\";\n\t\tlinux,uio-name = \"${NAMES[$i]}\";|" "$OUT/dab.dtso"
done
grep -q 'compatible = "xlnx,fclk"' "$OUT/dab.dtso"      || die "no xlnx,fclk entry to keep pl_clk0 on"
dtc -q -@ -I dts -O dtb -o "$OUT/dab.dtbo" "$OUT/dab.dtso"

echo
echo "Overlay made from: $PL"
echo "UIO blocks (from $IRQ_FILE):"
for i in "${!BLOCKS[@]}"; do echo "  ${BLOCKS[$i]} as ${NAMES[$i]}"; done
[ ${#BLOCKS[@]} -gt 0 ] || echo "  none"
ls -l "$OUT/dab.bit.bin" "$OUT/dab.dtbo"
