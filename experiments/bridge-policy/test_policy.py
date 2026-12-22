import unittest

from policy import BridgePolicy, Denial, MAX_LEASE_SECONDS


class FakeClock:
    def __init__(self):
        self.now = 50.0

    def __call__(self):
        return self.now

    def advance(self, seconds):
        self.now += seconds


class BridgePolicyTests(unittest.TestCase):
    def setUp(self):
        self.clock = FakeClock()
        self.policy = BridgePolicy(frozenset({"br.example.allowed"}), self.clock)

    def grant(self, duration=20):
        self.assertTrue(self.policy.select_secondary_display(2).allowed)
        return self.policy.start_lease(
            "br.example.allowed", 2, duration,
            shizuku_ready=True, target_integrity_ok=True)

    def check(self, package="br.example.allowed", display=2,
              shizuku=True, integrity=True):
        return self.policy.authorize(package, display,
                                     shizuku_ready=shizuku,
                                     target_integrity_ok=integrity)

    def test_off_by_default_and_stop_is_immediate(self):
        self.assertFalse(self.policy.enabled)
        self.assertEqual(self.check().reason, Denial.OFF.value)
        self.assertTrue(self.grant().allowed)
        self.assertTrue(self.policy.enabled)
        self.policy.stop()
        self.assertFalse(self.policy.enabled)
        self.assertEqual(self.check().reason, Denial.OFF.value)

    def test_lease_uses_monotonic_expiry_boundary(self):
        self.assertTrue(self.grant(10).allowed)
        self.clock.advance(9.999)
        self.assertTrue(self.check().allowed)
        self.clock.advance(.001)
        result = self.check()
        self.assertFalse(result.allowed)
        self.assertEqual(result.reason, Denial.LEASE_EXPIRED.value)
        self.assertFalse(self.policy.enabled)
        self.assertEqual(self.check().reason, Denial.OFF.value)

    def test_wall_clock_is_not_part_of_lease_calculation(self):
        self.assertTrue(self.grant(5).allowed)
        # The injected monotonic clock is the only time source used by policy.
        self.clock.advance(5)
        self.assertEqual(self.check().reason, Denial.LEASE_EXPIRED.value)

    def test_package_must_be_explicitly_allowed_even_at_grant(self):
        self.policy.select_secondary_display(2)
        result = self.policy.start_lease("br.example.other", 2, 10,
                                         shizuku_ready=True,
                                         target_integrity_ok=True)
        self.assertEqual(result.reason, Denial.PACKAGE_NOT_ALLOWED.value)
        self.assertFalse(self.policy.enabled)

    def test_package_must_match_lease_for_each_check(self):
        self.assertTrue(self.grant().allowed)
        self.assertEqual(self.check("br.example.other").reason,
                         Denial.PACKAGE_NOT_ALLOWED.value)

    def test_display_must_be_explicitly_selected_and_match(self):
        result = self.policy.start_lease("br.example.allowed", 2, 10,
                                         shizuku_ready=True,
                                         target_integrity_ok=True)
        self.assertEqual(result.reason, Denial.DISPLAY_NOT_SELECTED.value)
        self.assertTrue(self.policy.select_secondary_display(2).allowed)
        self.assertTrue(self.grant().allowed)
        self.assertEqual(self.check(display=3).reason,
                         Denial.DISPLAY_NOT_SELECTED.value)

    def test_primary_display_is_never_selectable_or_authorized(self):
        result = self.policy.select_secondary_display(0)
        self.assertEqual(result.reason, Denial.PRIMARY_DISPLAY.value)
        self.assertEqual(self.policy.start_lease(
            "br.example.allowed", 0, 10, shizuku_ready=True,
            target_integrity_ok=True).reason, Denial.PRIMARY_DISPLAY.value)
        self.assertTrue(self.grant().allowed)
        self.assertEqual(self.check(display=0).reason, Denial.PRIMARY_DISPLAY.value)

    def test_missing_shizuku_denies_grant_and_action(self):
        self.policy.select_secondary_display(2)
        result = self.policy.start_lease("br.example.allowed", 2, 10,
                                         shizuku_ready=False,
                                         target_integrity_ok=True)
        self.assertEqual(result.reason, Denial.SHIZUKU_UNAVAILABLE.value)
        self.assertFalse(self.policy.enabled)
        self.assertTrue(self.grant().allowed)
        self.assertEqual(self.check(shizuku=False).reason,
                         Denial.SHIZUKU_UNAVAILABLE.value)

    def test_missing_target_integrity_denies_grant_and_action(self):
        self.policy.select_secondary_display(2)
        result = self.policy.start_lease("br.example.allowed", 2, 10,
                                         shizuku_ready=True,
                                         target_integrity_ok=False)
        self.assertEqual(result.reason, Denial.TARGET_UNVERIFIED.value)
        self.assertFalse(self.policy.enabled)
        self.assertTrue(self.grant().allowed)
        self.assertEqual(self.check(integrity=False).reason,
                         Denial.TARGET_UNVERIFIED.value)

    def test_stop_revokes_even_before_expiry_and_never_replays(self):
        self.assertTrue(self.grant().allowed)
        self.policy.stop()
        self.clock.advance(100)
        # A later check only denies; there is no queue or automatic re-grant.
        self.assertFalse(self.check().allowed)
        self.assertFalse(self.policy.enabled)

    def test_duration_must_be_positive_finite_range(self):
        self.policy.select_secondary_display(2)
        for duration in (0, -1, MAX_LEASE_SECONDS + 1, True, float("inf"), float("nan")):
            with self.subTest(duration=duration):
                result = self.policy.start_lease(
                    "br.example.allowed", 2, duration,
                    shizuku_ready=True, target_integrity_ok=True)
                self.assertFalse(result.allowed)
                self.assertFalse(self.policy.enabled)

    def test_failed_replacement_revokes_old_lease(self):
        self.assertTrue(self.grant().allowed)
        failed = self.policy.start_lease(
            "br.example.allowed", 2, 10,
            shizuku_ready=False, target_integrity_ok=True)
        self.assertFalse(failed.allowed)
        self.assertFalse(self.policy.enabled)

    def test_empty_allowlist_fails_closed(self):
        empty = BridgePolicy(frozenset(), self.clock)
        empty.select_secondary_display(2)
        result = empty.start_lease("br.example.allowed", 2, 5,
                                   shizuku_ready=True,
                                   target_integrity_ok=True)
        self.assertEqual(result.reason, Denial.PACKAGE_NOT_ALLOWED.value)


if __name__ == "__main__":
    unittest.main(verbosity=2)
