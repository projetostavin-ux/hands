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
SYMBOL_CODES = {
    'ACTIVITY_SERVICE': 's001',
    'Activity': 's002',
    'ActivityInfo': 's003',
    'ActivityManager': 's004',
    'ActivityOptions': 's005',
    'AtomicBoolean': 's006',
    'Bundle': 's007',
    'CENTER': 's008',
    'Color': 's009',
    'ComponentName': 's010',
    'Context': 's011',
    'DEFAULT_DISPLAY': 's012',
    'DISPLAY_SERVICE': 's013',
    'Display': 's014',
    'DisplayManager': 's015',
    'FLAG_ACTIVITY_NEW_TASK': 's016',
    'GatePresentation': 's017',
    'Gravity': 's018',
    'IdentityHashMap': 's019',
    'ImageReader': 's020',
    'Instrumentation': 's021',
    'Integer': 's022',
    'Intent': 's023',
    'L': 's024',
    'LayoutParams': 's025',
    'MATCH_PARENT': 's026',
    'Map': 's027',
    'NameNotFoundException': 's028',
    'Override': 's029',
    'PERMISSION_GRANTED': 's030',
    'POLL_MS': 's031',
    'PackageManager': 's032',
    'PixelFormat': 's033',
    'Presentation': 's034',
    'ProbeActivity': 's035',
    'ProbeInstrumentation': 's036',
    'Process': 's037',
    'RECORDS': 's038',
    'RESULT_OK': 's039',
    'RGBA_8888': 's040',
    'Rec': 's041',
    'Runnable': 's042',
    'RuntimeException': 's043',
    'SecurityException': 's044',
    'Snap': 's045',
    'String': 's046',
    'StringBuilder': 's047',
    'SystemClock': 's048',
    'Telemetry': 's049',
    'TextView': 's050',
    'VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY': 's051',
    'VIRTUAL_DISPLAY_FLAG_PRESENTATION': 's052',
    'VISIBLE': 's053',
    'View': 's054',
    'VirtualDisplay': 's055',
    'WAIT_MS': 's056',
    'WHITE': 's057',
    'WindowManager': 's058',
    'a': 's059',
    'add': 's060',
    'addFlags': 's061',
    'after': 's062',
    'am': 's063',
    'android': 's064',
    'app': 's065',
    'append': 's066',
    'args': 's067',
    'atomic': 's068',
    'await': 's069',
    'awaitPresentation': 's070',
    'b': 's071',
    'before': 's072',
    'best': 's073',
    'c': 's074',
    'checkSelfPermission': 's075',
    'checkpoint': 's076',
    'close': 's077',
    'concurrent': 's078',
    'contains': 's079',
    'content': 's080',
    'context': 's081',
    'createVirtualDisplay': 's082',
    'created': 's083',
    'd': 's084',
    'denied': 's085',
    'dismiss': 's086',
    'display': 's087',
    'displayFlags': 's088',
    'displayId': 's089',
    'dm': 's090',
    'embedded': 's091',
    'empty': 's092',
    'end': 's093',
    'equals': 's094',
    'error': 's095',
    'event': 's096',
    'events': 's097',
    'f': 's098',
    'feature': 's099',
    'finish': 's100',
    'flags': 's101',
    'focus': 's102',
    'focusAfter': 's103',
    'focusBefore': 's104',
    'get': 's105',
    'getActivityInfo': 's106',
    'getApplicationInfo': 's107',
    'getContext': 's108',
    'getDecorView': 's109',
    'getDisplayId': 's110',
    'getFlags': 's111',
    'getIntent': 's112',
    'getPackageManager': 's113',
    'getStringExtra': 's114',
    'getSurface': 's115',
    'getSystemService': 's116',
    'getTargetContext': 's117',
    'getVisibility': 's118',
    'getWindow': 's119',
    'graphics': 's120',
    'hardware': 's121',
    'hasFocus': 's122',
    'hasSystemFeature': 's123',
    'holder': 's124',
    'id': 's125',
    'ignored': 's126',
    'indexOf': 's127',
    'info': 's128',
    'isShowing': 's129',
    'java': 's130',
    'latest': 's131',
    'launch': 's132',
    'length': 's133',
    'manifest_allow_embedded': 's134',
    'marker': 's135',
    'media': 's136',
    'ms': 's137',
    'myUid': 's138',
    'newInstance': 's139',
    'nextId': 's140',
    'observed': 's141',
    'observedDisplayFlags': 's142',
    'onCreate': 's143',
    'onDestroy': 's144',
    'onPause': 's145',
    'onResume': 's146',
    'onStart': 's147',
    'onWindowFocusChanged': 's148',
    'options': 's149',
    'org': 's150',
    'os': 's151',
    'own': 's152',
    'p': 's153',
    'permission': 's154',
    'pm': 's155',
    'post': 's156',
    'preflight': 's157',
    'preflightAfter': 's158',
    'preflightBefore': 's159',
    'presentation': 's160',
    'presentationShown': 's161',
    'primary': 's162',
    'primaryFocusAfter': 's163',
    'primaryFocusBefore': 's164',
    'priv': 's165',
    'privateDisplay': 's166',
    'projetostavin': 's167',
    'put': 's168',
    'putExtra': 's169',
    'putString': 's170',
    'r': 's171',
    'reader': 's172',
    'record': 's173',
    'rejected': 's174',
    'release': 's175',
    'report': 's176',
    'result': 's177',
    'rgb': 's178',
    'role': 's179',
    'run': 's180',
    'runOnMainSync': 's181',
    'runProbe': 's182',
    'runtimeFacts': 's183',
    's': 's184',
    'secondary': 's185',
    'secondaryDisplay': 's186',
    'sendStatus': 's187',
    'sentinel': 's188',
    'set': 's189',
    'setBackgroundColor': 's190',
    'setContentView': 's191',
    'setGravity': 's192',
    'setLayoutParams': 's193',
    'setText': 's194',
    'setTextColor': 's195',
    'setTextSize': 's196',
    'show': 's197',
    'shown': 's198',
    'sleep': 's199',
    'stage': 's200',
    'start': 's201',
    'startActivity': 's202',
    'startActivitySync': 's203',
    'state': 's204',
    'targetDisplay': 's205',
    'task': 's206',
    'toBundle': 's207',
    'toString': 's208',
    'uid': 's209',
    'uidMatch': 's210',
    'uptimeMillis': 's211',
    'util': 's212',
    'values': 's213',
    'vd': 's214',
    'vdprobe': 's215',
    'view': 's216',
    'visible': 's217',
    'widget': 's218',
}
LABELS = frozenset(SYMBOL_LABELS.values()) | frozenset(SYMBOL_CODES.values()) | {"unknown", "no_symbol_line", "unparsed_symbol_line", "more"}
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
            symbol = match.group(1)
            label = SYMBOL_LABELS.get(symbol, SYMBOL_CODES.get(symbol, "unknown"))
            if label not in labels:
                labels.append(label)
    if not labels:
        labels = ["unparsed_symbol_line" if re.search(r"(?m)^\s*symbol:", text) else "no_symbol_line"]
    # Retain seven fixed codes and mark additional errors without raw output.
    if len(labels) > 8:
        labels = labels[:7] + ["more"]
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
