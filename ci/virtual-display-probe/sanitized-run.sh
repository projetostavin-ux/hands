#!/usr/bin/env bash
# Captures child output privately and emits only fixed labels/validated facts.
set +e
ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
TMP="${RUNNER_TEMP:-/tmp}"
CAPTURE="$TMP/vdprobe-private-output"
STATE="$TMP/vdprobe-sanitized-state"
REPORT="$TMP/vdprobe-sanitized-report"
rm -f "$STATE" "$REPORT"
bash "$ROOT/ci/virtual-display-probe/compile-and-run.sh" >"$CAPTURE" 2>&1
rc=$?
python3 - "$CAPTURE" "$STATE" "$REPORT" "$rc" <<'PY'
from pathlib import Path
import re, sys
text = Path(sys.argv[1]).read_text(errors='replace')
state, report, rc = Path(sys.argv[2]), Path(sys.argv[3]), min(255, max(0, int(sys.argv[4])))
stage, reason, detail = 'probe', 'unclassified_script_failure', 'none'
if rc == 0:
    stage, reason = 'probe', 'completed'
elif 'RESULT stage=source_prepare rc=2 reason=source_transform_mismatch' in text:
    stage, reason = 'source_prepare', 'source_transform_mismatch'
else:
    m = re.search(r'RESULT stage=javac rc=(\d+) class=(javac_(?:symbol|missing_type|type_mismatch|syntax|other)) errors=(\d+)', text)
    if m:
        stage, reason, detail = 'javac', 'compile_failure', m.group(2)
        rc = min(255, int(m.group(1)))
    else:
        m = re.search(r'RESULT instrumentation_diag=(timeout|main_thread_exception|class_not_found|instrumentation_failure|permission_denial|process_crash|no_output|unclassified_failure) rc=(\d+)', text)
        if m:
            stage, reason, detail = 'instrumentation', 'probe_failure', m.group(1)
            rc = min(255, int(m.group(2)))
        elif 'RESULT probe=failed_closed malformed_runtime_facts' in text:
            stage, reason = 'report', 'malformed_runtime_facts'
        elif 'RESULT probe=failed_closed malformed_instrumentation_report' in text:
            stage, reason = 'report', 'malformed_instrumentation_report'
        elif 'RESULT probe=failed_closed' in text:
            stage, reason = 'report', 'probe_failed_closed'
        elif 'RESULT stage=environment rc=2 reason=android_sdk_api31_missing' in text:
            stage, reason = 'environment', 'android_sdk_api31_missing'
        else:
            m = re.search(r'::error title=Probe phase::stage=(environment|javac|jar_d8|apk_signing|instrumentation) code=(\d+)', text)
            if m:
                stage, reason = m.group(1), 'tool_failure'
                rc = min(255, int(m.group(2)))
if rc == 0:
    facts = re.search(r'^RESULT (feature_secondary=(?:yes|no|unknown) permission_activity_embedding=(?:granted|denied|unknown) manifest_allow_embedded=(?:yes|no|unknown) process_uid_matches_app=(?:yes|no|unknown) display_flags=-?\d+)$', text, re.M)
    probe = re.search(r'^RESULT (created=(?:yes|no) private=(?:yes|no) display_id=-?\d+ presentation_shown=(?:yes|no) preflight_before=(?:allowed|denied|error|not_run) preflight_after=(?:allowed|denied|error|not_run) launch=(?:not_attempted|preflight_denied_abort|start_returned|secondary_lifecycle_verified|lifecycle_or_display_mismatch|security_denied|runtime_rejected) primary_events=[\w,+.-]+ primary_focus_before=(?:yes|no|unknown) primary_focus_after=(?:yes|no|unknown) secondary_events=[\w,+.-]+ secondary_display=-?\d+ secondary_task=-?\d+ error=[a-z_]+ scope=synthetic_own_activity_no_input_no_privileged_api)$', text, re.M)
    proof = re.search(r'^RESULT (proof=(?:presentation_window_does_not_authorize_activity_start|own_activity_lifecycle_on_secondary_verified))$', text, re.M)
    if not facts or not probe or not proof:
        stage, reason, detail, rc = 'report', 'validated_report_missing', 'none', 1
    else:
        report.write_text('\n'.join((facts.group(1), probe.group(1), proof.group(1)))+'\n')
state.write_text('stage=%s rc=%d reason=%s detail=%s\n' % (stage, rc, reason, detail))
print('RESULT stage=%s rc=%d reason=%s detail=%s' % (stage, rc, reason, detail))
PY
exit 0
