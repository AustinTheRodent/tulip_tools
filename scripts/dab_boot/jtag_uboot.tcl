################################################################################
# jtag_uboot.tcl
#
# Start U-Boot on the dab K26 carrier over JTAG, and put boot.bin in memory so
# U-Boot can write it to QSPI. Nothing is written to flash by this script.
# Follows the boot order of AMD's "devtool boot-jtag".
#
# Usage: xsdb jtag_uboot.tcl [folder with the boot files]
#   The folder defaults to the one this script is in.
# Set the boot jumpers to JTAG (0000) and power cycle the board first.
################################################################################

set dir [file dirname [file normalize [info script]]]
if {[llength $argv] > 0} { set dir [file normalize [lindex $argv 0]] }

set pmufw [file join $dir pmu-firmware-k26-dab-sdt.elf]
set fsbl  [file join $dir fsbl-k26-dab-sdt.elf]
set uboot [file join $dir u-boot.elf]
set dtb   [file join $dir system.dtb]
set tfa   [file join $dir arm-trusted-firmware.elf]
set boot  [file join $dir boot.bin]

set dtb_addr   0x100000
set boot_addr  0x10000000
set check_addr 0x18000000

foreach f [list $pmufw $fsbl $uboot $dtb $tfa $boot] {
  if {![file isfile $f]} { puts "ERROR: missing $f"; exit 1 }
}

proc step {msg} { puts "\n== $msg" }

step "Connecting"
connect
for {set i 0} {$i < 40 && [targets] eq ""} {incr i} { after 50 }
puts [targets]

step "PMU firmware"
targets -set -nocase -filter {name =~ "*PSU*"}
# Open the JTAG security gates so the PMU is visible
mask_write 0xFFCA0038 0x1C0 0x1C0
after 500
targets -set -nocase -filter {name =~ "*MicroBlaze PMU*"}
catch {stop}
after 1000
dow $pmufw
con
after 500

step "FSBL (sets up clocks, pins and DDR)"
targets -set -nocase -filter {name =~ "*A53*#0"}
rst -processor -clear-registers
dow $fsbl
con
after 5000
stop

step "Quick DDR check"
set bad 0
foreach addr {0x00100000 0x10000000 0x40000000 0x7FE00000} {
  foreach val {0xA5A5A5A5 0x5A5A5A5A} {
    mwr -force $addr $val
    set got [mrd -force -value $addr]
    if {$got != $val} { puts "  $addr: wrote $val, read [format 0x%08X $got]"; set bad 1 }
  }
}
if {$bad} { puts "ERROR: DDR is not working; stopping here"; exit 1 }
puts "  DDR reads back correctly"

step "U-Boot, device tree and TF-A"
dow $uboot
dow -data $dtb $dtb_addr
# TF-A goes last: the processor starts from it, and it then starts U-Boot
dow $tfa

step "boot.bin to memory at $boot_addr"
dow -data $boot $boot_addr

set size [format 0x%x [file size $boot]]
puts "\nStarting U-Boot. In the serial console, press a key to stop autoboot, then run:\n"
puts "  sf probe"
puts "  sf erase 0 +$size"
puts "  sf write $boot_addr 0 $size"
puts "  sf read $check_addr 0 $size"
puts "  cmp.b $boot_addr $check_addr $size\n"
con
exit
