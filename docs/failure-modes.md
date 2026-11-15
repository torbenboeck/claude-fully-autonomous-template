# Failure modes

Three things that went wrong while this harness was building real projects, what it did about
them, and which rule came out of each. All of it is reconstructed from the committed files of the
projects in question (git log, `docs/decisions.md`, `docs/escalations.md`, `docs/reviews/`), not
from memory. Where a causal link is my reading of the timeline rather than something a file
states, I say so.

## 1. The reviewer ran out of credits

The harness uses two models with different jobs. A worker implements the tasks in `tasks.md`,
and before anything is committed an independent reviewer reads the whole change set and has to
end its reply with exactly one line, `VERDICT: PASS` or `VERDICT: FAIL`. In June 2026 the
reviewer was OpenAI Codex and the worker was Claude Code. Bunny's Word Quest had been
bootstrapped the evening before, and by the afternoon of day two the loop had landed the engine,
the level generator, the catalog and the first screens, ten tasks in about four hours. The same
afternoon it generated the game's concept art, eighty sprites, regenerated three times because
they came out ambiguous. The image generation and the code review ran on the same OpenAI
workspace.

At 21:43 the reviewer was asked to review the responsive pass and the e2e suite. What came back
was not a review. The log reads `ERROR: Your workspace is out of credits. Add credits to
continue.` and there was no `VERDICT:` line at all.

The harness did not treat the missing verdict as a pass, and not as a fail either. The rule
already written down as [D-011](design-decisions.md) says that a review which cannot return a
verdict is a retry or an escalation, never a PASS, and the reason given there is this exact case,
that the review tool can share an account quota with image generation, so "couldn't run" has to
be told apart from "said no". The loop halted with a `NEEDS-HUMAN` entry, preserved the state of
the task, and waited. The same evening the same thing happened in Time Tiles, which had been
bootstrapped that afternoon and hit the empty workspace after its second task.

I pointed the review gate at Claude instead, and the agent then did something worth keeping. It
deliberately ignored the old `CODEX_REVIEW_CMD` variable, because it was still exported in my
shell profile and would have silently routed the gate back to the dead reviewer. It probed that,
confirmed the variable resolved to `codex exec` and failed, and wrote down how to reverse the
change when credits returned. The asset tasks that needed Codex's image generation were not
halted on; they were parked in the backlog as blocked by an external dependency and the loop
carried on with everything else.

No code was committed without a review. The task landed the next morning after a review by the
stand-in. What the swap cost was written down rather than hidden: the stand-in is the same model
family as the worker, so it is a weaker independent reviewer, and [D-016](design-decisions.md)
now says to prefer a different model for the two roles. Two later decisions grew out of the same
soil. [D-017](design-decisions.md) fixes the line that a fallback may only ever replace a gate
that is down, never a gate that said FAIL, because retrying a blocking finding against a weaker
reviewer until one says PASS would be gate shopping. [D-018](design-decisions.md) makes the
pre-commit hook demand a receipt bound to the exact content the reviewer saw, so that calling
the reviewer at all is no longer something the agent decides by prompt.

The failure was not the agent's. It was my own usage pattern, heavy image generation on a
shared quota, that starved the reviewer. The harness behaved correctly on a failure mode its
operator caused, it stopped instead of guessing, and the repair kept the weakness of the repair
in writing. The link between the afternoon's art generation and the evening's empty workspace is
what D-011 describes and what the timestamps suggest; no file states it as a measured fact.

## 2. The trigger was a prompt

By the autumn the review gate itself was solid. The `VERDICT:` line is parsed by a script, so the
agent cannot argue its way past a FAIL, and D-017 had closed the fallback loophole. But the thing
that called the reviewer in the first place was the agent, following an instruction in
`CLAUDE.md` that said to run the review before committing.

Prompts drift. A long unattended run accumulates context, and an instruction that holds on
iteration two can be rationalised away on iteration forty. I wanted the commit path to hold
without depending on the agent remembering to ask for a review, which was the last step in the
chain that was enforced by prompt rather than by process.

D-018 moved the trigger into the hook chain. On PASS the review script writes a receipt
containing a digest of exactly the change set it reviewed. The git pre-commit hook recomputes
the digest and refuses any commit that does not match, and a FAIL deletes the receipt. The
receipt is bound to content, not to time, because the loop is required to edit `tasks.md` and
`docs/decisions.md` after a PASS, so any freshness rule based on modification time would have
deadlocked the loop against its own bookkeeping.

A commit without a matching review became impossible rather than forbidden. The residuals are
stated in the decision itself: the bookkeeping files are excluded from the digest, so an
acceptance criterion in `verification.md` could be edited without re-review, and a docs-only
commit needs an explicit, visible escape variable (`REVIEW_ASSERT_PASS=0`). The agent is
hook-blocked from `--no-verify`. The first thing the gate blocked after it went in was me,
committing the gate's own implementation without a review receipt.

## 3. Two false starts on a four-letter word

Bunny's Word Quest has a hard content rule: words are at most seven letters, difficulty is one
of 1, 4 or 9, and the three tiers hold exactly 52, 76 and 52 concepts. On 22 June the loop
reached a task replacing the easy-tier concept "sand", which had turned out to be a poor word for
the picture that went with it.

The agent tried "sandcastle", which fails the seven-letter cap in all three languages. It then
proposed "lion", escalated for a human decision, and when I picked it, implemented it, only to
find that "lion" already existed in the catalog at difficulty 4. It halted again with a second
escalation, this time stating the actual constraint it had missed, that the replacement had to be
a word not already in the catalog. I chose to retire "sand" and add a new difficulty-1 concept,
"hen", verified against the catalog first. Both false starts are in that repo's git history,
five commits in four and a half hours.

The invariants held throughout, the tier counts never changed, and nothing shipped with a
duplicate. What the episode showed was a gap in the escalation itself: the first escalation
asked the human to choose between options the agent had not fully checked, so the human made a
decision that could not be implemented. That reading is mine. The resolved entries were kept in
`docs/escalations.md` as comments rather than deleted, and that habit became
[D-020](design-decisions.md): archive resolved escalations, do not delete them, because without
the record there is no way to count them afterwards.
