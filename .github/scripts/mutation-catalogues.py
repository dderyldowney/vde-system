#!/usr/bin/env python3
# @forge (Governance Sentinel)
"""
List the mutation catalogues for the CI matrix (issue #983).

Usage: python3 .github/scripts/mutation-catalogues.py [FOLDER]     (FOLDER defaults to tests/mutations)

Prints one line, catalogues=["name","name",...], with the name of every FOLDER/NAME.mut file, sorted. When GITHUB_OUTPUT
names a file (GitHub Actions sets it), the line is appended to that file instead of printed, so a later job can read it with
fromJSON. A folder with no catalogue file is an error: a matrix with no legs would run nothing and look green.
"""
import json
import os
import sys
from pathlib import Path


def catalogue_names(folder):
    return sorted(path.stem for path in Path(folder).glob("*.mut") if path.is_file())


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "tests/mutations"
    names = catalogue_names(folder)
    if not names:
        print("no catalogue (*.mut) found in " + folder, file=sys.stderr)
        return 1
    line = "catalogues=" + json.dumps(names, separators=(",", ":"))
    output_file = os.environ.get("GITHUB_OUTPUT")
    if output_file:
        with open(output_file, "a") as handle:
            handle.write(line + "\n")
    else:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
