# SPARK termination experiment for Metaxon

**Question under test.** Can a SPARK implementation *avoid the counterfactual*
(unbounded recursion / divergence — see `../LEDGER.md`) at **both** layers of the DSL
lifecycle, and have GNATprove *prove* it rather than test it?

- **Layer 1 — DSL validation** (compile-time gate): does the validator provably
  reject every unsafe call graph?
- **Layer 2 — DSL execution** (runtime): is the interpreter provably non-divergent?

This is the implementation-level complement to `../spec/metaxon.als`. Alloy proves the
*design* under a bounded scope (`check … for 6`). GNATprove proves the *code that
runs* — for **all** inputs.

## What the experiment claims, and how SPARK discharges it

| Layer | Claim | SPARK mechanism | Verdict |
|-------|-------|-----------------|---------|
| 1 — validation | `Is_Safe` returns true **iff** every self-recursive edge is bounded | Postcondition `Is_Safe'Result = All_Self_Loops_Bounded (G)` + loop invariant | **Provable** |
| 2 — execution | Recursive `invoke` execution **terminates** | `Subprogram_Variant => (Decreases => Remaining)` | **Provable** |
| 2 — execution | A bounded loop node **terminates** and runs exactly its fuel | `Loop_Variant => (Decreases => F)` + invariant `Ran + F = Fuel` | **Provable** |
| all | No runtime errors (overflow, range, index) on any input | GNATprove AoRTE | **Provable** |

## Status of this run — MACHINE-CHECKED ✓

Toolchain: Alire → GNAT 15.1.2 + gprbuild 26.0.1 + **GNATprove 15.1.0**, aarch64-macOS.

Behavioral (`gprbuild` + run):
```
== Layer 1: DSL validation (compile-time gate) ==
  REJECTED : unbounded self-recursion (A -> A, no fuel)   <- counterfactual avoided at validation time
  ADMITTED : bounded self-recursion   (A -> A, max_depth set)
== Layer 2: DSL execution (proven non-divergent) ==
  Execute_Invoke   : recursion bottomed out (Subprogram_Variant)
  Run_Bounded_Loop : ran 1000 iters then halted (Loop_Variant)
```

Proof (`gnatprove --level=2 --report=all`) of `metaxon_validator` — **22 checks, 0 unproved**:

| Category | Proved | Notes |
|----------|--------|-------|
| Run-time Checks (AoRTE) | 7 / 7 | no overflow / range / index errors, any input |
| Assertions (loop invariants) | 4 / 4 | |
| **Functional Contracts** | **2 / 2** | `Is_Safe'Result = All_Self_Loops_Bounded(G)` and `Ran = Fuel` |
| **Termination** | **5 / 5** | subprogram variant + loop variant + Always_Terminates |
| Data Dependencies / Init | 4 / 4 | |
| **Total** | **22 / 22** | 7 flow + 15 by CVC5; max 2 solver steps, < 1 s |

The two results that answer the question outright:
- `metaxon_validator.adb:38: info: subprogram variant proved` — recursive invoke **cannot diverge**.
- `metaxon_validator.ads:70: info: postcondition proved` — the validator's verdict **equals** the
  safety predicate, for every input graph.

## The general core (`metaxon_core`) — multi-node cycles — 42/44, one open lemma

`metaxon_validator` proves the self-loop (1-cycle) slice. `metaxon_core` lifts the validator
to **arbitrary multi-node cycles** by reasoning over reachability (transitive closure)
instead of enumerating elementary cycles:

> edge `u→v` lies on a cycle ⇔ `v` reaches `u`  ·  **safe ⇔ no *unbounded* edge `u→v` has `v` reaching back to `u`**

Proof (`gnatprove --level=2 -u metaxon_core.adb`) — **42 / 44 checks proved**:

| Category | Result |
|----------|--------|
| `Is_Safe` functional postcondition (`metaxon_core.ads:58`) | **proved** — general validator logic correct over the closure |
| `Contains_Edges` (closure ⊇ direct edges) | **proved** |
| Run-time Checks (AoRTE) | **7 / 7 proved** |
| Termination | **9 / 9 proved** |
| **`Transitively_Closed` — closure completeness** (`metaxon_core.adb:22`, `ads:51`) | **the 2 unproved — one root cause** |

**Honest status.** Self-loops and executor non-divergence are *fully* proved. The general
validator's **logic is proved correct relative to the closure**, and the closure is proved to
**contain every direct edge** — but proving it captures *every multi-hop transitive path*
(the Warshall completeness invariant) is the single open obligation. That lemma is the
known-hard graph-reachability proof (ghost path-existence predicates + lemma procedures, or a
vendored verified closure); it is the precise frontier where "compile-time, all-inputs" for
the general case currently stops. We bank 42/44 with the wall named — more credible than a
hand-waved 100%, and it locates exactly what the deep proof would have to establish.

## Run it

```sh
# behavioral
gprbuild -P metaxon_spark_experiment.gpr && ./main
# proof (AoRTE + contracts + variants)
gnatprove -P metaxon_spark_experiment.gpr --level=2 --report=all
```

Needs the SPARK toolset (GNAT + GNATprove), most easily via [Alire](https://alire.ada.dev):
`alr toolchain --select gnat_native gprbuild` + `alr install gnatprove`.
