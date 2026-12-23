#!/usr/bin/env python3
"""Map javac symbol diagnostics to fixed, source-reviewed public labels only."""
from pathlib import Path
import re
import sys

# Names occur in the synthetic probe Java sources. Values are fixed, safe labels;
# never interpolate a javac token into published output.
SYMBOL_LABELS = {
    "isActivityStartAllowedOnDisplay": "activity_start_allowed_on_display",
    "setLaunchDisplayId": "launch_display_id",
    "FLAG_ALLOW_EMBEDDED": "allow_embedded_flag",
    "FEATURE_ACTIVITIES_ON_SECONDARY_DISPLAYS": "secondary_display_feature",
    "FLAG_PRIVATE": "private_display_flag",
    "makeBasic": "activity_options_make_basic",
    "getDisplay": "display_accessor",
    "isAttachedToWindow": "view_attached_to_window",
    "getTaskId": "activity_task_id",
}
LABELS = frozenset(SYMBOL_LABELS.values()) | {"unknown"}
DETAIL_PREFIX = "javac_symbol_"
SYMBOL_LINE = re.compile(
    r"^\s*symbol:\s*(?:class|interface|enum|variable|method)\s+"
    r"([A-Za-z_$][A-Za-z0-9_$]*)(?:\s*\([^\n]*\))?\s*$"
)


def classify_text(text):
    """Return a safe detail token, one fixed label per distinct extracted symbol."""
    labels = []
    for line in text.splitlines():
        match = SYMBOL_LINE.fullmatch(line)
        if match:
            label = SYMBOL_LABELS.get(match.group(1), "unknown")
            if label not in labels:
                labels.append(label)
    if not labels:
        labels = ["unknown"]
    # Bound the published value. If diagnostics are unexpectedly numerous,
    # fail closed to the generic label rather than truncate/omit entries.
    if len(labels) > 8:
        labels = ["unknown"]
    return DETAIL_PREFIX + "_and_".join(labels)


def valid_detail(detail):
    """Validate a status token without accepting arbitrary text from the log."""
    if detail == "javac_symbol":  # compatibility with older fixed status records
        return True
    if not detail.startswith(DETAIL_PREFIX):
        return False
    labels = detail[len(DETAIL_PREFIX):].split("_and_")
    return (1 <= len(labels) <= 8 and all(label in LABELS for label in labels)
            and len(labels) == len(set(labels)))


def main():
    if len(sys.argv) != 2:
        print("javac_symbol_unknown")
        return 0
    try:
        text = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
        print(classify_text(text))
    except Exception:
        print("javac_symbol_unknown")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
