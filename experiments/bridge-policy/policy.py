"""Original, local-only policy prototype for an Android bridge.

This module only evaluates policy. It does not connect to Android, Shizuku,
network services, or execute actions on a device.
"""
from dataclasses import dataclass
from enum import Enum
import math
from typing import Callable, FrozenSet, Optional


MAX_LEASE_SECONDS = 15 * 60


class Denial(str, Enum):
    OFF = "off_by_default_or_stopped"
    NO_LEASE = "no_active_lease"
    LEASE_EXPIRED = "lease_expired"
    PACKAGE_NOT_ALLOWED = "package_not_explicitly_allowed"
    DISPLAY_NOT_SELECTED = "secondary_display_not_explicitly_selected"
    PRIMARY_DISPLAY = "primary_display_forbidden"
    SHIZUKU_UNAVAILABLE = "shizuku_condition_missing"
    TARGET_UNVERIFIED = "target_integrity_condition_missing"


@dataclass(frozen=True)
class Decision:
    allowed: bool
    reason: str


@dataclass(frozen=True)
class _Lease:
    package: str
    display_id: int
    expires_at: float


class BridgePolicy:
    """In-memory fail-closed policy evaluator; all times use a monotonic clock."""

    def __init__(self, allowed_packages: FrozenSet[str],
                 monotonic: Callable[[], float]):
        # Empty package names are not useful as explicit authorization.
        self._allowed_packages = frozenset(p for p in allowed_packages if p)
        self._monotonic = monotonic
        self._selected_display: Optional[int] = None
        self._lease: Optional[_Lease] = None

    @property
    def enabled(self) -> bool:
        return self._lease is not None and self._monotonic() < self._lease.expires_at

    def select_secondary_display(self, display_id: int) -> Decision:
        if not isinstance(display_id, int) or isinstance(display_id, bool) or display_id <= 0:
            self._selected_display = None
            return Decision(False, Denial.PRIMARY_DISPLAY.value)
        self._selected_display = display_id
        return Decision(True, "secondary_display_selected")

    def start_lease(self, package: str, display_id: int, duration_seconds: float,
                    *, shizuku_ready: bool, target_integrity_ok: bool) -> Decision:
        # Replacing a lease is an explicit fresh grant; failed grants leave us off.
        self.stop()
        if not isinstance(package, str) or package not in self._allowed_packages:
            return Decision(False, Denial.PACKAGE_NOT_ALLOWED.value)
        if (not isinstance(display_id, int) or isinstance(display_id, bool)
                or display_id <= 0):
            return Decision(False, Denial.PRIMARY_DISPLAY.value)
        if self._selected_display is None or display_id != self._selected_display:
            return Decision(False, Denial.DISPLAY_NOT_SELECTED.value)
        if not shizuku_ready:
            return Decision(False, Denial.SHIZUKU_UNAVAILABLE.value)
        if not target_integrity_ok:
            return Decision(False, Denial.TARGET_UNVERIFIED.value)
        if (not isinstance(duration_seconds, (int, float)) or
                isinstance(duration_seconds, bool) or
                not math.isfinite(duration_seconds) or duration_seconds <= 0 or
                duration_seconds > MAX_LEASE_SECONDS):
            return Decision(False, "invalid_lease_duration")
        self._lease = _Lease(package, display_id,
                             self._monotonic() + float(duration_seconds))
        return Decision(True, "lease_granted")

    def authorize(self, package: str, display_id: int, *,
                  shizuku_ready: bool, target_integrity_ok: bool) -> Decision:
        """Evaluate one proposed operation. No operation is executed or queued."""
        lease = self._lease
        if lease is None:
            return Decision(False, Denial.OFF.value if not self.enabled else Denial.NO_LEASE.value)
        now = self._monotonic()
        if now >= lease.expires_at:
            self._lease = None
            return Decision(False, Denial.LEASE_EXPIRED.value)
        if not shizuku_ready:
            return Decision(False, Denial.SHIZUKU_UNAVAILABLE.value)
        if not target_integrity_ok:
            return Decision(False, Denial.TARGET_UNVERIFIED.value)
        if package not in self._allowed_packages or package != lease.package:
            return Decision(False, Denial.PACKAGE_NOT_ALLOWED.value)
        if (not isinstance(display_id, int) or isinstance(display_id, bool)
                or display_id <= 0):
            return Decision(False, Denial.PRIMARY_DISPLAY.value)
        if self._selected_display is None or display_id != self._selected_display or display_id != lease.display_id:
            return Decision(False, Denial.DISPLAY_NOT_SELECTED.value)
        return Decision(True, "allowed_for_this_check_only")

    def stop(self) -> None:
        """Immediately revoke the current lease; no queued work exists to replay."""
        self._lease = None
