#!/usr/bin/env python3
"""Run exactly the Standalone integration tests selected by CMake."""

import json
from pathlib import Path
import re
import subprocess
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: run_standalone_integration_tests.py BUILD_DIRECTORY", file=sys.stderr)
        return 2

    build_dir = Path(sys.argv[1])
    manifest = build_dir / "aowis-standalone-integration-tests.txt"
    try:
        names = manifest.read_text(encoding="utf-8").splitlines()
        if (not names or len(set(names)) != len(names)
                or any(not re.fullmatch(r"[a-zA-Z0-9_-]+", name) for name in names)):
            raise ValueError("missing, duplicate or invalid test names")
    except (OSError, ValueError) as exc:
        print(f"ERROR: Cannot read integration test manifest {manifest}: {exc}", file=sys.stderr)
        return 1

    # CMake 3.22 supports -R, but not the newer --tests-from-file option.
    # Anchoring the alternatives avoids accidentally selecting component tests.
    selector = "^(" + "|".join(names) + ")$"
    command = ["ctest", "--test-dir", str(build_dir), "-R", selector]
    try:
        inspected = subprocess.run(
            command + ["--show-only=json-v1"],
            capture_output=True, text=True, check=True,
        )
        tests = json.loads(inspected.stdout)["tests"]
        if not isinstance(tests, list):
            raise ValueError("CTest JSON has no usable tests array")
        registered = [test["name"] for test in tests]
        if len(registered) != len(names) or set(registered) != set(names):
            raise ValueError(
                f"expected {', '.join(names)}; registered {', '.join(registered)}"
            )
        missing = [test["name"] for test in tests if not test.get("command")]
        if missing:
            raise ValueError("unbuilt test executables: " + ", ".join(missing))
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError, TypeError) as exc:
        print(f"ERROR: Standalone test preflight failed: {exc}", file=sys.stderr)
        return 1

    print(f"Standalone integration tests: {len(names)} registered; all executables available.",
          flush=True)
    return subprocess.run(command + ["--output-on-failure", "--no-tests=error"],
                          check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
