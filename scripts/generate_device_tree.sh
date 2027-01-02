#!/bin/bash
set -e

XSA=$1
OUT=$HOME/yocto/edf/sdt_dab
SCRIPT_DIR=$(dirname "$(realpath "$0")")
USER_DTS=$SCRIPT_DIR/../dab_device_tree_info/dab_4_0_6_user.dtsi

if [ ! -f "$XSA" ]; then
  echo "Usage: $0 <file.xsa>"
  exit 1
fi
if [ ! -f "$USER_DTS" ]; then
  echo "Missing $USER_DTS"
  exit 1
fi
XSA=$(realpath "$XSA")

source /tools/Xilinx/2025.2/Vivado/settings64.sh

# Start clean so files from an earlier run don't get mixed in
rm -rf "$OUT"

sdtgen -eval "set_dt_param -xsa $XSA -dir $OUT -board_dts zynqmp-sm-k26-reva -user_dts $USER_DTS; generate_sdt"

ls "$OUT"
grep -n include "$OUT/system-top.dts"

$SCRIPT_DIR/update_pl_overlay.sh
