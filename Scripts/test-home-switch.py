#!/usr/bin/env python3
"""Run the actual Berry election loop on an isolated 52x16 Mac preview."""
import contextlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import urllib.request

root = Path(__file__).resolve().parent.parent
src = root / ".awtrix/mac-v1.3.0"
exe = src / ".pio/mac/awtrix-script-runner"
if not exe.exists():
    raise SystemExit("Build the Mac preview first with Scripts/run-smokeos-sim.sh --demo.")
hits = []
up = {"mac": True, "pc": True}
errors = []

class MockHost(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        role = self.server.role
        if (self.path != "/smokeos/state" or self.headers.get("X-SmokeOS-Mode") != "demo" or
                self.headers.get("Authorization") != "Bearer test-" + role):
            errors.append(role)
        hits.append(role)
        payload = json.dumps(dict(host=role, state="idle", ready=up[role], live=False,
                                  seq=1, text="", turn="", unread=0, notice="")).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length",str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_POST(self):
        errors.append("unexpected post")
        self.send_error(403)

def wait(predicate):
    for _ in range(180):
        if predicate():
            return
        time.sleep(.1)
    raise AssertionError(("preview timeout",hits[-10:],errors[:1]))

with tempfile.TemporaryDirectory() as tmp, contextlib.ExitStack() as stack:
    # Generate through the real uploader with a substitute curl that only captures stdin.
    command = 'curl() { cat; }; source Scripts/upload-smokeos.sh http://192.168.2.3 192.168.2.4 test 192.168.2.5'
    script = subprocess.check_output(["bash","-c",command,"Scripts/upload-smokeos.sh"],cwd=root,text=True)
    for role,ip,key in [("mac","192.168.2.4","clock"),("pc","192.168.2.5","pc")]:
        assert f"hosts={ip}" in script and f"http://{ip}:8767/" in script
        server = stack.enter_context(HTTPServer(("127.0.0.1",0),MockHost))
        server.role = role
        threading.Thread(target=server.serve_forever,daemon=True).start()
        stack.callback(server.shutdown)
        script = script.replace(ip+":8767",f"127.0.0.1:{server.server_port}")
        # The preview lacks the clock's secret module.
        script = script.replace("{secret:"+key+"}", "test-"+role)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1",0))
        port = sock.getsockname()[1]
    url = f"http://127.0.0.1:{port}/api/v1/"
    def request(path, method="GET", body=None, mime="application/json"):
        req = urllib.request.Request(url+path,method=method,data=body,headers={"Content-Type":mime})
        with urllib.request.urlopen(req,timeout=2) as res:
            return res.read()
    def running():
        try:
            return json.loads(request("display/screen"))["width"]==52
        except OSError:
            return False
    proc = stack.enter_context(subprocess.Popen([exe,"--data",tmp,"--port",str(port),"--width","52","--height","16",
        "--webui",src/"webui/index.html","--clock","preview","--key-file","/dev/null","--clock-url","http://127.0.0.1"],
        stdout=subprocess.DEVNULL))
    stack.callback(proc.terminate)
    wait(running)
    request("settings","PATCH",b'{"autoTransition":false}')
    request("apps/script/smokeOS","PUT",script.encode(),"text/plain")
    request("apps/active","PUT",b'{"name":"smokeOS","fast":true}')
    def healthy():
        app=next(item for item in json.loads(request("apps")) if item["name"]=="smokeOS")
        assert not app.get("error"),app.get("error")
    healthy()
    wait(lambda: len(hits)>=2)
    assert set(hits)=={"mac"}
    up["mac"]=False
    wait(lambda: hits.count("pc")>=2)
    up["mac"]=True
    before=len(hits)
    wait(lambda: len(hits)>=before+2)
    assert set(hits[before:])=={"pc"}
    up["pc"]=False
    wait(lambda: hits[-2:]==["mac","mac"])
    healthy()
    assert not errors, errors[:2]
    print("52x16 Berry passed: Mac first, PC takeover, stable PC, Mac recovery, no audio posts.")
