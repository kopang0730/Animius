"""Run with paths to the Swift test peer, Rust example, and Kotlin classpath."""
import base64
import os
import subprocess
import sys

swift, rust, kotlin = sys.argv[1:]
code = b"animius1:example.org:" + base64.b64encode(os.urandom(32)) + b"\n"

def peer(cmd, envelope=b""):
    return subprocess.check_output(cmd, input=code + envelope)

mac = peer([swift])
win = peer([rust, "receive"], mac)
android = peer(["java", "-cp", kotlin, "PeerKt"], win)
merged = peer([rust, "merge"], android)
print(peer([swift], merged).decode().strip())
