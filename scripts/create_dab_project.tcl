################################################################################
# create_dab_project.tcl
#
# Creates the tulip audio project for the dab_4_0_5 K26 carrier in Vivado 2025.x.
# Built from tulip_dsp2.tcl (the old KR260 project script) with the old
# KR260 parts removed.
#
# Usage (batch):
#   vivado -mode batch -source create_dab_project.tcl -tclargs \
#       --hdl_list hdl_list.txt \
#       [--bd_tcl my_bd.tcl]  [--bd_name my_bd]  [--xdc pins.xdc ...] \
#       [--proj_dir ./build]  [--proj_name dab_tulip] \
#       [--synth] [--impl] [--bitstream] [--xsa] [--xsa_file out.xsa] [--jobs 4]
#
# Usage (GUI Tcl console):
#   set argv {--hdl_list hdl_list.txt}; set argc 2
#   source /path/to/create_dab_project.tcl
#
# --hdl_list (required) is the output of read_flist.py ("<file> [arg ...]"
#   per line):
#     python read_flist.py top_files.f -D TULIP=... -o hdl_list.txt
#   Relative paths in it are taken relative to the list file's own folder.
#   The first arg is used as the file's library; with no args (or "None") the
#   file keeps Vivado's default (xil_defaultlib). Further args are read but
#   not used yet. All files go into sources_1 (synthesis).
# --bd_tcl is the script that recreates the block design (e.g. from
#   write_bd_tcl). Default: dab_bd.tcl next to this script. The block design
#   it creates is found automatically; if it creates more than one, pick the
#   one to wrap and use as top with --bd_name (the .bd name without .bd).
# --xdc is a constraints file to add; repeat it for several files (they are
#   added in the order given). Default: dab_4_0_5_pinout.xdc next to this
#   script. Any --xdc replaces the default.
#
# Build steps (all optional; without them the script only creates the project).
# Each step runs the ones before it:
#   --synth      run synthesis (synth_1)
#   --impl       run implementation through route_design (impl_1)
#   --bitstream  also write the bitstream (.bit, plus .bin)
#   --xsa        write a hardware platform (.xsa) for Vitis/PetaLinux. It
#                includes the bitstream when --bitstream is also given;
#                on its own it is written without running synthesis.
#   --xsa_file   where to write the .xsa (implies --xsa).
#                Default: <proj_dir>/<top>.xsa
#   --jobs N     parallel jobs for the runs (default 4)
# The script stops with an error if a run fails. After implementation it
# prints the worst setup/hold slack and warns if timing is not met.
################################################################################

set script_dir [file dirname [file normalize [info script]]]

set hdl_list  ""
set bd_tcl    [file join $script_dir dab_bd.tcl]
set bd_name   ""
set xdc_files {}
set proj_dir  [pwd]
set proj_name "dab_tulip"
set part      "xck26-sfvc784-2LV-c"
set do_synth  0
set do_impl   0
set do_bit    0
set do_xsa    0
set xsa_file  ""
set jobs      4

if {[info exists argv]} {
  for {set i 0} {$i < [llength $argv]} {incr i} {
    switch -- [lindex $argv $i] {
      "--hdl_list"  { incr i; set hdl_list  [file normalize [lindex $argv $i]] }
      "--bd_tcl"    { incr i; set bd_tcl    [file normalize [lindex $argv $i]] }
      "--bd_name"   { incr i; set bd_name   [file rootname [file tail [lindex $argv $i]]] }
      "--xdc"       { incr i; lappend xdc_files [file normalize [lindex $argv $i]] }
      "--proj_dir"  { incr i; set proj_dir  [file normalize [lindex $argv $i]] }
      "--proj_name" { incr i; set proj_name [lindex $argv $i] }
      "--synth"     { set do_synth 1 }
      "--impl"      { set do_impl  1 }
      "--bitstream" { set do_bit   1 }
      "--xsa"       { set do_xsa   1 }
      "--xsa_file"  { incr i; set xsa_file [file normalize [lindex $argv $i]]; set do_xsa 1 }
      "--jobs"      { incr i; set jobs [lindex $argv $i] }
      default       { error "Unknown option '[lindex $argv $i]'" }
    }
  }
}
if {![string is integer -strict $jobs] || $jobs < 1} {
  error "--jobs needs a whole number of 1 or more, got '$jobs'"
}
# Each step needs the ones before it
if {$do_bit}  { set do_impl  1 }
if {$do_impl} { set do_synth 1 }
if {$hdl_list eq ""} {
  error "Pass --hdl_list hdl_list.txt (the output of read_flist.py)"
}
if {![llength $xdc_files]} {
  set xdc_files [list [file join $script_dir dab_4_0_5_pinout.xdc]]
}
if {![string match "2025*" [version -short]]} {
  puts "WARNING: written for Vivado 2025.x, running in [version -short]"
}

################################################################################
# Reading the HDL list
################################################################################

# Files Vivado generates for a project (block design outputs, IP, runs). These
# are recreated by this script, so they are skipped if the list contains them.
proc is_generated {f} {
  return [regexp {\.(gen|srcs|ip_user_files|cache|runs|sim)/} $f]
}

# Read "<file> [arg ...]" lines (read_flist.py output). Returns a list of
# {file library extra_args} triples, in file order, with duplicates removed.
# The first arg is the library ("" when there are no args, or "None");
# extra_args holds any args after it. Relative paths are taken relative to
# the list file's folder. Comments (# or //) and blank lines are ignored.
proc read_hdl_list {list_file} {
  if {[catch {open $list_file r} fp]} {
    error "Cannot open HDL list '$list_file': $fp"
  }
  set base [file dirname $list_file]
  set entries {}
  set seen [dict create]
  set lineno 0
  set bad {}
  while {[gets $fp line] >= 0} {
    incr lineno
    set raw [string trim $line]
    regsub {\s*(#|//).*$} $line {} line
    set toks [regexp -all -inline {\S+} $line]
    if {![llength $toks]} continue
    set f     [lindex $toks 0]
    set lib   [lindex $toks 1]
    set extra [lrange $toks 2 end]
    if {$lib eq "None"} { set lib "" }
    if {[file pathtype $f] ne "absolute"} { set f [file join $base $f] }
    set f [file normalize $f]
    if {[is_generated $f]} {
      puts "WARNING: $list_file:$lineno: Vivado-generated file skipped: $f"
      continue
    }
    if {[file isdirectory $f]} {
      lappend bad "line $lineno: '$raw' -> $f is a folder, not a file"
      continue
    }
    if {![file isfile $f]} {
      lappend bad "line $lineno: '$raw' -> $f not found"
      continue
    }
    if {[dict exists $seen $f]} continue
    dict set seen $f 1
    lappend entries [list $f $lib $extra]
  }
  close $fp

  if {[llength $bad]} {
    error "Bad entries in $list_file:\n  [join $bad "\n  "]"
  }
  if {![llength $entries]} {
    error "No sources found in $list_file"
  }

  # One summary line instead of a warning per file
  set n_extra 0
  foreach e $entries { if {[llength [lindex $e 2]]} { incr n_extra } }
  if {$n_extra} {
    puts "NOTE: $n_extra file(s) in $list_file have args after the library; those are not used yet"
  }
  return $entries
}

# Add the files of a list to a fileset and set each file's library
proc add_list_to_fileset {entries fileset} {
  set files {}
  foreach e $entries { lappend files [lindex $e 0] }
  add_files -norecurse -fileset $fileset $files
  foreach e $entries {
    lassign $e f lib extra
    if {$lib eq ""} continue
    set obj [get_files -quiet -of_objects [get_filesets $fileset] [list $f]]
    if {$obj eq ""} {
      puts "WARNING: could not find $f in $fileset to set library $lib"
    } else {
      set_property LIBRARY $lib $obj
    }
  }
}

################################################################################
# Inputs (all checked before anything is created)
################################################################################

set rtl_entries [read_hdl_list $hdl_list]
puts "INFO: [llength $rtl_entries] sources read from $hdl_list"

set missing {}
foreach f [concat $xdc_files [list $bd_tcl]] { if {![file isfile $f]} { lappend missing $f } }
if {[llength $missing]} {
  error "Missing files:\n  [join $missing "\n  "]"
}

################################################################################
# Project
################################################################################

create_project $proj_name $proj_dir -part $part
set_property target_language    Verilog [current_project]
set_property enable_vhdl_2008   1       [current_project]

# RTL (.sv files are detected as SystemVerilog, .vhd as VHDL)
add_list_to_fileset $rtl_entries sources_1

# Constraints, in the order given with --xdc
foreach x $xdc_files { puts "INFO: constraints $x" }
add_files -norecurse -fileset constrs_1 $xdc_files

update_compile_order -fileset sources_1

################################################################################
# Block design + wrapper
################################################################################

# Source the block design script, then work out which .bd it created
set bds_before [get_files -quiet *.bd]
puts "INFO: recreating block design from $bd_tcl"
# The sourced script shares this scope; keep our settings safe from it
set _saved [dict create]
foreach v {bd_tcl bd_name bds_before proj_name proj_dir} { dict set _saved $v [set $v] }
source $bd_tcl
dict for {v val} $_saved { set $v $val }
set new_bds {}
foreach f [get_files -quiet *.bd] {
  if {[lsearch -exact $bds_before $f] < 0} { lappend new_bds $f }
}

if {$bd_name ne ""} {
  set bd_file [get_files -quiet $bd_name.bd]
  if {$bd_file eq ""} {
    error "--bd_name $bd_name: no $bd_name.bd in the project after sourcing $bd_tcl"
  }
} elseif {[llength $new_bds] == 1} {
  set bd_file [lindex $new_bds 0]
} elseif {[llength $new_bds] == 0} {
  error "$bd_tcl did not create a block design (.bd file)"
} else {
  error "$bd_tcl created [llength $new_bds] block designs:\n  [join $new_bds "\n  "]\nPick one with --bd_name"
}
puts "INFO: using block design $bd_file"

# Generate outputs for every block design the script made; wrap the chosen one
foreach f [expr {[llength $new_bds] ? $new_bds : [list $bd_file]}] {
  generate_target all [get_files $f]
}
set wrapper [make_wrapper -files [get_files $bd_file] -top]
add_files -norecurse -fileset sources_1 $wrapper
set top_name [file rootname [file tail $wrapper]]
set_property top $top_name [get_filesets sources_1]
puts "INFO: top set to $top_name"
update_compile_order -fileset sources_1

# Also write a .bin bitstream (as the old project did) for loading from Linux
set_property STEPS.WRITE_BITSTREAM.ARGS.BIN_FILE true [get_runs impl_1]

puts "INFO: project '$proj_name' created in $proj_dir"

################################################################################
# Build steps
################################################################################

# Launch a run, wait for it, and stop with an error unless it completed
proc run_and_check {run jobs {to_step ""}} {
  set cmd [list launch_runs $run -jobs $jobs]
  if {$to_step ne ""} { lappend cmd -to_step $to_step }
  puts "INFO: running $run[expr {$to_step ne "" ? " to $to_step" : ""}] with $jobs jobs"
  {*}$cmd
  wait_on_run $run
  set status [get_property STATUS [get_runs $run]]
  puts "INFO: $run: $status"
  if {![string match "*Complete*" $status]} {
    error "$run did not complete (status: $status). See the log in [get_property DIRECTORY [get_runs $run]]"
  }
}

if {$do_synth && !$do_impl} {
  run_and_check synth_1 $jobs
}

if {$do_impl} {
  # impl_1 runs synth_1 first if it is not up to date
  run_and_check impl_1 $jobs [expr {$do_bit ? "write_bitstream" : "route_design"}]

  set wns [get_property STATS.WNS [get_runs impl_1]]
  set whs [get_property STATS.WHS [get_runs impl_1]]
  puts "INFO: worst setup slack (WNS) $wns ns, worst hold slack (WHS) $whs ns"
  if {($wns ne "" && $wns < 0) || ($whs ne "" && $whs < 0)} {
    puts "WARNING: timing is NOT met; check report_timing_summary in impl_1"
  }
}

if {$do_bit} {
  set impl_dir [get_property DIRECTORY [get_runs impl_1]]
  puts "INFO: bitstream: [file join $impl_dir $top_name.bit] (and .bin)"
}

if {$do_xsa} {
  if {$xsa_file eq ""} { set xsa_file [file join $proj_dir $top_name.xsa] }
  file mkdir [file dirname $xsa_file]
  if {$do_bit} {
    write_hw_platform -fixed -include_bit -force -file $xsa_file
    puts "INFO: XSA (with bitstream) written to $xsa_file"
  } else {
    write_hw_platform -fixed -force -file $xsa_file
    puts "INFO: XSA (no bitstream) written to $xsa_file"
  }
}

if {!$do_synth && !$do_xsa} {
  puts "INFO: next: launch_runs impl_1 -to_step write_bitstream -jobs $jobs"
}

################################################################################
# Timing report
################################################################################

# Build a short summary from the "Design Timing Summary" table of a
# report_timing_summary report: worst/total slack and failing endpoints for
# setup, hold and pulse width. Values are "NA" when nothing of that kind is timed.
proc timing_exec_summary {report} {
  set vals {}
  set in_table 0
  foreach line [split $report "\n"] {
    if {!$in_table} {
      if {[regexp {^\s*WNS\(ns\)\s+TNS\(ns\).*TPWS\(ns\)} $line]} { set in_table 1 }
      continue
    }
    if {[regexp {^[\s-]*$} $line]} continue
    set vals [regexp -all -inline {\S+} $line]
    break
  }
  if {[llength $vals] != 12} {
    return "WARNING: no timing summary (Design Timing Summary table not found in the report)"
  }

  set sep [string repeat - 66]
  set rows {}
  set failed 0
  set total  0
  foreach {worst sum fail endpoints} $vals \
          {name wname sname} {Setup WNS TNS  Hold WHS THS  "Pulse width" WPWS TPWS} {
    lappend rows [format "%-12s %-5s %9s   %-5s %11s   %8s" $name $wname $worst $sname $sum $fail]
    if {[string is integer -strict $fail]}      { incr failed $fail }
    if {[string is integer -strict $endpoints]} { incr total $endpoints }
  }
  set verdict [expr {$failed > 0 ? "NOT MET" : ($total > 0 ? "MET" : "UNKNOWN (nothing was timed)")}]
  return [join [concat \
    [list $sep "TIMING SUMMARY: $verdict" $sep] \
    [list [format "%-12s %-15s   %-17s   %8s" "" "Worst (ns)" "Total (ns)" "Failed"]] \
    $rows \
    [list $sep "Total failed endpoints: $failed" $sep]] "\n"]
}

# Print the timing report and save it next to the .xsa, as <xsa name>_timing.rpt
# (or <proj_dir>/<top>_timing.rpt when no .xsa is written). The short summary
# is at the top of the file and is printed last. Needs a routed design, so
# this is skipped unless implementation was run.
if {$do_impl} {
  if {$xsa_file ne ""} {
    set timing_file "[file rootname $xsa_file]_timing.rpt"
  } else {
    set timing_file [file join $proj_dir ${top_name}_timing.rpt]
  }
  open_run impl_1
  set timing_report [report_timing_summary -max_paths 10 -return_string]
  set timing_summary [timing_exec_summary $timing_report]
  puts $timing_report
  set fp [open $timing_file w]
  puts $fp "$timing_summary\n"
  puts $fp $timing_report
  close $fp
  puts $timing_summary
  puts "INFO: timing report written to $timing_file"
} else {
  puts "INFO: no timing report (needs --impl or --bitstream)"
}
