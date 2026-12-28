#!/usr/bin/env python3

import os
import sys
import json

def read_flist(flist_dict, fname, global_vars=None, set_args = []):
  flist_dict["LIST"] = fname
  flist_dict["SOURCES"] = {}
  flist_dict["SUB_LISTS"] = {}
  lines = open(fname, "r").readlines()
  sub_list_count = 0
  for line in lines:
    line = line[0:line.find("#")] # remove comments
    line = line.strip()
    if len(line) > 0:

      if global_vars != None:
        for gv in global_vars:
          line = line.replace(gv[0], gv[1])

      line_args = line.split()
      if line_args[0] == "-f":
        flist_dict["SUB_LISTS"][line_args[1]] = {}
        sub_list_count += 1
        read_flist(flist_dict["SUB_LISTS"][line_args[1]], line_args[1], global_vars, set_args)
      elif line_args[0] == "-setarg":
        set_args.append(line_args[1])
      elif line_args[0] == "-endarg":
        set_args.remove(line_args[1])
      else:
        flist_dict["SOURCES"][line_args[0]] = {}
        if len(line_args) > 1:
          flist_dict["SOURCES"][line_args[0]]["args"] = line_args[1:]
        for set_arg in set_args:
          flist_dict["SOURCES"][line_args[0]]["args"].append(set_arg)

def flatten_list(flist_dict, flat_list):
  for s in flist_dict["SOURCES"]:
    l = s
    for a in flist_dict["SOURCES"][s]:
      for arg in flist_dict["SOURCES"][s][a]:
        l += " %s" % arg
    if l not in flat_list:
      flat_list.append(l)
  for f in flist_dict["SUB_LISTS"]:
    flatten_list(flist_dict["SUB_LISTS"][f], flat_list)


def main(flist_dict, fname, global_vars=None):
  read_flist(flist_dict, fname, global_vars)


if __name__ == "__main__":

  fname = None
  global_vars=[]

  for i in range(len(sys.argv)):
    if sys.argv[i] == "-f":
      fname = sys.argv[i+1]
    elif sys.argv[i] == "-G":
      gv = sys.argv[i+1].split("=")
      gv[0] = "${%s}" % gv[0]
      global_vars.append(gv)

  if len(global_vars) == 0:
    global_vars = None

  flist_dict = {}

  main(flist_dict, fname, global_vars)
  flat_list = []
  flatten_list(flist_dict, flat_list)
  for l in flat_list:
    print(l)


  text = json.dumps(flist_dict, indent=2)
  with open("outputs/flist.json", "w", encoding="utf-8") as out:
    out.write(text + "\n")
