(*  Title:      Pure/simp_stats.ML
    Author:     Qiyuan Xu

Counters of the work of the simplifier, for measurements (extended_cong).

A context carries counters only inside "counting f ctxt": they count the
simplifications made with the context given to f and those nested under
them.  Elsewhere get gives NONE, and every count is one tag test.  Updates
are unsynchronized: one simplification runs in one thread.
*)

signature SIMP_STATS =
sig
  datatype counter =
    Simp_Calls | Visits | Differences | Skips | Recorded_Skips |
    Selections | Selection_Hits | Reselections | Candidates | Attempts | Taken |
    Applications | Instances | Combinations |
    Condition_Proofs | Condition_Failures | Condition_Cache_Hits |
    Refl_Trans_Proofs | Refl_Trans_Failures | Engine_Questions | Normal_Forms |
    Eq_Steps | Relation_Steps | Relation_Rule_Tries |
    Restarts | Refused_Starts | Weakened_Marks | Left_Terms
  datatype timer = Condition_Time | Refl_Trans_Time
  type T
  val get: Proof.context -> T option
  val tick: T option -> counter -> unit
  val add: T option -> counter -> int -> unit
  val timed: T option -> timer -> (unit -> 'a) -> 'a
  val counting: (Proof.context -> 'a) -> Proof.context -> 'a * (string * int) list
end;

structure Simp_Stats: SIMP_STATS =
struct

datatype counter =
  Simp_Calls | Visits | Differences | Skips | Recorded_Skips |
  Selections | Selection_Hits | Reselections | Candidates | Attempts | Taken |
  Applications | Instances | Combinations |
  Condition_Proofs | Condition_Failures | Condition_Cache_Hits |
  Refl_Trans_Proofs | Refl_Trans_Failures | Engine_Questions | Normal_Forms |
  Eq_Steps | Relation_Steps | Relation_Rule_Tries |
  Restarts | Refused_Starts | Weakened_Marks | Left_Terms;

datatype timer = Condition_Time | Refl_Trans_Time;

(*the order of the report*)
fun index Simp_Calls = 0
  | index Visits = 1
  | index Differences = 2
  | index Skips = 3
  | index Recorded_Skips = 4
  | index Selections = 5
  | index Selection_Hits = 6
  | index Reselections = 7
  | index Candidates = 8
  | index Attempts = 9
  | index Taken = 10
  | index Applications = 11
  | index Instances = 12
  | index Combinations = 13
  | index Condition_Proofs = 14
  | index Condition_Failures = 15
  | index Condition_Cache_Hits = 16
  | index Refl_Trans_Proofs = 17
  | index Refl_Trans_Failures = 18
  | index Engine_Questions = 19
  | index Normal_Forms = 20
  | index Eq_Steps = 21
  | index Relation_Steps = 22
  | index Relation_Rule_Tries = 23
  | index Restarts = 24
  | index Refused_Starts = 25
  | index Weakened_Marks = 26
  | index Left_Terms = 27;

val counter_names =
  ["simp_calls", "visits", "differences", "skips", "recorded_skips",
   "selections", "selection_hits", "reselections", "candidates", "attempts", "taken",
   "applications", "instances", "combinations",
   "condition_proofs", "condition_failures", "condition_cache_hits",
   "refl_trans_proofs", "refl_trans_failures", "engine_questions", "normal_forms",
   "eq_steps", "relation_steps", "relation_rule_tries",
   "restarts", "refused_starts", "weakened_marks", "left_terms"];

fun timer_index Condition_Time = 0
  | timer_index Refl_Trans_Time = 1;

val timer_names = ["condition_us", "refl_trans_us"];

(*micros: per timer, of the outermost calls; depth: per timer, the calls open*)
type T = {counts: int Array.array, micros: int Array.array, depth: int Array.array};

structure Data = Proof_Data
(
  type T = T option;
  fun init _ = NONE;
);

val get = Data.get;

fun add NONE _ _ = ()
  | add (SOME ({counts, ...}: T)) c n =
      let val i = index c in Array.update (counts, i, Array.sub (counts, i) + n) end;

fun tick stats c = add stats c 1;

fun timed NONE _ f = f ()
  | timed (SOME ({micros, depth, ...}: T)) t f =
      let
        val i = timer_index t;
        val d = Array.sub (depth, i);
        val start = if d = 0 then SOME (Time.now ()) else NONE;
        val _ = Array.update (depth, i, d + 1);
        val result = Exn.capture0 f ();
        val _ = Array.update (depth, i, d);
        val _ =
          (case start of
            SOME t0 =>
              Array.update (micros, i,
                Array.sub (micros, i) + Int.fromLarge (Time.toMicroseconds (Time.now () - t0)))
          | NONE => ());
      in Exn.release result end;

(*f with new counters, all zero; its result and every counter by name.  An exception of f
  passes.*)
fun counting f ctxt =
  let
    val stats: T =
     {counts = Array.array (length counter_names, 0),
      micros = Array.array (length timer_names, 0),
      depth = Array.array (length timer_names, 0)};
    val result = f (Data.put (SOME stats) ctxt);
    fun values names arr = map_index (fn (i, name) => (name, Array.sub (arr, i))) names;
  in (result, values counter_names (#counts stats) @ values timer_names (#micros stats)) end;

end;
