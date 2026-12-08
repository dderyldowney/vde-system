#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-pr-reviewers.zsh - Which review sentinels reviewed the CURRENT head of a pull request (issue #854)
#
#   vde-pr-reviewers.zsh [--repo OWNER/NAME] PR_NUMBER
#
# Replaces the by-hand check "did Sourcery review this head?". It reads GitHub through `gh` (the Forge's tool) and
# judges each sentinel by the check run it left on the head sha, which is the signal the data supports:
#   * A review object on the head is NOT a valid signal: a bot that has nothing new to say posts none (12 heads in 14
#     had a `success` check, only 4 of them a review object on the head).
#   * Sourcery's "Checked at commit" line is NOT a valid signal either: it can name an older commit or be missing.
#   * A sentinel that writes comments (Sourcery) must also have updated one of them inside the check run's window
#     (started_at to completed_at). A `success` check without that is "unverified", and fails closed.
#   * A `skipped` Sourcery check is the review-budget notice: not reviewed.
#   * A check run is trusted by the APP that owns it, not by its name: a name is free text, so any workflow job could be
#     called "Sourcery review". Read on 2026-12-07: the real runs belong to `sourcery-ai` and `github-advanced-security`
#     (16 other runs on the same head to `github-actions`). A run of the right name from another app is ignored; when no
#     run of the expected app exists the verdict says which app owned the same-named run.
# Sentinels judged: Sourcery (check "Sourcery review", app sourcery-ai) and CodeQL (check "CodeQL", app
# github-advanced-security).
# IF tests/live/pr-reviewers-live.test.zsh GOES RED, check the format first: GitHub, or a bot, may have changed how checks
# are reported (a field, a check name, an app slug, the "review budget" wording this tool matches), which would make this
# tool misjudge with its logic unchanged. Tell access from a changed format from a tool defect, in that order; the raw-data
# commands are in docs/development/testing.md, subsection "A test that reads a live service goes RED: check the format
# first (binding)". Only if the raw data still matches the facts recorded in the suite header is this tool the suspect.
# UNVERIFIED, stated so it is not read as fact: (1) when a check ran more than once on a head, the latest start wins;
# none of the 59 merged heads read on 2026-12-07 re-ran a sentinel check, so no real data exercises that line;
# (2) the "pending" verdict (exit 3) needs an open pull request whose check is still running, which a merged one never is.
# Known limits, each raised by Sourcery's review of #878 and NOT fixed, so they are stated and not hidden: (3) two runs of
# one check with the SAME start second: the later row in the API's order wins; (4) a re-run with no start time (none of
# the 18 runs read on #877's head lacked one) would lose to an older run with a time; (5) comment activity is matched by
# the bot's login and the time window only, because GitHub gives no link from a comment to a check run, so another run
# of the same bot updating a comment in that window would count; (6) the three reads have no time limit: a stalled
# GitHub response blocks the report (parked, a stand-in gh would be needed to prove a deadline); (7) the report names the
# head it read first; if the pull request is pushed to while it runs, the report is for that older head, which it prints.
# VDE_PR_REVIEWERS_SOURCERY_LOGIN overrides the bot login whose comment activity is read (default sourcery-ai[bot]);
# VDE_PR_REVIEWERS_SOURCERY_APP overrides the app slug that must own Sourcery's check run (default sourcery-ai). Both
# exist so a test can show, on real data, that the identity is judged.
#
#   exit 0  every sentinel reviewed the head
#   exit 1  a sentinel did not (skipped, absent, failed or unverified); one line per sentinel says which
#   exit 2  usage error
#   exit 3  no sentinel failed, but at least one is still pending: run again later
#   exit 4  GitHub could not be read (not logged in, offline, no such pull request); never reported as "not reviewed"
#===============================================================================

typeset -r REPO_ROOT="${0:A:h:h}"
# name|check run name|owning app slug|comment author login (empty: the check run alone decides)
typeset -r SOURCERY_LOGIN="${VDE_PR_REVIEWERS_SOURCERY_LOGIN:-sourcery-ai[bot]}"
typeset -r SOURCERY_APP="${VDE_PR_REVIEWERS_SOURCERY_APP:-sourcery-ai}"
typeset -ra SENTINELS=("Sourcery|Sourcery review|${SOURCERY_APP}|${SOURCERY_LOGIN}" "CodeQL|CodeQL|github-advanced-security|")

typeset ERR_FILE=""
cleanup() { [[ -n "${ERR_FILE}" ]] && rm -f -- "${ERR_FILE}"; }
trap cleanup EXIT

usage() {
    print -r -- "usage: vde-pr-reviewers.zsh [--repo OWNER/NAME] PR_NUMBER  (default repo: the origin remote)" >&2
}

# Print OWNER/NAME of the origin remote, or nothing.
default_repo() {
    local url
    url="$(git -C "${REPO_ROOT}" remote get-url origin 2>/dev/null)" || return 0
    url="${url%/}"; url="${url%.git}"
    if [[ "${url}" =~ '^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)$' ]]; then
        print -r -- "${match[2]}"
    fi
}

# gh api wrapper: stdout is the data; on failure print one line to stderr and return 4.
gh_read() {
    local out
    local -a err_lines
    if ! command -v gh >/dev/null 2>&1; then
        print -r -- "could not read GitHub: gh is not installed" >&2
        return 4
    fi
    if ! out="$(gh api "$@" 2>"${ERR_FILE}")"; then
        err_lines=("${(@f)$(<"${ERR_FILE}")}")
        print -r -- "could not read GitHub: ${err_lines[-1]:-gh api failed}" >&2
        return 4
    fi
    print -r -- "${out}"
}

# 14-digit number from an ISO 8601 UTC time ("2026-12-07T15:02:04Z"), so times compare as integers in any locale.
stamp() { print -r -- "${1//[^0-9]/}"; }

main() {
    emulate -L zsh
    setopt localoptions

    local repo="" pr="" arg
    while (( $# )); do
        arg="$1"; shift
        case "${arg}" in
            --repo)
                if (( ! $# )); then usage; return 2; fi
                repo="$1"; shift ;;
            -*) usage; return 2 ;;
            *)  if [[ -n "${pr}" ]]; then usage; return 2; fi
                pr="${arg}" ;;
        esac
    done
    if [[ ! "${pr}" =~ '^[0-9]{1,9}$' ]]; then usage; return 2; fi
    if [[ -z "${repo}" ]]; then
        repo="$(default_repo)"
        if [[ -z "${repo}" ]]; then
            print -r -- "usage: cannot derive OWNER/NAME from the origin remote; pass --repo OWNER/NAME" >&2
            return 2
        fi
    fi
    if [[ ! "${repo}" =~ '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ]]; then usage; return 2; fi

    # Made here, in this shell: a file made inside a `$(...)` would be unknown to the exit trap and leak.
    ERR_FILE="$(mktemp "${TMPDIR:-/tmp}/vde-prrev-XXXXXX")" || { print -r -- "could not read GitHub: no temporary file" >&2; return 4; }

    local head checks comments
    head="$(gh_read "repos/${repo}/pulls/${pr}" --jq .head.sha)" || return 4
    if [[ ! "${head}" =~ '^[0-9a-f]{40}$' ]]; then
        print -r -- "could not read GitHub: no head sha for ${repo}#${pr}" >&2
        return 4
    fi
    checks="$(gh_read "repos/${repo}/commits/${head}/check-runs" --paginate --jq \
        '.check_runs[] | [.name, .status, (.conclusion // "-"), (.started_at // "-"), (.completed_at // "-"), (.app.slug // "-")] | @tsv')" || return 4
    comments="$(gh_read "repos/${repo}/issues/${pr}/comments" --paginate --jq \
        '.[] | [.user.login, .updated_at, (.body | test("review budget") | tostring)] | @tsv')" || return 4

    print -r -- "PR #${pr} (${repo}) head ${head[1,8]}"

    local entry name check app other_app login line run_status conclusion started best_started best_line n_in budget t_start t_end u s e
    local -a f c
    local not_reviewed=0 pending=0
    for entry in "${SENTINELS[@]}"; do
        f=("${(@s:|:)entry}")
        name="${f[1]}"; check="${f[2]}"; app="${f[3]}"; login="${f[4]}"
        best_line=""; best_started=-1; other_app=""
        for line in "${(@f)checks}"; do
            c=("${(@ps:\t:)line}")
            [[ "${c[1]}" == "${check}" ]] || continue
            # a run of the right name from another app is not the sentinel: ignore it, remember whose it was
            if [[ "${c[6]}" != "${app}" ]]; then other_app="${c[6]}"; continue; fi
            started="$(stamp "${c[4]}")"
            if (( ${started:-0} >= best_started )); then best_started=$(( ${started:-0} )); best_line="${line}"; fi
        done
        if [[ -z "${best_line}" && -n "${other_app}" ]]; then
            print -r -- "${name}: NOT reviewed (the check run named '${check}' is from app '${other_app}', expected '${app}')"
            not_reviewed=$(( not_reviewed + 1 )); continue
        fi
        if [[ -z "${best_line}" ]]; then
            print -r -- "${name}: NOT reviewed (absent: no check run named '${check}' on this head)"
            not_reviewed=$(( not_reviewed + 1 )); continue
        fi
        c=("${(@ps:\t:)best_line}")
        run_status="${c[2]}"; conclusion="${c[3]}"; t_start="${c[4]}"; t_end="${c[5]}"
        if [[ "${run_status}" != "completed" ]]; then
            print -r -- "${name}: pending (check run is ${run_status})"
            pending=$(( pending + 1 )); continue
        fi
        case "${conclusion}" in
            success)
                if [[ -z "${login}" ]]; then
                    print -r -- "${name}: reviewed (check success ${t_start} to ${t_end})"
                    continue
                fi
                n_in=0
                for line in "${(@f)comments}"; do
                    c=("${(@ps:\t:)line}")
                    [[ "${c[1]}" == "${login}" ]] || continue
                    u="$(stamp "${c[2]}")"; s="$(stamp "${t_start}")"; e="$(stamp "${t_end}")"
                    if (( ${u:-0} >= ${s:-0} && ${u:-0} <= ${e:-0} )); then n_in=$(( n_in + 1 )); fi
                done
                if (( n_in > 0 )); then
                    print -r -- "${name}: reviewed (check success ${t_start} to ${t_end}; ${n_in} comment(s) of ${login} updated in that window)"
                else
                    print -r -- "${name}: NOT reviewed (unverified: check success, but no comment of ${login} was updated in the check window)"
                    not_reviewed=$(( not_reviewed + 1 ))
                fi ;;
            skipped)
                budget=0
                if [[ -n "${login}" ]]; then
                    for line in "${(@f)comments}"; do
                        c=("${(@ps:\t:)line}")
                        [[ "${c[1]}" == "${login}" && "${c[3]}" == "true" ]] && budget=1
                    done
                fi
                if (( budget )); then
                    print -r -- "${name}: NOT reviewed (skipped; budget notice found)"
                else
                    print -r -- "${name}: NOT reviewed (skipped; no budget notice found)"
                fi
                not_reviewed=$(( not_reviewed + 1 )) ;;
            *)
                print -r -- "${name}: NOT reviewed (failed: check concluded ${conclusion})"
                not_reviewed=$(( not_reviewed + 1 )) ;;
        esac
    done

    if (( not_reviewed )); then
        print -r -- "result: NOT every sentinel reviewed this head"
        return 1
    fi
    if (( pending )); then
        print -r -- "result: no sentinel failed, but ${pending} still pending; run again later"
        return 3
    fi
    print -r -- "result: every sentinel reviewed this head"
    return 0
}

main "$@"
