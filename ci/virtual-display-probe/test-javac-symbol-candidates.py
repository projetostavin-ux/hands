"""Synthetic fixed-alias and no-leak checks; no Android device needed."""
from pathlib import Path
import re
import runpy
import unittest

HERE = Path(__file__).resolve().parent
DIAGNOSTIC = runpy.run_path(str(HERE / "javac-symbol-diagnostic.py"))
IDENTIFIER = re.compile(r"(?<![\w$])[A-Za-z_$][A-Za-z0-9_$]*(?![\w$])")


class JavacSymbolCandidateTests(unittest.TestCase):
    def test_probe_and_transform_identifiers_are_allowlisted(self):
        known = set(DIAGNOSTIC["SYMBOL_LABELS"]) | set(DIAGNOSTIC["SYMBOL_CODES"])
        candidates = set()
        for source in ("ProbeInstrumentation.java", "ProbeActivity.java"):
            candidates.update(IDENTIFIER.findall((HERE / source).read_text(encoding="utf-8")))
        transform = ('embedded="yes"; if(r.events.indexOf(event)<0){'
                     'if(r.events.length()>0)r.events.append((char)44);r.events.append(event);}')
        candidates.update(IDENTIFIER.findall(transform))
        self.assertFalse(candidates - known, sorted(candidates - known))

    def test_fixture_emits_only_fixed_aliases_or_unknown(self):
        fixture = HERE / "fixtures" / "javac-symbol-candidates.txt"
        detail = DIAGNOSTIC["classify_text"](fixture.read_text(encoding="utf-8"))
        codes = DIAGNOSTIC["SYMBOL_CODES"]
        self.assertEqual(detail, "javac_symbol_" + codes["display_create_null"] +
                         "_and_" + codes["hasSystemFeature"] + "_and_unknown")
        self.assertTrue(DIAGNOSTIC["valid_detail"](detail))
        for raw in ("FIXTURE_PATH_SENTINEL", "FIXTURE_UNKNOWN_6a21",
                    "display_create_null", "hasSystemFeature", ":417"):
            self.assertNotIn(raw, detail)


if __name__ == "__main__":
    unittest.main()
