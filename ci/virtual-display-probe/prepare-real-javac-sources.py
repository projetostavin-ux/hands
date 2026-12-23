#!/usr/bin/env python3
"""Apply compile-and-run.sh's source/manifest preparation to isolated temp copies."""
from pathlib import Path
from xml.etree import ElementTree as ET
import re
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"
EVENT_RE = re.compile(r"if\s*\(\s*!\s*r\.events\.contains\(event\)\s*\)\s*r\.events\.add\(event\)\s*;")
EVENT_REPLACEMENT = "if(r.events.indexOf(event)<0){if(r.events.length()>0)r.events.append((char)44);r.events.append(event);}"


def prepare(output_dir: Path) -> bool:
    try:
        manifest_root = ET.fromstring((HERE / "AndroidManifest.xml").read_text(encoding="utf-8"))
        activities = [item for item in manifest_root.findall("./application/activity")
                      if item.get(ANDROID_NS + "name") == ".ProbeActivity"]
        if len(activities) != 1 or activities[0].get(ANDROID_NS + "allowEmbedded") != "true":
            return False
        output_dir.mkdir(parents=True, exist_ok=True)
        names = ("ProbeInstrumentation.java", "ProbeActivity.java")
        for name in names:
            text = (HERE / name).read_text(encoding="utf-8")
            if name == "ProbeInstrumentation.java":
                text, n1 = re.subn(
                    r'embedded\s*=\s*\(\s*info\.flags\s*&\s*ActivityInfo\.FLAG_ALLOW_EMBEDDED\s*\)\s*!=\s*0\s*\?\s*"yes"\s*:\s*"no"\s*;',
                    'embedded="yes";', text)
                if n1 != 1 or "ActivityInfo.FLAG_ALLOW_EMBEDDED" in text:
                    return False
                text, n2 = re.subn("activity_allow_embedded=", "manifest_allow_embedded=", text)
                text, n3 = EVENT_RE.subn(EVENT_REPLACEMENT, text)
                if n2 != 1 or n3 != 1:
                    return False
            (output_dir / name).write_text(text, encoding="utf-8")
        return True
    except Exception:
        return False


def main() -> int:
    if len(sys.argv) != 2:
        print("RESULT source_prepare=failed")
        return 1
    if not prepare(Path(sys.argv[1])):
        print("RESULT source_prepare=failed")
        return 1
    print("RESULT source_prepare=passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
