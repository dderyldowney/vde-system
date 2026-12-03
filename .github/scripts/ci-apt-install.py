#!/usr/bin/env python3
# @forge (Governance Sentinel)
"""
Install apt packages in CI with retries, per-step timeouts, a total time budget and best-effort cleanup (Signet #842).

Usage: python3 .github/scripts/ci-apt-install.py PACKAGE [PACKAGE ...]

Each attempt runs `sudo apt-get update <options>`, then `sudo apt-get install -y <options> <packages>`, where
<options> are the same four -o options on both: Acquire::Retries=3, Acquire::http::Timeout=30,
Acquire::https::Timeout=30, DPkg::Lock::Timeout=60. A step that outlives its timeout has its whole process group
killed and the next attempt starts. A missing or non-executable sudo is a failed attempt ("sudo not found").
After a successful attempt, `sudo apt-get clean` and the removal of /var/lib/apt/lists run as best-effort cleanup:
each command has its own 30 s timeout, a failure there is a warning, never a failure, and cleanup time is NOT counted
against the total budget. Commands are argument lists passed to subprocess directly; no shell is ever used.

Defaults (each is settable by the environment variable named below):
  per update step   60 s   (VDE_CI_APT_UPDATE_TIMEOUT)
  per install step 120 s   (VDE_CI_APT_INSTALL_TIMEOUT)
  total budget     420 s   (VDE_CI_APT_TOTAL_BUDGET)
A step is clipped to the time left in the total budget, and no attempt or step starts once the budget is gone.
The install step in the workflows carries `timeout-minutes: 9` (540 s), which covers the 420 s budget plus the
cleanup after success (bounded by its own 30 s timeout per command, not counted against the budget).

Environment (read and validated before anything runs; a bad value is a usage error, exit 2):
  VDE_CI_APT_ATTEMPTS         attempts per run, default 3 (ASCII digits, integer >= 1)
  VDE_CI_APT_UPDATE_TIMEOUT   seconds per update step, default 60 (number > 0 and <= 3600)
  VDE_CI_APT_INSTALL_TIMEOUT  seconds per install step, default 120 (number > 0 and <= 3600)
  VDE_CI_APT_TOTAL_BUDGET     seconds for the whole run, default 420 (number 1..3600)
  VDE_CI_APT_RETRY_DELAY      seconds waited between attempts, default 5 (number 0..300)

Exit codes:
  0  the packages were installed (a cleanup warning does not change this)
  1  every attempt failed, or the total budget ran out; stderr names the attempts and the last failing step and its
     status (a budget stop says "total budget ... exhausted")
  2  usage error: no packages, a package name outside ^[a-z0-9][a-z0-9+.:-]*$, or a bad environment value.
     Nothing has been run.

KNOWN LIMIT: only the process group of a timed-out step is killed. A descendant that calls setsid leaves that group
and escapes the kill. This is not known to happen with real apt; that is UNVERIFIED for real apt.

Standard library only; python3.10+.
"""

import math
import os
import re
import select
import signal
import subprocess
import sys
import time

APT_OPTIONS = [
    "-o", "Acquire::Retries=3",
    "-o", "Acquire::http::Timeout=30",
    "-o", "Acquire::https::Timeout=30",
    "-o", "DPkg::Lock::Timeout=60",
]
UPDATE_TIMEOUT_DEFAULT = 60.0
INSTALL_TIMEOUT_DEFAULT = 120.0
TOTAL_BUDGET_DEFAULT = 420.0
RETRY_DELAY_DEFAULT = 5.0
CLEANUP_TIMEOUT = 30.0
MAX_STEP_SECONDS = 3600.0
MAX_BUDGET_SECONDS = 3600.0
MAX_RETRY_DELAY_SECONDS = 300.0
# Same language as ^[a-z0-9][a-z0-9+.:-]*$; used with fullmatch so a trailing newline cannot slip through.
NAME_PATTERN = re.compile(r"[a-z0-9][a-z0-9+.:-]*")
# ASCII digits only (re's \d would accept other Unicode digits).
INT_PATTERN = re.compile(r"[0-9]+")
NUMBER_PATTERN = re.compile(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
CLEANUP_STEPS = [
    ("apt-get clean", ["sudo", "apt-get", "clean"]),
    ("lists cleanup", ["sudo", "find", "/var/lib/apt/lists", "-mindepth", "1", "-delete"]),
]


class UsageError(Exception):
    """A bad argument or environment value; the script exits 2 before running anything."""


class SpawnError(Exception):
    """A command could not be started at all (sudo missing or not executable)."""


def log(message):
    print(f"ci-apt-install: {message}", flush=True)


def warn(message):
    print(f"ci-apt-install: {message}", file=sys.stderr, flush=True)


def read_int(name, default, minimum):
    raw = os.environ.get(name, "")
    text = raw.strip()
    if text == "":
        return default
    if not INT_PATTERN.fullmatch(text):
        raise UsageError(f"{name} must be a whole number of ASCII digits, got {raw!r}")
    value = int(text)
    if value < minimum:
        raise UsageError(f"{name} must be at least {minimum}, got {raw!r}")
    return value


def read_number(name, default, low, high, low_exclusive=False):
    raw = os.environ.get(name, "")
    text = raw.strip()
    if text == "":
        return default
    if not NUMBER_PATTERN.fullmatch(text):
        raise UsageError(f"{name} must be a number, got {raw!r}")
    value = float(text)
    if not math.isfinite(value):
        raise UsageError(f"{name} must be a finite number, got {raw!r}")
    too_low = value < low or (low_exclusive and value == low)
    if too_low or value > high:
        lower = f"greater than {low:g}" if low_exclusive else f"at least {low:g}"
        raise UsageError(f"{name} must be {lower} and at most {high:g}, got {raw!r}")
    return value


def remaining(deadline):
    return deadline - time.monotonic()


def kill_group(proc):
    """Kill the process group led by proc (started in its own session), then reap the leader."""
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    proc.wait()


def run_step(argv, timeout):
    """Run argv with a timeout. Returns (status, seconds): status is the exit code, or None if it was killed.
    Raises SpawnError when argv cannot be started (for example sudo is not on PATH)."""
    start = time.monotonic()
    try:
        proc = subprocess.Popen(argv, start_new_session=True)
    except FileNotFoundError:
        raise SpawnError(f"{argv[0]} not found") from None
    except OSError as exc:
        raise SpawnError(f"could not run {argv[0]}: {exc.strerror or exc}") from None
    try:
        status = proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        kill_group(proc)
        return None, time.monotonic() - start
    return status, time.monotonic() - start


def attempt_once(number, total, packages, update_timeout, install_timeout, deadline):
    """Run update, then install. Returns None on success, or a short description of the failing step."""
    steps = [
        ("update", ["sudo", "apt-get", "update", *APT_OPTIONS], update_timeout),
        ("install", ["sudo", "apt-get", "install", "-y", *APT_OPTIONS, *packages], install_timeout),
    ]
    for label, argv, step_timeout in steps:
        prefix = f"attempt {number}/{total}: {label}"
        left = remaining(deadline)
        if left <= 0:
            return f"{label} was not started: total budget exhausted"
        timeout = min(step_timeout, left)
        try:
            status, seconds = run_step(argv, timeout)
        except SpawnError as exc:
            log(f"{prefix} could not start: {exc}")
            return f"{label}: {exc}"
        if status == 0:
            log(f"{prefix} ok in {seconds:.1f}s")
            continue
        if status is None:
            log(f"{prefix} TIMEOUT after {timeout:g}s, killed")
            return f"{label} timed out after {timeout:g}s and was killed"
        log(f"{prefix} FAILED (exit {status}) in {seconds:.1f}s")
        return f"{label} failed (exit {status})"
    return None


def cleanup():
    """Best-effort cleanup after a successful install: a failure is a warning only, and not budgeted."""
    for label, argv in CLEANUP_STEPS:
        try:
            status, _ = run_step(argv, CLEANUP_TIMEOUT)
        except SpawnError as exc:
            warn(f"warning: cleanup '{label}' did not run ({exc}); the install still succeeded")
            continue
        if status == 0:
            continue
        outcome = "timed out and was killed" if status is None else f"exit {status}"
        warn(f"warning: cleanup '{label}' did not finish cleanly ({outcome}); the install still succeeded")


def main(argv):
    packages = argv[1:]
    try:
        attempts = read_int("VDE_CI_APT_ATTEMPTS", 3, 1)
        update_timeout = read_number("VDE_CI_APT_UPDATE_TIMEOUT", UPDATE_TIMEOUT_DEFAULT, 0, MAX_STEP_SECONDS,
                                     low_exclusive=True)
        install_timeout = read_number("VDE_CI_APT_INSTALL_TIMEOUT", INSTALL_TIMEOUT_DEFAULT, 0, MAX_STEP_SECONDS,
                                      low_exclusive=True)
        total_budget = read_number("VDE_CI_APT_TOTAL_BUDGET", TOTAL_BUDGET_DEFAULT, 1, MAX_BUDGET_SECONDS)
        retry_delay = read_number("VDE_CI_APT_RETRY_DELAY", RETRY_DELAY_DEFAULT, 0, MAX_RETRY_DELAY_SECONDS)
    except UsageError as exc:
        warn(f"usage error: {exc}")
        return 2
    if not packages:
        warn("usage error: give at least one package name")
        return 2
    bad = [name for name in packages if not NAME_PATTERN.fullmatch(name)]
    if bad:
        warn(f"usage error: package name(s) not allowed: {bad!r}")
        return 2

    deadline = time.monotonic() + total_budget
    last_failure = ""
    for number in range(1, attempts + 1):
        if remaining(deadline) <= 0:
            break
        last_failure = attempt_once(number, attempts, packages, update_timeout, install_timeout, deadline) or ""
        if not last_failure:
            cleanup()
            return 0
        warn(f"attempt {number}/{attempts} failed: {last_failure}")
        if remaining(deadline) <= 0:
            break
        if number < attempts:
            wait = min(retry_delay, remaining(deadline))
            if wait > 0:
                select.select([], [], [], wait)
    if remaining(deadline) <= 0:
        warn(f"total budget of {total_budget:g}s exhausted; last failing step: {last_failure}")
        return 1
    warn(f"all {attempts} attempts failed; last failing step: {last_failure}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
