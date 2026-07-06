pragma SPARK_Mode (On);

package body Metaxon_Core with SPARK_Mode => On is

   ------------------------------------------------------------------
   --  Transitive closure (Warshall).
   --  Contains_Edges is monotone-preserved (we only ever set True).
   --  Transitively_Closed is the deep Warshall-correctness obligation.
   ------------------------------------------------------------------

   function Closure (G : Graph) return Bool_Matrix is
      R : Bool_Matrix := G.Edge;
   begin
      for K in WF loop
         pragma Loop_Invariant (Contains_Edges (G, R));
         --  After intermediates < K, every 2-step path through a settled
         --  pivot is already direct (the Warshall path characterization).
         pragma Loop_Invariant
           (for all I in WF => (for all J in WF =>
              (for all P in WF =>
                 (if P < K and then R (I, P) and then R (P, J)
                  then R (I, J)))));
         for I in WF loop
            pragma Loop_Invariant (Contains_Edges (G, R));
            for J in WF loop
               pragma Loop_Invariant (Contains_Edges (G, R));
               if R (I, K) and then R (K, J) then
                  R (I, J) := True;
               end if;
            end loop;
         end loop;
      end loop;
      return R;
   end Closure;

   ------------------------------------------------------------------
   --  General validator over the closure.
   ------------------------------------------------------------------

   function Is_Safe (G : Graph) return Boolean is
      R : constant Bool_Matrix := Closure (G);
   begin
      for U in WF loop
         pragma Loop_Invariant
           (for all U2 in WF => (for all V2 in WF =>
              (if U2 < U and then G.Unbounded (U2, V2) then not R (V2, U2))));
         for V in WF loop
            pragma Loop_Invariant
              (for all U2 in WF => (for all V2 in WF =>
                 (if U2 < U and then G.Unbounded (U2, V2)
                  then not R (V2, U2))));
            pragma Loop_Invariant
              (for all V2 in WF =>
                 (if V2 < V and then G.Unbounded (U, V2)
                  then not R (V2, U)));
            if G.Unbounded (U, V) and then R (V, U) then
               return False;
            end if;
         end loop;
      end loop;
      return True;
   end Is_Safe;

end Metaxon_Core;
