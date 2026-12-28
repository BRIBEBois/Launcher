#!/usr/bin/env python3
"""Fills in an entitlements file for signing without a certificate: no team, so no team-prefixed names."""
import plistlib, sys
source, target = sys.argv[1:]
found = plistlib.load(open(source, "rb"))
for key in ("application-identifier", "com.apple.developer.team-identifier"): found.pop(key, None)
def fill(v):
    if isinstance(v, list): return [fill(x) for x in v]
    if not isinstance(v, str): return v
    return v.replace("$(APP_GROUP_SIDESTORE)", "group.io.github.bribebois.launcher2").replace("$(AppIdentifierPrefix)", "")
plistlib.dump({k: fill(v) for k, v in found.items()}, open(target, "wb"))
