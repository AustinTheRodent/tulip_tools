#!/usr/bin/env python3

import os
import sys
import json

import read_flist

HELP = """\
Usage: get_bd_sources.py -bd <bd.tcl> [-o <list.txt>] [-json <out.json>] [-p] [-h]

Find the HDL sources needed by a block design. Reads the module names from a
block design script (written by Vivado's write_bd_tcl), looks each one up in
tulip_ip_repo, and builds one flat list of "<file> [arg ...]" lines with
repeated lines removed. The list can be passed to create_dab_project.tcl with
--hdl_list.

Options:
  -bd <bd.tcl>       block design script to read (required)
  -o <list.txt>      write the flat list to a file
  -json <out.json>   write the nested file lists of each module to a JSON file
  -p                 print the flat list
  -h                 show this help and exit

How each module is looked up:
  1. <module>_files.f, expanded with read_flist.py
  2. otherwise <module>.vhd, .vhdl, .v or .sv, in that order, with library "work"

This script must be somewhere under a folder named "tulip" that also contains
tulip_ip_repo. ${TULIP}/ and $TULIP/ in the file lists expand to that folder.

Example:
  get_bd_sources.py -bd recreate_bd.tcl -o outputs/flat_list.txt
"""


def find_file(filename, start_dir="."):
    """Recursively search start_dir and return a list of full paths matching filename."""
    matches = []
    for root, _, files in os.walk(start_dir):
        if filename in files:
            matches.append(os.path.join(root, filename))
    return matches


# Build the flat source list for a block design script and return it. Also writes
# it to output_flat_list_fname, and the nested lists to json_file, when given.
def main(bd_script, output_flat_list_fname=None, json_file=None):
  # TULIP is the path up to and including the last "/tulip/" folder above this script
  SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))+"/"
  TULIP = SCRIPT_DIR[0:SCRIPT_DIR.rfind("/tulip/")+len("/tulip/")]

  # Get the module names from this part of the block design script:
  #   if { $bCheckModules == 1 } {
  #      set list_check_mods "\
  #   module_a\
  #   module_b\
  #   "
  # start_check counts the two opening lines found; at 2, each line is a module
  # name until the closing quote. The lines must match exactly, spaces included.
  start_check = 0
  hdl_src = []
  for line in open(bd_script, "r"):

    if start_check == 2:
      if line == "\"\n":
        break
      hdl_src.append(line.strip().strip("\\"))
    if line == "if { $bCheckModules == 1 } {\n":
      start_check += 1
    if line == "   set list_check_mods \"\\ \n":
      start_check += 1

  # Find the sources of each module. dict.fromkeys() removes duplicates but keeps
  # the order (a module is listed once for every time the block design uses it).
  # file_list_list and module_list stay in step: same index, same module.
  file_list_list = []
  module_list = []
  full_flat_list = []
  for module in hdl_src:
    mf = find_file(module+"_files.f", TULIP+"tulip_ip_repo")

    # No file list: look for a single source file named after the module
    if len(mf) == 0:
      mf = find_file(module+".vhd", TULIP+"tulip_ip_repo")
      if len(mf) == 0:
        mf = find_file(module+".vhdl", TULIP+"tulip_ip_repo")
      if len(mf) == 0:
        mf = find_file(module+".v", TULIP+"tulip_ip_repo")
      if len(mf) == 0:
        mf = find_file(module+".sv", TULIP+"tulip_ip_repo")
      if len(mf) == 0:
        print("Error: Cound not find associated file for module %s" % module)
      if len(mf) > 1:
        print("Error: Multiple assosiated files found for for module %s" % module)
      if len(mf) == 0:
        print("Error: Could not find assosiated files found for for module %s" % module)
      full_flat_list = list(dict.fromkeys(full_flat_list + [mf[0] + " work"]))
    else:
      file_list_list = list(dict.fromkeys(file_list_list + [mf[0]]))
      module_list = list(dict.fromkeys(module_list + [module]))

  # Expand each file list and add its sources after the single source files
  json_dict = {} # {module: nested dict from read_flist()}
  #json_dict = []

  l = 0
  for i in range(len(file_list_list)):
    flat_list = []
    flist_dict = {}
    read_flist.main(flist_dict, file_list_list[i], [["${TULIP}/", TULIP], ["$TULIP/", TULIP]])

    #json_dict.append(flist_dict)
    json_dict[module_list[l]] = flist_dict
    l += 1
    read_flist.flatten_list(flist_dict, flat_list)

    full_flat_list = list(dict.fromkeys(full_flat_list + flat_list))

  if json_file != None:
    text = json.dumps(json_dict, indent=2)
    with open(json_file, "w", encoding="utf-8") as out:
      out.write(text + "\n")

  if output_flat_list_fname != None:
    f = open(output_flat_list_fname, "w")
    for l in full_flat_list:
      f.write("%s\n" % l)
    f.close()

  return full_flat_list


if __name__ == "__main__":
  bd_script = None
  json_file = None
  output_flat_list_fname = None
  print_output = False
  for i in range(len(sys.argv)):
    if sys.argv[i] == "-h":
      print(HELP, end="")
      sys.exit(0)
    elif sys.argv[i] == "-bd": # recreate bd script
      bd_script = sys.argv[i+1]
    elif sys.argv[i] == "-json": # JSON output file
      json_file = sys.argv[i+1]
    elif sys.argv[i] == "-o": # Output flat list file
      output_flat_list_fname = sys.argv[i+1]
    elif sys.argv[i] == "-p": # Print output
      print_output =True

  full_flat_list = main(bd_script, output_flat_list_fname, json_file)

  if print_output:
    for l in full_flat_list:
      print(l)
