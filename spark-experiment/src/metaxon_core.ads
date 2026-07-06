pragma SPARK_Mode (On);

--  Metaxon SPARK core — the GENERAL call-graph termination property.
--
--  Upgrades the self-loop experiment (metaxon_validator) to ARBITRARY
--  multi-node cycles by reasoning over REACHABILITY (transitive closure)
--  instead of enumerating elementary cycles:
--
--      edge u->v lies on a cycle  <=>  v can reach u
--      SAFE  <=>  no UNBOUNDED edge u->v has v reaching back to u
--
--  This is exactly what production `ValidateCallGraph` enforces
--  (every edge on any cycle must be bounded), but the reachability
--  formulation is tractable for a prover where DFS enumeration is not.

package Metaxon_Core with SPARK_Mode => On is

   Num_WF : constant := 8;
   subtype WF is Natural range 0 .. Num_WF - 1;

   type Bool_Matrix is array (WF, WF) of Boolean;

   type Graph is record
      Edge      : Bool_Matrix;  --  some invoke edge u->v exists
      Unbounded : Bool_Matrix;  --  some UNBOUNDED invoke edge u->v exists
   end record;

   --  Ghost specifications --------------------------------------------------

   --  R contains every direct edge of G.
   function Contains_Edges (G : Graph; R : Bool_Matrix) return Boolean is
     (for all U in WF => (for all V in WF =>
        (if G.Edge (U, V) then R (U, V))))
   with Ghost;

   --  R is closed under one composition step.
   --  Together with Contains_Edges this makes R a SUPERSET of reachability,
   --  which is the safety-critical direction: Is_Safe can never MISS a cycle.
   function Transitively_Closed (R : Bool_Matrix) return Boolean is
     (for all I in WF => (for all K in WF => (for all J in WF =>
        (if R (I, K) and then R (K, J) then R (I, J)))))
   with Ghost;

   --  Core routines ---------------------------------------------------------

   --  Transitive closure of G.Edge.
   function Closure (G : Graph) return Bool_Matrix
   with
     Global => null,
     Post   => Contains_Edges (G, Closure'Result)
               and then Transitively_Closed (Closure'Result);

   --  The general validator. PROVED equal to: no unbounded edge closes a
   --  cycle (reachability back to its own source).
   function Is_Safe (G : Graph) return Boolean
   with
     Global => null,
     Post   => Is_Safe'Result =
                 (for all U in WF => (for all V in WF =>
                    (if G.Unbounded (U, V) then not Closure (G) (V, U))));

end Metaxon_Core;
