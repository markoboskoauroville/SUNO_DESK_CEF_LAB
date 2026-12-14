#!/usr/bin/env python3
"""Print version=, file=, sha1= of the CEF macosarm64 minimal distribution for $GITHUB_OUTPUT.
Pinned by CEF_VERSION (one line, e.g. 143.0.10+g8aed01b+chromium-143.0.7499.110) when that file
has content, else the newest stable build listed on cef-builds.spotifycdn.com. Runs on the runner."""
import json, os, sys, urllib.request

here = os.path.dirname(os.path.abspath(__file__))
pin_file = os.path.join(here, "..", "CEF_VERSION")
pin = open(pin_file).read().strip() if os.path.exists(pin_file) else ""
with urllib.request.urlopen("https://cef-builds.spotifycdn.com/index.json", timeout=60) as r:
    idx = json.load(r)
for v in idx["macosarm64"]["versions"]:
    if (pin and v["cef_version"] == pin) or (not pin and v.get("channel") == "stable"):
        f = next(x for x in v["files"] if x["type"] == "minimal")
        print(f"version={v['cef_version']}")
        print(f"file={f['name']}")
        print(f"sha1={f['sha1']}")
        print(f"chromium={v.get('chromium_version','')}", file=sys.stderr)
        sys.exit(0)
sys.exit("no matching CEF build (pin: %r)" % pin)
