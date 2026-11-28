# Failure modes

Things that went wrong while this harness was building real projects, what it did about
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

## 4. The hook that grepped

In November I prepared the harness and the three games it had built for open source, and ran one
more round of adversarial review over the shared tooling in each game repository before making
anything public. The review script, the safety hooks and their smoke tests are copies of the
ones in this repository, so what the reviewer found there was true here as well. Most of what
follows is in the committed review logs and decision logs of Bunny's Word Quest, which was the
reference copy. Where I only have a session's own account of an event, I say so.

The write hook was the first thing to fall. It pulled `file_path` out of the raw tool payload
with a pattern and then checked the text. Over two days the reviewer got past it with an
escaped quote that cut the match short, a key name spelled with a unicode escape, a decoy
`file_path` outside `tool_input`, a relative `.git/config`, `.ENV` in capitals, `.git./config`
with the trailing dot that Windows strips, and `.env::$DATA`, which writes the same file through
an NTFS stream. Each of those got its own fix and its own smoke case, and each fix was one more
pattern on text. The Bash hook had the same construction and failed the same way, with an
escaped tab between `git` and `push`. The repair that held was to stop matching the payload and
parse it. A small node program now decodes the JSON and hands the hook the decoded value, and
the hook blocks when there is no node or no parse. Later the reviewer pointed out that a path
inside the repository can be a junction to somewhere outside it, so the write hook now resolves
the target on the filesystem as well and repeats its rules on the path the write would really
hit.

The Bash hook did not converge in the same way. Once the command was parsed, the reviewer moved
on to the shell itself: a push inside a quoted command substitution, `env -u NAME git push`,
a redirection placed before the command name, `time -p git push`, a download piped into
`( sh )`. On 25 November three review rounds in a row each failed on spellings the round before
had not covered, and the parser grew with every one. I stopped it there and wrote the decision
down. The Bash hook is a tripwire for the plain and the accidental spelling of a blocked
command, the smoke suite is the list of what it promises, and anything the parser does not
model is refused instead of guessed at. Containment against a command that is obfuscated on
purpose comes from the pre-push hook, the branch protection on the remote and running the loop
in a container. The last verdict from the independent reviewer on that branch was a FAIL with
two findings. Both were fixed and the branch was merged without another review. That was my
override as the human, and the decision log in that repository says so in those words.

The review script failed in ways of its own. On 23 November three reviews were started within
two minutes of each other, one in each game repository, and the next run in the reference
repository came back with no answer at all. The commit that holds its log calls it the
usage-limit failure. One session also told me that its first call that day had been rejected
because the change set was larger than the reviewer's input limit of 1,048,576 characters, and
that it had deleted the header-only log from that call, so that log no longer exists. The
change sets did contain old review transcripts of several hundred thousand characters each,
which is why the script now sends an oversized file as a one-line summary and leaves the full
patch where the reviewer can read it. The
reviewer's transcript turned out to contain the instruction files it had loaded and the paths
of my machine, so the script now saves the final message only and redacts personal paths in a
scratch directory before anything reaches `docs/reviews/`. On 25 November the quota ran out
again, and the copy of the script in the game repositories recorded the two runs that got no
answer as `VERDICT: FAIL`. Nothing had been reviewed, so that label was wrong. This repository
already kept an outage apart from a FAIL when it chose whether to fall back (D-011, D-017), and
it now keeps them apart in what it prints too, with `VERDICT: NONE` and its own exit code.

With the reviewer out of quota I let the stand-in reviewer run once. It is the same model
family as the worker, which D-016 warns about. It reported two bypasses of the Bash hook and
described four commands that got through. The session checked each against the committed hook
and found that two of them were in fact blocked. The two real gaps were fixed, and the next
review went back to the independent reviewer as soon as its quota returned. I read that as the
fallback being worth having and its findings being worth checking.

Two smaller things happened on the way. By one session's account, its patch script used a
string replacement whose replacement text contained `$'`, which JavaScript treats as an
instruction, and the hook's parser came out of it unable to parse. From that moment the hooks
blocked every command and every write that session attempted, including the ones that would
have repaired the file, and it had to be restored from git by hand. The probe the session had just run
was worthless for the same reason, since every command was blocked because the parser crashed
and not because a rule matched. A smoke suite needs cases that must be allowed as much as cases
that must be blocked, and this one has them. In this repository the agent cannot edit the hooks
at all without a human setting `HARNESS_EDIT=1`.

The decision to treat the Bash hook as a tripwire named the pre-push hook as one of the layers
that do the real containing. A few hours later a session pointed out that git's hooks path had
never been set in that clone, so the pre-push hook had not run there at all, and the same was
true of the second game repository. The file was committed and tested, and nothing called it.
I set the path in both clones and their smoke scripts now fail when it is missing, which is the
check this repository's own smoke script already made for its commit gates. In the third
repository a branch switch stopped halfway through the merge, because `deploy/latest` was a
junction to a version folder that the other branch did not have. Git removed the folder, the
junction pointed at nothing, and the checkout could not continue. Nothing was lost, since the
tree had been clean, but it took a restore from the branch before the merge could go through,
and `deploy/latest` is a plain copy from now on.

Porting all of this back here, the tests written for the merged review script failed on their
first run, and the cause was not in the new code. The receipt digest from D-018 excluded the
bookkeeping paths by passing them to `git add` as exclude pathspecs, and git refuses that as
soon as one of those paths is also gitignored and exists, which `logs/` does in every
supervised run. The digest could not be computed, so a PASS would have been reported as a
failure to write the receipt. That code had been written, smoke-tested and committed without a
review, because the review of it had ended in an expired login.

The port then went through the same review as the games, with the independent reviewer and
this repository's own script. It failed three times. The reviewer found that an option value
written together with its flag, as in `curl -dhello`, slipped past the network rules, that the
PowerShell driver could start a run with the maintenance override still set, and that a file
forced past `.gitignore` was not covered by the receipt. In the next two runs it found that a
project set up for GitHub could no longer pass its own smoke test, because the setup script
edited the text of a hook that now has to match its copy, that a rejected review could leave an
older receipt in place if publishing the log failed afterwards, and that `curl.exe` was not
recognised as `curl`. All of these are fixed and have tests. None of them was a contrived
spelling, and several were in code written the same week. I had set a limit of two rounds
and ran three. I stopped there and committed without a fourth review, so the last verdict from
the independent reviewer on this repository is a FAIL whose findings are fixed and have not
been reviewed again. The commit message says the same.

What is accepted and not solved is in [`backlog.md`](backlog.md). The rule that came out of it is
[D-021](design-decisions.md): hooks parse, they do not grep, and review output is data that is
redacted before it is published.
