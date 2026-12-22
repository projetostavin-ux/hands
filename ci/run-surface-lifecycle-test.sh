#!/usr/bin/env bash
set -euo pipefail
SRC=agent-vscreen/app/src/main/java/com/kilon/agentvscreen/core/VScreenDisplay.kt
TEST=agent-vscreen/app/src/test/java/com/kilon/agentvscreen/core/SurfaceLifecycleTest.kt
H=$RUNNER_TEMP/surface-lifecycle-test
mkdir -p $H/src/main/kotlin/com/kilon/agentvscreen/core $H/src/test/kotlin/com/kilon/agentvscreen/core
python3 - $SRC $H/src/main/kotlin/com/kilon/agentvscreen/core/SurfaceLifecycle.kt <<PY
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index("internal class SurfaceLifecycle {")
opening = source.index("{", start)
depth = 0
end = None
for i in range(opening, len(source)):
    if source[i] == "{": depth += 1
    elif source[i] == "}":
        depth -= 1
        if depth == 0:
            end = i + 1
            break
if end is None: raise SystemExit("unclosed SurfaceLifecycle class")
Path(sys.argv[2]).write_text("package com.kilon.agentvscreen.core" + chr(10) * 2 + source[start:end] + chr(10))
PY
cp $TEST $H/src/test/kotlin/com/kilon/agentvscreen/core/
cat > $H/settings.gradle <<EOF
pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }
dependencyResolutionManagement { repositories { mavenCentral() } }
rootProject.name = "surface-lifecycle-isolated-test"
EOF
cat > $H/build.gradle <<EOF
plugins { id "org.jetbrains.kotlin.jvm" version "2.4.20" }
dependencies { testImplementation "junit:junit:4.13.2" }
test { useJUnit(); testLogging { events "passed", "failed", "skipped" } }
EOF
agent-vscreen/gradlew --no-daemon -p $H test
python3 - $H/build/test-results/test <<PY
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
files = list(Path(sys.argv[1]).glob("TEST-*.xml"))
if not files: raise SystemExit("missing JUnit XML results")
suites = [ET.parse(path).getroot() for path in files]
tests = sum(int(suite.attrib.get("tests", 0)) for suite in suites)
failures = sum(int(suite.attrib.get("failures", 0)) for suite in suites)
errors = sum(int(suite.attrib.get("errors", 0)) for suite in suites)
print(f"SurfaceLifecycleTest JUnit summary: tests={tests}, failures={failures}, errors={errors}")
if tests != 3 or failures or errors: raise SystemExit("expected exactly 3 passing SurfaceLifecycleTest methods")
PY
