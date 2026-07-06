#!/usr/bin/env bash
# Prove the SPARK sources and gate on regressions.
#
# gnatprove caches results and suppresses per-check stdout on re-runs, so grepping
# stdout is unreliable. We parse the authoritative summary it rewrites every run:
# <obj>/gnatprove/gnatprove.out.
#
# Policy: exactly ONE subprogram may be partially "not proved" — Metaxon_Core.Closure,
# whose transitive-closure completeness invariant is the documented, banked-open
# lemma (see spark-experiment/README.md). Any other "not proved" fails the build,
# so a regression in the fully-proved units (metaxon_validator, executor, Is_Safe,
# AoRTE, termination) breaks CI.
set -euo pipefail

GPR="${1:-spark-experiment/metaxon_spark_experiment.gpr}"
OUT="$(dirname "$GPR")/obj/gnatprove/gnatprove.out"
ALLOWED='Metaxon_Core\.Closure'          # the one documented open lemma
REQUIRED_UNITS=(metaxon_validator metaxon_core)

# -U analyzes ALL units in the project. Without it, gnatprove only analyzes the
# main's dependency closure — and nothing `with`s metaxon_core, so it would be
# silently skipped: a false pass.
gnatprove -P "$GPR" -U --level=2 --report=all >/dev/null 2>&1 || true

if [ ! -f "$OUT" ]; then
  echo "FAIL: gnatprove produced no summary at $OUT"; exit 1
fi

echo "── SPARK proof summary ──"
grep -E '^(SPARK Analysis|Run-time|Assertions|Functional|Termination|Data|Total)' "$OUT" || true
echo

# Coverage guard: a unit that fails to compile is simply not analyzed, produces no
# "not proved" line, and would slip through. Require each unit to appear.
for unit in "${REQUIRED_UNITS[@]}"; do
  if ! grep -q "in unit $unit" "$OUT"; then
    echo "FAIL: unit '$unit' was not analyzed (compile error or coverage gap)"; exit 1
  fi
done

unexpected=$(grep -E 'not proved' "$OUT" | grep -vE "$ALLOWED" || true)
if [ -n "$unexpected" ]; then
  echo "FAIL: unproved checks beyond the documented closure-completeness lemma:"
  printf '%s\n' "$unexpected"
  exit 1
fi
echo "OK: ${REQUIRED_UNITS[*]} analyzed; all proved except the documented open lemma (Metaxon_Core.Closure)."
