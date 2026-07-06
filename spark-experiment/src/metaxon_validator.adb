pragma SPARK_Mode (On);

package body Metaxon_Validator
  with SPARK_Mode => On
is

   ------------------------------------------------------------------
   --  LAYER 1 — validation
   ------------------------------------------------------------------

   function Is_Safe (G : Call_Graph) return Boolean is
   begin
      for I in 1 .. G.N loop
         --  Everything scanned so far is safe. GNATprove uses this to
         --  discharge the postcondition on the fall-through path.
         pragma Loop_Invariant
           (for all J in 1 .. I - 1 =>
              (if Self_Loop (G.Edges (J)) then G.Edges (J).Has_Bound));

         if Self_Loop (G.Edges (I)) and then not G.Edges (I).Has_Bound then
            return False;   --  unbounded self-recursion: counterfactual rejected
         end if;
      end loop;
      return True;
   end Is_Safe;

   ------------------------------------------------------------------
   --  LAYER 2 — execution
   ------------------------------------------------------------------

   procedure Execute_Invoke (Wf : Workflow_Id; Remaining : Depth_Type) is
   begin
      if Remaining = 0 then
         return;                       --  fuel exhausted: bottom out
      end if;
      --  Each recursive call strictly decreases Remaining; the
      --  Subprogram_Variant makes GNATprove prove this recursion halts.
      Execute_Invoke (Wf, Remaining - 1);
   end Execute_Invoke;

   procedure Run_Bounded_Loop (Fuel : Fuel_Type; Ran : out Fuel_Type) is
      F : Fuel_Type := Fuel;
   begin
      Ran := 0;
      while F > 0 loop
         pragma Loop_Invariant (Ran + F = Fuel);   --  conservation
         pragma Loop_Variant (Decreases => F);     --  proves termination
         F   := F - 1;
         Ran := Ran + 1;
      end loop;
   end Run_Bounded_Loop;

end Metaxon_Validator;
