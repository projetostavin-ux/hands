"""Standard-library reference-model tests for the policy in DisplayGate.kt.

The environment has no Kotlin compiler, so these tests exercise an executable
Python mirror of the Kotlin policy; they do not claim to compile/run the Kotlin.
"""
from dataclasses import dataclass
import unittest

TYPE_VIRTUAL = 5
STATE_ON = 2

@dataclass(frozen=True)
class Record:
    display_id: int
    type: int = TYPE_VIRTUAL
    unique_id: str | None = "virtual:desk"
    width: int = 1920
    height: int = 1080
    state: int = STATE_ON

@dataclass(frozen=True)
class Choice:
    unique_id: str | None
    width: int
    height: int

@dataclass(frozen=True)
class Target:
    display_id: int
    type: int
    unique_id: str
    width: int
    height: int

def inventory_problem(records):
    if len({r.display_id for r in records}) != len(records):
        return "duplicate display id"
    ids = [r.unique_id for r in records if r.unique_id and r.unique_id.strip()]
    if len(set(ids)) != len(ids):
        return "duplicate uniqueId"
    return None

def record_problem(r):
    if r.display_id <= 0: return "display id must be > 0"
    if r.type != TYPE_VIRTUAL: return "display is not virtual"
    if not r.unique_id or not r.unique_id.strip(): return "display uniqueId missing"
    if r.width <= 0 or r.height <= 0: return "display dimensions invalid"
    if r.state != STATE_ON: return "display is not in ON state"
    return None

def select(records, choice):
    if choice is None: return None
    if not choice.unique_id or not choice.unique_id.strip(): return None
    if choice.width <= 0 or choice.height <= 0: return None
    if inventory_problem(records): return None
    matches = [r for r in records if r.unique_id == choice.unique_id and
               r.width == choice.width and r.height == choice.height]
    if len(matches) != 1 or record_problem(matches[0]): return None
    r = matches[0]
    return Target(r.display_id, r.type, r.unique_id, r.width, r.height)

def validate(target, records):
    if target.display_id <= 0 or target.type != TYPE_VIRTUAL:
        return False
    if not target.unique_id.strip() or target.width <= 0 or target.height <= 0:
        return False
    if inventory_problem(records): return False
    matches = [r for r in records if r.display_id == target.display_id]
    if len(matches) != 1: return False
    r = matches[0]
    if record_problem(r): return False
    return (r.type == target.type and r.unique_id == target.unique_id and
            r.width == target.width and r.height == target.height)

class DisplayGateTests(unittest.TestCase):
    def setUp(self):
        self.r = Record(7)
        self.choice = Choice("virtual:desk", 1920, 1080)
        self.target = select([self.r], self.choice)

    def test_explicit_selection_and_stable_revalidation(self):
        self.assertEqual(self.target, Target(7, TYPE_VIRTUAL, "virtual:desk", 1920, 1080))
        self.assertTrue(validate(self.target, [self.r]))

    def test_no_initial_choice_or_default_display(self):
        self.assertIsNone(select([Record(0)], self.choice))
        self.assertIsNone(select([self.r], None))

    def test_reject_invalid_initial_candidates(self):
        invalid = [Record(0), Record(7, type=2), Record(7, unique_id=None),
                   Record(7, unique_id=" "), Record(7, width=0),
                   Record(7, height=-1), Record(7, state=1),
                   Record(7, state=0)]
        for candidate in invalid:
            with self.subTest(candidate=candidate):
                self.assertIsNone(select([candidate], self.choice))

    def test_reject_ambiguous_inventory(self):
        self.assertIsNone(select([self.r, Record(7, unique_id="another")], self.choice))
        self.assertIsNone(select([self.r, Record(8)], self.choice))

    def test_removal_and_power_state_change_fail(self):
        self.assertFalse(validate(self.target, []))
        self.assertFalse(validate(self.target, [Record(7, state=1)]))

    def test_identity_id_type_and_unique_id_divergence_fail(self):
        self.assertFalse(validate(self.target, [Record(8)]))
        self.assertFalse(validate(self.target, [Record(7, type=2)]))
        self.assertFalse(validate(self.target, [Record(7, unique_id="virtual:other")]))
        # Same uniqueId under a new id is not silently adopted.
        self.assertFalse(validate(self.target, [Record(8)]))

    def test_dimension_change_fails_closed_until_explicit_reselection(self):
        resized = Record(7, width=1280, height=720)
        self.assertFalse(validate(self.target, [resized]))
        new_target = select([resized], Choice("virtual:desk", 1280, 720))
        self.assertTrue(validate(new_target, [resized]))

if __name__ == "__main__":
    unittest.main(verbosity=2)
