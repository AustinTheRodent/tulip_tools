#!/bin/bash
# Update dab_pl.dtsi after an FPGA change, without the Yocto container.
# Run with -h for how and when to use it.
set -e

SCRIPT_DIR=$(dirname "$(realpath "$0")")
SDT=$HOME/yocto/edf/sdt_dab
OUT=$(dirname "$SCRIPT_DIR")/dab_device_tree_info/dab_pl.dtsi

# Saved copy of Lopper. Its version is in README.dab in that folder.
LOPPER=$(dirname "$SCRIPT_DIR")/third_party/lopper
PKGS="python3-libfdt python3-yaml device-tree-compiler cpp"

die() { echo "ERROR: $*" >&2; exit 1; }

if [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  cat <<USAGE
Usage: $(basename "$0")

Makes the FPGA device tree overlay from $SDT
and saves it as $OUT

Run generate_device_tree.sh with the new .xsa first. This replaces running
gen-machine-conf in the container, but only when the FPGA changed and the PS
settings did not. If the PS settings changed, or before building a new Linux
image or boot.bin, run gen-machine-conf as described in BUILD_AND_FLASH.md.

Uses the copy of Lopper in $LOPPER
Needs these packages: $PKGS
USAGE
  exit 0
fi
[ $# -eq 0 ] || die "unexpected argument $1 (run with -h for help)"

for f in system-top.dts pl.dtsi; do
  [ -f "$SDT/$f" ] || die "missing $SDT/$f (run generate_device_tree.sh first)"
done
[ -f "$LOPPER/lopper/__main__.py" ] || die "missing $LOPPER"
for t in python3 dtc cpp; do
  command -v $t >/dev/null || die "$t not found (try: sudo apt install $PKGS)"
done
python3 -c 'import libfdt, yaml' 2>/dev/null \
  || die "$(command -v python3) is missing libfdt or yaml (try: sudo apt install $PKGS)"

# Work on a copy in /tmp, so nothing is written to the sdt_dab folder
TMP=$(mktemp -d /tmp/dab_overlay.XXXXXX)
cp -r "$SDT" "$TMP/sdt"
mkdir "$TMP/out"
cd "$TMP"

# The same command gen-machine-conf runs for "-g full"
PYTHONPATH=$LOPPER PYTHONDONTWRITEBYTECODE=1 LOPPER_DTC_FLAGS="-b 0 -@" \
    python3 -m lopper --enhanced -O "$TMP/out" -f \
    "$TMP/sdt/system-top.dts" "$TMP/no-pl.dts" \
    -- xlnx_overlay_pl_dt cortexa53-zynqmp full "$TMP/sdt/pl.dtsi" > "$TMP/log" 2>&1 \
    || { cat "$TMP/log" >&2; die "Lopper failed"; }

# Check the result before replacing the saved copy
NEW=$TMP/out/pl.dtsi
[ -s "$NEW" ] || { cat "$TMP/log" >&2; die "Lopper did not make an overlay"; }
grep -q '^&fpga_full' "$NEW" || die "the new overlay looks incomplete: $NEW"
grep -q '^&amba' "$NEW"      || die "the new overlay looks incomplete: $NEW"
dtc -q -@ -I dts -O dtb -o /dev/null "$NEW" || die "the new overlay does not compile: $NEW"

if cmp -s "$NEW" "$OUT"; then
  echo "No change: $OUT is already up to date"
else
  cp "$NEW" "$OUT"
  echo "Updated $OUT"
  echo "Check it with: git -C $(dirname "$OUT") diff dab_pl.dtsi"
fi
