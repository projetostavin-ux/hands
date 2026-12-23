#!/usr/bin/env python3
"""Synthetic end-to-end tests for phase classification, semantic validation and privacy."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SANITIZER = HERE / 'sanitized-run.sh'
SENTINEL = 'PRIVATE_SENTINEL_9f4d3a'
FACTS = ('feature_secondary=yes permission_activity_embedding=granted '
         'manifest_allow_embedded=yes process_uid_matches_app=yes display_flags=4')
PROBE = ('created=yes private=yes display_id=2 presentation_shown=yes preflight_before=allowed '
         'preflight_after=allowed launch=secondary_lifecycle_verified primary_events=created,started,resumed '
         'primary_focus_before=yes primary_focus_after=yes secondary_events=created,started,resumed '
         'secondary_display=2 secondary_task=7 error=none scope=synthetic_own_activity_no_input_no_privileged_api')
PROOF = 'proof=own_activity_lifecycle_on_secondary_verified'
DENIED_PROBE = PROBE.replace('preflight_after=allowed launch=secondary_lifecycle_verified',
                             'preflight_after=denied launch=preflight_denied_abort')
DENIED_PROBE = DENIED_PROBE.replace('secondary_events=created,started,resumed', 'secondary_events=none')
DENIED_PROBE = DENIED_PROBE.replace('secondary_display=2 secondary_task=7', 'secondary_display=-1 secondary_task=-1')
DENIED_PROOF = 'proof=presentation_window_does_not_authorize_activity_start'

CASES = [
    ('environment', 2, 'android_sdk_api31_missing', 'none'),
    ('source_prepare', 2, 'source_transform_mismatch', 'source_transform_mismatch'),
    ('compilation', 3, 'javac_symbol', 'javac_symbol'),
    ('packaging', 1, 'tool_failure', 'none'),
    ('signing', 1, 'tool_failure', 'none'),
    ('installation', 1, 'tool_failure', 'none'),
    ('instrumentation', 4, 'instrumentation_failure', 'permission_denial'),
    ('report', 5, 'malformed_instrumentation_report', 'none'),
]

class SanitizedRunTests(unittest.TestCase):
    def run_case(self, status, rc, payload=''):
        with tempfile.TemporaryDirectory(prefix='vdprobe-test-') as td:
            root = Path(td) / 'repo'
            ci = root / 'ci' / 'virtual-display-probe'
            ci.mkdir(parents=True)
            (ci / 'sanitized-run.sh').write_bytes(SANITIZER.read_bytes())
            fake = ci / 'compile-and-run.sh'
            fake.write_text(
                '#!/usr/bin/env bash\n'
                'printf \'%s\\n\' "$TEST_STATUS" > "$VDPROBE_STATUS_FILE"\n'
                'printf \'%s\\n\' "$TEST_PAYLOAD"\n'
                'printf \'%s\\n\' "$TEST_SECRET" >&2\n'
                'exit "$TEST_RC"\n', encoding='utf-8')
            fake.chmod(0o755)
            temp = Path(td) / 'runner-temp'
            temp.mkdir()
            env = os.environ.copy()
            env.update(GITHUB_WORKSPACE=str(root), RUNNER_TEMP=str(temp),
                       TEST_STATUS=status, TEST_PAYLOAD=payload, TEST_RC=str(rc), TEST_SECRET=SENTINEL)
            proc = subprocess.run(['bash', str(ci / 'sanitized-run.sh')], env=env,
                                  text=True, capture_output=True, timeout=10)
            state_path = temp / 'vdprobe-sanitized-state'
            state = state_path.read_text() if state_path.exists() else ''
            report_path = temp / 'vdprobe-sanitized-report'
            report = report_path.read_text() if report_path.exists() else ''
            return proc, state, report, temp

    def run_report(self, probe=PROBE, proof=PROOF, facts=FACTS, extras=''):
        payload = '\n'.join(('RESULT '+facts, 'RESULT '+probe, 'RESULT '+proof, extras)).strip()
        return self.run_case('', 0, payload)

    def assert_rejected_without_leak(self, proc, state, report):
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(state, 'stage=report rc=1 reason=validated_report_missing detail=none\n')
        self.assertEqual(report, '')
        self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state+report)

    def test_each_phase_is_fixed_and_private(self):
        for stage, rc, reason, detail in CASES:
            with self.subTest(stage=stage):
                status = f'stage={stage} rc={rc} reason={reason} detail={detail}'
                proc, state, report, temp = self.run_case(status, rc, 'RESULT unrelated='+SENTINEL)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(state, status+'\n')
                self.assertEqual(report, '')
                self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state+report)
                self.assertFalse((temp / 'vdprobe-private-output').exists())
                self.assertFalse((temp / 'vdprobe-phase-status').exists())

    def test_real_wrapper_classifies_missing_sdk_without_android(self):
        with tempfile.TemporaryDirectory(prefix='vdprobe-env-test-') as td:
            temp = Path(td)
            env = os.environ.copy()
            env.update(GITHUB_WORKSPACE=str(HERE.parents[1]), RUNNER_TEMP=str(temp),
                       ANDROID_HOME=str(temp/'missing-sdk'), ANDROID_SDK_ROOT=str(temp/'missing-sdk'))
            proc = subprocess.run(['bash', str(SANITIZER)], env=env, text=True,
                                  capture_output=True, timeout=10)
            state = (temp/'vdprobe-sanitized-state').read_text()
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(state, 'stage=environment rc=2 reason=android_sdk_api31_missing detail=android_sdk_api31_missing\n')
            self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state)

    def test_nonzero_without_valid_phase_fails_closed(self):
        proc, state, report, _ = self.run_case('garbage '+SENTINEL, 19, 'noise '+SENTINEL)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(state, 'stage=report rc=1 reason=unclassified_script_failure detail=none\n')
        self.assertEqual(report, '')
        self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state)

    def test_arbitrary_javac_symbol_detail_fails_closed_without_leak(self):
        status = f'stage=compilation rc=3 reason=javac_symbol detail=javac_symbol_{SENTINEL}'
        proc, state, report, _ = self.run_case(status, 3, 'raw '+SENTINEL)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(state, 'stage=report rc=1 reason=unclassified_script_failure detail=none\n')
        self.assertEqual(report, '')
        self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state+report)

    def test_status_rc_mismatch_fails_closed(self):
        proc, state, report, _ = self.run_case('stage=signing rc=7 reason=tool_failure detail=none', 8)
        self.assertEqual(state, 'stage=report rc=1 reason=unclassified_script_failure detail=none\n')
        self.assertEqual(report, '')
        self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state)

    def test_successful_secondary_lifecycle_report(self):
        proc, state, report, _ = self.run_report(extras='RESULT instrumentation_exit=0')
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(state, 'stage=probe rc=0 reason=completed detail=none\n')
        self.assertEqual(report, '\n'.join((FACTS, PROBE, PROOF))+'\n')
        self.assertIn('RESULT '+FACTS, proc.stdout)
        self.assertIn('RESULT '+PROBE, proc.stdout)
        self.assertIn('RESULT '+PROOF, proc.stdout)
        self.assertNotIn(SENTINEL, proc.stdout+proc.stderr+state+report)

    def test_valid_preflight_denial_proof(self):
        proc, state, report, _ = self.run_report(probe=DENIED_PROBE, proof=DENIED_PROOF)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(state, 'stage=probe rc=0 reason=completed detail=none\n')
        self.assertEqual(report, '\n'.join((FACTS, DENIED_PROBE, DENIED_PROOF))+'\n')

    def test_invalid_success_report_fails_closed(self):
        proc, state, report, _ = self.run_case('', 0, 'RESULT private='+SENTINEL)
        self.assert_rejected_without_leak(proc, state, report)

    def test_unenumerated_event_and_error_tokens_are_rejected_without_leaks(self):
        variants = [
            PROBE.replace('primary_events=created,started,resumed', 'primary_events=created,'+SENTINEL),
            PROBE.replace('error=none', 'error='+SENTINEL),
            PROBE.replace('secondary_events=created,started,resumed', 'secondary_events=created,started,unknown'),
        ]
        for probe in variants:
            with self.subTest(probe=probe):
                proc, state, report, _ = self.run_report(probe=probe)
                self.assert_rejected_without_leak(proc, state, report)

    def test_contradictory_proofs_and_cross_field_facts_are_rejected(self):
        variants = [
            (PROBE.replace('secondary_display=2', 'secondary_display=3'), PROOF, FACTS),
            (PROBE.replace('primary_focus_before=yes', 'primary_focus_before=no'), PROOF, FACTS),
            (PROBE.replace('launch=secondary_lifecycle_verified', 'launch=start_returned'), PROOF, FACTS),
            (PROBE.replace('secondary_events=created,started,resumed', 'secondary_events=none'), PROOF, FACTS),
            (PROBE, PROOF, FACTS.replace('display_flags=4', 'display_flags=0')),
            (DENIED_PROBE.replace('launch=preflight_denied_abort', 'launch=secondary_lifecycle_verified'), DENIED_PROOF, FACTS),
            (DENIED_PROBE.replace('preflight_after=denied', 'preflight_after=allowed'), DENIED_PROOF, FACTS),
            (PROBE.replace('primary_events=created,started,resumed', 'primary_events=resumed'), PROOF, FACTS),
        ]
        for probe, proof, facts in variants:
            with self.subTest(probe=probe, proof=proof, facts=facts):
                proc, state, report, _ = self.run_report(probe=probe, proof=proof, facts=facts)
                self.assert_rejected_without_leak(proc, state, report)

    def test_duplicate_conflicting_records_are_rejected(self):
        payload = '\n'.join(('RESULT '+FACTS, 'RESULT '+PROBE, 'RESULT '+PROBE,
                             'RESULT '+PROOF, 'RESULT '+DENIED_PROOF))
        proc, state, report, _ = self.run_case('', 0, payload)
        self.assert_rejected_without_leak(proc, state, report)

if __name__ == '__main__':
    unittest.main(verbosity=2)
