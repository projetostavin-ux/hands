#!/usr/bin/env bash
# Run privately; publish only allowlisted phase labels and validated report facts.
set -u
ROOT="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/../.." && pwd)}"
TMP="${RUNNER_TEMP:-/tmp}"
CAPTURE="$TMP/vdprobe-private-output"
STATUS="$TMP/vdprobe-phase-status"
STATE="$TMP/vdprobe-sanitized-state"
REPORT="$TMP/vdprobe-sanitized-report"
rm -f "$STATUS" "$STATE" "$REPORT" "$CAPTURE"
export VDPROBE_STATUS_FILE="$STATUS"
bash "$ROOT/ci/virtual-display-probe/compile-and-run.sh" >"$CAPTURE" 2>&1
rc=$?
python3 - "$CAPTURE" "$STATUS" "$STATE" "$REPORT" "$rc" "$ROOT/ci/virtual-display-probe/javac-symbol-diagnostic.py" <<'PY'
from pathlib import Path
import importlib.util
import re
import sys

capture, status_path, state_path, report_path = map(Path, sys.argv[1:5])
symbol_module = None
try:
    spec = importlib.util.spec_from_file_location('vdprobe_javac_symbols', sys.argv[6])
    symbol_module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(symbol_module)
except Exception:
    symbol_module = None

def valid_detail(stage_name, reason_name, value):
    if value in details:
        return True
    return (stage_name == 'compilation' and reason_name == 'javac_symbol'
            and symbol_module is not None and symbol_module.valid_detail(value))

try:
    child_rc = max(0, min(255, int(sys.argv[5])))
except Exception:
    child_rc = 1

stages = {'environment','source_prepare','compilation','packaging','signing','installation','instrumentation','report','probe'}
reasons = {'tool_failure','android_sdk_api31_missing','build_tools_missing','source_transform_mismatch','javac_symbol','javac_missing_type','javac_type_mismatch','javac_syntax','javac_other','instrumentation_failure','malformed_runtime_facts','malformed_instrumentation_report','required_marker_missing','primary_focus_not_preserved','secondary_display_mismatch','gate_or_lifecycle_mismatch','validated_report_missing','unclassified_script_failure'}
details = {'none','android_sdk_api31_missing','build_tools_missing','source_transform_mismatch','javac_symbol','javac_missing_type','javac_type_mismatch','javac_syntax','javac_other','timeout','main_thread_exception','class_not_found','instrumentation_failure','permission_denial','process_crash','no_output','unclassified_failure','invalid_display','missing_class','security_exception','illegal_state','other_or_unavailable'}
stage, reason, detail, result_rc = 'probe', 'unclassified_script_failure', 'none', child_rc or 1
try:
    rows = status_path.read_text(encoding='ascii').splitlines()
    if len(rows) == 1:
        match = re.fullmatch(r'stage=([a-z_]+) rc=([0-9]{1,3}) reason=([a-z0-9_]+) detail=([a-z0-9_]+)', rows[0])
        if match:
            s, c, r, d = match.group(1), int(match.group(2)), match.group(3), match.group(4)
            allowed = {
                'environment': {'tool_failure','android_sdk_api31_missing','build_tools_missing'},
                'source_prepare': {'tool_failure','source_transform_mismatch'},
                'compilation': {'tool_failure','javac_symbol','javac_missing_type','javac_type_mismatch','javac_syntax','javac_other'},
                'packaging': {'tool_failure'}, 'signing': {'tool_failure'}, 'installation': {'tool_failure'},
                'instrumentation': {'tool_failure','instrumentation_failure'},
                'report': {'tool_failure','malformed_runtime_facts','malformed_instrumentation_report','required_marker_missing','primary_focus_not_preserved','secondary_display_mismatch','gate_or_lifecycle_mismatch'},
                'probe': {'tool_failure','unclassified_script_failure'},
            }
            if s in stages and r in reasons and r in allowed.get(s, set()) and valid_detail(s, r, d) and 0 < c <= 255 and c == child_rc:
                stage, result_rc, reason, detail = s, c, r, d
            else:
                stage, result_rc, reason, detail = 'report', 1, 'unclassified_script_failure', 'none'
        else:
            stage, result_rc, reason, detail = 'report', 1, 'unclassified_script_failure', 'none'
except Exception:
    pass

facts_re = re.compile(r'RESULT (feature_secondary=(?:yes|no|unknown) permission_activity_embedding=(?:granted|denied|unknown) manifest_allow_embedded=(?:yes|no|unknown) process_uid_matches_app=(?:yes|no|unknown) display_flags=(-1|0|[1-9][0-9]*))')
probe_re = re.compile(
    r'RESULT created=(?P<created>yes|no) private=(?P<private>yes|no) '
    r'display_id=(?P<display_id>-1|0|[1-9][0-9]*) presentation_shown=(?P<presentation_shown>yes|no) '
    r'preflight_before=(?P<preflight_before>allowed|denied|error|not_run) '
    r'preflight_after=(?P<preflight_after>allowed|denied|error|not_run) '
    r'launch=(?P<launch>not_attempted|preflight_denied_abort|start_returned|secondary_lifecycle_verified|lifecycle_or_display_mismatch|security_denied|runtime_rejected) '
    r'primary_events=(?P<primary_events>none|[a-z,]+) '
    r'primary_focus_before=(?P<primary_focus_before>yes|no|unknown) '
    r'primary_focus_after=(?P<primary_focus_after>yes|no|unknown) '
    r'secondary_events=(?P<secondary_events>none|[a-z,]+) '
    r'secondary_display=(?P<secondary_display>-1|0|[1-9][0-9]*) '
    r'secondary_task=(?P<secondary_task>-1|0|[1-9][0-9]*) '
    r'error=(?P<error>none|primary_preflight_denied|display_create_null|not_private_secondary|presentation_not_visible|permission_denied|runtime_rejected|presentation_dismiss_failed|display_release_failed|reader_close_failed) '
    r'scope=synthetic_own_activity_no_input_no_privileged_api'
)
proof_re = re.compile(r'RESULT proof=(presentation_window_does_not_authorize_activity_start|own_activity_lifecycle_on_secondary_verified)')
event_order = ('created', 'started', 'resumed', 'paused', 'destroyed')

def valid_events(value):
    if value == 'none':
        return True
    events = value.split(',')
    return (len(events) == len(set(events))
            and all(event in event_order for event in events)
            and [event for event in event_order if event in events] == events)

def int32(value):
    number = int(value)
    return -(2**31) <= number < 2**31

def valid_report(text):
    # Select candidate records by their fixed leading field, then require exactly one
    # entire, exact-format record. No substring matches or duplicate/conflicting facts.
    lines = text.splitlines()
    fact_lines = [line for line in lines if line.startswith('RESULT feature_secondary=')]
    probe_lines = [line for line in lines if line.startswith('RESULT created=')]
    proof_lines = [line for line in lines if line.startswith('RESULT proof=')]
    if len(fact_lines) != 1 or len(probe_lines) != 1 or len(proof_lines) != 1:
        return None
    fm, pm, qm = facts_re.fullmatch(fact_lines[0]), probe_re.fullmatch(probe_lines[0]), proof_re.fullmatch(proof_lines[0])
    if not (fm and pm and qm):
        return None
    values = pm.groupdict()
    if not valid_events(values['primary_events']) or not valid_events(values['secondary_events']):
        return None
    numeric = ('display_id', 'secondary_display', 'secondary_task')
    if not all(int32(values[key]) for key in numeric):
        return None
    display_id = int(values['display_id'])
    secondary_display = int(values['secondary_display'])
    secondary_task = int(values['secondary_task'])
    proof = qm.group(1)
    facts_display_flags = int(fm.group(1).rsplit('display_flags=', 1)[1])
    if not int32(str(facts_display_flags)):
        return None

    # run-probe.sh requires these markers; ProbeInstrumentation derives private
    # from Display.FLAG_PRIVATE (bit 2), so the independent runtime fact must agree.
    if not (values['created'] == 'yes' and values['private'] == 'yes'
            and display_id > 0 and values['presentation_shown'] == 'yes'
            and values['preflight_before'] == 'allowed' and values['error'] == 'none'
            and 'created' in values['primary_events']
            and facts_display_flags >= 0 and facts_display_flags & (1 << 2)):
        return None

    if proof == 'presentation_window_does_not_authorize_activity_start':
        # This is emitted only for the post-Presentation preflight-denial branch.
        if not (values['preflight_after'] == 'denied'
                and values['launch'] == 'preflight_denied_abort'
                and values['secondary_events'] == 'none'
                and secondary_display == -1 and secondary_task == -1):
            return None
    else:
        # Match run-probe's lifecycle proof gates and cross-field display equality.
        facts_display_flags = int(fm.group(1).rsplit('display_flags=', 1)[1])
        if not (values['preflight_after'] == 'allowed'
                and values['launch'] == 'secondary_lifecycle_verified'
                and values['primary_focus_before'] == 'yes'
                and values['primary_focus_after'] == 'yes'
                and secondary_display == display_id
                and secondary_display > 0 and secondary_task >= 0
                and 'created' in values['secondary_events']
                and facts_display_flags >= 0):
            return None
    return '\n'.join((fact_lines[0][7:], probe_lines[0][7:], proof_lines[0][7:])) + '\n'

if child_rc == 0:
    try:
        text = capture.read_text(encoding='utf-8', errors='replace')
        report = valid_report(text)
        if report is not None:
            report_path.write_text(report, encoding='ascii')
            stage, result_rc, reason, detail = 'probe', 0, 'completed', 'none'
        else:
            stage, result_rc, reason, detail = 'report', 1, 'validated_report_missing', 'none'
    except Exception:
        stage, result_rc, reason, detail = 'report', 1, 'validated_report_missing', 'none'

state_path.write_text(f'stage={stage} rc={result_rc} reason={reason} detail={detail}\n', encoding='ascii')
print(f'RESULT stage={stage} rc={result_rc} reason={reason} detail={detail}')
if stage == 'probe' and result_rc == 0:
    for line in report_path.read_text(encoding='ascii').splitlines():
        print('RESULT '+line)
PY
result=$?
rm -f "$CAPTURE" "$STATUS"
(( result == 0 )) || exit 1
exit 0
