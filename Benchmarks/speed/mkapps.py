#!/usr/bin/env python3
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
"""Makes a tree of fake app bundles for `oortclean bench --only apps --tree PATH`. Writes only inside PATH.

Usage: mkapps.py PATH [--apps 200] [--seed 1]
PATH/Applications holds the apps: two large ones (150,000 and 80,000 files, the size of a developer tool), eight of
15,000 files, the rest of 300 to 2,000. Some have hard links, clones, symlinks (a framework's Versions/Current),
nested helper apps and extensions. PATH/home/Library holds their support files, settings of removed apps (leftovers)
and 20,000 stray names in Preferences. Every file is small: the read is bound by the number of entries, not bytes.
"""
import argparse, os, plistlib, random, subprocess

ap = argparse.ArgumentParser()
ap.add_argument("path")
ap.add_argument("--apps", type=int, default=200)
ap.add_argument("--seed", type=int, default=1)
a = ap.parse_args()
rnd = random.Random(a.seed)
root = os.path.abspath(a.path)
apps_dir = os.path.join(root, "Applications")
lib = os.path.join(root, "home", "Library")
os.makedirs(apps_dir, exist_ok=True)


def write(p, n):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(b"x" * n)


def plist(p, d):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        plistlib.dump(d, f)


def bundle(p, ident, exe, kind="APPL"):
    contents = p + "/Contents"
    plist(contents + "/Info.plist", {"CFBundleIdentifier": ident, "CFBundleName": os.path.basename(p).rsplit(".", 1)[0],
                                     "CFBundleExecutable": exe, "CFBundlePackageType": kind, "CFBundleShortVersionString": "1.0"})
    write(contents + "/MacOS/" + exe, rnd.randint(4_000, 60_000))


def fill(base, files):
    """`files` small files in folders of 40, two levels deep."""
    for i in range(files):
        d = "%s/Resources/r%03d/s%02d" % (base, i // 1600, (i // 40) % 40)
        if i % 40 == 0:
            os.makedirs(d, exist_ok=True)
        with open("%s/f%05d.dat" % (d, i), "wb") as f:
            f.write(b"y" * rnd.randint(1, 6_000))


def files_for(i):
    if i == 0:
        return 150_000
    if i == 1:
        return 80_000
    if i < 10:
        return 15_000
    return rnd.randint(300, 2_000)


for i in range(a.apps):
    name = "App%03d" % i
    ident = "org.example.app%03d" % i
    p = "%s/%s.app" % (apps_dir, name)
    bundle(p, ident, name)
    fill(p + "/Contents", files_for(i))
    c = p + "/Contents"
    if i % 5 == 0:
        # A framework with the usual symlinks.
        fw = c + "/Frameworks/Kit.framework"
        write(fw + "/Versions/A/Kit", 30_000)
        os.symlink("A", fw + "/Versions/Current")
        os.symlink("Versions/Current/Kit", fw + "/Kit")
    if i % 7 == 0:
        # Hard links inside the bundle: counted once.
        write(c + "/Resources/shared.bin", 50_000)
        os.link(c + "/Resources/shared.bin", c + "/Resources/shared-link.bin")
    if i % 11 == 0:
        # A clone inside the bundle: counted once.
        write(c + "/Resources/big.bin", 200_000)
        subprocess.run(["cp", "-c", c + "/Resources/big.bin", c + "/Resources/big-clone.bin"], check=True)
    if i % 3 == 0:
        # A helper app with its own extension, and an extension of the app.
        h = c + "/Library/LoginItems/%sHelper.app" % name
        bundle(h, ident + ".helper", "helper")
        bundle(h + "/Contents/PlugIns/Widget.appex", ident + ".helper.widget", "widget", "XPC!")
        bundle(c + "/PlugIns/Share.appex", ident + ".share", "share", "XPC!")
    # What belongs to it in the home folder.
    if i % 2 == 0:
        for k in range(rnd.randint(1, 60)):
            write("%s/Application Support/%s/d%02d.db" % (lib, ident, k), rnd.randint(100, 40_000))
    if i % 3 == 0:
        write("%s/Caches/%s/c.db" % (lib, ident), 20_000)
    plist("%s/Preferences/%s.plist" % (lib, ident), {"k": i})
    if i % 4 == 0:
        plist("%s/Saved Application State/%s.savedState/windows.plist" % (lib, ident), {"w": i})
    if i == 3:
        # A hard link from inside the bundle to the home folder: the bundle keeps counting it.
        os.makedirs("%s/Application Support/%s" % (lib, ident), exist_ok=True)
        os.link(c + "/MacOS/" + name, "%s/Application Support/%s/exe-link" % (lib, ident))

# Removed apps: settings with window positions, saved windows.
for j in range(30):
    ident = "net.removed%02d.tool" % j
    plist("%s/Preferences/%s.plist" % (lib, ident), {"NSWindow Frame Main": "0 0 100 100"})
    if j % 2 == 0:
        write("%s/Application Support/%s/data.db" % (lib, ident), 30_000)
        plist("%s/Saved Application State/%s.savedState/windows.plist" % (lib, ident), {"w": j})
# Stray names in Preferences, as atomic saves leave them.
for k in range(20_000):
    write("%s/Preferences/com.stray%03d.settings.plist.%05x" % (lib, k % 500, k), 1)
print("made", a.apps, "apps in", apps_dir)
