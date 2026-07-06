# Verify the bounded-cycle termination artifact.
#
#   make fm     — model-check the Alloy design spec (12 checks + 6 runs)
#   make prove  — SPARK implementation proof
#   make run    — build + run the behavioral SPARK demo
#
# fm    needs a JDK (17+) and the Alloy dist jar (ALLOY_JAR; default .alloy/…).
# prove/run need GNAT + GNATprove (e.g. via Alire: `alr toolchain` + `alr install gnatprove`).

ALLOY_JAR ?= .alloy/org.alloytools.alloy.dist.jar
GPR       := spark-experiment/metaxon_spark_experiment.gpr

# macOS: the linker needs the SDK lib path for -lSystem (harmless/empty on Linux).
ifeq ($(shell uname),Darwin)
  RUNLINK := -largs -L$(shell xcrun --show-sdk-path)/usr/lib
endif

.PHONY: fm prove run

fm:
	ALLOY_CP=$(ALLOY_JAR) java --source 17 -cp $(ALLOY_JAR) spec/run-alloy.java spec/metaxon.als

prove:
	# Proves all SPARK units; fails on ANY unproved check except the one
	# documented, banked-open lemma (metaxon_core closure-completeness). So a
	# regression in the fully-proved units breaks the build.
	bash scripts/verify-spark.sh $(GPR)

run:
	cd spark-experiment && gprbuild -P metaxon_spark_experiment.gpr $(RUNLINK) && ./main
