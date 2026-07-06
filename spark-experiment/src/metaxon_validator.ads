--  Metaxon DSL — SPARK termination experiment
--
--  Question under test: can a SPARK implementation *avoid the counterfactual*
--  (unbounded recursion / divergence) at BOTH layers of the DSL lifecycle:
--    Layer 1 — DSL validation  (compile-time gate: reject unsafe call graphs)
--    Layer 2 — DSL execution   (runtime: provably non-divergent interpreter)
--
--  Unlike Alloy (which model-checks an abstract model under a bounded scope,
--  `check ... for 6`), GNATprove discharges these contracts for ALL inputs.

pragma SPARK_Mode (On);

package Metaxon_Validator
  with SPARK_Mode => On
is

   --------------------------------------------------------------------
   --  Call-graph model.
   --  Vertices are workflow ids; edges are individual InvokeNodes.
   --  The graph is fully static (the IR's Applicative property), which
   --  is exactly what makes compile-time checking possible.
   --------------------------------------------------------------------

   subtype Workflow_Id is Natural range 0 .. 31;

   --  One InvokeNode = one directed edge caller -> callee.
   --  Has_Bound mirrors `MaxDepth /= nil || Timeout /= nil` in the Go IR.
   type Edge is record
      Caller    : Workflow_Id := 0;
      Callee    : Workflow_Id := 0;
      Has_Bound : Boolean     := False;
   end record;

   Max_Edges : constant := 64;
   subtype Edge_Count is Natural  range 0 .. Max_Edges;
   subtype Edge_Index is Positive range 1 .. Max_Edges;
   type Edge_Array is array (Edge_Index) of Edge;

   type Call_Graph is record
      N     : Edge_Count := 0;
      Edges : Edge_Array;
   end record;

   --  Spec-level meaning, usable in code and contracts.
   --  A self-loop edge is the simplest cycle: a workflow that invokes
   --  itself. Mirrors Alloy `selfRecursive[w]` for the 1-cycle case.
   function Self_Loop (E : Edge) return Boolean is
     (E.Caller = E.Callee);

   --  The safety predicate the validator is REQUIRED to compute:
   --  every self-loop edge carries a termination bound.
   --  Mirrors Alloy `RecursiveCallsAreBounded` restricted to 1-cycles.
   function All_Self_Loops_Bounded (G : Call_Graph) return Boolean is
     (for all I in 1 .. G.N =>
        (if Self_Loop (G.Edges (I)) then G.Edges (I).Has_Bound));

   --------------------------------------------------------------------
   --  LAYER 1 — DSL validation (compile-time gate).
   --
   --  PROVED: the boolean the validator returns is EXACTLY the safety
   --  predicate — so an unbounded self-recursive workflow can never be
   --  admitted, for any input graph. This is the spec->implementation
   --  gap closed at the validator: not "we model-checked the design",
   --  but "the code that runs is proved to match it".
   --------------------------------------------------------------------

   function Is_Safe (G : Call_Graph) return Boolean
     with
       Global => null,
       Post   => (Is_Safe'Result = All_Self_Loops_Bounded (G));

   --------------------------------------------------------------------
   --  LAYER 2 — DSL execution (runtime, proven non-divergent).
   --
   --  The counterfactual at runtime IS divergence. These two routines
   --  model the only two ways a Metaxon workflow can iterate — recursive
   --  invoke, and a bounded loop node — and GNATprove proves each one
   --  TERMINATES (Subprogram_Variant / Loop_Variant). The interpreter
   --  structurally cannot spin.
   --------------------------------------------------------------------

   Max_Depth : constant := 16;
   subtype Depth_Type is Natural range 0 .. Max_Depth;

   --  Models bounded recursive cross-workflow invoke.
   procedure Execute_Invoke (Wf : Workflow_Id; Remaining : Depth_Type)
     with
       Global             => null,
       Subprogram_Variant => (Decreases => Remaining);

   subtype Fuel_Type is Natural range 0 .. 100_000;

   --  Models a BoundedLoopNode driven by fuel (max_iterations).
   procedure Run_Bounded_Loop (Fuel : Fuel_Type; Ran : out Fuel_Type)
     with
       Global => null,
       Post   => Ran = Fuel;

end Metaxon_Validator;
