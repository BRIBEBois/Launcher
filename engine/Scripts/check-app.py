#!/usr/bin/env python3
"""Checks the built app has every part it needs before it's zipped up."""
import json, os, plistlib, sys
app = sys.argv[1]
bad = []
def need(ok, text):
    print(("ok    " if ok else "WRONG ") + text)
    if not ok: bad.append(text)
main = plistlib.load(open(f"{app}/Info.plist", "rb"))
ident = main["CFBundleIdentifier"]
print(f"{ident} {main['CFBundleShortVersionString']} ({main['CFBundleVersion']}), iOS {main.get('MinimumOSVersion')}+, SDK {main.get('DTSDKName')}")
need(main["CFBundleURLTypes"][0]["CFBundleURLSchemes"] == ["launcher2"], "its own link name comes first")
need(os.path.isfile(f"{app}/{main['CFBundleExecutable']}"), "main program")
for name in ("LiveContainerShared.framework", "LiveContainerSwiftUI.framework", "CydiaSubstrate.framework", "OpenSSL.framework", "TweakLoader.dylib", "ZSign.dylib", "TestJITLess.dylib"):
    need(os.path.exists(f"{app}/Frameworks/{name}"), f"Frameworks/{name}")
for path, tail in (("PlugIns/LiveProcess.appex", ".LiveProcess"), ("Extensions/FocusSignal.appex", ".focus")):
    file = f"{app}/{path}/Info.plist"
    if not os.path.exists(file): need(False, path); continue
    need(plistlib.load(open(file, "rb"))["CFBundleIdentifier"] == ident + tail, f"{path} is {ident}{tail}")
for name, bundle in (("app", app), ("Focus extension", f"{app}/Extensions/FocusSignal.appex")):
    path = f"{bundle}/Metadata.appintents/extract.actionsdata"
    actions = json.load(open(path)).get("actions", {}) if os.path.exists(path) else {}
    need("focus" in json.dumps(actions.get("PlayingFocusFilter", {})).lower(), f"the Focus filter is described in the {name}")
# iOS 27 seems to give its highest memory limit to apps marked as games, so the part that runs games has to say it too
for name, file in (("app", f"{app}/Info.plist"), ("part that runs games", f"{app}/PlugIns/LiveProcess.appex/Info.plist")):
    need(plistlib.load(open(file, "rb")).get("LSApplicationCategoryType") == "public.app-category.games", f"the {name} is marked as a game")
need(sorted(os.listdir(f"{app}/PlugIns")) == ["LiveProcess.appex"], "no other extension in PlugIns")
for name in ("SideStoreSupport.framework", "SideStoreApp.framework"):
    need(not os.path.exists(f"{app}/Frameworks/{name}"), f"no {name}")
sys.exit(1 if bad else 0)
