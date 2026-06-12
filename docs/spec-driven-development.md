# Spec-driven development for one-shot autonomous builds

The single biggest lever on autonomous success is the **spec**. This template is
built around the idea that you do the thinking (and the interview) **before** the
loop, capture it in a spec the agent can't misread, and only then let Claude Code
build it largely unattended.

## What a one-shottable spec looks like

Use a **hybrid** format — each kind of information in the medium that fits it best:

- **Markdown prose** as the backbone (`spec/00..07`), with every ambiguity resolved
  and decisions marked explicitly (`[DECISION]` + rationale).
- **C4 diagrams (PlantUML)** for architecture (context / container / component).
- **State-machine + sequence diagrams (PlantUML)** for behaviour/flow.
- **JSON Schema** for the normative data shapes (entities, config, state, events).
- **An executable oracle** — input→expected cases the test suite loads, so the spec
  and the tests **cannot drift**.

A small game built on this harness makes a complete worked example of exactly this layout —
a `spec/` that pairs prose rules with C4 + state-machine diagrams, JSON schemas, and an
executable oracle. The harness itself is **game-agnostic**; nothing here assumes a particular
genre or project.

## Principles

1. **Resolve ambiguity up front.** Anything the agent would have to guess becomes a
   decision in the spec. If the spec is silent, the agent must **stop and ask**, not
   guess — say so in `CLAUDE.md`.
2. **Normative vs informative.** Mark which files/sections are binding. Diagrams are
   *views* of the prose; if they disagree, the prose wins (and the diagram is a bug).
3. **Acceptance criteria are executable.** Put them in `verification.md` as commands
   where possible. They are the **what**; `tasks.md` is the **how**.
4. **Determinism where you can get it.** If the system can be made a pure function of
   a seed/config, tests assert exact outcomes and reviews aren't fighting flakiness.
5. **Design for extension, but scope v1 tightly.** Document the extension points
   (e.g. a module contract) without building them yet, so future work is additive.

## The workflow this template expects

```
  ┌─ interview & write the spec (human-in-the-loop, ONE time) ─┐
  │   resolve every ambiguity → spec/ + CLAUDE.md + plan.md    │
  │                  + tasks.md + verification.md              │
  └───────────────────────────┬───────────────────────────────┘
                              ▼
        autonomous build (little/no human-in-the-loop)
        /ralph  → work the tasks.md queue, fresh context each iteration
        /ship   → implement → self-verify → Codex review → local commit
        /verify → run acceptance criteria; write DONE when all green
        /deploy → build a runnable deploy/<version>/ folder
```

After the spec is in place, the loop runs against files + git + tests + the
adversarial reviewer — no PRs, no GitHub, no per-step approval.

## Anti-patterns

- A `CLAUDE.md` that tries to *be* the spec — keep it tight; link to `spec/`.
- Acceptance criteria that drift from tests — bind them via an oracle file.
- Negative invariants ("removing X still works") — prefer positive ones.
- Starting the loop with open questions — the loop will amplify them.
