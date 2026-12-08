# Metaxon — bounded-cycle termination proofs for agent workflows

[![verify](https://github.com/jinyuanlu/metaxon-spec/actions/workflows/verify.yml/badge.svg)](https://github.com/jinyuanlu/metaxon-spec/actions/workflows/verify.yml)

**Most agent-orchestration systems treat non-termination as a runtime problem — watchdogs,
recursion caps, budget kill-switches. This is a formal specification of the alternative: push
termination *ahead of execution* into the IR, so an unsafe-by-construction workflow is rejected
before it runs. Machine-checked in Alloy (design) and SPARK (implementation), on a system in
production.**

`✓ 12 structural invariants model-checked (Alloy)` · `✓ executor non-divergence proved (SPARK)`
· `✓ general validator logic proved, 42/44 VCs (SPARK)` · `Apache-2.0`

---

## The one-paragraph pitch

| Engine | Cycles | Termination safety |
|---|---|---|
| LangGraph, AutoGen, CrewAI, Temporal | allowed | **runtime-only** — `recursion_limit`, `max_turns`, watchdogs |
| Airflow, Dagster, pi-taskflow | **rejected** | n/a — can't express loops at all |
| **Metaxon** | **bounded** | **compile-time proof** |

LangGraph/Temporal let agents recurse and catch divergence at runtime (after the budget is
spent). Airflow/Dagster ban cycles outright (so they can't express bounded iteration). The
third option — *allow bounded cycles and prove they terminate before running* — is the cell
this work occupies.

## Why it matters (the stakes are real and current)

In November 2025 a production pipeline of four LangChain agents entered an unbounded loop and
ran **11 days, burning $47,000**, caught only from billing data. The post-mortem: *"they had
monitoring dashboards; they did not have pre-execution enforcement."* That is the entire thesis
in one incident — runtime guardrails fire *after* the damage. A compile-time check makes that
workflow **unrepresentable**: it never starts. The full catalogue of what gets rejected, mapped
to the production validator and the formal invariants, is in [`LEDGER.md`](./LEDGER.md).

## What is actually proved

The guarantee lives at three levels — design, implementation, and production enforcement.

**Design — Alloy (`spec/metaxon.als`).** 12 structural invariants, model-checked. The termination
core, each invariant translating a plain-English guarantee into a machine-checked claim:

| Guarantee (plain English) | Alloy invariant | A violation would mean |
|---|---|---|
| Every acyclic call graph halts | `AcyclicCallGraphTerminates` | an agent that runs until a watchdog kills it |
| Every recursive cycle declares a bound | `RecursiveCallsAreBounded` | mutual recursion with no fuel — unbounded burn |
| Every `invoke` target resolves statically | `AllInvokeTargetsResolvable` | a call into the void, found mid-run after side effects |
| A branch always has ≥1 case | `BranchNeverEmpty` | a decision point that can't proceed |
| Compilation drops/invents nothing | `CompilationIsTotal` / `…PreservesIdentity` | the thing that runs ≠ the thing you wrote |

**Implementation — SPARK + GNATprove (`spark-experiment/`).** Alloy proves the *model*; nothing
forces the *code* to match it. So the validator/executor are re-implemented in SPARK and proved
at the implementation level, for all inputs (not Alloy's bounded scope):

- **Executor non-divergence — fully proved.** The two ways a workflow iterates (recursive
  `invoke`, bounded loop) carry `Subprogram_Variant` / `Loop_Variant`; GNATprove proves each
  *terminates*. Divergence — the runtime counterfactual — becomes a compile-time impossibility.
- **Self-loop validator — fully proved (22/22).** `Is_Safe'Result = (every self-recursive edge
  is bounded)`, proved as a postcondition: the verdict *equals* the safety predicate.
- **General multi-node validator — 42/44, one open lemma.** Reachability-based: *safe ⇔ no
  unbounded edge `u→v` has `v` reaching back to `u`*. The validator logic and edge-containment
  are proved; the single open obligation is the Warshall transitive-closure *completeness*
  invariant (the known-hard graph-reachability proof). Banked with the wall named — see
  `spark-experiment/README.md`.

**Production.** The validator runs in production beneath supervisory agent workflows. (The
bounded cross-workflow recursion capability ships and is dual-verified; promoting a production
workflow onto recursive `invoke` is in progress.)

## Run it

```sh
make fm       # Alloy: 12 checks + 6 runs on spec/metaxon.als (needs a JDK + Alloy jar)
make prove    # SPARK: metaxon_validator + executor gate; metaxon_core reported (42/44)
make run      # behavioral SPARK demo
```

Both run in CI on every push (`.github/workflows/verify.yml`): the Alloy checks and the
fully-proved SPARK units **gate** the build, so "machine-checked" is a clickable green badge,
not a self-assertion. `metaxon_core`'s general proof is reported but non-gating (its one open
lemma is documented, not hidden).

## Where this sits (honest positioning)

Compile-time agent-graph verification is an **emerging field, not a novel idea here** — and
termination analysis is decades-old PL theory. A 2025–26 research wave (AGENTPROOF, pi-taskflow,
Agent Contracts) is converging on it. What this work contributes is the cell none of them
occupy: **bounded cycles + machine-checked termination, dual-verified (Alloy + SPARK),
production-deployed.** AGENTPROOF does structural/reachability checks but *not* termination;
pi-taskflow is a strict DAG that *bans* cycles. Full comparison in [`LEDGER.md`](./LEDGER.md).

## Honest boundaries

- The general-validator soundness rests on one **unproved lemma** (closure completeness); it is
  named, not hidden. Self-loops and executor non-divergence are fully proved.
- SPARK proves *body satisfies contract*; whether the contract encodes the Alloy invariant is
  human-authored — but it's one reviewable expression function, not 5,000 lines of code.
- Not a claim of *first* or of method novelty. A claim of a *production, formally-verified*
  point in a validated design space.

## Provenance & license

Apache-2.0. Origin, authorship, and permission are recorded in [`NOTICE.md`](./NOTICE.md);
this repository is citable via [`CITATION.cff`](./CITATION.cff).

For checking plain-English properties on every pull request with property-based tests, Kani, Verus, and TLA+, see [proob](https://proob.ai) ([proob-ai/proob](https://github.com/proob-ai/proob)).
