# Counterfactual Impact Ledger — Metaxon compile-time termination checking

> The proof's worth is the failures it prevents in the *running* system. Every row
> below is an unsafe-by-construction workflow that Metaxon **rejects at validation time,
> before a single step executes** — set against what a runtime-only orchestrator
> (LangGraph, Temporal, raw agent loops) does with the *same input*: run it, burn the
> budget, and get killed by a watchdog after partial, non-transactional side effects.
>
> Each row is grounded in the production validator and the Alloy invariant that proves
> the design (`spec/metaxon.als`). Model proves it · validator enforces it · production runs it.
> (`pkg/soma/…` paths cite the origin engine's source — Metaxon originated as the "Soma"
> workflow engine; see `NOTICE.md`.)

### This is not hypothetical (row 1, with a price tag)

In **November 2025**, a production pipeline of four LangChain agents entered an unintended
loop — an Analyzer and a Verifier ping-ponging requests with **no bound on the cycle**. It ran
for **11 days and burned $47,000** before anyone noticed, caught from *billing data*. The
post-mortem: *"no per-agent budget ceiling, and no enforcement mechanism that would have
terminated the session before the next API call. They had monitoring dashboards; they did not
have pre-execution enforcement."* That is row 1 below, verbatim — a mutual-recursion cycle with
no fuel. Metaxon's validator makes that workflow **unrepresentable**: it never starts.
([source](https://dev.to/dingdawg/how-an-ai-agent-ran-up-a-47000-bill-in-11-days-and-how-to-stop-it-1fk))

| # | Counterfactual input | Runtime-only engine does | Metaxon does (at validation time) | Enforced by | Proved by (Alloy) |
|---|----------------------|--------------------------|-----------------------------------|-------------|-------------------|
| 1 | **Unbounded recursion cycle** — `A invoke B`, `B invoke A`, no `max_depth`/`timeout` on a cycle edge | Executes the mutual recursion; depth grows until token budget is exhausted or a watchdog SIGKILLs the worker mid-step | **Rejected.** *"unbounded InvokeNode in call graph cycle [A B]: A → B must have max_depth or timeout"* | `ValidateCallGraph` → `findUnboundedEdgesInCycle` (`pkg/soma/ir/callgraph.go:143-200`) | `RecursiveCallsAreBounded`, `AcyclicCallGraphTerminates` (`metaxon.als:699-714`) |
| 2 | **Unbounded self-recursion** — `A invoke A`, no bound | Spins on itself indefinitely; same death by watchdog | **Rejected** (self-loop is the 1-cycle case of #1) | `FindCycles` self-loop branch (`pkg/soma/ir/callgraph.go:101-113`) | `selfRecursive[w]` ⇒ bounded (`metaxon.als:708-714`) |
| 3 | **Unresolvable invoke target** — `A invoke "Z"`, `Z` not a known workflow | Dispatches dynamically; discovers `Z` is missing *deep in execution*, after upstream steps already fired side effects | **Rejected.** *"InvokeNode references unknown workflow \"Z\""* — the whole call graph is static (Applicative), so this is caught before run | `ValidateCallGraph` target check (`pkg/soma/ir/callgraph.go:148-155`) | `AllInvokeTargetsResolvable` (`metaxon.als:717-719`) |
| 4 | **Unbounded loop node** — `BoundedLoopNode` with no `exit_condition`, `max_iterations`, *or* `timeout` | Loops forever; the canonical "agent stuck in a tool-call loop" production incident | **Rejected.** *"unbounded loop: at least one of exit_condition, max_iterations, or timeout is required"* | `validateTermination` (`pkg/soma/ir/validator.go:101-132`) | Bounded-fixpoint property: `BoundedLoopNode` requires fuel (`metaxon.als` IR-layer header) |
| 5 | **Fake bound** — `max_depth: 0` / `max_iterations: -1` / `timeout: 0` | Treats it as no-op or as unbounded → same divergence as #1/#4, but *looks* safe in review | **Rejected.** *"max_depth must be positive, got 0"* — a non-positive bound is not a bound | `validateInvokeNodes`, `validateTermination` (`pkg/soma/ir/validator.go:83-94, 112-123`) | (enforcement-level refinement of the bound predicates) |

## Why the *layer* is the whole point

Rows 1–5 are not bugs Metaxon fixes faster. They are **states a valid Metaxon workflow cannot
be in.** A runtime-only engine treats termination/budget/recursion as observability problems —
watchdogs, kill-switches, retry caps — paid for at execution time, scaling with workflow
complexity, and *after* side effects have leaked. Metaxon moves the same guarantees ahead of
execution into the IR:

```
runtime-only:   author ──► deploy ──► RUN ──► diverge ──► watchdog kills it ──► partial state to clean up
Metaxon:        author ──► VALIDATE ──► (rejected here) ─╳   never runs
```

The contrast in one line:
**LangGraph/Temporal allow unbounded recursion with runtime-only safety; Dagster/Airflow reject
all cycles; Metaxon allows *bounded* cycles with *compile-time* termination proofs.**

## The honest seam this ledger sits on

The Alloy model proves these properties of the *design*. The validator is a *separate artifact*
that must faithfully enforce them — and nothing here mechanically welds the two. That seam is
closed at the implementation level in `spark-experiment/`: does the *validation/execution code
itself* provably reject the counterfactual and provably not diverge? (Answer: yes for the
executor and the self-loop validator; the general multi-node case is 42/44 with one named open
lemma — see its `README.md`.)

## Related work — where this sits (so the claim survives scrutiny)

Compile-time checking of agent workflows is **not** novel, and termination analysis is
decades-old PL theory — claiming "first" would get refuted on contact. A 2025–26 research
wave is converging on static agent-graph verification. The honest contribution is the *cell
none of them occupy*: **bounded cycles + machine-checked termination, dual-verified (Alloy
design + SPARK implementation), production-deployed.**

| | Cycles | Termination safety | Examples |
|---|---|---|---|
| Mainstream agent frameworks | allowed | **runtime-only** (recursion caps, watchdogs) | LangGraph (`recursion_limit`), AutoGen/CrewAI (`max_turns`), Temporal |
| Static-but-acyclic | **banned** | n/a — can't express recursion | Airflow, Dagster, **pi-taskflow** ("cycles rejected at validation"), **AGENTPROOF** (structural/reachability, *not* termination) |
| **Metaxon** | **bounded** | **compile-time proof** (Alloy + SPARK) | — *(this work)* |

- **AGENTPROOF** (arXiv 2603.20356): static agent-graph verification — but dead-ends /
  unreachable nodes / policy gates, *"focuses on structural properties rather than full
  behavioral correctness"*; does **not** verify termination of cycles. Research prototype.
- **pi-taskflow** (OSS, production-ready): static-verify-before-run incl. budget, but a strict
  **DAG** — *bans* cycles. Doesn't allow bounded recursion.
- **Agent Contracts** (arXiv 2601.08815): resource-bounded formal framework; adjacent, runtime-leaning.

**Do not claim:** novelty of the *method* (termination analysis is old), or *first* to
statically verify agent graphs (pi-taskflow / AGENTPROOF predate / parallel this, and
pi-taskflow has real OSS traction — the adoption bar is competitive). **Do claim:** the
production, dual-formally-verified, bounded-cycle point in an emerging, validated design space.
