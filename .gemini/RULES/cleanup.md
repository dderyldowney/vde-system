# Session Termination & Cleanup Protocol
<!-- @forge (Governance Sentinel) -->

## Automatic Housekeeping
Once a fix is confirmed or the primary task is complete, you are MANDATED to perform these steps as part of the "Definition of Done":
1. **Revert instrumentation:** Remove the temporary instrumentation you added, and only that: read `git diff` first, so work that is not yours or not committed is never discarded.
2. **Artifact Deletion:** Remove the temporary files and diagnostic scripts this run created; they live in the run's scratch root outside the repository, and the rule is in `.gemini/RULES/scratch.md`, which stays.
3. **Silent Validation:** Perform one final execution of tests to ensure the cleanup is successful. Do not narrate every step; only report the final result.

## Rate Limit Protection (Batch Cleanup)
To avoid 429 errors during housekeeping:
1. **Avoid Recursive Scanning:** Do not "search" for your own edits file-by-file. Rely on your internal history or `git status` to identify modified files immediately.
2. **Atomic Actions:** Group all file deletions and code reverts into the fewest possible terminal commands. 
3. **Standby:** Once the cleanup command is issued, cease all further background "thinking" or API requests.

## Final Summary
Conclude the session with a concise, single-paragraph summary of the "Root Cause" and the "Resolution." Do not ask for separate permission to clean up; initiate this protocol immediately upon confirmation of the fix (this autonomous action applies to cleanup only — general task batching still requires user confirmation per formats.md).