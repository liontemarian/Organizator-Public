"""Atinge pe emulator elementul care conține un text (după arborele de accesibilitate).

Folosire: python3 ci/tap.py "Get started" ["Începe" ...]   (primul găsit)
"""
import re
import subprocess
import sys
import xml.etree.ElementTree as ET


def dump():
    subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"],
                   capture_output=True, timeout=60)
    out = subprocess.run(["adb", "shell", "cat", "/sdcard/ui.xml"],
                         capture_output=True, timeout=60, text=True).stdout
    return ET.fromstring(out[out.index("<"):]) if "<" in out else None


def main():
    root = dump()
    if root is None:
        print("tap: nu am putut citi ecranul")
        return
    nodes = list(root.iter("node"))
    labels = [(n.get("text", "") + " " + n.get("content-desc", "")).strip() for n in nodes]
    print(f"tap: {len(nodes)} elemente pe ecran: {[l for l in labels if l][:25]}")
    wanted = [w.lower() for w in sys.argv[1:]]
    for w in wanted:
        for n in root.iter("node"):
            label = (n.get("text", "") + " " + n.get("content-desc", "")).lower()
            if w in label:
                m = re.findall(r"\d+", n.get("bounds", ""))
                if len(m) == 4:
                    x = (int(m[0]) + int(m[2])) // 2
                    y = (int(m[1]) + int(m[3])) // 2
                    subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)], timeout=30)
                    print(f"tap: '{w}' la {x},{y}")
                    return
    print(f"tap: n-am găsit {wanted}")


main()
