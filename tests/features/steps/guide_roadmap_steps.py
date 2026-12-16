#!/usr/bin/env python3
# @forge (Governance Sentinel)
"""Steps for tests/features/governance/guide-roadmap.feature (#940).

The check is the real tool, bin/vde-guide-roadmap.zsh: a step is judged from the live repository, never from a stored status.
A step the tool reports as "in progress" or "not built yet" skips its scenario with the tool's reason; it never fails the run.
"""
import re
import subprocess

from behave import given, then


@given("the roadmap tool has looked at the repository")
def step_roadmap_looked(context):
    result = subprocess.run(
        ["zsh", "bin/vde-guide-roadmap.zsh"], capture_output=True, text=True, timeout=120, check=False
    )
    assert result.returncode == 0, f"the roadmap tool failed ({result.returncode}): {result.stderr}"
    context.roadmap_report = result.stdout


@then("step {n:d} of the roadmap is done or reported as unfinished")
def step_roadmap_step(context, n):
    pattern = re.compile(rf"^Step {n} (done|in progress|not built yet): (.*)$", re.MULTILINE)
    match = pattern.search(context.roadmap_report)
    assert match, f"the roadmap report has no line for step {n}:\n{context.roadmap_report}"
    if match.group(1) != "done":
        context.scenario.skip(f"{match.group(1)}: {match.group(2)}")
