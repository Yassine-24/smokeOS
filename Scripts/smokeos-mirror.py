#!/usr/bin/env python3
"""Forward only the user's display snapshot from the Unix socket into the simulator."""
import json
import subprocess
import sys
import time
from http.client import HTTPConnection, HTTPException

cli, port = sys.argv[1:]
connection = HTTPConnection("127.0.0.1", int(port), timeout=2)
previous = None
while True:
    try:
        output = subprocess.check_output([cli, "panel"], timeout=3, stderr=subprocess.DEVNULL)
        panel = json.loads(output)
        if "seq" not in panel:
            raise ValueError()
    except (OSError, subprocess.SubprocessError, ValueError):
        panel = dict(state="error", text="OPEN SMOKEOS", seq=-2, unread=0, notice="")
    if panel != previous:
        try:
            connection.request("POST", "/smokeos/state", json.dumps(panel), {"Content-Type": "application/json"})
            with connection.getresponse() as response:
                response.read()
                if response.status == 200:
                    previous = panel
        except (OSError, HTTPException):
            connection.close()
    time.sleep(0.5)
