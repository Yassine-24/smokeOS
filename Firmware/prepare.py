#!/usr/bin/env python3
"""Prepare a separate, pinned AWTRIX source checkout. Never flash a clock."""
import os
from pathlib import Path
import shutil
import subprocess

base = Path(__file__).resolve().parent
repo = base.parent
pin = "8137cee22bc133e7edc7fa6702be0d9349aa395b"
source = repo / ".awtrix/mac-v1.3.0"
out = repo / ".awtrix/smokeos-tc002"

def git(*args, cwd=out, **kw):
    return subprocess.check_output(["git", *args], cwd=cwd, text=True, **kw).strip()

out.parent.mkdir(exist_ok=True)
if not out.exists():
    src = str(source) if (source / ".git").exists() else "https://github.com/Blueforcer/awtrix-ng.git"
    git("clone", "--branch", "v1.3.0", "--single-branch", src, str(out), cwd=repo)
if git("status", "--porcelain") or git("rev-parse","v1.3.0^{commit}") != pin:
    raise SystemExit("Source changed. Preserve your edits and use a clean v1.3.0 checkout.")
if git("rev-parse","HEAD") != pin:
    if git("log","-1","--format=%s") != "smokeOS private clock link" or git("rev-parse","HEAD^") != pin:
        raise SystemExit("Unexpected source revision.")
    git("checkout","--detach",pin)
src = out / "src/platform/tc002"
voice = src / "voice"
def edit(path, old, new):
    text = path.read_text()
    if text.count(old) != 1:
        raise SystemExit("Unexpected source in " + str(path))
    path.write_text(text.replace(old, new))

for name in ("SmokeLink.h", "VoiceLink.inc"):
    shutil.copyfile(base/name,voice/name)
h = voice/"VoiceScripting.h"
c = voice/"VoiceScripting.cpp"
edit(h,'#include <deque>', '#include <deque>\n#include "SmokeLink.h"')
edit(h,'  Services services_;','  static int nSmoke(bvm* vm);\n  std::unique_ptr<smokeos::Link> smoke_;\n  Services services_;')
edit(c,'#include <algorithm>', '#include <algorithm>\n#include <fstream>')
edit(c,'m.record = def', 'm.smoke = def (op, arg) return _voice_smoke(op, arg) end\nm.record = def')
edit(c,'  host.defineNative("_voice_record"', '  host.defineNative("_voice_smoke", &VoiceScripting::nSmoke, this);\n  host.defineNative("_voice_record"')
edit(c,'  clips_.forget(app);','  if (app == "smokeOS") smoke_.reset();\n  clips_.forget(app);')
edit(c,'int VoiceScripting::nRecord(bvm* vm) {','#include "VoiceLink.inc"\n\nint VoiceScripting::nRecord(bvm* vm) {')
# Opt in only at boot, before profile selection. Keep USB ADB policy, stop
# stock networking and load both aic8800 drivers even without an association.
wifi = src/"daemon/wifi/WifiService.cpp"
edit(wifi.with_suffix(".h"),"  Step step_ = Step::Idle;", "  bool smokeOffline_ = false;\n  Step step_ = Step::Idle;")
edit(wifi,"  storeStatus_ = store_.load(profile_);",'''  smokeOffline_ = ::access((options_.stateDir + "/smokeOS-offline").c_str(), F_OK) == 0;
  if (smokeOffline_) {
    publish();
    enterStage(Stage::Adb);
    return true;
  }
  storeStatus_ = store_.load(profile_);''')
for method, action in [
    ("beginSupplicant()", "setStep(Step::Unconfigured); setLink(WifiLink::Disconnected); return;"),
    ("openSetupAccessPoint()", "return;"), ("beginAccessPoint()", "return;"),
    ("setCredentials(const tc002::WifiCredentials& credentials)", "return false;"),
    ("scan(ScanDone done)", "if (done) done({}); return;")]:
    find = "WifiService::" + method + " {"
    edit(wifi,find,find+"\n  if (smokeOffline_) { "+action+" }")
edit(out/"cmake/Tc002Voice.cmake", "PUBLIC tc002_voice_capture awtrix_script_extensions",
     "PUBLIC OpenSSL::Crypto tc002_voice_capture awtrix_script_extensions")
test = out/"tests/tc002/daemon/wifi/test_wifi_service.cpp"
edit(test, "void testReleaseDriver() {", '''void testSmokeOffline() {
  const std::string root = makeRoot("smoke-offline");
  storeProfile(root, "Home");
  const std::string flag = root + "/state/network/smokeOS-offline";
  std::ofstream(flag).close();
  {
    Harness h(root);
    check(h.service->start(h.now), "offline start");
    h.run(3000);
    h.service->openSetupAccessPoint();
    h.run(3000);
    check(h.system->modules.size() == 2, "Bluetooth still has its radio drivers");
    check(h.system->supplicants.empty(), "no network association or setup hotspot");
    check(h.network().link == WifiLink::Disconnected, "offline state");
  }
  unlink(flag.c_str());
  removeTree(root);
}

void testReleaseDriver() {''')
edit(test,"  testReleaseDriver();","  testSmokeOffline();\n  testReleaseDriver();")
# The upstream bundle builder exports a commit. Commit only the overlay files in this private clone.
git("add", "src/platform/tc002/voice", "src/platform/tc002/daemon/wifi", "cmake/Tc002Voice.cmake", str(test))
env = dict(os.environ, GIT_AUTHOR_DATE="2026-12-30T00:00:00Z", GIT_COMMITTER_DATE="2026-12-30T00:00:00Z")
git("-c","user.name=smokeOS", "-c","user.email=local@smokeos.invalid","commit","--no-gpg-sign","-m","smokeOS private clock link",env=env)
print(out,git("rev-parse","HEAD"))
