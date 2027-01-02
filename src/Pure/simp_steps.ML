(*  Title:      Pure/simp_steps.ML
    Author:     Qiyuan Xu

Bounds on the number of counted events, and the bounds on the steps and on
the work of the simplifier.

Each kind of event has its own counters and its own exception EXCEEDED: an
instance of the functor Bounded_Count.  Below, the counters of a context are
those of one kind.

A bounded run "limited N f ctxt" gives f a context with a new counter in
front of the open counters of ctxt.  Each event counts on every open counter
of its context.  An event is refused by EXCEEDED when one of them has counted
its bound; the refused event is still counted once, so that this counter has
reached its bound (bound + 1), and it refuses every later event while it is
open.  Without an open counter nothing is counted.

Work that is known not to end within n events need not be done:
"reach_bound n ctxt" ends it as the innermost bound with room for at most n
events would, and no other counter counts anything.

A meter "meter ctxt" is a counter without a bound in front of the open
counters of ctxt: it counts as they do, refuses nothing, and is never closed.

A bounded run alone, "limited_alone N f ctxt" or "counting_alone N f ctxt",
gives f a context with a new counter in place of the open counters of ctxt,
meters included.

A bounded run outside another one, "limited_outside from N f ctxt", gives f a
context with a new counter in place of the counter of that one: the bounded
run that gave its f the context from.  Every other open counter of ctxt stays,
also one opened inside that run.

Only these two kinds of bounded run take an open counter away (inherit only
adds), each with a new counter in its place.  So an event on a context derived
from the one that a bounded run gave counts, while these runs last, on the
counter of that run, or on the counter of a bounded run inside it that is alone
or outside another one.

Simp_Steps is the instance for the steps of the simplifier.  A step is a
change of the term that the simplifier has made: a rule instance applied,
given or made by a simproc, a conditional one once its conditions are proved
(Raw_Simplifier.rewritec); or a congruence rule or procedure applied that
changed the term (congc).  An attempt that changes nothing is no step, and
neither is a beta step, which always ends.  So a bound ends every
simplification that keeps changing the term, but not work that changes
nothing.

Simp_Visits is the instance for the work of the simplifier.  Its events are

- the visits: each time the simplifier enters a term at a position (subc in
  Raw_Simplifier.bottomc); after a step of rewritec and after a beta step it
  enters the result, but for the parts that the skeleton marks as normal;
- the nodes (size_of_term) of the term with which each call of the simplifier
  (Raw_Simplifier.rewrite_cterm) begins; simp makes a call for a subgoal, for
  each subgoal that a looper makes, and for each attempt at a condition of a
  rewrite rule or a premise of a congruence rule;
- the nodes by which a step or a beta step makes the term larger;
- two events for each simproc called (Raw_Simplifier.rewritec), whether it
  gives a rule or not; a congruence procedure counts nothing itself.

The nodes count since the parts of a term that are not visited, being in
normal form or left alone by a congruence rule, cost time too.  The number
for a simproc is measured: with two to four the count follows the time about
equally well, and two needs the smallest bounds.  It is not the time of a
simproc: nearly all calls of simprocs are those of two of HOL's record package,
whose patterns match every term, so they mark the positions where no rule
applies.

A simplification without end makes visits without end.  So a bound ends every
simplification, but for a single ML function that does not return (a simproc,
congruence procedure, solver, looper, subgoaler, mksimps function or handler,
or term order).
*)

signature BOUNDED_COUNT =
sig
  exception EXCEEDED
  val counting: int -> (Proof.context -> 'a) -> Proof.context ->
    'a Exn.result * int
  val limited: int -> (Proof.context -> 'a) -> Proof.context -> 'a option
  val counting_alone: int -> (Proof.context -> 'a) -> Proof.context ->
    'a Exn.result * int
  val limited_alone: int -> (Proof.context -> 'a) -> Proof.context -> 'a option
  val limited_outside: Proof.context -> int -> (Proof.context -> 'a) ->
    Proof.context -> 'a option
  val meter: Proof.context -> Proof.context * (unit -> int)
  val step: Proof.context -> unit
  val charge: int -> Proof.context -> unit
  val reach_bound: int -> Proof.context -> 'a
  val room: Proof.context -> int option
  val count: Proof.context -> int option
  val inherit: Proof.context -> Proof.context -> Proof.context
end;

functor Bounded_Count(exception EXCEEDED): BOUNDED_COUNT =
struct

exception EXCEEDED = EXCEEDED;


(* counters *)

(*events < 0: closed; events = bound + 1: has reached its bound; without a
  bound: a meter*)
type counter = {bound: int option, events: int Unsynchronized.ref};

fun is_open ({events, ...}: counter) = ! events >= 0;

(*the events that a counter takes before it refuses one; negative: it has
  reached its bound*)
fun room_of ({bound, events}: counter) =
  Option.map (fn b => b - ! events) bound;

fun room_at_most n counter =
  (case room_of counter of SOME m => m <= n | NONE => false);

val has_reached_bound = room_at_most ~1;

(*the counters of the enclosing bounded runs and the meters, innermost first;
  those that inherit adds are in front, as the inner ones*)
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

(*the greatest k that charge takes without EXCEEDED: the events before the
  refused one; negative: a counter has reached its bound; NONE: no open
  counter has a bound, nothing is refused*)
val room = least_room o open_counters;

(*k events, up to the first refused one, which counts unless a counter has
  already reached its bound; all open counters change by the same amount*)
fun charge k ctxt =
  let
    val counters = open_counters ctxt;
    fun add n =
      List.app (fn {events, ...}: counter => events := ! events + n) counters;
  in
    (case least_room counters of
      NONE => add k
    | SOME n =>
        if n < 0 then raise EXCEEDED
        else if n >= k then add k
        else (add (n + 1); raise EXCEEDED))
  end;

val step = charge 1;

(*EXCEEDED, as where an event is refused: of the open counters with room for
  at most n events, the innermost has reached its bound, and no other counter
  changes; for contexts with such a counter*)
fun reach_bound n ctxt =
 (open_counters ctxt
  |> find_first (room_at_most n)
  |> Option.app (fn {bound, events} => events := the bound + 1);
  raise EXCEEDED);

(*the innermost open counter*)
fun count ctxt =
  (case open_counters ctxt of
    {events, ...} :: _ => SOME (! events)
  | [] => NONE);

(*ctxt counting on the open counters of from too: those it lacks go in front
  of its own; none of its own is taken away*)
fun inherit from ctxt =
  Data.put (merge (op =) (open_counters ctxt, open_counters from)) ctxt;


(* bounded runs *)

(*f with a new counter of this bound in front of the open ones of ctxt, open
  only while f runs: what f gave or raised, and what the new counter counted.
  Interrupts pass.*)
fun counting bound f ctxt =
  let
    val events = Unsynchronized.ref ~1;
    val ctxt' = add_counter {bound = SOME bound, events = events} ctxt;
  in
    Unsynchronized.setmp events 0
      (fn () => let val result = Exn.result f ctxt' in (result, ! events) end)
      ()
  end;

(*The result depends on the counters only: EXCEEDED if an enclosing counter
  has reached its bound, NONE if only the new one has, otherwise the result
  of f.  Interrupts pass.*)
fun limited bound f ctxt =
  let val (result, n) = counting bound f ctxt in
    if exists has_reached_bound (open_counters ctxt) then raise EXCEEDED
    else if n > bound then NONE
    else SOME (Exn.release result)
  end;


(* bounded runs alone *)

(*counting and limited with the new counter in place of the open counters of
  ctxt, meters included: f counts on it alone, and no counter of ctxt counts
  what f does or ends it.*)
fun counting_alone bound f = counting bound f o Data.put [];
fun limited_alone bound f = limited bound f o Data.put [];


(* bounded runs outside another one *)

(*limited with the new counter in place of one counter of ctxt: that of the
  bounded run that gave its f the context from, the first counter of from.
  That counter neither counts what f does nor ends it; every other open
  counter of ctxt does, also one opened inside that run.  Where ctxt has no
  such open counter, this is limited.*)
fun limited_outside from bound f =
  limited bound f o Data.map (remove (op =) (hd (Data.get from)));


(* meters *)

(*the context that counts on a new meter too, and the events the meter has
  counted*)
fun meter ctxt =
  let val events = Unsynchronized.ref 0 in
    (add_counter {bound = NONE, events = events} ctxt, fn () => ! events)
  end;

end;

structure Simp_Steps = Bounded_Count(exception EXCEEDED);
structure Simp_Visits = Bounded_Count(exception EXCEEDED);
