# NOTICE — origin, authorship, and permission

## What this is

A formal specification and machine-checked proofs of a **compile-time termination-checking
design for agent-orchestration workflows** — bounded cycles in the call graph with statically
verified fuel, rejected before execution rather than caught at runtime. Published here as
**Metaxon**.

## Origin and authorship

- The Alloy specification (`spec/metaxon.als`), TLA+ companion (`spec/metaxon.tla`), and the
  design they describe were authored by **Jinyuan Lu**. They originated in work on a production
  workflow engine internally named **Soma**, developed at **G123, Inc.** (github.com/G123-jp);
  *Metaxon* is the name under which that formal design is published here.
- This is day-job work that the employer does not restrict from being open-sourced; it is
  released under the author's own name.
- The **SPARK experiment** (`spark-experiment/`) is an **independent, clean-room implementation**
  authored for this repository. It reimplements and machine-checks the termination properties
  and **shares no source** with the production codebase.
- Production-code citations in `LEDGER.md` use `pkg/soma/…` paths, which refer to that origin
  engine's (private) source and are provided as **evidence pointers, not files in this repo**.

## Scope of disclosure

No proprietary business logic, customer data, credentials, or internal system details are
included. The specification models only the **abstract call-graph / IR structure** and its
termination invariants. (`spec/metaxon.als` was independently confirmed to contain no
proprietary identifiers.)

## Copyright and license

Copyright © 2026 Jinyuan Lu. Portions describe designs developed at G123, Inc.
Licensed under the **Apache License, Version 2.0** — see `LICENSE`.

## Honesty notes (surfaced, not hidden)

- This is **not** a claim of novelty of method (termination analysis is decades-old PL theory)
  nor of being *first* to statically verify agent workflows (see the related-work section of
  `LEDGER.md`). It is the production, dual-formally-verified, bounded-cycle point in an emerging
  design space.
- The general-validator soundness rests on one **named open lemma** (transitive-closure
  completeness); the self-loop validator and executor non-divergence are fully proved.
