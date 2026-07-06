--  Behavioral driver — runs the counterfactual cases through both layers.
--  (Compiles/runs with plain GNAT; the proof obligations are discharged
--   separately by `gnatprove -P metaxon_spark_experiment.gpr`.)

with Ada.Text_IO; use Ada.Text_IO;
with Metaxon_Validator; use Metaxon_Validator;

procedure Main is

   procedure Report (Name : String; G : Call_Graph) is
   begin
      if Is_Safe (G) then
         Put_Line ("  ADMITTED : " & Name);
      else
         Put_Line ("  REJECTED : " & Name
                   & "   <- counterfactual avoided at validation time");
      end if;
   end Report;

   Unbounded_Self : Call_Graph;
   Bounded_Self   : Call_Graph;
   Ran            : Fuel_Type;
begin
   Put_Line ("== Layer 1: DSL validation (compile-time gate) ==");

   --  Counterfactual #2 from the ledger: workflow 3 invokes itself, no fuel.
   Unbounded_Self.N := 1;
   Unbounded_Self.Edges (1) := (Caller => 3, Callee => 3, Has_Bound => False);
   Report ("unbounded self-recursion (A -> A, no fuel)", Unbounded_Self);

   --  Same shape, but bounded — must be admitted.
   Bounded_Self.N := 1;
   Bounded_Self.Edges (1) := (Caller => 3, Callee => 3, Has_Bound => True);
   Report ("bounded self-recursion   (A -> A, max_depth set)", Bounded_Self);

   New_Line;
   Put_Line ("== Layer 2: DSL execution (proven non-divergent) ==");

   Execute_Invoke (Wf => 3, Remaining => Max_Depth);
   Put_Line ("  Execute_Invoke   : recursion bottomed out (Subprogram_Variant)");

   Run_Bounded_Loop (Fuel => 1000, Ran => Ran);
   Put_Line ("  Run_Bounded_Loop : ran" & Fuel_Type'Image (Ran)
             & " iters then halted (Loop_Variant)");
end Main;
