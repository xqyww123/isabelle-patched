(*  Title:      Pure/Concurrent/generation_cache.ML
    Author:     Qiyuan Xu

A cache of results by key and dependency, in two generations.

A result is put under a key and a dependency, and found again under an equal
key and the same dependency.  The insertion after the young generation has
taken its limit of insertions swaps: the young generation becomes the old one,
the former old one is dropped, and a new young one starts with that result.  A
result found only in the old generation is copied into the young one.  So a
cache holds at most twice its limit of results, and a result that nobody asks
for is dropped at the second swap after it came in.  A lookup takes no lock
unless it copies; every change takes the lock of the cache and publishes a new
immutable state by one assignment.

A user gives results that are immutable, or whose refs are only ever assigned
whole immutable values, and makes eq_dep hold only of dependencies under
which the results can replace each other.  Two threads that miss on the same
key and dependency both insert, and the later result replaces the earlier.
A theorem in a result is not made valid in the asking theory by an equal
dependency: transfer it only where its theory is contained in the asker's
(Context.subthy_id), or make the theory part of the dependency.
*)

signature GENERATION_CACHE_ARGS =
sig
  structure Key: KEY   (*what is asked*)
  type dep             (*what a result depends on besides its key*)
  val eq_dep: dep * dep -> bool
    (*the dependency asked for and a kept one; typically pointer_eq on each
      object, a fast test of equal contents*)
end;

signature GENERATION_CACHE =
sig
  type key
  type dep
  type 'a T
  val make: int -> 'a T   (*the limit: the insertions of one generation*)
  val lookup: 'a T -> key * dep -> 'a option
  val insert: 'a T -> ((key * dep) * 'a) list -> unit   (*under one lock*)
end;

functor Generation_Cache(Args: GENERATION_CACHE_ARGS): GENERATION_CACHE =
struct

type key = Args.Key.key;
type dep = Args.dep;

structure Keytab = Table(Args.Key);

(*the results of one key in one generation: at most one for each dependency,
  a new dependency in front; a lookup compares the dependencies in turn, so
  its cost grows with their number; the dependency is kept, so that its
  address is not used again while it can be found*)
type 'a results = (dep * 'a) list;

(*size: the insertions since the young generation was made*)
type 'a state =
  {young: 'a results Keytab.table, size: int, old: 'a results Keytab.table};

datatype 'a T =
  Cache of
   {limit: int,
    state: 'a state Unsynchronized.ref,
    lock: unit Synchronized.var};

fun make limit =
  Cache
   {limit = limit,
    state =
      Unsynchronized.ref {young = Keytab.empty, size = 0, old = Keytab.empty},
    lock = Synchronized.var "Generation_Cache" ()};

fun insert_result limit ((key, dep), x) ({young, size, old}: 'a state)
    : 'a state =
  if size >= limit then
    {young = Keytab.make [(key, [(dep, x)])], size = 1, old = young}
  else
    {young =
      Keytab.map_default (key, []) (AList.update Args.eq_dep (dep, x)) young,
     size = size + 1, old = old};

fun insert (Cache {limit, state, lock}) entries =
  Synchronized.change lock (fn () =>
    state := fold (insert_result limit) entries (! state));

fun find generation (key, dep) =
  (case Keytab.lookup generation key of
    SOME results => AList.lookup Args.eq_dep results dep
  | NONE => NONE);

fun lookup (cache as Cache {state, ...}) asked =
  let val {young, old, ...} = ! state in
    (case find young asked of
      NONE =>
        (case find old asked of
          NONE => NONE
        | found as SOME x => (insert cache [(asked, x)]; found))
    | found => found)
  end;

end;
