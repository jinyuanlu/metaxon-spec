///usr/bin/env java --source 17 -cp "${ALLOY_CP:?Set ALLOY_CP to the Alloy dist jar path}" "$0" "$@"; exit $?

import edu.mit.csail.sdg.alloy4.A4Reporter;
import edu.mit.csail.sdg.ast.Command;
import edu.mit.csail.sdg.ast.Module;
import edu.mit.csail.sdg.parser.CompUtil;
import edu.mit.csail.sdg.translator.A4Options;
import edu.mit.csail.sdg.translator.A4Solution;
import edu.mit.csail.sdg.translator.TranslateAlloyToKodkod;
import kodkod.engine.satlab.SATFactory;

/**
 * Headless Alloy checker — runs all 'check' and 'run' commands in a .als file.
 * Usage: ./run-alloy.java spec/soma.als
 */
public class run_alloy {
    public static void main(String[] args) throws Exception {
        if (args.length == 0) {
            System.err.println("Usage: ./run-alloy.java <file.als>");
            System.exit(1);
        }

        String path = args[0];
        System.out.println("Loading: " + path);

        A4Reporter reporter = new A4Reporter();
        Module world = CompUtil.parseEverything_fromFile(reporter, null, path);

        A4Options opts = new A4Options();
        opts.solver = SATFactory.DEFAULT;

        int checks = 0, passed = 0, failed = 0;
        int runs = 0, sat = 0;

        for (Command cmd : world.getAllCommands()) {
            System.out.printf("\n── %s: %s (scope %d) ──\n",
                cmd.check ? "check" : "run", cmd.label, cmd.overall);

            A4Solution sol = TranslateAlloyToKodkod.execute_command(
                reporter, world.getAllReachableSigs(), cmd, opts);

            if (cmd.check) {
                checks++;
                if (!sol.satisfiable()) {
                    System.out.println("  PASS (no counterexample found)");
                    passed++;
                } else {
                    System.out.println("  FAIL — counterexample exists:");
                    System.out.println(sol.toString());
                    failed++;
                }
            } else {
                runs++;
                if (sol.satisfiable()) {
                    System.out.println("  SAT (instance found)");
                    sat++;
                } else {
                    System.out.println("  UNSAT (no instance — overconstrained?)");
                }
            }
        }

        System.out.println("\n════════════════════════════════");
        System.out.printf("Checks: %d passed, %d failed (of %d)\n", passed, failed, checks);
        System.out.printf("Runs:   %d sat (of %d)\n", sat, runs);
        System.out.println("════════════════════════════════");

        System.exit(failed > 0 ? 1 : 0);
    }
}
