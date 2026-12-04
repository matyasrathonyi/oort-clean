#!/usr/bin/env python3
"""Writes the root lists for the four real trees into OUT_DIR (roots-home.txt and so on).

Usage: mkroots.py OUT_DIR
Left out, because walking them can raise a macOS permission window for the app that runs the shell, or would
fetch cloud data: ~/Desktop, ~/Documents, ~/Downloads, ~/Library/Containers, ~/Library/Group Containers,
~/Library/Mobile Documents, ~/Library/CloudStorage, ~/Pictures/Photos Library.photoslibrary.
Also left out: ~/Developer/scan-bench-scratch (the synthetic tree).
"""
import os, sys

out = sys.argv[1]
H = os.path.expanduser("~")
skip_home = {"Desktop", "Documents", "Downloads", "Library", "Pictures", "Developer"}
skip_lib = {"Containers", "Group Containers", "Mobile Documents", "CloudStorage"}
lib = [f"{H}/Library/{n}" for n in sorted(os.listdir(f"{H}/Library")) if n not in skip_lib]
pics = [f"{H}/Pictures/{n}" for n in sorted(os.listdir(f"{H}/Pictures")) if n != "Photos Library.photoslibrary"]
dev = [f"{H}/Developer/{n}" for n in sorted(os.listdir(f"{H}/Developer")) if n != "scan-bench-scratch"]
home = [f"{H}/{n}" for n in sorted(os.listdir(H)) if n not in skip_home] + lib + pics + dev
for name, roots in [("home", home), ("library", lib), ("developer", dev), ("applications", ["/Applications"])]:
    with open(f"{out}/roots-{name}.txt", "w") as f:
        f.write("\n".join(roots) + "\n")
    print(name, len(roots))
