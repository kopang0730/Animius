"""Exercise the signed, minified companion on a fresh emulator, without pairing it."""
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

PACKAGE = "com.kopang0730.animius"


def adb(*args):
    return subprocess.check_output(["adb", *args], timeout=20).decode("utf-8")


def find(label):
    for _ in range(5):
        dump = adb("exec-out", "uiautomator", "dump", "/dev/tty")
        if "<hierarchy" in dump and "</hierarchy>" in dump:
            root = ET.fromstring(dump[dump.index("<hierarchy"):dump.index("</hierarchy>") + 12])
            for node in root.iter("node"):
                if node.get("package") == PACKAGE and label in (node.get("text"), node.get("content-desc")):
                    print("PASS", label, flush=True)
                    return node
        time.sleep(1)
    raise RuntimeError("Missing app control " + label)


def tap(label):
    node = find(label)
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
    adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


apk, = Path("signed").glob("Animius-*-android.apk")
adb("install", str(apk))
adb("shell", "am", "start", "-W", "-n", PACKAGE + "/com.lanlinju.animius.MainActivity")
tap("时间表")
tap("history")
find("播放记录")
tap("跨端同步")
find("扫描 Mac 配对码")
find("配对并合并")
tap("关闭")
find("播放记录")
