#!/usr/bin/env python3
# @forge (Governance Sentinel)
"""
Install apt packages in CI with retries, per-step timeouts enforced by root's timeout, and a total time budget (Signet #842).

Usage: python3 .github/scripts/ci-apt-install.py PACKAGE [PACKAGE ...]

SAFETY: this script fails closed outside CI because it installs system packages as root. It runs only when
GITHUB_ACTIONS is exactly `true` (set by GitHub Actions) or VDE_CI_APT_ALLOW_LOCAL is exactly `1` (a local run that the
person has chosen to allow); anything else exits 2 before a single command is started. The script never deletes
anything: it runs no cleanup, no find, no rm and no apt-get clean.

Each attempt runs `sudo timeout -k 15 <N> apt-get update <options>`, then `sudo timeout -k 15 <N> apt-get install -y
<options> <packages>`, where <N> is the step's timeout in whole seconds and <options> are the same four -o options on
both: Acquire::Retries=3, Acquire::http::Timeout=30, Acquire::https::Timeout=30, DPkg::Lock::Timeout=60. The privileged
`timeout` stops apt and dpkg (it signals their whole process group) when N is reached, and kills them 15 s later if they
ignore it. The script waits N + 15 + 30 s for a step; a step still running then is terminated and the attempt fails as a
TIMEOUT. A missing or non-executable sudo is a failed attempt ("sudo not found"). After an attempt that timed out, and
before the next attempt, `sudo timeout -k 15 <n> dpkg --configure -a` runs once as a best-effort repair, where <n> is
min(120, the whole seconds of total budget left). The repair counts against the total budget like a step: its elapsed
time is taken from the budget. It is SKIPPED, with no call made, when less than 20 s of budget remain, and the skip is
logged on stdout as `ci-apt-install: dpkg repair skipped: not enough total budget left (<n>s)`. The `-k 15` kill grace
is added only when <n> + 15 fits in the budget left; otherwise the repair is wrapped with the plain `timeout <n>`. A
failure of the repair is a warning, never a failure. Commands are argument lists passed to subprocess directly; no shell
is ever used.

NO INSTALL CANDIDATE (seen on CI runners, 2026-12-10): `apt-get update` can exit 0 yet have fetched only a third-party
repository (the Microsoft one), with no Ubuntu archive line at all; the install then fails with "Package 'x' has no
installation candidate" on every attempt, while the same image version works on other runners. After a successful update the
script runs `apt-cache policy <packages>` and looks for a candidate for each package. When one has none it logs what it can
see (the files in /etc/apt/sources.list.d and whether /etc/apt/apt-mirrors.txt exists), then, ONCE per run, writes the official
Ubuntu archive as one more signed source with `sudo timeout -k 15 30 tee /etc/apt/sources.list.d/vde-ci-ubuntu-fallback.sources`
(deb822: URIs http://archive.ubuntu.com/ubuntu, the suites <codename>, <codename>-updates and <codename>-security, components
main and universe, Signed-By the distribution keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg, so apt still verifies
every index), runs update again and checks again. A package that still has no candidate fails the attempt with
"no installation candidate" and the package name. The codename comes from VERSION_CODENAME in /etc/os-release and must be
lower case letters and digits, starting with a letter; anything else writes nothing and fails with a message about the codename.
The script only ever adds that one file; it deletes nothing. The tests redirect the sources directory, the mirror list and the
OS release file with VDE_CI_APT_SOURCES_DIR, VDE_CI_APT_MIRRORS_FILE and VDE_CI_APT_OS_RELEASE; those three are honoured ONLY
when VDE_CI_APT_ALLOW_LOCAL is exactly `1` AND GITHUB_ACTIONS is not `true`, never in CI. The fallback file is never overwritten: if it
already exists nothing is written and the attempt fails saying so. It is marked done only after a successful write, so a failed
write is tried again on the next attempt. The probe and the write are bounded by the total budget like every step.

Defaults (each is settable by the environment variable named below):
  per update step   60 s   (VDE_CI_APT_UPDATE_TIMEOUT)
  per install step 300 s   (VDE_CI_APT_INSTALL_TIMEOUT)
  total budget     480 s   (VDE_CI_APT_TOTAL_BUDGET)
A step is clipped to the time left in the total budget (rounded up to whole seconds), and no attempt or step starts once
the budget is gone. The dpkg repair is part of the budget (see above). Worst-case wall time of a run: the budget, plus
the 15 s kill grace of the last step, plus the 30 s wait margin, that is budget + 45 s. With the default 480 s budget that
is 525 s, which fits the workflows' 10-minute (600 s) step limit. The install steps in the workflows carry a
timeout-minutes that covers the budget with headroom; the workflow lint in tests/unit/ci-apt-install.test.zsh (A8e)
checks it.

Environment (read and validated before anything runs; a bad value is a usage error, exit 2):
  GITHUB_ACTIONS              must be exactly `true` to run in CI; otherwise VDE_CI_APT_ALLOW_LOCAL=1 is required
  VDE_CI_APT_ALLOW_LOCAL      exactly `1` allows a local run (see SAFETY above)
  VDE_CI_APT_ATTEMPTS         attempts per run, default 3 (ASCII digits, integer >= 1, at most 9 digits)
  VDE_CI_APT_UPDATE_TIMEOUT   seconds per update step, default 60 (number > 0 and <= 3600)
  VDE_CI_APT_INSTALL_TIMEOUT  seconds per install step, default 300 (number > 0 and <= 3600)
  VDE_CI_APT_TOTAL_BUDGET     seconds for the whole run, default 480 (number 1..3600)
  VDE_CI_APT_RETRY_DELAY      seconds waited between attempts, default 5 (number 0..300)

Output: one summary line per attempt on stdout, `ci-apt-install: attempt N/M: ok in X.Xs` or
`ci-apt-install: attempt N/M: failed in X.Xs` (the whole attempt, update and install together). A step that timed out
is logged as `... install TIMEOUT after Ns, killed in X.Xs`.

Exit codes:
  0    the packages were installed
  1    every attempt failed, or the total budget ran out; stderr names the attempts and the last failing step and its
       status (a budget stop says "total budget ... exhausted")
  2    usage error: no packages, a package name outside ^[a-z0-9][a-z0-9+.:-]*$, a bad environment value, or the
       script is not allowed to run here (outside CI without VDE_CI_APT_ALLOW_LOCAL=1). Nothing has been run.
  130  SIGINT was received; 143 SIGTERM was received. The running step is terminated first (up to 20 s, then killed),
       and nothing is left running.

KNOWN LIMIT: the privileged timeout stops apt and dpkg, but a kill during dpkg may leave packages half-configured. That is
why a timed-out attempt is followed by `dpkg --configure -a`. If the script itself is killed with SIGKILL no handler
runs; its children then end when their privileged timeout expires (UNVERIFIED on a real runner).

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
INSTALL_TIMEOUT_DEFAULT = 300.0
TOTAL_BUDGET_DEFAULT = 480.0
RETRY_DELAY_DEFAULT = 5.0
DPKG_TIMEOUT = 120
# Under this many seconds of total budget left, the dpkg repair is skipped.
DPKG_MIN_BUDGET = 20
# The fallback Ubuntu source (see NO INSTALL CANDIDATE above).
FALLBACK_NAME = "vde-ci-ubuntu-fallback.sources"
DEFAULT_SOURCES_DIR = "/etc/apt/sources.list.d"
DEFAULT_MIRRORS_FILE = "/etc/apt/apt-mirrors.txt"
DEFAULT_OS_RELEASE = "/etc/os-release"
FALLBACK_WRITE_TIMEOUT = 30
POLICY_TIMEOUT = 30
CODENAME_PATTERN = re.compile(r"[a-z][a-z0-9]*")
# The -k of timeout: seconds between its TERM and its KILL.
KILL_GRACE = 15
# Python waits this long past timeout + KILL_GRACE before it stops a step itself.
WAIT_MARGIN = 30
# Seconds a terminated child gets before it is killed.
STOP_GRACE = 20
MAX_STEP_SECONDS = 3600.0
MAX_BUDGET_SECONDS = 3600.0
MAX_RETRY_DELAY_SECONDS = 300.0
MAX_INT_DIGITS = 9
# Same language as ^[a-z0-9][a-z0-9+.:-]*$; used with fullmatch so a trailing newline cannot slip through.
NAME_PATTERN = re.compile(r"[a-z0-9][a-z0-9+.:-]*")
# ASCII digits only (re's \d would accept other Unicode digits).
INT_PATTERN = re.compile(r"[0-9]+")
NUMBER_PATTERN = re.compile(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
# Exit statuses that mean timeout (124) or timeout's own KILL (137) ended the step.
TIMEOUT_CODES = (124, 137)
SIGNAL_EXIT_BASE = 128


class UsageError(Exception):
    """A bad argument or environment value; the script exits 2 before running anything."""


class SpawnError(Exception):
    """A command could not be started at all (sudo missing or not executable)."""


class Interrupted(Exception):
    """SIGTERM or SIGINT arrived: the running step is stopped and the script exits 128 + the signal number."""

    def __init__(self, signum):
        super().__init__(signum)
        self.signum = signum


def on_signal(signum, frame):
    raise Interrupted(signum)


def show(raw):
    """The value as it may appear in a message: shortened, so a long value cannot flood the log."""
    return repr(raw) if len(raw) <= 40 else repr(raw[:40] + "...")


def run_allowed(environ):
    """True only in CI (GITHUB_ACTIONS is exactly 'true') or for a local run that opted in (VDE_CI_APT_ALLOW_LOCAL is
    exactly '1'). Pure environment check; nothing is started."""
    return environ.get("GITHUB_ACTIONS") == "true" or environ.get("VDE_CI_APT_ALLOW_LOCAL") == "1"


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
        raise UsageError(f"{name} must be a whole number of ASCII digits, got {show(raw)}")
    if len(text) > MAX_INT_DIGITS:
        raise UsageError(f"{name} must have at most {MAX_INT_DIGITS} digits, got {len(text)} digits")
    try:
        value = int(text)
    except ValueError:
        raise UsageError(f"{name} must be a whole number of ASCII digits, got {show(raw)}") from None
    if value < minimum:
        raise UsageError(f"{name} must be at least {minimum}, got {show(raw)}")
    return value


def read_number(name, default, low, high, low_exclusive=False):
    raw = os.environ.get(name, "")
    text = raw.strip()
    if text == "":
        return default
    if not NUMBER_PATTERN.fullmatch(text):
        raise UsageError(f"{name} must be a number, got {show(raw)}")
    value = float(text)
    if not math.isfinite(value):
        raise UsageError(f"{name} must be a finite number, got {show(raw)}")
    too_low = value < low or (low_exclusive and value == low)
    if too_low or value > high:
        lower = f"greater than {low:g}" if low_exclusive else f"at least {low:g}"
        raise UsageError(f"{name} must be {lower} and at most {high:g}, got {show(raw)}")
    return value


def remaining(deadline):
    return deadline - time.monotonic()


def stop_child(proc):
    """Terminate a running child (sudo relays the signal to its command), wait STOP_GRACE seconds, then kill it. Signals
    are ignored while this runs, so a second signal cannot cut the stop short; the previous handlers come back after."""
    previous = {sig: signal.signal(sig, signal.SIG_IGN) for sig in (signal.SIGTERM, signal.SIGINT)}
    try:
        proc.terminate()
        try:
            proc.wait(timeout=STOP_GRACE)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def run_step(argv, seconds, input_text=None):
    """Run argv, a sudo-timeout-wrapped command whose timeout is `seconds`. Returns (status, elapsed, overran): status is
    the exit code, or None when the script had to stop the step itself (overran is then True). Raises SpawnError when
    argv cannot be started (for example sudo is not on PATH)."""
    margin = seconds + KILL_GRACE + WAIT_MARGIN
    start = time.monotonic()
    try:
        proc = subprocess.Popen(argv, stdin=subprocess.PIPE if input_text is not None else None, text=True)
    except FileNotFoundError:
        raise SpawnError(f"{argv[0]} not found") from None
    except OSError as exc:
        raise SpawnError(f"could not run {argv[0]}: {exc.strerror or exc}") from None
    try:
        if input_text is not None:
            try:
                proc.stdin.write(input_text)
                proc.stdin.close()
            except BrokenPipeError:
                pass
        status = proc.wait(timeout=margin)
    except subprocess.TimeoutExpired:
        stop_child(proc)
        return None, time.monotonic() - start, True
    except Interrupted:
        stop_child(proc)
        raise
    return status, time.monotonic() - start, False


def hook_path(environ, name, default):
    """A path the tests may redirect: the environment value only when VDE_CI_APT_ALLOW_LOCAL is exactly 1 AND this is not a
    GitHub Actions run (GITHUB_ACTIONS is not exactly true); otherwise the default."""
    if environ.get("VDE_CI_APT_ALLOW_LOCAL") == "1" and environ.get("GITHUB_ACTIONS") != "true" and environ.get(name):
        return environ[name]
    return default


def packages_without_candidate(packages, deadline):
    """Returns (missing, problem). missing: the packages that `apt-cache policy` shows no install candidate for (a package
    missing from the output counts as having none). problem: None, or why the question could not be answered (apt-cache
    could not be run, timed out, failed with no output, or the total budget is gone); missing is then empty. The call is
    bounded by the time left in the total budget."""
    left = remaining(deadline)
    if left <= 0:
        return [], "total budget exhausted"
    try:
        done = subprocess.run(["apt-cache", "policy", *packages], capture_output=True, text=True,
                              timeout=max(1, min(POLICY_TIMEOUT, math.ceil(left))))
    except subprocess.TimeoutExpired:
        return [], "timed out"
    except OSError as exc:
        return [], exc.strerror or str(exc)
    if done.returncode != 0 and not done.stdout.strip():
        return [], f"exit {done.returncode}: {done.stderr.strip()[:120]}"
    candidates = {}
    current = None
    for line in done.stdout.splitlines():
        if line and not line[0].isspace() and line.endswith(":"):
            current = line[:-1]
            candidates[current] = None
        elif current is not None and line.strip().startswith("Candidate:"):
            candidates[current] = line.split(":", 1)[1].strip()
    missing = []
    for name in packages:
        key = name if name in candidates else name.split(":")[0]
        value = candidates.get(key)
        if value is None or value == "(none)":
            missing.append(name)
    return missing, None


def diagnose_sources(missing, environ):
    """Log what can be seen about the apt sources when a package has no candidate (read-only)."""
    sources_dir = hook_path(environ, "VDE_CI_APT_SOURCES_DIR", DEFAULT_SOURCES_DIR)
    mirrors = hook_path(environ, "VDE_CI_APT_MIRRORS_FILE", DEFAULT_MIRRORS_FILE)
    try:
        files = ", ".join(sorted(os.listdir(sources_dir))) or "none"
    except OSError as exc:
        files = f"unreadable ({exc.strerror or exc})"
    try:
        mirror_state = f"present, {os.path.getsize(mirrors)} bytes"
    except OSError:
        mirror_state = "absent"
    log(f"no install candidate for {', '.join(missing)} after a successful update; "
        f"files in {sources_dir}: {files}; mirror list {mirrors}: {mirror_state}")


def write_fallback(environ, deadline):
    """Add the official Ubuntu archive as one signed source. Returns None on success or the reason it was not written. An
    existing file at the target is never overwritten. The write runs like every other step: sudo timeout -k 15 N tee, with N
    clipped to the total budget, and an interrupt stops it the same way."""
    os_release = hook_path(environ, "VDE_CI_APT_OS_RELEASE", DEFAULT_OS_RELEASE)
    codename = ""
    try:
        with open(os_release, encoding="utf-8") as handle:
            for line in handle:
                if line.startswith("VERSION_CODENAME="):
                    codename = line.split("=", 1)[1].strip().strip('"')
    except OSError as exc:
        return f"cannot read {os_release} for the codename: {exc.strerror or exc}"
    if not CODENAME_PATTERN.fullmatch(codename):
        return f"no usable codename in {os_release} (VERSION_CODENAME is [{codename}]): the fallback source was not written"
    target = os.path.join(hook_path(environ, "VDE_CI_APT_SOURCES_DIR", DEFAULT_SOURCES_DIR), FALLBACK_NAME)
    if os.path.lexists(target):
        return f"the fallback source file {target} already exists and was not overwritten"
    left = remaining(deadline)
    if left <= 0:
        return "the fallback source was not written: total budget exhausted"
    content = (
        "Types: deb\n"
        "URIs: http://archive.ubuntu.com/ubuntu\n"
        f"Suites: {codename} {codename}-updates {codename}-security\n"
        "Components: main universe\n"
        "Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n"
    )
    seconds = max(1, math.ceil(min(FALLBACK_WRITE_TIMEOUT, left)))
    argv = ["sudo", "timeout", "-k", str(KILL_GRACE), str(seconds), "tee", target]
    try:
        status, elapsed, overran = run_step(argv, seconds, input_text=content)
    except SpawnError as exc:
        return f"the fallback source was not written: {exc}"
    if overran or status in TIMEOUT_CODES:
        return f"the fallback source write timed out after {seconds}s"
    if status != 0:
        return f"the fallback source was not written (tee exit {status})"
    log(f"wrote the fallback Ubuntu source {target} for {codename}")
    return None


def attempt_once(number, total, packages, update_timeout, install_timeout, deadline, state=None):
    """Run update, check that every package has an install candidate (repairing that once per run), then install. Returns
    (None, False) on success, or (a short description of the failing step, whether that step timed out)."""
    state = state if state is not None else {"fallback_done": False}

    def step(label, tail, step_timeout):
        prefix = f"attempt {number}/{total}: {label}"
        left = remaining(deadline)
        if left <= 0:
            return f"{label} was not started: total budget exhausted", False
        seconds = max(1, math.ceil(min(step_timeout, left)))
        argv = ["sudo", "timeout", "-k", str(KILL_GRACE), str(seconds), "apt-get", *tail]
        try:
            status, elapsed, overran = run_step(argv, seconds)
        except SpawnError as exc:
            log(f"{prefix} could not start: {exc}")
            return f"{label}: {exc}", False
        if status == 0:
            log(f"{prefix} ok in {elapsed:.1f}s")
            return None, False
        if overran or status in TIMEOUT_CODES:
            log(f"{prefix} TIMEOUT after {seconds}s, killed in {elapsed:.1f}s")
            return f"{label} timed out after {seconds}s and was killed", True
        log(f"{prefix} FAILED (exit {status}) in {elapsed:.1f}s")
        return f"{label} failed (exit {status})", False

    failure = step("update", ["update", *APT_OPTIONS], update_timeout)
    if failure[0] is not None:
        return failure

    missing, problem = packages_without_candidate(packages, deadline)
    if problem is not None:
        log(f"attempt {number}/{total}: apt-cache policy could not be used ({problem}); install candidates were not checked")
    if missing:
        diagnose_sources(missing, os.environ)
        if state["fallback_done"]:
            return f"no installation candidate for {', '.join(missing)} (the fallback source was already added)", False
        reason = write_fallback(os.environ, deadline)
        if reason is not None:
            return f"no installation candidate for {', '.join(missing)}; {reason}", False
        state["fallback_done"] = True
        failure = step("update", ["update", *APT_OPTIONS], update_timeout)
        if failure[0] is not None:
            return failure
        missing, problem = packages_without_candidate(packages, deadline)
        if missing:
            return f"no installation candidate for {', '.join(missing)} even after the fallback source", False
        log(f"attempt {number}/{total}: the fallback source gave {', '.join(packages)} an install candidate")

    return step("install", ["install", "-y", *APT_OPTIONS, *packages], install_timeout)


def repair_dpkg(deadline):
    """Run `sudo timeout -k 15 <n> dpkg --configure -a` once, best effort, counted against the total budget. <n> is
    min(120, whole seconds left); skipped (logged, no call) when under 20 s are left. A failure is a warning, never a
    failure."""
    left = remaining(deadline)
    if left < DPKG_MIN_BUDGET:
        log(f"dpkg repair skipped: not enough total budget left ({max(0, int(left))}s)")
        return
    seconds = min(DPKG_TIMEOUT, int(left))
    kill = ["-k", str(KILL_GRACE)] if seconds + KILL_GRACE <= left else []
    argv = ["sudo", "timeout", *kill, str(seconds), "dpkg", "--configure", "-a"]
    try:
        status, elapsed, overran = run_step(argv, seconds)
    except SpawnError as exc:
        warn(f"warning: dpkg --configure -a did not run ({exc}); continuing")
        return
    if status == 0 and not overran:
        log(f"dpkg --configure -a ok in {elapsed:.1f}s")
        return
    outcome = "timed out and was killed" if overran or status in TIMEOUT_CODES else f"exit {status}"
    warn(f"warning: dpkg --configure -a did not finish cleanly ({outcome}); continuing; packages may need manual repair")


def run_attempts(packages, attempts, update_timeout, install_timeout, total_budget, retry_delay):
    """The retry loop. Returns the exit status: 0 on success, 1 when every attempt failed or the budget ran out."""
    deadline = time.monotonic() + total_budget
    state = {"fallback_done": False}
    last_failure = ""
    for number in range(1, attempts + 1):
        if remaining(deadline) <= 0:
            break
        started = time.monotonic()
        failure, timed_out = attempt_once(number, attempts, packages, update_timeout, install_timeout, deadline, state)
        elapsed = time.monotonic() - started
        if failure is None:
            log(f"attempt {number}/{attempts}: ok in {elapsed:.1f}s")
            return 0
        log(f"attempt {number}/{attempts}: failed in {elapsed:.1f}s")
        last_failure = failure
        warn(f"attempt {number}/{attempts} failed: {failure}")
        if number < attempts and timed_out:
            repair_dpkg(deadline)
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


def main(argv):
    packages = argv[1:]
    if not run_allowed(os.environ):
        warn("refuses to run outside CI: this script installs system packages as root. "
             "It runs only when GITHUB_ACTIONS=true (set by GitHub Actions) or, for a local run you choose to allow, "
             "VDE_CI_APT_ALLOW_LOCAL=1. Nothing was run.")
        return 2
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

    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGINT, on_signal)
    try:
        return run_attempts(packages, attempts, update_timeout, install_timeout, total_budget, retry_delay)
    except Interrupted as exc:
        name = signal.Signals(exc.signum).name
        warn(f"stopped by {name}: the running step was terminated; nothing was left running")
        return SIGNAL_EXIT_BASE + exc.signum


if __name__ == "__main__":
    sys.exit(main(sys.argv))
