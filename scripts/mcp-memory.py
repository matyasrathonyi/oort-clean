#!/usr/bin/env python3 -I
# oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
# Licensed under the GNU General Public License version 3 or later. See LICENSE.
#
# Sends 50,000 cheap requests to `oortclean mcp` over stdio, against a temporary home folder, and fails when the
# process's resident memory ends above the ceiling. The mix: tools/list, server/discover, a line that does not parse,
# tools/call of proposal_status with a bad id and of overview (most calls past 60 a minute are refused by the rate
# limit, which is a path too). Removes nothing outside the temporary folder, which it deletes at the end.
#
# usage: scripts/mcp-memory.py [path to oortclean]   (default .build/release/oortclean)

import json, os, shutil, subprocess, sys, tempfile, threading, time

CEILING_KB = 40 * 1024
TOTAL = 50_000

exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".build/release/oortclean")
tmp = tempfile.mkdtemp(prefix="oortclean-mcp-memory-")
home = os.path.realpath(tmp) + "/home"
os.makedirs(home)
meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}}

def msg(i):
    k = i % 5
    if k == 0: m = {"method": "tools/list", "params": {"_meta": meta}}
    elif k == 1: m = {"method": "server/discover", "params": {"_meta": meta}}
    elif k == 2: return b"{not json\n"
    elif k == 3: m = {"method": "tools/call", "params": {"_meta": meta, "name": "proposal_status", "arguments": {"proposalId": "x"}}}
    else: m = {"method": "tools/call", "params": {"_meta": meta, "name": "overview", "arguments": {}}}
    m.update({"jsonrpc": "2.0", "id": i})
    return (json.dumps(m) + "\n").encode()

def rss(pid):
    return int(subprocess.check_output(["ps", "-o", "rss=", "-p", str(pid)]).strip())

p = subprocess.Popen([exe, "mcp", "--home", home], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
answers = [0]
def drain():
    for _ in p.stdout:
        answers[0] += 1
t = threading.Thread(target=drain)
t.start()
try:
    for i in range(TOTAL):
        p.stdin.write(msg(i))
        if (i + 1) % 1_000 == 0:
            p.stdin.flush()
    p.stdin.flush()
    # Wait for every answer before reading the memory.
    deadline = time.time() + 300
    while answers[0] < TOTAL and time.time() < deadline and p.poll() is None:
        time.sleep(0.05)
    end = rss(p.pid)
finally:
    p.stdin.close()
    p.wait(30)
    t.join(30)
    shutil.rmtree(tmp, ignore_errors=True)

print(f"{TOTAL} requests, {answers[0]} answers, resident memory at the end {end} KB, ceiling {CEILING_KB} KB")
if answers[0] != TOTAL or end > CEILING_KB:
    print("FAIL")
    sys.exit(1)
print("ok")
