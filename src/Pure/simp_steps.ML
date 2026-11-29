(*  Title:      Pure/simp_steps.ML
    Author:     Qiyuan Xu

A bound on the number of simplifier steps.

A step is a change of the term that the simplifier has made: a rule instance
applied, given or made by a simproc, a conditional one once its conditions are
proved (Raw_Simplifier.rewritec); or a congruence rule or procedure applied
that changed the term (congc).  An attempt that changes nothing is no step,
and neither is a beta step, which always ends.  So a bound ends every
simplification that keeps changing the term, but not work that changes
nothing: conditional rules whose conditions fail, again and again down to
simp_depth_limit; simprocs that fail; a looper that keeps making subgoals on
which nothing is changed, which nothing ends, as without the bound.

A bounded run "limited N f ctxt" gives f a context with a new step counter in
front of the open counters of ctxt.  The simplifier counts each step on every
open counter of its context.  A step is refused by EXCEEDED when one of them
has counted its bound; the refused step is still counted once, so that this
counter has reached its bound (bound + 1), and it refuses every later step
while it is open.  Without an open counter nothing is counted.

A meter "meter ctxt" is a counter without a bound in front of the open
counters of ctxt: it counts as they do, refuses nothing, and is never closed.
*)

signature SIMP_STEPS =
sig
  exception EXCEEDED
  val limited: int -> (Proof.context -> 'a) -> Proof.context -> 'a option
  val meter: Proof.context -> Proof.context * (unit -> int)
  val step: Proof.context -> unit
  val charge: int -> Proof.context -> unit
  val room: Proof.context -> int option
  val count: Proof.context -> int option
  val inherit: Proof.context -> Proof.context -> Proof.context
  val uncounted: Proof.context -> Proof.context
end;

structure Simp_Steps: SIMP_STEPS =
struct

exception EXCEEDED;


(* step counters *)

(*steps < 0: closed; steps = bound + 1: has reached its bound; without a
  bound: a meter*)
type counter = {bound: int option, steps: int Unsynchronized.ref};

fun is_open ({steps, ...}: counter) = ! steps >= 0;

(*the steps that a counter takes before it refuses one; negative: it has
  reached its bound*)
fun room_of ({bound, steps}: counter) = Option.map (fn b => b - ! steps) bound;

fun has_reached_bound counter =
  (case room_of counter of SOME n => n < 0 | NONE => false);

(*the counters of the enclosing bounded runs and the meters, innermost first*)
structure Data = Proof_Data
(
  type T = counter list;
  fun init _ = [];
);

val open_counters = filter is_open o Data.get;

(*with a new counter in front of the open ones*)
fun add_counter counter ctxt = Data.put (counter :: open_counters ctxt) ctxt;


(* counting *)

fun least_room counters =
  (case map_filter room_of counters of
    [] => NONE
  | rooms => SOME (foldl1 Int.min rooms));

(*the greatest k that charge takes without EXCEEDED: the steps before the
  refused one; negative: a counter has reached its bound; NONE: no open
  counter has a bound, nothing is refused*)
val room = least_room o open_counters;

(*k steps, up to the first refused one, which counts unless a counter has
  already reached its bound; all open counters change by the same amount*)
fun charge k ctxt =
  let
    val counters = open_counters ctxt;
    fun add n =
      List.app (fn {steps, ...}: counter => steps := ! steps + n) counters;
  in
    (case least_room counters of
      NONE => add k
    | SOME n =>
        if n < 0 then raise EXCEEDED
        else if n >= k then add k
        else (add (n + 1); raise EXCEEDED))
  end;

val step = charge 1;

(*the innermost open counter*)
fun count ctxt =
  (case open_counters ctxt of
    {steps, ...} :: _ => SOME (! steps)
  | [] => NONE);

fun inherit from = Data.put (open_counters from);

(*without a counter: nothing is counted, and nothing refused*)
val uncounted = Data.put [];


(* bounded runs *)

(*The result depends on the counters only: EXCEEDED if an enclosing counter
  has reached its bound, NONE if only the new one has, otherwise the result
  of f.  Interrupts pass.*)
fun limited bound f ctxt =
  let
    (*open only while f runs*)
    val steps = Unsynchronized.ref ~1;
    val ctxt' = add_counter {bound = SOME bound, steps = steps} ctxt;
    val (result, n) =
      Unsynchronized.setmp steps 0
        (fn () => let val result = Exn.result f ctxt' in (result, ! steps) end)
        ();
  in
    if exists has_reached_bound (open_counters ctxt) then raise EXCEEDED
    else if n > bound then NONE
    else SOME (Exn.release result)
  end;


(* meters *)

(*the context that counts on a new meter too, and the steps the meter has
  counted*)
fun meter ctxt =
  let val steps = Unsynchronized.ref 0
  in (add_counter {bound = NONE, steps = steps} ctxt, fn () => ! steps) end;

end;
