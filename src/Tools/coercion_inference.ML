(*  Title:      Tools/coercion_inference.ML

The coercion inference: the subtype constraints and equations of a batch are collected and solved
together by fixed rules (forced steps, then first uses and rounds of choice steps), on the coercion
data of Tools/subtyping.ML.  Two solvers: the reference version computes every round of choice
steps by a sweep of the constraints; the incremental version (7.5, 7.6) runs the forced steps by a
worklist with a maintained topological order, and serves the rounds and C0's test from data it
maintains.  Deferred nodes (section 11) inside both solvers.  The check at stage -100, with the
switch coercion_legacy, the census and the option coercion_trace.
*)

signature COERCION_INFERENCE =
sig
  val coercion_legacy: bool Config.T
  val census: string Config.T
  val coercion_trace: bool Config.T
  val trace: bool Config.T
  val solver: string Config.T
  val small: int Config.T
  val sweeps: int Config.T
  val sweeps0: int Config.T
  val takeover: int Config.T
  val first_use: bool Config.T
  val check_mode: string Config.T
  val infer_clash: Proof.context -> term list -> term list  (*exception Deferred_Node.CLASH*)
  val infer: Proof.context -> term list -> term list
  val infer_counts: Proof.context -> term list -> (string * int) list
  val infer_operation_counts: Proof.context -> term list -> (string * int) list
  val trace_text: Proof.context -> term list -> string option
  val audit_reading: (Proof.context -> term list -> term list) -> Proof.context -> term list ->
   {reading: term list Exn.result, inference: string,
    decisions: (int list * term) list, failed: int list list, refined: (int list * typ) list,
    relative: (unit -> term list) option, plain: (unit -> term list option) option}
  val check: term list -> Proof.context -> (term list * Proof.context) option
end;

structure Coercion_Inference: COERCION_INFERENCE =
struct

(*the shared parts of the two inferences, as the engine uses them throughout*)
exception CLASH = Deferred_Node.CLASH;
val clash = Deferred_Node.clash;
val norm_typ = Deferred_Node.norm_typ;
val count = Deferred_Node.count;
structure Nodetab = Deferred_Node.Nodetab;
datatype node_status = datatype Deferred_Node.node_status;
type node_entry = Deferred_Node.node_entry;
type nodes = Deferred_Node.nodes;
type tables = Deferred_Node.tables;
type var_heads = Deferred_Node.var_heads;
val open_nodes = Deferred_Node.open_nodes;
val node_of = Deferred_Node.node_of;
val dest_constraint = Deferred_Node.dest_constraint;
datatype variance = datatype Subtyping.variance;


(** options **)

(*the switch of the transition (10.2): the original inference (Subtyping)*)
val coercion_legacy = Config.declare_option_bool ("coercion_legacy", \<^here>);

(*the census (10.3): the directory of its records; empty: off*)
val census = Config.declare_option_string ("coercion_census", \<^here>);

(*a tracing message on each batch that the solver reads (12)*)
val coercion_trace = Attrib.setup_config_bool \<^binding>\<open>coercion_trace\<close> (K false);

val trace = Config.declare_bool ("Coercion_Inference.trace", \<^here>) (K false);

(*"reference", "fast" (the incremental version) or "auto"*)
val solver = Config.declare_string ("Coercion_Inference.solver", \<^here>) (K "auto");
(*auto: a batch of at most small generated constraints is solved by sweeps, as long as they read
  at most sweeps times the generated constraints plus sweeps0 (budgeted_reads), and as long as C0
  at a fixpoint would not read past that bound*)
val small = Config.declare_int ("Coercion_Inference.small", \<^here>) (K 256);
val sweeps = Config.declare_int ("Coercion_Inference.sweeps", \<^here>) (K 10);
val sweeps0 = Config.declare_int ("Coercion_Inference.sweeps0", \<^here>) (K 256);
(*for the tests: "auto" hands over at the fixpoint of the sweeps with this number (never: ~1)*)
val takeover = Config.declare_int ("Coercion_Inference.takeover", \<^here>) (K ~1);

(*for the tests: an untyped variable gets the type of its first use (7.3 "first-use types", 7.6
  C0), and a type written on the first occurrence of a variable is its type (step 2b); off: no
  first-use pass, no C0, step 2b on every written type*)
val first_use = Config.declare_bool ("Coercion_Inference.first_use", \<^here>) (K true);

(*for tests (T14) of the incremental version: "none"; "against_sweep": it checks its forced steps
  and maintained data against a sweep at every fixpoint; "rounds_by_sweep": it computes every round
  by the sweep of the reference version*)
val check_mode = Config.declare_string ("Coercion_Inference.check", \<^here>) (K "none");



(*** The inference ***)

(** basics **)

(*norm_typ on types under one substitution, the normal form of each bound parameter computed once:
  a chain of bound parameters is walked once, not once for each type that reaches it.  A chain is
  collected, then stored, so that the depth of recursion stays that of the types*)
fun norm_typs tye Ts =
  let
    fun store xis (U, memo) = (U, fold (fn xi => Vartab.update (xi, U)) xis memo);
    fun norm (Type (a, As)) memo = fold_map norm As memo |>> (fn Bs => Type (a, Bs))
      | norm (T as TVar _) memo = chain [] T memo
      | norm T memo = (T, memo)
    and chain xis (T as TVar (xi, _)) memo =
          (case Vartab.lookup memo xi of
            SOME U => store xis (U, memo)
          | NONE =>
              (case Vartab.lookup tye xi of
                SOME U => chain (xi :: xis) U memo
              | NONE => store xis (T, memo)))
      | chain xis T memo = store xis (norm T memo);
  in #1 (fold_map norm Ts Vartab.empty) end;

(*the head of a type that is not a parameter, under the substitution*)
fun head_of tye T =
  (case Type_Infer.deref tye T of
    Type (a, _) => a
  | _ => raise Fail "head_of");

structure Pgraph = Graph(type key = indexname val ord = Term_Ord.fast_indexname_ord);
structure Origtab =
  Table(type key = int * int list val ord = prod_ord int_ord (list_ord int_ord));


(* plain type inference on a prepared batch, without a message at a clash (7.1) *)

exception PLAIN_FAILED;

fun plain_infer ctxt ts idx =
  fold (snd oo Type_Infer_Context.walk ctxt (fn _ => raise PLAIN_FAILED)) ts (Vartab.empty, idx);


(* the fixed surroundings of one inference *)

(*operation counts of one inference: for the trace and infer_counts; the others for T14 (a)*)
type counts =
 {rounds: int Unsynchronized.ref,
  trials: int Unsynchronized.ref,  (*fit trials: single ones and combined assignments*)
  region_visits: int Unsynchronized.ref,  (*parameters that condition 3 visits*)
  written_trials: int Unsynchronized.ref,  (*trial constraints of step 2b*)
  steps: int Unsynchronized.ref,  (*a constraint taken from the worklist*)
  index_updates: int Unsynchronized.ref,  (*an entry of the occurrence index added or removed*)
  looks: int Unsynchronized.ref,  (*a constraint or obligation the worklist rule of 7.5 looks at*)
  trial_steps: int Unsynchronized.ref,  (*of these, inside a trial*)
  updates: int Unsynchronized.ref,  (*a counter, flag, property or mark changed*)
  heads: int Unsynchronized.ref,  (*a head looked at: in a head set, as a candidate*)
  cycle_steps: int Unsynchronized.ref,  (*a parameter or constraint the search of the order visits*)
  against_order: int Unsynchronized.ref,  (*a constraint that enters against the order*)
  order_updates: int Unsynchronized.ref,  (*a label of the order written*)
  merge_entries: int Unsynchronized.ref,  (*a constraint a merge puts back into the order*)
  touched: int Unsynchronized.ref,  (*a constraint or obligation touched by applying a log*)
  waiting_steps: int Unsynchronized.ref,  (*a parameter or constraint a sweep of a part visits, or
    an obligation read to find a waiting root*)
  obligation_steps: int Unsynchronized.ref,  (*an obligation F7 is tried on*)
  type_nodes: int Unsynchronized.ref,  (*a node of a type read with the substitution*)
  sweep_reads: int Unsynchronized.ref,  (*a constraint a sweep of G reads, a parameter a walk of
    G reaches*)
  pass_reads: int Unsynchronized.ref,  (*a constraint a pass of the reference's forced steps reads*)
  budget: int Unsynchronized.ref,  (*the reads the reference solver may make before the incremental
    one takes over; negative: no bound*)
  examinations: int Unsynchronized.ref,  (*a call of examine*)
  node_looks: int Unsynchronized.ref,  (*a deferred node looked at: whether a fixpoint examines it,
    whether it is undecided, on the way to the node a decision marks*)
  final_rounds: int Unsynchronized.ref,
  copies: int Unsynchronized.ref,  (*a copy solved for a final round*)
  first_use_passes: int Unsynchronized.ref,  (*a run of the first-use pass*)
  first_use_reads: int Unsynchronized.ref,  (*an insertion point or obligation the pass reads*)
  first_use_tested: int Unsynchronized.ref,  (*a first-use type C0 imposes on a trial*)
  first_use_taken: int Unsynchronized.ref,  (*a first-use type C0 takes*)
  first_use_visits: int Unsynchronized.ref,  (*a parameter of a region C0's test reads: walked by a
    sweep; in the incremental version, one next to a parameter whose summary it computes, or one
    whose summary it drops; and a position the parameter stands at directly*)
  operator_rounds: int Unsynchronized.ref,  (*7.6 "when nothing else can move", step 2: a round
    among the waiting operators' types, or their default*)
  pass_created: int Unsynchronized.ref,  (*a parameter a first-use pass creates*)
  pass_stopped: int Unsynchronized.ref,  (*a point at which a first-use pass reaches the limit on
    created parameters*)
  pass_events: int Unsynchronized.ref,  (*an application a first-use pass enters or leaves*)
  pass_entries: int Unsynchronized.ref,  (*an entry a first-use pass examines: a waiting bound
    added, moved or read; a parameter settled; a comparison with a head found while it seeks the
    extremal one; a waiting equality examined at a slot*)
  pass_types: int Unsynchronized.ref,  (*a type node a first-use pass reads beside its
    unifications and forced steps*)
  pass_marked_heads: int Unsynchronized.ref,  (*a parameter marked as giving no type that has a
    head when its pass ends: none*)
  in_trial: int Unsynchronized.ref,  (*the depth of trials*)
  smaller_head_set: string option Unsynchronized.ref};  (*T14 (b): first maintained head set
    smaller than the swept one*)


(*f () computed at most once: for a value that one thread uses*)
fun once f =
  let val result = Unsynchronized.ref NONE in
    fn () =>
      (case ! result of
        SOME y => y
      | NONE => let val y = f () in result := SOME y; y end)
  end;

(*auto: the sweeps stop; the incremental solver goes on from their last fixpoint (solve_auto)*)
exception OVER_BUDGET;

(*the reads the budget bounds: of sweeps and of passes of the forced steps*)
fun budgeted_reads ({sweep_reads, pass_reads, ...}: counts) = ! sweep_reads + ! pass_reads;

fun count_reads (counts as {sweep_reads, pass_reads, budget, ...}: counts) sel n =
  (count (sel (sweep_reads, pass_reads)) n;
   if ! budget >= 0 andalso budgeted_reads counts > ! budget then raise OVER_BUDGET else ());

(*the counts of the work as they are now, to be put back: what is done again from this point is
  counted once; the reads stay*)
fun saved_counts (counts: counts) =
  let
    val {rounds, trials, region_visits, written_trials, steps, index_updates, looks, trial_steps,
      updates, heads, cycle_steps, against_order, order_updates, merge_entries, touched,
      waiting_steps, obligation_steps, type_nodes, examinations, node_looks, final_rounds, copies,
      first_use_passes, first_use_reads, first_use_tested, first_use_taken, first_use_visits,
      operator_rounds, pass_created, pass_stopped, pass_events, pass_entries, pass_types,
      pass_marked_heads, ...} = counts;
    val refs =
      [rounds, trials, region_visits, written_trials, steps, index_updates, looks, trial_steps,
       updates, heads, cycle_steps, against_order, order_updates, merge_entries, touched,
       waiting_steps, obligation_steps, type_nodes, examinations, node_looks, final_rounds, copies,
       first_use_passes, first_use_reads, first_use_tested, first_use_taken, first_use_visits,
       operator_rounds, pass_created, pass_stopped, pass_events, pass_entries, pass_types,
       pass_marked_heads];
    val values = map ! refs;
  in fn () => ListPair.app (op :=) (refs, values) end;

fun new_counts () : counts =
 {rounds = Unsynchronized.ref 0, trials = Unsynchronized.ref 0,
  region_visits = Unsynchronized.ref 0, written_trials = Unsynchronized.ref 0,
  steps = Unsynchronized.ref 0, index_updates = Unsynchronized.ref 0,
  looks = Unsynchronized.ref 0, trial_steps = Unsynchronized.ref 0,
  updates = Unsynchronized.ref 0, heads = Unsynchronized.ref 0,
  cycle_steps = Unsynchronized.ref 0, against_order = Unsynchronized.ref 0,
  order_updates = Unsynchronized.ref 0, merge_entries = Unsynchronized.ref 0,
  touched = Unsynchronized.ref 0, waiting_steps = Unsynchronized.ref 0,
  obligation_steps = Unsynchronized.ref 0, type_nodes = Unsynchronized.ref 0,
  sweep_reads = Unsynchronized.ref 0, pass_reads = Unsynchronized.ref 0,
  budget = Unsynchronized.ref ~1, examinations = Unsynchronized.ref 0,
  node_looks = Unsynchronized.ref 0, final_rounds = Unsynchronized.ref 0,
  copies = Unsynchronized.ref 0, first_use_passes = Unsynchronized.ref 0,
  first_use_reads = Unsynchronized.ref 0, first_use_tested = Unsynchronized.ref 0,
  first_use_taken = Unsynchronized.ref 0, first_use_visits = Unsynchronized.ref 0,
  operator_rounds = Unsynchronized.ref 0,
  pass_created = Unsynchronized.ref 0, pass_stopped = Unsynchronized.ref 0,
  pass_events = Unsynchronized.ref 0, pass_entries = Unsynchronized.ref 0,
  pass_types = Unsynchronized.ref 0, pass_marked_heads = Unsynchronized.ref 0,
  in_trial = Unsynchronized.ref 0, smaller_head_set = Unsynchronized.ref NONE};

(*what coercion_trace reports of an inference, recorded only under it: each parameter that a step
  chose, with the step (0: C0) and the typed bounds that reached it, each with its marker; of those
  that a round among the operators' types chose, the marker of the obligation; each entry of C0,
  with its first-use type, the marker of its first use and whether C0 took it*)
type trace_data =
 {choices: (int * (int * typ) list) Vartab.table Unsynchronized.ref,
  operators: int Vartab.table Unsynchronized.ref,
  entries: (typ * int option * bool) Typtab.table Unsynchronized.ref};

type env =
 {ctxt: Proof.context,
  tmaps: (term * variance list) Symtab.table,
  coercion_step: string * string -> ((term * (typ list * typ list)) * string) option,  (*of the
    derived data (Subtyping.derived), as are closed, above and below*)
  closed: int Graph.T,  (*the transitive closure of the graph of the declared coercions that are
    on no cycle*)
  above: string list Symtab.table,
  below: string list Symtab.table,
  fun_edges: bool,  (*some coercion leads into "fun"*)
  expected: Vartab.set,  (*the parameters that state types expected of terms (7.3): the batch had
    them when it came, and they are not those of its position constraints*)
  patterns: term list,  (*the left-hand sides of the equations a specification defines (7.3), as
    subterms of the batch*)
  limit: unit -> int,  (*on the parameters the solver may create; computed when first asked for*)
  solver: string,
  check: string,
  kinds: (string * Deferred_Node.node_kind) list,  (*the active node kinds when the batch has a
    node (none: no head is looked up)*)
  node_env: Deferred_Node.env,  (*ctxt and kinds, the memo of one check with its attempt (11.5),
    the counts of the node code among counts*)
  counts: counts,
  trace: trace_data option};  (*under coercion_trace*)

(*the surroundings of the node code (Deferred_Node), whose counts are among these counts*)
fun node_env ctxt kinds memo ({examinations, node_looks, final_rounds, type_nodes, ...}: counts)
    : Deferred_Node.env =
  {ctxt = ctxt, kinds = kinds, memo = memo,
   counts =
    {examinations = examinations, node_looks = node_looks, final_rounds = final_rounds,
     type_nodes = type_nodes}};

(*the same surroundings with counts of their own: what a check computes is not counted*)
fun uncounted
    ({ctxt, tmaps, coercion_step, closed, above, below, fun_edges, expected, patterns, limit,
      solver, check, kinds, node_env = {memo, ...}, trace, ...}: env) : env =
  let val counts = new_counts () in
    {ctxt = ctxt, tmaps = tmaps, coercion_step = coercion_step, closed = closed, above = above,
     below = below, fun_edges = fun_edges, expected = expected, patterns = patterns,
     limit = limit, solver = solver, check = check, kinds = kinds,
     node_env = node_env ctxt kinds memo counts, counts = counts, trace = trace}
  end;

(*under coercion_trace: f on its records*)
fun traced (env: env) f = Option.app f (#trace env);

(*f x, whose coercion_trace records are dropped: the copy of a final round*)
fun aside (env: env) f x =
  (case #trace env of
    NONE => f x
  | SOME {choices, operators, entries} =>
      let
        val saved = (! choices, ! operators, ! entries);
        val result = Exn.result f x;
      in
        choices := #1 saved; operators := #2 saved; entries := #3 saved; Exn.release result
      end);

(*a failure of a check of T14 (b)*)
fun check_failure msg = error ("Coercion_Inference check: " ^ msg);

(*the parameters of types, with the substitution applied; each once, the last met first*)
fun params_of (env: env) tye Ts =
  let
    val Us = map (norm_typ tye) Ts;
    val _ = count (#type_nodes (#counts env)) (fold (Integer.add o Term.size_of_typ) Us 0);
    fun add (TVar (v as (xi, _))) (seen, vs) =
          if Type_Infer.is_param xi andalso not (TVars.defined seen v)
          then (TVars.add (v, ()) seen, v :: vs) else (seen, vs)
      | add _ acc = acc;
  in #2 (fold (Term.fold_atyps add) Us (TVars.empty, [])) end;

(*the parameters of the types Ts as a set*)
fun param_set env tye Ts = fold (Vartab.insert_set o #1) (params_of env tye Ts) Vartab.empty;

(*the parameters without a value that the types Ts reach under tye, added to the second set.  An
  assigned parameter is followed into its value unless the first set holds it: reads that share
  the sets follow each once*)
fun add_params (env: env) tye =
  let
    val nodes = #type_nodes (#counts env);
    fun add (Type (_, Ts)) acc = (count nodes 1; fold add Ts acc)
      | add (TVar (xi, _)) (acc as (followed, params)) =
          (count nodes 1;
           (case Vartab.lookup tye xi of
             SOME U =>
               if Vartab.defined followed xi then acc
               else add U (Vartab.insert_set xi followed, params)
           | NONE =>
               if Type_Infer.is_param xi then (followed, Vartab.insert_set xi params) else acc))
      | add _ acc = (count nodes 1; acc);
  in fold add end;

(*f inside a trial*)
fun in_trial (env: env) f x =
  let
    val depth = #in_trial (#counts env);
    val _ = count depth 1;
    val result = Exn.result f x;
    val _ = count depth ~1;
  in Exn.release result end;

fun le_head ({closed, ...}: env) (a, b) = a = b orelse Graph.is_edge closed (a, b);
(*a head and the heads above it (below it), in an order that extends the order of the heads
  upwards (downwards)*)
fun heads_above ({above, ...}: env) a = the_default [a] (Symtab.lookup above a);
fun heads_below ({below, ...}: env) a = the_default [a] (Symtab.lookup below a);
(*condition 1 upward: h above (or at) each head of ls; the heads that pass it, ls not empty, in
  the order of heads_above*)
fun above_every env ls h = forall (fn l => le_head env (l, h)) ls;
fun heads_above_every env ls = filter (above_every env ls) (heads_above env (hd ls));
(*the dual: h below (or at) each head of ls, in the order of heads_below*)
fun heads_below_every env ls =
  filter (fn h => forall (fn l => le_head env (h, l)) ls) (heads_below env (hd ls));

(*7.6 "the steps": whether one of the heads that condition 1 leaves for a parameter has type
  arguments.  When some of the parameters a step can select have such a head, the round selects
  only these*)
fun any_takes_arguments ({ctxt, ...}: env) hs =
  exists (fn h => Type.arity_number (Proof_Context.tsig_of ctxt) h > 0) hs;

fun edge_into ({closed, ...}: env) a =
  not (Graph.is_minimal closed a) handle Graph.UNDEF _ => false;
fun edge_out_of ({closed, ...}: env) a =
  not (Graph.is_maximal closed a) handle Graph.UNDEF _ => false;

(*the sorts of the arguments of head h for a parameter of sort S*)
fun arity_sorts ({ctxt, ...}: env) h S =
  Proof_Context.arity_sorts ctxt h S handle ERROR msg => clash 5 (K msg);

(*the sorts of the arguments of h where h admits S, none where it does not; without the text that
  Proof_Context.arity_sorts makes for a missing arity*)
fun admitted_arity_sorts (env as {ctxt, ...}: env) h S =
  if null S then SOME (arity_sorts env h S)
  else
    SOME (Sorts.mg_domain (Sign.classes_of (Proof_Context.theory_of ctxt)) h S)
      handle Sorts.CLASS_ERROR _ => NONE;

fun admits env h S = null S orelse is_some (admitted_arity_sorts env h S);

fun typ_string ({ctxt, ...}: env) tye T =
  let
    val show = Term.map_atyps (fn U => if Type_Infer.is_paramT U then dummyT else U);
  in quote (Syntax.string_of_typ ctxt (show (norm_typ tye T))) end;

(*the head h applied to dummy types*)
fun head_text ({ctxt, ...}: env) h =
  quote (Syntax.string_of_typ ctxt
    (Type (h, replicate (Sign.arity_number (Proof_Context.theory_of ctxt) h) dummyT)));


(* the solver state *)

type cstr = {lhs: typ, rhs: typ, origin: int * int list};
type obligation = {opT: typ, dom: typ, ran: typ, marker: int};

(*what the first-use pass (7.3) and C0 (7.6) keep; none with the test-only switch first_use off*)
type first_use_data =
 {batch: term list,  (*the working batch as generated*)
  table: typ list,  (*the types of the untyped variables (section 0) not yet handled*)
  not_taken: typ list,  (*those of the variables whose first-use types C0 did not take*)
  start: typ Vartab.table};  (*the substitution the pass starts from: the equations alone*)

type state =
 {tye: typ Vartab.table,
  idx: int,
  cs: cstr list,  (*the remaining subtype constraints lhs <: rhs*)
  obls: obligation list,  (*the waiting operator obligations*)
  recs: (term * typ * typ) Origtab.table,  (*the coercion F3 took at an origin, with its two types*)
  markers: int,
  created: int,
  nodes: nodes,
  var_heads: var_heads,
  tables: tables,
  var_types: typ list,  (*the types of the free and schematic variables and the type slots, of the
    batch and of the decided terms (section 0)*)
  first_use: first_use_data option};

fun map_tye_idx f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  let val (tye', idx') = f (tye, idx)
  in {tye = tye', idx = idx', cs = cs, obls = obls, recs = recs, markers = markers,
    created = created, nodes = nodes, var_heads = var_heads, tables = tables,
    var_types = var_types, first_use = first_use}: state end;

fun map_cs f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = f cs, obls = obls, recs = recs, markers = markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_obls f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = f obls, recs = recs, markers = markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_recs f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = f recs, markers = markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_markers f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = f markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_created f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = markers,
   created = f created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_nodes f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = markers,
   created = created, nodes = f nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_var_heads f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = markers,
   created = created, nodes = nodes, var_heads = f var_heads, tables = tables,
   var_types = var_types, first_use = first_use}: state;

fun map_tables_idx f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  let val (tables', idx') = f (tables, idx)
  in {tye = tye, idx = idx', cs = cs, obls = obls, recs = recs, markers = markers,
    created = created, nodes = nodes, var_heads = var_heads, tables = tables',
    var_types = var_types, first_use = first_use}: state end;

fun map_var_types f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = f var_types, first_use = first_use}: state;

fun map_first_use f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  {tye = tye, idx = idx, cs = cs, obls = obls, recs = recs, markers = markers,
   created = created, nodes = nodes, var_heads = var_heads, tables = tables,
   var_types = var_types, first_use = f first_use}: state;

fun map_first_use_idx f
    ({tye, idx, cs, obls, recs, markers, created, nodes, var_heads, tables, var_types,
      first_use}: state) =
  let val (first_use', idx') = f (first_use, idx)
  in {tye = tye, idx = idx', cs = cs, obls = obls, recs = recs, markers = markers,
    created = created, nodes = nodes, var_heads = var_heads, tables = tables,
    var_types = var_types, first_use = first_use'}: state end;

(*the variables' parameters (section 0)*)
fun var_params (env: env) ({tye, var_types, ...}: state) = param_set env tye var_types;

fun unify_eq_by (env: env) assign_first (T, U) (st: state) =
  map_tye_idx (Type_Infer_Context.unify (#ctxt env) assign_first (T, U)) st
    handle Type_Infer_Context.NO_UNIFIER (msg, _) =>
      clash 0 (fn () =>
        (case msg () of
          "" =>
            "Clash of types " ^ typ_string env (#tye st) T ^ " and " ^
              typ_string env (#tye st) U
        | text => text));

fun unify_eq env = unify_eq_by env (K true);

(*equations entered into the substitution the first-use pass starts from (7.3), on the first-use
  data and the index of a state.  They hold in the substitution of the state, which satisfies every
  equation of that one, so they unify*)
fun enter_first_use _ _ (NONE, idx) = (NONE, idx)
  | enter_first_use ctxt eqs (SOME {batch, table, not_taken, start}, idx) =
      let
        val (start', idx') =
          fold (Type_Infer_Context.unify ctxt (K true)) eqs (start, idx)
            handle Type_Infer_Context.NO_UNIFIER _ =>
              raise Fail "Coercion_Inference: an equation fails on the equations alone";
      in (SOME {batch = batch, table = table, not_taken = not_taken, start = start'}, idx') end;

(*an equation of the text (7.3, a decision 11.4, Refine): solved, and entered into the substitution
  the first-use pass starts from*)
fun equate (env: env) TU st =
  map_first_use_idx (enter_first_use (#ctxt env) [TU]) (unify_eq env TU st);

(*a parameter of the walk over the text*)
fun fresh_walk S (st: state) =
  (Type_Infer.mk_param (#idx st) S, map_tye_idx (apsnd (Integer.add 1)) st);

(*a parameter the solver creates*)
fun fresh (env: env) S (st: state) =
  if #created st >= #limit env () then
    clash 6 (K "Coercion inference stopped: the types needed here nest too deeply")
  else fresh_walk S (map_created (Integer.add 1) st);


(* what an inference hands out for the audit of R1 (draft 4.5) *)

(*the solver's part, next to Deferred_Node.audit: its working batch and its state after each
  decision (the latest first)*)
type audit =
 {generated: term list Unsynchronized.ref,
  expected: Vartab.set Unsynchronized.ref,
  states: state list Unsynchronized.ref};

structure Audit_Data = Proof_Data(type T = audit option; fun init _ = NONE);

fun audited ctxt f = (case Audit_Data.get ctxt of SOME a => f a | NONE => ());

fun audit_start ctxt inference nodes expected generated =
  (Deferred_Node.audit_start ctxt inference nodes;
   audited ctxt (fn {generated = generated', expected = expected', states} =>
    (generated' := generated; expected' := expected; states := [])));

val audit_tried = Deferred_Node.audit_tried;

fun audit_state ctxt (st: state) =
  (audited ctxt (fn a => Unsynchronized.change (#states a) (cons st));
   Deferred_Node.audit_nodes ctxt (#nodes st));

(*the parameter xi gets head h applied to fresh parameters of the sorts Ss*)
fun assign_instance env xi h Ss st =
  let val (Ts, st') = fold_map (fresh env) Ss st
  in map_tye_idx (apfst (Vartab.update_new (xi, Type (h, Ts)))) st' end;

fun assign_head env (TVar (xi, S)) h st = assign_instance env xi h (arity_sorts env h S) st
  | assign_head _ _ _ _ = raise Fail "assign_head";

val marker_prefix = "_coercion_point_";
fun marker_name i = marker_prefix ^ string_of_int i;
val dest_marker = Deferred_Node.dest_index marker_prefix;

(*an insertion point around u, whose type S stands where T is expected*)
fun insertion_point (S, T) u (st: state) =
  let val m = #markers st in
    (Free (marker_name m, S --> T) $ u,
      st |> map_cs (cons {lhs = S, rhs = T, origin = (m, [])}) |> map_markers (Integer.add 1))
  end;

(*the closed coercion co applied to u: a redex this creates when u is an abstraction is
  contracted, and the abstraction keeps the bound names of u*)
fun apply_coercion co u =
  (case co of
    Abs (_, _, body) =>
      let
        fun subst lev t =
          (case Term.strip_comb t of
            (Bound i, args) =>
              if i = lev then Term.betapplys (Term.incr_boundvars lev u, map (subst lev) args)
              else Term.list_comb (Bound (if i > lev then i - 1 else i), map (subst lev) args)
          | (Abs (x, T, b), args) =>
              Term.list_comb (Abs (x, T, subst (lev + 1) b), map (subst lev) args)
          | (f, args) => Term.list_comb (f, map (subst lev) args));
        fun rename (Abs (_, T, b)) (Abs (y, _, b')) = Abs (y, T, rename b b')
          | rename t _ = t;
      in rename (subst 0 body) u end
  | _ => co $ u);

(*the markers (Deferred_Node.markers): a marker becomes the coercion that build gives for it
  (none: the identity), or nothing without build*)
fun write_markers build (Free (x, Type ("fun", [S, T])) $ u) =
      (case dest_marker x of
        SOME m =>
          SOME (u,
            (case Option.mapPartial (fn b => b (m, S, T)) build of
              NONE => I
            | SOME co => apply_coercion co))
      | NONE => NONE)
  | write_markers _ _ = NONE;

(*a marker that stays as it is*)
fun keep_marker (m, S, T) = SOME (Free (marker_name m, S --> T));

(*an insertion point or an obligation: its marker, lhs <: rhs, and the term it stands around*)
fun dest_point (Free (x, Type ("fun", [S, T])) $ u) =
      Option.map (fn m => ((m, S, T), u)) (dest_marker x)
  | dest_point _ = NONE;

(*a term of the working batch without its insertion points and obligations*)
fun strip_points (t as f $ u) =
      (case dest_point t of SOME (_, v) => strip_points v | NONE => strip_points f $ strip_points u)
  | strip_points (Abs (x, T, b)) = Abs (x, T, strip_points b)
  | strip_points t = t;

(*f on each insertion point and obligation of t under the binders bs, with its binders and the
  term it stands around*)
fun fold_points f bs t =
  (case dest_point t of
    SOME (p, u) => f (p, bs, u) #> fold_points f bs u
  | NONE =>
      (case t of
        g $ u => fold_points f bs g #> fold_points f bs u
      | Abs (x, S, b) => fold_points f ((x, S) :: bs) b
      | _ => I));

(*terms of the working batch at depth d in the form given: its insertion points kept, decided
  nodes written as form says, undecided ones as their heads applied to their arguments*)
fun working_terms (st: state) form d =
  Deferred_Node.write_terms_by form true (#nodes st) (write_markers (SOME keep_marker)) (K false)
    (K (curry Term.list_comb)) d;

(*the working batch as the errors read it: decided nodes written out*)
fun working_batch st = working_terms st Deferred_Node.Reading 0;

(*the working batch as the first-use pass reads it (7.3): decided nodes unreduced, an argument
  that the decided term does not use with the node's insertion point at it*)
fun pass_batch st = working_terms st Deferred_Node.Unreduced_Points 0;


(* the places of an error (12) *)

(*an application of the working batch: the binders in scope, the operator and the operand, each
  with its type*)
type place = (string * typ) list * (term * typ) * (term * typ);

(*the type of t under the binders bs, through the substitution*)
fun type_under tye bs t =
  (case t of
    Const (_, T) => T
  | Free (_, T) => T
  | Var (_, T) => T
  | Bound i => #2 (nth bs i)
  | Abs (x, S, b) => S --> type_under tye ((x, S) :: bs) b
  | f $ _ =>
      (case Type_Infer.deref tye (type_under tye bs f) of
        Type ("fun", [_, R]) => R
      | _ => dummyT));

(*the type of t without the point at its top, or at the bodies of the abstractions at its top*)
fun own_type tye bs t =
  (case t of
    Abs (x, S, b) => S --> own_type tye ((x, S) :: bs) b
  | _ => type_under tye bs (case dest_point t of SOME (_, u) => u | NONE => t));

fun is_point m t = (case dest_point t of SOME ((m', _, _), _) => m = m' | NONE => false);

(*the application at the insertion point or obligation m of the terms bts, each under its
  binders: its binders, the whole application, the operator and the operand; for a point around the
  body of an abstraction, the constraint around the abstraction*)
fun find_application m bts =
  let
    val is_m = is_point m;
    (*app: the whole application of which t is the operator or a part of it*)
    fun find bs outer app t =
      (case t of
        Abs (x, S, b) => if is_m b then outer else find ((x, S) :: bs) outer b b
      | f $ u =>
          (case dest_point t of
            SOME (_, v) => find bs outer v v
          | NONE =>
              if is_m f orelse is_m u then SOME (bs, app, f, u)
              else
                let val outer' = if is_some (dest_constraint t) then SOME (bs, t, f, u) else outer
                in (case find bs outer' app f of NONE => find bs outer' u u | found => found) end)
      | _ => NONE);
  in get_first (fn (bs, t) => find bs NONE t t) bts end;

(*the place of the insertion point or obligation m of the terms bts: the operator at the type it
  is used at, unless m is its own point; the operand at its own type*)
fun find_place tye m bts : place option =
  find_application m bts |> Option.map (fn (bs, _, f, u) =>
    (bs, (strip_points f, (if is_point m f then own_type else type_under) tye bs f),
      (strip_points u, own_type tye bs u)));

(*the places as Isabelle shows an application with a type error; several, or one when bare,
  without the line that names the error*)
fun places_text bare ctxt tye places =
  let
    (*Type.appl_error without its first line and the blank line after it*)
    val body = cat_lines o drop 2 o split_lines;
  in
    (case Type_Infer_Context.appl_errors ctxt tye places of
      [] => ""
    | [text] => "\n\n" ^ (if bare then body text else text)
    | texts =>
        (if bare then "" else "\n\nThese applications do not fit together:") ^
          implode (map (prefix "\n\n" o body) texts))
  end;

(*the terms the places are found in: the working batch, then the decided nodes' applications as
  generated, which alone keep the points of the nodes' own operands and unused arguments (11.4)*)
fun place_terms (st: state) batch =
  map (pair []) (working_batch st batch) @
    Nodetab.fold_rev (fn (_, ({spine, binders, ...}, Done _)) =>
        cons (binders, the_single (working_terms st Deferred_Node.Reading (length binders) [spine]))
      | _ => I) (#nodes st) [];

(*the places of the markers ms, in the order of the markers*)
fun marker_places tye (st: state) ms =
  (case #first_use st of
    SOME {batch, ...} =>
      let val bts = place_terms st batch
      in map_filter (fn m => find_place tye m bts) (sort_distinct int_ord ms) end
  | NONE => []);

(*f, whose clash, other than the guard's, gets the places that places gives*)
fun at_places (env: env) (st: state) places f =
  f () handle CLASH (code, msg) =>
    if code = 6 then clash code msg
    else clash code (fn () => msg () ^ places_text false (#ctxt env) (#tye st) (places ()));

(*f, whose clash gets the application at the marker m of st*)
fun at_marker env st m = at_places env st (fn () => marker_places (#tye st) st [m]);

(*the guard (6): the first insertion point or obligation, in the order of the markers, at which
  the types of the batch, taken as equal, fail the occurs check, with the types reached there; st:
  the generated state, whose substitution holds the equations of the text*)
fun guard_text (env: env) (st: state) =
  (case #first_use st of
    SOME {batch, ...} =>
      let
        val ts = working_batch st batch;
        val points = fold (fold_points (fn ((m, S, T), _, _) => cons (m, (S, T))) []) ts [];
        fun try_point _ (SOME found, tye_idx) = (SOME found, tye_idx)
          | try_point (m, TU) (NONE, tye_idx) =
              (NONE, Type_Infer_Context.unify (#ctxt env) (K true) TU tye_idx)
                handle Type_Infer_Context.NO_UNIFIER (msg, _) =>
                  (if msg () = Type_Infer_Context.occurs_check_message
                   then SOME (m, #1 tye_idx) else NONE, tye_idx);
        val (found, _) =
          fold try_point (sort (int_ord o apply2 #1) points)
            (NONE, (#tye st, #idx st));
      in
        (case found of
          SOME (m, tye) =>
            places_text true (#ctxt env) tye (the_list (find_place tye m (map (pair []) ts)))
        | NONE => "")
      end
  | NONE => "");

fun no_coercion (env: env) tye (L, R) () =
  "No coercion from " ^ typ_string env tye L ^ " to " ^ typ_string env tye R;


(** forced steps (F1 to F7) **)

fun variances (env: env) a n =
  (case Symtab.lookup (#tmaps env) a of
    NONE => replicate n INVARIANT
  | SOME (_, vs) => vs);

(*F1 to F5 on a constraint, with an equation solved by unify: NONE when no step applies, else the
  constraints that replace it*)
fun forced_step' (env: env) unify (c as {lhs, rhs, origin = (m, path)}: cstr) (st: state) =
  let
    val tye = #tye st;
    val L = Type_Infer.deref tye lhs;
    val R = Type_Infer.deref tye rhs;
  in
    if L = R then SOME ([], st)
    else
      (case (L, R) of
        (Type (a, As), Type (b, Bs)) =>
          if a = b then
            let
              (*A = B at an invariant argument: a clash of different heads is the failing
                requirement, with the note where they have a coercion and a has no map function*)
              fun invariant (A, B) (st: state) =
                unify (A, B) st handle CLASH (code, msg) =>
                  let val tye = #tye st in
                    (case apply2 (Type_Infer.deref tye) (A, B) of
                      (Type (a', _), Type (b', _)) =>
                        if a' = b' then clash code msg
                        else
                          clash code (fn () =>
                            no_coercion env tye (L, R) () ^
                              (if le_head env (a', b') andalso
                                not (Symtab.defined (#tmaps env) a)
                               then
                                 "\n(no map function is declared for " ^
                                   quote (Proof_Context.markup_type (#ctxt env) a) ^ ")"
                               else ""))
                    | _ => clash code msg)
                  end;
              fun arg (i, (v, (A, B))) (cs, st) =
                (case v of
                  COVARIANT => ({lhs = A, rhs = B, origin = (m, i :: path)} :: cs, st)
                | CONTRAVARIANT => ({lhs = B, rhs = A, origin = (m, i :: path)} :: cs, st)
                | INVARIANT => (cs, invariant (A, B) st)
                | INVARIANT_TO V => (cs, st |> invariant (A, V) |> invariant (V, B)));
            in SOME (fold_index arg (variances env a (length As) ~~ (As ~~ Bs)) ([], st)) end
          else
            (case #coercion_step env (a, b) of
              NONE => clash 1 (no_coercion env tye (L, R))
            | SOME ((co, (Ts, Us)), p) =>
                let
                  fun new () =
                    let
                      val (inst, st') =
                        fold_map (fn (xi, S) => fn st =>
                          let val (T, st') = fresh env S st in ((xi, T), st') end)
                          (Term.add_tvars co []) st;
                      val substT = Term.typ_subst_TVars inst;
                      val src = Type (a, map substT Ts);
                      val tgt = Type (p, map substT Us);
                    in
                      ((src, tgt),
                        map_recs (Origtab.update ((m, path), (Term.subst_TVars inst co, src, tgt)))
                          st')
                    end;
                  (*the instance recorded at the origin, in the audit's solve of E(C) relative to
                    the choices (draft 4.5)*)
                  val ((src, tgt), st'') =
                    (case Origtab.lookup (#recs st) (m, path) of
                      SOME (_, src as Type (a', _), tgt as Type (p', _)) =>
                        if a' = a andalso p' = p then ((src, tgt), st) else new ()
                    | _ => new ());
                in
                  SOME ([{lhs = L, rhs = src, origin = (m, ~1 :: path)},
                    {lhs = tgt, rhs = R, origin = (m, ~2 :: path)}], st'')
                end)
      | (TVar (xi, _), Type (b, _)) =>
          if not (Type_Infer.is_param xi) then SOME ([], unify (L, R) st)
          else if edge_into env b then NONE
          else SOME ([c], assign_head env L b st)
      | (Type (a, _), TVar (xi, _)) =>
          if not (Type_Infer.is_param xi) then SOME ([], unify (L, R) st)
          else if edge_out_of env a then NONE
          else SOME ([c], assign_head env R a st)
      | (TVar (xi, _), TVar (yi, _)) =>
          if Type_Infer.is_param xi andalso Type_Infer.is_param yi then NONE
          else SOME ([], unify (L, R) st)
      | _ => SOME ([], unify (L, R) st))
  end;

fun forced_step env unify (c as {origin = (m, _), ...}: cstr) st =
  at_marker env st m (fn () => forced_step' env unify c st);

(*F7: NONE while the operator type of the obligation is a parameter, else the constraints it
  becomes*)
fun resolve_obligation' (env: env) unify ({opT, dom, ran, marker}: obligation) (st: state) =
  (case Type_Infer.deref (#tye st) opT of
    T as Type ("fun", _) => SOME ([], unify (T, dom --> ran) st)
  | T as Type (a, _) =>
      if le_head env (a, "fun") then
        SOME ([{lhs = T, rhs = dom --> ran, origin = (marker, [])}], st)
      else clash 1 (no_coercion env (#tye st) (T, dom --> ran))
  | T as TVar (xi, _) =>
      if Type_Infer.is_param xi then NONE
      else SOME ([], unify (T, dom --> ran) st)
  | T => SOME ([], unify (T, dom --> ran) st));

fun resolve_obligation env unify (ob as {marker, ...}: obligation) st =
  at_marker env st marker (fn () => resolve_obligation' env unify ob st);

(*F6: the cycles of constraints between parameters (Tarjan), each as its parameters*)
fun param_cycles tye (cs: cstr list) =
  let
    val deref = Type_Infer.deref tye;
    fun add ({lhs, rhs, ...}: cstr) G =
      (case (deref lhs, deref rhs) of
        (X as TVar (xi, _), Y as TVar (yi, _)) =>
          if xi = yi then G
          else
            G |> Pgraph.default_node (xi, X) |> Pgraph.default_node (yi, Y)
              |> Pgraph.add_edge (xi, yi)
      | _ => G);
    val G = fold add cs Pgraph.empty;
  in
    map (map (Pgraph.get_node G)) (filter (fn xs => length xs > 1) (Pgraph.strong_conn G))
  end;

(*F8: the parameters with direct typed bounds of one head on both sides among the constraints cs,
  each with that head*)
fun same_heads tye (cs: cstr list) =
  let
    val deref = Type_Infer.deref tye;
    fun add_head xi X a = Vartab.map_default (xi, (X, [])) (apsnd (insert (op =) a));
    fun add ({lhs, rhs, ...}: cstr) (lows, ups) =
      (case (deref lhs, deref rhs) of
        (Type (a, _), X as TVar (xi, _)) =>
          if Type_Infer.is_param xi then (add_head xi X a lows, ups) else (lows, ups)
      | (X as TVar (xi, _), Type (b, _)) =>
          if Type_Infer.is_param xi then (lows, add_head xi X b ups) else (lows, ups)
      | _ => (lows, ups));
    val (lows, ups) = fold add cs (Vartab.empty, Vartab.empty);
  in
    Vartab.fold (fn (xi, (X, heads)) =>
        (case Vartab.lookup ups xi of
          SOME (_, heads') =>
            (case find_first (member (op =) heads') heads of
              SOME a => cons (X, a)
            | NONE => I)
        | NONE => I))
      lows []
  end;

(*F8 on X and head a; a clash gets the first application, in the order of the markers, of the
  constraints among cs () that bound X directly by a type with head a*)
fun same_head (env: env) (cs: unit -> cstr list) X a (st: state) =
  at_places env st
    (fn () =>
      let
        val tye = #tye st;
        fun has_head T = (case Type_Infer.deref tye T of Type (b, _) => a = b | _ => false);
        fun direct ({lhs, rhs, origin = (m, _)}: cstr) =
          if Type_Infer.deref tye lhs = X andalso has_head rhs orelse
            Type_Infer.deref tye rhs = X andalso has_head lhs
          then SOME m else NONE;
      in marker_places tye st (take 1 (sort int_ord (map_filter direct (cs ())))) end)
    (fn () => assign_head env X a st);

(*the reference version: full passes, then Tarjan, then the obligations*)
fun forced (env: env) : state -> state =
  let
    val unify = unify_eq env;

    fun pass (st: state) =
      let
        val _ = count_reads (#counts env) #2 (length (#cs st));
        fun go [] acc = acc
          | go (c :: cs) (kept, st, changed) =
              (case forced_step env unify c st of
                NONE => go cs (c :: kept, st, changed)
              | SOME (new, st') => go (new @ cs) (kept, st', true));
        val (kept, st', changed) = go (#cs st) ([], map_cs (K []) st, false);
        val st'' = map_cs (K (rev kept)) st';
      in
        (case same_heads (#tye st'') (#cs st'') of
          [] => (st'', changed)
        | heads => (fold (fn (X, a) => same_head env (K (#cs st'')) X a) heads st'', true))
      end;

    fun collapse (st: state) =
      (case param_cycles (#tye st) (#cs st) of
        [] => (st, false)
      | cycles => (fold (fn Ts => fold (fn T => unify (hd Ts, T)) (tl Ts)) cycles st, true));

    fun obligations (st: state) =
      let
        fun resolve ob (kept, st, changed) =
          (case resolve_obligation env unify ob st of
            NONE => (ob :: kept, st, changed)
          | SOME (new, st') => (kept, map_cs (fn cs => new @ cs) st', true));
        val (kept, st', changed) = fold resolve (#obls st) ([], map_obls (K []) st, false);
      in (map_obls (K (rev kept)) st', changed) end;

    fun loop st =
      let val (st1, changed1) = pass st in
        if changed1 then loop st1
        else
          let val (st2, changed2) = collapse st1 in
            if changed2 then loop st2
            else
              let val (st3, changed3) = obligations st2
              in if changed3 then loop st3 else st3 end
          end
      end;
  in loop end;


(** choice steps (C1 to C4), each round computed by a sweep **)

type pinfo = {T: typ, lows: typ list, ups: typ list};

(*the graph G: the unassigned parameters with their direct typed bounds*)
fun bounds_graph (st: state) =
  let
    val deref = Type_Infer.deref (#tye st);
    fun node (X as TVar (xi, _)) = Pgraph.default_node (xi, {T = X, lows = [], ups = []}: pinfo)
      | node _ = I;
    fun add_low xi T =
      Pgraph.map_node xi (fn {T = X, lows, ups} => {T = X, lows = T :: lows, ups = ups});
    fun add_up xi T =
      Pgraph.map_node xi (fn {T = X, lows, ups} => {T = X, lows = lows, ups = T :: ups});
    fun add ({lhs, rhs, ...}: cstr) G =
      (case (deref lhs, deref rhs) of
        (X as TVar (xi, _), Y as TVar (yi, _)) =>
          G |> node X |> node Y |> Pgraph.add_edge (xi, yi)
      | (X as TVar (xi, _), _) => G |> node X |> add_up xi rhs
      | (_, Y as TVar (yi, _)) => G |> node Y |> add_low yi lhs
      | _ => raise Fail "Coercion_Inference: a constraint without a parameter at a fixpoint");
    fun add_obligation ({opT, dom, ran, ...}: obligation) G =
      (case deref opT of
        X as TVar (xi, _) => G |> node X |> add_up xi (dom --> ran)
      | _ => G);
  in fold add_obligation (#obls st) (fold add (#cs st) Pgraph.empty) end;

(*the parameters in the types of the remaining constraints, linked where one constraint has
  both: its connected components are the parts*)
fun parts_graph env (st: state) =
  let
    fun link [] U = U
      | link (x :: ys) U =
          fold (fn y => Pgraph.default_node (y, ()) #> Pgraph.add_edge (x, y) #>
            Pgraph.add_edge (y, x)) (remove (op =) x ys) (Pgraph.default_node (x, ()) U);
  in
    fold (fn {lhs, rhs, ...} => link (map #1 (params_of env (#tye st) [lhs, rhs]))) (#cs st)
      Pgraph.empty
  end;

(*the parameters that occur only in the result part of the type of a node (section 0)*)
fun result_only env tye ({doms, result, ...}: node_entry) =
  subtract (op =) (map #1 (params_of env tye doms)) (map #1 (params_of env tye [result]));

fun node_entry (st: state) i = #1 (the (Nodetab.lookup (#nodes st) i));

(*the waiting roots of the undecided nodes (section 0)*)
fun node_roots env (st: state) =
  maps (result_only env (#tye st) o node_entry st) (open_nodes (#nodes st));

(*the parameters of the parts of roots; a root that occurs in no constraint is a part by itself.
  parts: the graph of the parts, which is read only when there is a root*)
fun parts_of_roots (parts: unit -> unit Pgraph.T) roots =
  (case roots of
    [] => Vartab.empty
  | _ =>
      let val U = fold (fn x => Pgraph.default_node (x, ())) roots (parts ())
      in Vartab.make_set (Pgraph.all_succs U roots) end);

(*the parameters of waiting parts*)
fun waiting_params env parts (st: state) =
  parts_of_roots parts
    (maps (fn {dom, ran, ...} => map #1 (params_of env (#tye st) [dom, ran])) (#obls st) @
      node_roots env st);

(*the types of a node: T, the types its operands are expected at, its result*)
fun node_types ({headT, doms, result, ...}: node_entry) = headT :: result :: doms;

(*the types under which the index of the undecided nodes holds a node (11.4): its types and the
  answers of inst in its stamp*)
fun index_types (entry, Open (SOME (_, reads), _)) = node_types entry @ map #2 reads
  | index_types (entry, _) = node_types entry;

fun node_params env tye node = map #1 (params_of env tye (index_types node));

(*11.4: a fixpoint examines node i when it is undecided and due again, and no parameter of its type
  but those only in its result part is blocked (in a remaining subtype constraint or in a waiting
  part); the types that inst read block nothing*)
fun examined env tables tye blocked (nodes: nodes) i =
  (case Nodetab.lookup nodes i of
    SOME (node as (entry as {headT, ...}, Open _)) =>
      Deferred_Node.due_again tables tye node andalso
        let val only = result_only env tye entry in
          params_of env tye [headT] |> forall (fn (xi, _) =>
            member (op =) only xi orelse not (blocked xi))
        end
  | _ => false);

(*the nodes a fixpoint examines, by a sweep (D15)*)
fun due_nodes (env: env) (st: state) =
  let
    val tye = #tye st;
    val waiting = waiting_params env (fn () => parts_graph env st) st;
    val constrained =
      fold (fn {lhs, rhs, ...} => fold (Vartab.insert_set o #1) (params_of env tye [lhs, rhs]))
        (#cs st) Vartab.empty;
    fun blocked xi = Vartab.defined constrained xi orelse Vartab.defined waiting xi;
    val ids = open_nodes (#nodes st);
  in
    count (#node_looks (#counts env)) (length ids);
    filter (examined env (#tables st) tye blocked (#nodes st)) ids
  end;

(*the typed bounds of a parameter in G, as their constraints state them*)
fun typed_lows G x = #lows (Pgraph.get_node G x): typ list;
fun typed_ups G x = maps (#ups o Pgraph.get_node G) (Pgraph.all_succs G [x]): typ list;

(*the parameters below and above x in G*)
fun below G x = remove (op =) x (Pgraph.all_preds G [x]);
fun above G x = remove (op =) x (Pgraph.all_succs G [x]);

(*the parameters of the part of x*)
fun part_of U x = if Pgraph.defined U x then Pgraph.all_succs U [x] else [x];

(*the parameters that earlier steps chose, each with its step: 0 (C0), 1, 2 or 3*)
type chosen = int Vartab.table;

(*C0's test of the heads for one parameter (first_use_test)*)
type heads_test =
 {passes: string -> bool,  (*conditions 1 to 3*)
  among: (bool * string list) option};  (*where a typed term flows in: the heads among which the
    head taken must be the least (true) or the greatest*)

(*the operations of a round and of C0 on the state of either solver*)
type 'st ops =
 {core: 'st -> state,  (*its substitution, nodes and first-use data*)
  view: 'st -> state,  (*with its constraints and obligations: what a sweep reads*)
  first_use_heads: variance -> 'st -> typ -> heads_test * 'st,  (*C0's test for a parameter at a
    fixpoint of the forced steps, and the state with what the test read*)
  assign: typ -> string -> 'st -> 'st,  (*a parameter gets a head applied to new parameters*)
  unify: typ * typ -> 'st -> 'st,
  map_first_use_idx: (first_use_data option * int -> first_use_data option * int) -> 'st -> 'st,
    (*the first-use data and the index, which no maintained datum reads*)
  forced: 'st -> 'st};

(*the extremal heads that pass, in an order that extends le': a head beyond one already found is
  not asked; heads counts each comparison with a head found*)
fun extremal heads le' passes hs =
  rev (fold (fn (h, test) => fn found =>
    (count heads (length found);
     if exists (fn g => le' (g, h)) found then found
     else if passes (h, test) then h :: found
     else found)) hs []);

(*the parameters a round selects, and what it reads about them*)
type selection =
 {step: int,  (*1, 2, 3: C1, C2, C3*)
  selected: indexname list,
  param: indexname -> typ,
  candidates: indexname -> string list * (string -> bool),  (*the heads that condition 1 leaves,
    in the order of heads_above (C1) or heads_below (C2, C3), and conditions 2 and 3 on one of
    them*)
  part: indexname -> indexname list};

(*the candidates of a selected parameter, by conditions 1 to 3*)
fun candidates_of ({candidates, ...}: selection) x =
  let val (hs, fits) = candidates x in filter fits hs end;


(* the errors of a round (12) *)

(*the parameter that an earlier step chose, by the table chosen: that of T, or one it is assigned
  through*)
fun chosen_param chosen tye (TVar (xi, _)) =
      if Vartab.defined chosen xi then SOME xi
      else Option.mapPartial (chosen_param chosen tye) (Vartab.lookup tye xi)
  | chosen_param _ _ _ = NONE;

(*the places of the markers ms, and the variables in them whose types earlier steps chose*)
fun places_inferred_text bare (env: env) chosen (st: state) ms =
  let
    val tye = #tye st;
    val places = marker_places tye st ms;
    fun add bs t =
      (case t of
        Free (x, T) => var (Variable.revert_fixed (#ctxt env) x) T
      | Var (xi, T) => var (Term.string_of_vname xi) T
      | Bound i => (case try (nth bs) i of SOME (x, T) => var x T | NONE => I)
      | Abs (x, S, b) => add ((x, S) :: bs) b
      | f $ u => add bs f #> add bs u
      | _ => I)
    and var x T =
      if is_some (chosen_param chosen tye T) then insert (eq_fst (op =)) (x, T) else I;
    val vars = rev (fold (fn (bs, (t, _), (u, _)) => add bs t #> add bs u) places []);
    val names = Deferred_Node.enumerate (map (quote o #1) vars);
    val types = Deferred_Node.enumerate (map (typ_string env tye o #2) vars);
  in
    places_text bare (#ctxt env) tye places ^
      (case vars of
        [] => ""
      | [_] =>
          "\n\nNo type is written for " ^ names ^ "; its type " ^ types ^ " was inferred.\n\
          \Writing another type for it may resolve this error."
      | _ =>
          "\n\nNo types are written for " ^ names ^ "; their types " ^ types ^ " were inferred.\n\
          \Writing other types for them may resolve this error.")
  end;

(*the typed bounds that reach the parameter y in st from below (lower) or above, as their
  constraints and obligations state them, each with its marker, in the order of the markers*)
fun reaching_bounds tye (st: state) G lower y =
  let
    val ys = Vartab.make_set ((if lower then Pgraph.all_preds else Pgraph.all_succs) G [y]);
    fun reaches T =
      (case Type_Infer.deref tye T of TVar (z, _) => Vartab.defined ys z | _ => false);
    fun headed T = (case Type_Infer.deref tye T of Type _ => true | _ => false);
    fun bound (lhs, rhs, m) =
      if lower then if headed lhs andalso reaches rhs then SOME (m, lhs) else NONE
      else if headed rhs andalso reaches lhs then SOME (m, rhs) else NONE;
  in
    map (fn {lhs, rhs, origin = (m, _)} => (lhs, rhs, m)) (#cs st) @
      map (fn {opT, dom, ran, marker} => (opT, dom --> ran, marker)) (#obls st)
    |> map_filter bound |> sort (int_ord o apply2 #1)
  end;

(*the text of a round that finds no types for the parameters xs of st, a state with its
  constraints and obligations: the first reason, from the typed bounds that reach a parameter of
  their parts, in the order of the parameters*)
fun no_types_text (env: env) chosen (st: state) xs () =
  let
    val tye = #tye st;
    val G = bounds_graph st;
    val parts = parts_graph env st;
    val ys = filter (Pgraph.defined G) (distinct (op =) (maps (fn x => x :: part_of parts x) xs));
    val typ = typ_string env tye;
    val at = places_inferred_text false env chosen st;
    fun pairs [] = []
      | pairs (p :: ps) = map (pair p) ps @ pairs ps;
    fun reason y =
      let
        val lows = reaching_bounds tye st G true y;
        val ups = reaching_bounds tye st G false y;
        val S = (case #T (Pgraph.get_node G y) of TVar (_, S) => S | _ => []);
        fun common upward bs =
          (if upward then heads_above_every else heads_below_every) env
            (map (head_of tye o #2) bs);
        fun word upward = if upward then "supertype" else "subtype";
        fun names bs = Deferred_Node.enumerate (distinct (op =) (map (typ o #2) bs));
        (*bounds of one side without a common head: the first two that have none*)
        fun apart upward bs =
          if null bs orelse not (null (common upward bs)) then NONE
          else
            let
              val bs' =
                (case find_first (fn (b, b') => null (common upward [b, b'])) (pairs bs) of
                  SOME (b, b') => [b, b']
                | NONE => bs);
            in SOME ("No common " ^ word upward ^ " of " ^ names bs' ^ at (map #1 bs')) end;
        (*a lower bound with no coercion to an upper one*)
        fun unrelated () =
          lows |> get_first (fn (m, T) =>
            ups |> get_first (fn (n, U) =>
              if le_head env (head_of tye T, head_of tye U) then NONE
              else SOME ("No coercion from " ^ typ T ^ " to " ^ typ U ^ at [m, n])));
        (*the common heads of one side do not admit the sort of y*)
        fun unsorted upward bs =
          if null bs orelse exists (fn h => admits env h S) (common upward bs) then NONE
          else
            let val sort_name = quote (Syntax.string_of_sort (#ctxt env) S) in
              SOME
                ((case distinct (op =) (map (typ o #2) bs) of
                  [T] => "Neither " ^ T ^ " nor any " ^ word upward ^ " of it has sort " ^ sort_name
                | _ => "No common " ^ word upward ^ " of " ^ names bs ^ " has sort " ^ sort_name) ^
                at (map #1 bs))
            end;
      in
        get_first (fn f => f ())
          [fn () => apart true lows, fn () => apart false ups, unrelated,
           fn () => unsorted true lows, fn () => unsorted false ups]
      end;
  in
    (case get_first reason ys of
      SOME text => text
    | NONE =>
        "No types fit all of these applications" ^
          places_inferred_text true env chosen st
            (maps (fn y => map #1 (reaching_bounds tye st G true y @
              reaching_bounds tye st G false y)) ys))
  end;

(*the text of an ambiguous choice for the parameter x of st, among the heads hs*)
fun ambiguity_text (env: env) upward (st: state) x hs () =
  let val tye = #tye st in
    "Ambiguous type: " ^ Deferred_Node.enumerate (map (head_text env) hs) ^
      (if length hs = 2 then " both" else " all") ^ " fit here" ^
      places_text true (#ctxt env) tye
        (marker_places tye st (map #1 (reaching_bounds tye st (bounds_graph st) upward x))) ^
      "\n\nWrite a type to choose one of them."
  end;

(*coercion_trace: the parameters that a round selected on the state view are chosen, each by the
  typed bounds that reach it*)
fun note_round (env: env) ({step, selected, ...}: selection) view =
  traced env (fn {choices, ...} =>
    let
      val st = view ();
      val G = bounds_graph st;
      fun choice x = (x, (step, reaching_bounds (#tye st) st G (step = 1) x));
    in Unsynchronized.change choices (fold (Vartab.update o choice) selected) end);

(*coercion_trace: the parameters that a round among the operators' types of st selected, each with
  the marker of an obligation whose operator has it as its type*)
fun note_operators (env: env) (st: state) ({selected, ...}: selection) =
  traced env (fn {operators, ...} =>
    let
      fun obligation x =
        find_first (fn {opT, ...} =>
          (case Type_Infer.deref (#tye st) opT of TVar (y, _) => x = y | _ => false)) (#obls st);
    in
      Unsynchronized.change operators (fold (fn x =>
        (case obligation x of SOME {marker, ...} => Vartab.update (x, marker) | NONE => I))
        selected)
    end);

(*one round of choice steps: the new state*)
fun round (env: env) (ops: 'st ops) (chosen: chosen)
    (sel as {step, selected, param, candidates, part}: selection) (st: 'st) =
  let
    val {trials, ...} = #counts env;
    val le = le_head env;
    val upward = step = 1;
    val le' = if upward then le else le o swap;
    val extremal = extremal (#heads (#counts env)) le';

    (*the heads that condition 1 leaves for x, each with the test of conditions 2 and 3, which is
      made at most once, when it is asked for; they come in an order that extends le', as
      heads_above and heads_below give them*)
    fun tests x =
      let val (hs, fits) = candidates x
      in map (fn h => (h, once (fn () => fits h))) hs end;

    fun assign_all values st' =
      #forced ops (fold (fn (x, h) => #assign ops (param x) h) values st');
    (*the guard (6) ends the inference; it is not "no fit"*)
    fun attempt values =
      (count trials 1; SOME (in_trial env (assign_all values) st))
        handle CLASH (code, msg) => if code = 6 then clash code msg else NONE;
    val choices = map (fn x => (x, tests x)) selected;
    val least = map (apsnd (extremal (fn (_, test) => test ()))) choices;
    val unique = forall (fn (_, hs) => length hs = 1) least;
    (*the errors read st with its constraints and obligations*)
    fun no_types code xs = clash code (fn () => no_types_text env chosen (#view ops st) xs ());
    fun none x = no_types (if upward then 2 else 3) [x];
  in
    (case (if unique then attempt (map (apsnd hd) least) else NONE) of
      SOME st' => st'
    | NONE =>
        let
          (*the extremal fitting candidates*)
          fun fits x (h, test) = test () andalso is_some (attempt [(x, h)]);
          fun fitting (x, hs) =
            (case extremal (fits x) hs of
              [h] => (x, h)
            | [] => none x
            | hs' => clash 4 (ambiguity_text env upward (#view ops st) x hs'));
          (*every selected parameter is tried; the round fails with the error of the least
            class, of the first parameter that has one*)
          val results =
            choices |> map (fn choice =>
              Exn.Res (fitting choice)
                handle exn as CLASH (code, _) =>
                  if code = 6 then Exn.reraise exn else Exn.Exn exn);
          val _ =
            (case
              fold (fn Exn.Exn (CLASH (failure as (code, _))) =>
                  (fn SOME (least as (code', _)) =>
                      SOME (if code < code' then failure else least)
                    | NONE => SOME failure)
                | _ => I) results NONE
             of
              SOME (code, msg) => clash code msg
            | NONE => ());
          val values = map_filter Exn.get_res results;
          fun conflicting values' = no_types 4 (map #1 values');
          (*the values of the first part whose values do not fit together; all values when
            each part fits alone (an operator obligation can join two parts)*)
          fun conflict [] = conflicting values
            | conflict (rest as (x, _) :: _) =
                let
                  val part = Vartab.make_set (part x);
                  val (inside, outside) = List.partition (Vartab.defined part o #1) rest;
                in if is_some (attempt inside) then conflict outside else conflicting inside end;
        in
          (count trials 1; in_trial env (assign_all values) st)
            handle CLASH (code, msg) => if code = 6 then clash code msg else conflict values
        end)
    |> tap (fn _ => note_round env sel (fn () => #view ops st))
  end;

(*under the trace: the step of a round and how many parameters it selects*)
fun trace_round (env: env) n ({step, selected, ...}: selection) =
  if Config.get (#ctxt env) trace then
    tracing ("coercion inference: round " ^ string_of_int (n + 1) ^ ", C" ^ string_of_int step ^
      ", " ^ string_of_int (length selected) ^ " selected")
  else ();

(*a fixpoint as a sweep of G sees it, from the definitions of 7.6: what the rounds of the
  reference version read, and what T14 (b) compares the maintained data with*)
type sweep =
 {G: pinfo Pgraph.T,
  parts: unit -> unit Pgraph.T,  (*the graph U of the parts, made when first asked for*)
  waiting: unit -> Vartab.set,  (*the parameters of waiting parts, made when first asked for*)
  is_var: indexname -> bool,
  has_low: indexname -> bool,
  has_up: indexname -> bool,
  ready: int -> indexname -> bool,  (*C1, C2, C3 select a parameter of G, waiting or not*)
  selects: int -> indexname -> bool,  (*C1, C2, C3 select a parameter of G*)
  head_set: indexname -> string list,  (*of a parameter with a typed upper bound*)
  condition1: int -> indexname -> string list,  (*the heads that condition 1 of C1, C2 or C3 leaves
    for a parameter that step selects, in the order of heads_above (C1) or heads_below*)
  sort_of: indexname -> sort,
  room: int Unsynchronized.ref -> bool -> indexname -> string -> bool};  (*condition 3 of 7.6 for a
    parameter of G and a head: upward (C1), on the parameters below it, else (C2, C3) on those
    above it with a sort; the parameters of the region are counted in the given count*)

fun sweep (env: env) (st: state) : sweep =
  let
    (*the constraints are read, so is what a walk of G reaches, and so are the types of the
      variables*)
    fun reached xs = (count_reads (#counts env) #1 (length xs); xs);
    val _ = reached (#cs st);
    val tye = #tye st;
    val G = bounds_graph st;
    val parts = once (fn () => parts_graph env st);
    val waiting = once (fn () => waiting_params env parts st);
    val vars = once (fn () => (reached (#var_types st); var_params env st));
    fun is_var x = Vartab.defined (vars ()) x;
    (*the parameters with a typed lower bound at or below them, and those with a typed upper bound
      at or above them: one walk of G each*)
    fun reaching walk bounds =
      once (fn () =>
        Vartab.make_set (reached (walk G (filter (not o null o bounds o Pgraph.get_node G)
          (Pgraph.keys G)))));
    val with_low = reaching Pgraph.all_succs #lows;
    val with_up = reaching Pgraph.all_preds #ups;
    fun has_low x = Vartab.defined (with_low ()) x;
    fun has_up x = Vartab.defined (with_up ()) x;
    fun ready step x =
      (case step of
        1 =>
          not (null (typed_lows G x)) andalso
            not (exists has_low (Pgraph.immediate_preds G x))
      | 2 => is_var x andalso has_up x andalso not (exists is_var (reached (below G x)))
      | _ => has_up x andalso null (Pgraph.immediate_preds G x));
    fun selects step x = not (Vartab.defined (waiting ()) x) andalso ready step x;
    fun head_set x = heads_below_every env (map (head_of tye) (reached (typed_ups G x)));
    fun condition1 step x =
      if step = 1 then heads_above_every env (map (head_of tye) (typed_lows G x)) else head_set x;
    fun sort_of x = (case #T (Pgraph.get_node G x) of TVar (_, S) => S | _ => []);
    val all_ups = map (head_of tye) o reached o typed_ups G;
    fun room visits upward x =
      let
        val region = reached (if upward then below G x else above G x);
        val _ = count visits (length region);
        fun leaves_room h p =
          let val ups = all_ups p in
            exists (fn g =>
                admits env g (sort_of p) andalso forall (fn u => le_head env (g, u)) ups)
              (if upward then heads_below env h else heads_above env h)
          end;
      in
        fn h =>
          forall (leaves_room h) (if upward then region else filter (not o null o sort_of) region)
      end;
  in
    {G = G, parts = parts, waiting = waiting, is_var = is_var, has_low = has_low, has_up = has_up,
     ready = ready, selects = selects, head_set = head_set, condition1 = condition1,
     sort_of = sort_of, room = room}
  end;

(*the selection of a round by a sweep of G; operators: only among these, waiting or not (7.6 "when
  nothing else can move", item 2); NONE: no choice step selects a parameter*)
fun sweep_selection (env: env) operators (st: state) : selection option =
  let
    val {G, parts, ready, selects, condition1, sort_of, room, ...} = sweep env st;
    val picks =
      (case operators of
        NONE => selects
      | SOME xs => fn n => fn x => Vartab.defined xs x andalso ready n x);

    (*step n can select xs.  Condition 1 is computed once for each of them, for the selection
      (7.6 "the steps") and for the candidates; condition 3 only for the selected ones, when the
      round asks for their candidates*)
    fun step_of n xs =
      let
        val upward = n = 1;
        val heads = Vartab.make (map (fn x => (x, condition1 n x)) xs);
        fun heads_of x = the (Vartab.lookup heads x);
        fun candidates x =
          let val leaves_room = room (#region_visits (#counts env)) upward x
          in (heads_of x, fn h => admits env h (sort_of x) andalso leaves_room h) end;
      in
        SOME {step = n,
          selected =
            (case filter (any_takes_arguments env o heads_of) xs of [] => xs | ys => ys),
          param = #T o Pgraph.get_node G, candidates = candidates,
          part = fn x => part_of (parts ()) x}
      end;

    fun first [] = NONE
      | first (n :: ns) =
          (case filter (picks n) (Pgraph.keys G) of
            [] => first ns
          | xs => step_of n xs);
  in first [1, 2, 3] end;

(*7.6 "when nothing else can move", item 2: the types of the operators of the waiting obligations
  that are parameters in no waiting obligation's domain or range*)
fun operator_params env (st: state) =
  let
    val tye = #tye st;
    val inner =
      fold (fn {dom, ran, ...} => fold (Vartab.insert_set o #1) (params_of env tye [dom, ran]))
        (#obls st) Vartab.empty;
  in
    fold (fn {opT, ...} =>
        (case Type_Infer.deref tye opT of
          TVar (xi, _) => not (Vartab.defined inner xi) ? Vartab.insert_set xi
        | _ => I))
      (#obls st) Vartab.empty
  end;



(** first use: the first-use pass (7.3), C0 (7.6) **)

(*a parameter of a position constraint or from a dummy type: a constraint with it states no type
  (section 0, 7.3)*)
fun is_open_param (env: env) (TVar (xi, _)) =
      Type_Infer.is_param xi andalso not (Vartab.defined (#expected env) xi)
  | is_open_param _ _ = false;

(*the type of a constraint that states no type: such a parameter, or a function type between two*)
fun is_open_typ env A =
  is_open_param env A orelse
    (case A of
      Type ("fun", [A1, A2]) => is_open_param env A1 andalso is_open_param env A2
    | _ => false);


(* reading order *)

(*what reading order meets in a batch*)
datatype reading =
  Point of int * typ * typ |  (*an insertion point or an obligation: its marker, lhs <: rhs*)
  Enter_App | Leave_App |  (*before and after an application is read*)
  Slot of typ |  (*an abstraction, before its body*)
  Atom of term * typ option * (typ * bool) list;  (*an atom; the type written directly around it;
    the slot of each binder in scope, with whether its binder types it*)

(*the batch in reading order (section 0): walk order, except that the later-read parts of an
  application come after its other parts, and the insertion point directly around a later-read
  part comes before its inside.  An obligation keeps its place: after the operand, before the
  operand's insertion point*)
fun fold_reading env f =
  let
    (*the head of an application, and each operand with the obligation around the operator it is
      applied to*)
    fun dest (t as g $ u) operands =
          if is_some (dest_point t) orelse is_some (dest_constraint t) then (t, operands)
          else
            (case dest_point g of
              SOME (p, g') => dest g' ((SOME p, u) :: operands)
            | NONE => dest g ((NONE, u) :: operands))
      | dest t operands = (t, operands);
    fun strip t =
      (case dest_point t of
        SOME (_, u) => strip u
      | NONE => (case dest_constraint t of SOME (_, u) => strip u | NONE => t));
    (*the number of operands the head h of an application takes by the type it carries in the
      batch, h without the insertion points and constraints around it (7.3); none when it
      carries no type*)
    fun places h =
      (case strip h of
        Const (_, T) => length (binder_types T)
      | Free (_, T) => length (binder_types T)
      | Var (_, T) => length (binder_types T)
      | _ => 0);
    (*a later-read part (section 0), seen through insertion points and constraints that state no
      type: an abstraction, or an application whose head takes more operands and which has an
      operand that is a later-read part.  Computed once for every part of a term, bottom-up, in
      the shape in which visit takes it apart: the inside of an insertion point or a constraint,
      the body of an abstraction, the head and the operands of an application*)
    datatype part = Part of bool * part list;
    fun later_read (Part (b, _)) = b;
    fun inside (Part (_, ps)) = hd ps;
    fun parts t =
      (case dest_point t of
        SOME (_, u) => let val p = parts u in Part (later_read p, [p]) end
      | NONE =>
          (case (dest_constraint t, t) of
            (SOME (A, u), _) =>
              let val p = parts u in Part (is_open_typ env A andalso later_read p, [p]) end
          | (NONE, Abs (_, _, b)) => Part (true, [parts b])
          | (NONE, _ $ _) =>
              let
                val (h, operands) = dest t [];
                val ps = map (parts o #2) operands;
              in Part (places h > length operands andalso exists later_read ps, parts h :: ps) end
          | _ => Part (false, [])));
    (*an application right at a place without an insertion point, seen through constraints and
      abstractions*)
    fun has_application t =
      (case dest_point t of
        SOME _ => false
      | NONE =>
          (case (dest_constraint t, t) of
            (SOME (_, u), _) => has_application u
          | (NONE, Abs (_, _, b)) => has_application b
          | (NONE, _ $ _) => true
          | _ => false));
    (*merged: t stands at a place where no coercion may be inserted; an application there is
      part of the application that owns the place, and gives no events of its own.  P: the parts
      of t*)
    fun visit bs typed written merged t P acc =
      (case dest_point t of
        SOME (p, u) =>
          if later_read (inside P) then visit bs typed written false u (inside P) (f (Point p) acc)
          else f (Point p) (visit bs typed written false u (inside P) acc)
      | NONE =>
          (case (dest_constraint t, t) of
            (SOME (A, u), _) =>
              let
                val typed' =
                  if is_open_typ env A then typed
                  else
                    (case A of
                      Type ("fun", [A1, _]) => not (is_open_param env A1)
                    | _ => false);
                val written' = if is_open_param env A then written else SOME A;
              in visit bs typed' written' merged u (inside P) acc end
          | (NONE, Abs (_, S, b)) =>
              visit ((S, typed) :: bs) false NONE merged b (inside P) (f (Slot S) acc)
          | (NONE, _ $ _) => application bs merged t P acc
          | (NONE, _) => f (Atom (t, written, bs)) acc))
    and application bs merged t (Part (_, ph :: pos)) acc =
          let
            val (h, operands) = dest t [];
            fun part own (u, P) = visit bs false NONE own u P;
            fun operand ((obligation, u), P) (acc, later) =
              let val obliged = fold (f o Point) (the_list obligation) in
                if later_read P then (obliged acc, (true, (u, P)) :: later)
                else
                  (case dest_point u of
                    SOME (p, u') => (f (Point p) (obliged (part false (u', inside P) acc)), later)
                  | NONE => (obliged (part true (u, P) acc), later))
              end;
            val live =
              not merged andalso
                exists (fn (_, u) =>
                  (case dest_point u of
                    SOME ((_, _, T), _) => Term.exists_subtype Term.is_TVar T
                  | NONE => has_application u)) operands;
            val acc0 = if live then f Enter_App acc else acc;
            val (acc', later) =
              fold operand (operands ~~ pos)
                (if later_read ph then (acc0, [(false, (h, ph))])
                 else (part false (h, ph) acc0, []));
          in
            (if live then f Leave_App else I) (fold (fn (own, uP) => part own uP) (rev later) acc')
          end
      | application _ _ _ _ _ = raise Fail "fold_reading";
  in fn t => visit [] false NONE false t (parts t) end;


(* the first-use pass (7.3) *)

(*the entries of C0's table among the types Ts of variables: those of the untyped variables
  (section 0), whose types have a parameter under the equations start; each type once, at its first
  occurrence*)
fun untyped_entries env start Ts =
  filter (fn T => not (null (params_of env start [T]))) (Types.list_set (Types.make_set Ts));

(*what the pass reads of a batch*)
datatype pass_item =
  Enter | Leave |  (*an application with a point of the last kind begins, ends*)
  Slot_Item of typ |  (*an abstraction whose slot has a parameter under the equations, before its
    body*)
  Fixed_Point of cstr |  (*a point whose position has no parameter under the equations*)
  Param_Point of cstr;  (*one whose position has*)

(*the batch in reading order as the pass reads it, the positions under the equations start: its
  insertion points and obligations as constraints lhs <: rhs, the applications that have a
  point at a position with a parameter, and the abstractions; and the entries Ts in the order of
  their first occurrences (those without one last)*)
fun first_use_reading env start batch Ts =
  let
    val wanted = Typtab.make_set Ts;
    fun occurs T (acc as (items, (n, first))) =
      if Typtab.defined wanted T andalso not (Typtab.defined first T)
      then (items, (n + 1, Typtab.update (T, n) first)) else acc;
    fun has_param T =
      Term.exists_subtype Term.is_TVar T andalso not (null (params_of env start [T]));
    fun point (m, S, T) =
      let val c: cstr = {lhs = S, rhs = T, origin = (m, [])}
      in if has_param T then Param_Point c else Fixed_Point c end;
    fun read (Point p) (items, seen) = (point p :: items, seen)
      | read Enter_App (items, seen) = (Enter :: items, seen)
      | read Leave_App (items, seen) = (Leave :: items, seen)
      | read (Slot S) acc =
          let val (items, seen) = occurs S acc
          in (if has_param S then Slot_Item S :: items else items, seen) end
      | read (Atom (Free (_, T), _, _)) acc = occurs T acc
      | read (Atom (Var (_, T), _, _)) acc = occurs T acc
      | read (Atom _) acc = acc;
    val (items, (_, first)) = fold (fold_reading env read) batch ([], (0, Typtab.empty));
    (*an application is kept when a Param_Point lies in it, outside the applications inside it*)
    fun tag Enter (stack, tagged) =
          let val live = Unsynchronized.ref false
          in (live :: stack, (Enter, SOME live) :: tagged) end
      | tag Leave (live :: stack, tagged) = (stack, (Leave, SOME live) :: tagged)
      | tag (item as Param_Point _) (stack, tagged) =
          ((case stack of live :: _ => live := true | [] => ()); (stack, (item, NONE) :: tagged))
      | tag item (stack, tagged) = (stack, (item, NONE) :: tagged);
    val (_, tagged) = fold tag (rev items) ([], []);
    val kept =
      fold (fn (item, SOME live) => ! live ? cons item | (item, NONE) => cons item) tagged [];
    val (met, unmet) = List.partition (Typtab.defined first) Ts;
  in
    (kept, sort (int_ord o apply2 (the o Typtab.lookup first)) met @ unmet)
  end;

(*a clash in the pass: the guard (6) is handled where the pass handles its item; after any other
  the pass goes on*)
fun pass_clash (code, msg) = if code = 6 then clash code msg else ();

(*the variance of an argument place of variance v in a place of variance at*)
fun inside at v =
  (case (at, v) of
    (COVARIANT, COVARIANT) => COVARIANT
  | (COVARIANT, CONTRAVARIANT) => CONTRAVARIANT
  | (CONTRAVARIANT, COVARIANT) => CONTRAVARIANT
  | (CONTRAVARIANT, CONTRAVARIANT) => COVARIANT
  | _ => INVARIANT);

(*whether a constraint c' that a forced step on c gives is turned round (its left side is the
  position's): at a contravariant argument it is the other way round than c*)
fun child_flip (env: env) (st: state) ((c: cstr), flipped) (c': cstr) =
  (case (#origin c', #origin c) of
    ((_, i :: p'), (_, p)) =>
      if i >= 0 andalso p' = p then
        (case (Type_Infer.deref (#tye st) (#lhs c), Type_Infer.deref (#tye st) (#rhs c)) of
          (Type (a, As), Type (b, _)) =>
            if a = b then
              (case try (nth (variances env a (length As))) i of
                SOME CONTRAVARIANT => not flipped
              | _ => flipped)
            else flipped
        | _ => flipped)
      else flipped
  | _ => flipped);

(*the waiting bounds of one parameter: joined when two parameters become one*)
datatype 'a bag = One of 'a | Join of 'a bag * 'a bag;

fun bag_fold f (One x) acc = f x acc
  | bag_fold f (Join (a, b)) acc = bag_fold f b (bag_fold f a acc);

(*an application that the pass is reading: its number, smaller for an application around
  it; its waiting equalities, each a constraint between two parameters without a head, with
  whether its left side is the position's and whether it stands at an invariant place; the
  parameters with waiting bounds that it decides (a name stays here when its bounds have gone to
  another)*)
type application =
 {number: int,
  waiting: (cstr * bool * bool) list Unsynchronized.ref,
  gives: (indexname * sort) list Unsynchronized.ref};

(*the pass: the items read from the starting substitution on a copy of st, each point related
  unless a parameter of skipped occurs in it.  An application gives types when it has been read
  (7.3).  Until then only this is done at its points:
  - a parameter gets a head where only one is possible (F5), or at an invariant place;
  - what flows from the position into the operand is given at once: an untyped part of an operand
    at a typed part of the position gets that type (Rule 2(a)), and at a parameter of the position
    in a constraint turned round (a contravariant place) the two become one parameter;
  - any other two parameters without a head that a point relates are kept as a waiting equality;
  - a typed part of an operand at a parameter of the position is kept as a waiting bound.
  At an abstraction, the waiting equalities of the application being read that reach its slot at
  invariant places are made, then the parameters of the slot get their heads from the bounds that
  wait for them (Rule 2(h)).
  The application is closed at the point where its result meets its position, or at any other item
  after its end: its equalities are made, and each of its parameters with waiting bounds gets the
  least head above its lower bounds (without any: the greatest below its upper bounds) that its
  sort admits, or is marked as giving no type.  A parameter that the result point equates with a
  part of the enclosing position at an invariant place is not decided there: the application
  around decides it (Rule 2(f)).  The pass counts the parameters it creates from zero, against the
  limit of the solver.  Result: the copy, and the parameters that give no type*)
fun first_use_pass (env: env) start skipped items (st: state) =
  let
    val {first_use_reads, pass_created, pass_stopped, pass_events, pass_entries, pass_types,
      pass_marked_heads, ...} = #counts env;
    val skipping = not (Vartab.is_empty skipped);
    val is_param = Type_Infer.is_param;

    (*coercion_trace: the marker of the constraint being related; for each parameter given a type,
      the marker current then*)
    val noting = is_some (#trace env);
    val current = Unsynchronized.ref ~1;
    val noted = Unsynchronized.ref (Vartab.empty: int Vartab.table);
    fun relating ({origin = (m, _), ...}: cstr) =
      if noting andalso m >= 0 then current := m else ();
    fun note xi = if noting then noted := Vartab.update (xi, ! current) (! noted) else ();
    (*the parameters of Ts under st that have values under st'*)
    fun note_values (st: state) Ts (st': state) =
      List.app (fn (xi, _) => if Vartab.defined (#tye st') xi then note xi else ())
        (fold (Term.add_tvarsT o norm_typ (#tye st)) Ts []);

    (*the parameters that give no type, each the last of its chain; the waiting bounds of a
      parameter without a head, the last of its chain, with the application that decides it*)
    val no_type = Unsynchronized.ref (Vartab.empty: unit Vartab.table);
    val bounds = Unsynchronized.ref (Vartab.empty: (application * (cstr * bool) bag) Vartab.table);
    fun marked xi = Vartab.defined (! no_type) xi;
    fun mark xi =
      (no_type := Vartab.update (xi, ()) (! no_type); bounds := Vartab.delete_safe xi (! bounds));
    fun give_by (F: application) (x as (xi, _)) cs =
      (count pass_entries 1;
       bounds := Vartab.update (xi, (F, cs)) (! bounds); #gives F := x :: ! (#gives F));
    fun add_bound (F: application) (x as (xi, _)) cf =
      (case Vartab.lookup (! bounds) xi of
        SOME (G, cs) =>
          (count pass_entries 1; bounds := Vartab.update (xi, (G, Join (One cf, cs))) (! bounds))
      | NONE => give_by F x (One cf));

    (*the number of parameters made one with a root, where more than one*)
    val sizes = Unsynchronized.ref (Vartab.empty: int Vartab.table);
    fun size_of xi = the_default 1 (Vartab.lookup (! sizes) xi);

    (*two parameters without a head become one: the root of fewer parameters is linked to the
      other's, so that every chain stays logarithmic.  The last of their chain has their waiting
      bounds; of their two applications, the outer one gives it its head.  It gives no type where
      one of them gave none*)
    fun share (X as TVar (xi, _), Y as TVar (yi, _)) (st: state) =
          let
            val no = marked xi orelse marked yi;
            val entries = map_filter (Vartab.lookup (! bounds)) [xi, yi];
            val _ = bounds := fold Vartab.delete_safe [xi, yi] (! bounds);
            val (m, n) = apply2 size_of (xi, yi);
            val st' = unify_eq_by env (K (m <= n)) (X, Y) st;
            val r =
              (case Type_Infer.deref (#tye st') X of
                TVar r => r
              | _ => raise Fail "first_use_pass: share");
            val _ = sizes := Vartab.update (#1 r, m + n) (! sizes);
          in
            (if no then mark (#1 r)
             else
               (case entries of
                 [(G, cs)] => give_by G r cs
               | [(G, cs), (G', cs')] =>
                   give_by (if #number G <= #number G' then G else G') r (Join (cs, cs'))
               | _ => ());
             st')
          end
      | share _ st = st;

    (*the constraints subs (each with whether its left side is the position's) and the equations
      eqs, by F1 to F5, down to parameters, for the application F*)
    fun steps (F: application) subs eqs (st0: state) =
      let
        val work = Unsynchronized.ref subs;
        fun push cf = work := cf :: ! work;
        (*the parameter x gets the head h applied to new parameters, and its waiting bounds are
          related again; where its sort excludes h it is marked*)
        fun give_head (xi, S) h (st: state) =
          (case admitted_arity_sorts env h S of
            NONE => (mark xi; st)
          | SOME Ss =>
              ((case Vartab.lookup (! bounds) xi of
                 SOME (_, cs) =>
                   (bounds := Vartab.delete_safe xi (! bounds);
                    bag_fold (fn cf => fn () => push cf) cs ())
               | NONE => ());
               note xi;
               assign_instance env xi h Ss st));
        (*a parameter and a type variable that is none (F4)*)
        fun rigid (x as (xi, _)) U (st: state) =
          if marked xi then st
          else
            (bounds := Vartab.delete_safe xi (! bounds);
             (unify_eq env (TVar x, U) st |> tap (fn _ => note xi))
               handle CLASH cm => (pass_clash cm; st));
        (*an invariant place: A, on the left side of its constraint, and B have one type*)
        fun equal flipped (A, B) (st: state) =
          let val _ = count pass_types 1 in
            (case apply2 (Type_Infer.deref (#tye st)) (A, B) of
              (Type (a, As), Type (b, Bs)) =>
                if a = b andalso length As = length Bs then fold (equal flipped) (As ~~ Bs) st
                else st
            | (X as TVar (x as (xi, _)), Y as TVar (y as (yi, _))) =>
                if xi = yi then st
                else
                  (case (is_param xi, is_param yi) of
                    (true, true) =>
                      (#waiting F :=
                         ({lhs = X, rhs = Y, origin = (~1, [])}, flipped, true) :: ! (#waiting F);
                       st)
                  | (true, false) => rigid x Y st
                  | (false, true) => rigid y X st
                  | _ => st)
            | (TVar (x as (xi, _)), Type (b, _)) =>
                if is_param xi then equal_head flipped x b (A, B) st else st
            | (Type (a, _), TVar (y as (yi, _))) =>
                if is_param yi then equal_head flipped y a (A, B) st else st
            | (TVar (x as (xi, _)), Y) => if is_param xi then rigid x Y st else st
            | (X, TVar (y as (yi, _))) => if is_param yi then rigid y X st else st
            | _ => st)
          end
        and equal_head flipped (x as (xi, _)) h AB (st: state) =
          if marked xi then st
          else
            let val st' = give_head x h st
            in if marked xi then st' else equal flipped AB st' end;
        (*a parameter x of a constraint, on its left side (left) or its right one, meets a type
          with head h*)
        fun meets (cf as (_, flipped)) (x as (xi, _)) h left (st: state) =
          if marked xi then st
          (*an untyped part of the operand at a typed part of the position (Rule 2(a)); or the
            only head that the parameter can have (F5)*)
          else if left <> flipped orelse
            not (if left then edge_into env h else edge_out_of env h)
          then (push cf; give_head x h st)
          else (add_bound F x cf; st);
        fun step (cf as (c as {lhs, rhs, ...}: cstr, flipped)) (st: state) =
          let val _ = count pass_types 1 in
            (case apply2 (Type_Infer.deref (#tye st)) (lhs, rhs) of
              (Type _, Type _) =>
                ((case forced_step env (equal flipped) c st of
                  SOME (new, st') =>
                    (List.app (fn c' => push (c', child_flip env st cf c')) new; st')
                | NONE => st)
                 handle CLASH cm => (pass_clash cm; st))
            | (L as TVar (x as (xi, _)), R as TVar (y as (yi, _))) =>
                if xi = yi then st
                else
                  (case (is_param xi, is_param yi) of
                    (true, true) =>
                      (*what flows from the position into the operand is given at once*)
                      if flipped then share (L, R) st
                      else (#waiting F := (c, flipped, false) :: ! (#waiting F); st)
                  | (true, false) => rigid x R st
                  | (false, true) => rigid y L st
                  | _ => st)
            | (TVar (x as (xi, _)), Type (b, _)) =>
                if is_param xi then meets cf x b true st else st
            | (Type (a, _), TVar (y as (yi, _))) =>
                if is_param yi then meets cf y a false st else st
            | (TVar (x as (xi, _)), R) => if is_param xi then rigid x R st else st
            | (L, TVar (y as (yi, _))) => if is_param yi then rigid y L st else st
            | _ => st)
          end;
        fun loop (st: state) =
          (case ! work of
            [] => st
          | cf :: rest => (work := rest; relating (#1 cf); loop (step cf st)));
      in loop (fold (fn (AB, flipped) => equal flipped AB) eqs st0) end;

    (*the parameters without a head that the point c has at invariant places: the two of an
      equation; a parameter that is equated with a typed part, and those of that part; those at
      an invariant place inside a typed part that meets a parameter which can have that head only
      (F5).  Nothing is changed*)
    fun invariant_params (st: state) ({lhs, rhs, ...}: cstr) =
      let
        val deref = Type_Infer.deref (#tye st);
        fun plain COVARIANT = true
          | plain CONTRAVARIANT = true
          | plain _ = false;
        fun add (TVar (x as (xi, _))) = is_param xi ? cons x
          | add _ = I;
        (*under: below an invariant place*)
        fun inside_typ under T acc =
          (count pass_types 1;
           (case deref T of
             Type (a, Ts) =>
               fold (fn (v, U) => inside_typ (under orelse not (plain v)) U)
                 (variances env a (length Ts) ~~ Ts) acc
           | U => if under then add U acc else acc));
        fun walk inv (A, B) acc =
          (count pass_types 1;
           (case (deref A, deref B) of
             (Type (a, As), Type (b, Bs)) =>
               if a = b andalso length As = length Bs then
                 fold (fn (v, (A', B')) =>
                     (case v of
                       COVARIANT => walk inv (A', B')
                     | CONTRAVARIANT => walk inv (if inv then (A', B') else (B', A'))
                     | _ => walk true (A', B')))
                   (variances env a (length As) ~~ (As ~~ Bs)) acc
               else acc
           | (X as TVar (xi, _), Y as TVar (yi, _)) =>
               if inv andalso xi <> yi then add X (add Y acc) else acc
           | (X as TVar (xi, _), K as Type (b, _)) =>
               if not (is_param xi) then acc
               else if inv then inside_typ true K (add X acc)
               else if edge_into env b then acc
               else inside_typ false K acc
           | (K as Type (a, _), Y as TVar (yi, _)) =>
               if not (is_param yi) then acc
               else if inv then inside_typ true K (add Y acc)
               else if edge_out_of env a then acc
               else inside_typ false K acc
           | _ => acc));
      in walk false (lhs, rhs) [] end;

    (*up: the least head above the heads hs that admits S; down: the greatest head below them; with
      the sorts of its arguments, kept from its sort check*)
    fun extreme up S hs =
      let
        val passed = Unsynchronized.ref [];
        fun admitted (h, ()) =
          (case admitted_arity_sorts env h S of
            SOME Ss => (passed := (h, Ss) :: ! passed; true)
          | NONE => false);
      in
        (case
          extremal pass_entries (if up then le_head env else le_head env o swap) admitted
            (map (rpair ()) ((if up then heads_above_every else heads_below_every) env hs))
         of [h] => SOME (h, the (AList.lookup (op =) (! passed) h))
          | _ => NONE)
      end;

    (*the parameter x with the waiting bounds cs gets its head: the least above its lower bounds,
      which must lie below its upper bounds; without lower bounds the greatest below its upper
      ones.  Its bounds are then related to that head, for the application F, unless neither the
      head nor any typed side has arguments: then that reaches no parameter.  Without such a head
      it is marked (Rule 2(g))*)
    fun head_from_bounds (F: application) (x as (xi, S)) cs (st: state) =
      let
        val _ = bounds := Vartab.delete_safe xi (! bounds);
        val tye = #tye st;
        (*no_args: no typed side has arguments*)
        fun add (({lhs, rhs, ...}: cstr), _) (lows, ups, no_args) =
          (count pass_entries 1;
           (case apply2 (Type_Infer.deref tye) (lhs, rhs) of
             (Type (a, As), TVar _) => (insert (op =) a lows, ups, no_args andalso null As)
           | (TVar _, Type (b, Bs)) => (lows, insert (op =) b ups, no_args andalso null Bs)
           | _ => (lows, ups, no_args)));
        val (lows, ups, no_args) = bag_fold add cs ([], [], true);
        val head =
          if null lows then if null ups then NONE else extreme false S ups
          else
            (case extreme true S lows of
              SOME (h, Ss) =>
                if forall (fn u => le_head env (h, u)) ups then SOME (h, Ss) else NONE
            | NONE => NONE);
        (*coercion_trace: of the bounds on the side that gives the head, the first one*)
        fun relate_bound () =
          bag_fold (fn (c as {lhs, rhs, origin = (m, _)}: cstr, _) =>
              if m >= 0 andalso is_Type (Type_Infer.deref tye (if null lows then rhs else lhs))
              then
                (fn NONE => SOME c
                  | SOME c' => SOME (if m < #1 (#origin c') then c else c'))
              else I) cs NONE
          |> Option.app relating;
      in
        (case head of
          NONE => (mark xi; st)
        | SOME (h, Ss) =>
            (if noting then relate_bound () else (); note xi;
             assign_instance env xi h Ss st)
            |> not (null Ss andalso no_args) ? steps F (bag_fold cons cs []) [])
      end;

    (*the waiting equalities now are made for F: two parameters become one; a constraint of which
      one side has a head by now is related again*)
    fun make_waiting (F: application) now (st: state) =
      fold_rev (fn (c as {lhs, rhs, ...}: cstr, flipped, inv) => fn st' =>
        (relating c;
         (case apply2 (Type_Infer.deref (#tye st')) (lhs, rhs) of
           (XY as (TVar (xi, _), TVar (yi, _))) =>
             if xi = yi then st'
             else if is_param xi andalso is_param yi then share XY st'
             else steps F [(c, flipped)] [] st'
         | _ =>
             if inv then steps F [] [((lhs, rhs), flipped)] st'
             else steps F [(c, flipped)] [] st'))) now st;

    (*all waiting equalities of F are made*)
    fun share_waiting (F: application) (st: state) =
      let val now = ! (#waiting F) in #waiting F := []; make_waiting F now st end;

    (*the application F has been read: its waiting equalities are made, and each parameter that
      it gives a head to gets it.  Those of keep do not: the application parent gives them their
      heads*)
    fun close (F: application) keep (parent: application option) (st: state) =
      if null (! (#waiting F)) andalso null (! (#gives F)) then st
      else
        let
          val st1 = share_waiting F st;
          val tye = #tye st1;
          val kept =
            fold (fn x =>
              (case Type_Infer.deref tye (TVar x) of
                TVar (ri, _) => Vartab.insert_set ri
              | _ => I)) keep Vartab.empty;
          val given = ! (#gives F);
          val _ = #gives F := [];
          fun settle x (st': state) =
            (count pass_entries 1;
             (case Type_Infer.deref (#tye st') (TVar x) of
               TVar (r as (ri, _)) =>
                 (case Vartab.lookup (! bounds) ri of
                   SOME (G, cs) =>
                     if #number G <> #number F then st'
                     else
                       (case (Vartab.defined kept ri, parent) of
                         (true, SOME P) => (give_by P r cs; st')
                       | _ => head_from_bounds F r cs st')
                 | NONE => st')
             | _ => st'));
        in close F keep parent (fold settle given st1) end;

    (*the applications being read, innermost first, above one for the points outside every
      application, which is closed after each of them; last: the application just read, whose
      result meets its position at the next point*)
    fun new_application () : application =
      {number = serial (), waiting = Unsynchronized.ref [], gives = Unsynchronized.ref []};
    val stack = Unsynchronized.ref [new_application ()];
    val last = Unsynchronized.ref (NONE: application option);
    fun top () = hd (! stack);

    (*the application just read is closed.  at: the point where its result meets its position,
      and the application being read at that point, which gives their heads to the parameters
      that the point equates with the position at invariant places*)
    fun close_last at (sc: state) =
      (case ! last of
        NONE => sc
      | SOME A =>
          (last := NONE;
           (case at of
             SOME (F, c) =>
               if null (! (#gives A)) andalso null (! (#waiting A)) then sc
               else close A (invariant_params sc c) (SOME F) sc
           | NONE => close A [] NONE sc)));

    (*the pass reached the limit on created parameters at an item: the state and the tables from
      before the item; the application just read is given up; its parameters with bounds and the
      parameters gone give no type*)
    fun guarded gone f (sc: state) =
      let
        val F = top ();
        val bounds0 = ! bounds and no_type0 = ! no_type;
        val waiting0 = ! (#waiting F) and gives0 = ! (#gives F);
        val gives_last = (case ! last of SOME A => ! (#gives A) | NONE => []);
      in
        f sc handle exn as CLASH (code, _) =>
          if code = 6 then
            (count pass_stopped 1;
             bounds := bounds0; no_type := no_type0; #waiting F := waiting0; #gives F := gives0;
             last := NONE;
             List.app (fn x =>
               (case Type_Infer.deref (#tye sc) (TVar x) of
                 TVar (ri, _) => if is_param ri then mark ri else ()
               | _ => ())) (gives_last @ gone ());
             sc)
          else Exn.reraise exn
      end;
    fun settled (sc: state) =
      if is_none (! last) then sc else guarded (K []) (close_last NONE) sc;

    (*a point: the application just read is closed, then the point is related for the application
      being read.  A position without a parameter, while no parameter is marked and
      no bound waits: a unification that succeeds is all that is done*)
    fun point fixed (c as {lhs = S, rhs = T, ...}: cstr) (sc: state) =
      let
        val _ = count first_use_reads 1;
        fun params () = params_of env (#tye sc) [S, T];
      in
        if skipping andalso exists (Vartab.defined skipped o #1) (params ()) then settled sc
        else
          sc |> guarded params (fn sc =>
            let
              val F = top ();
              val sc1 = close_last (SOME (F, c)) sc;
              val _ = relating c;
              fun related () = steps F [(c, false)] [] sc1;
              val sc2 =
                if fixed andalso Vartab.is_empty (! no_type) andalso Vartab.is_empty (! bounds)
                then
                  (unify_eq env (S, T) sc1 |> noting ? tap (note_values sc1 [S, T])
                    handle CLASH _ => related ())
                else related ();
            in if null (tl (! stack)) then close F [] NONE sc2 else sc2 end)
      end;

    (*an abstraction is entered: the parameters of its slot get their heads from the bounds that
      wait for them, which are its binder context (Rule 2(h))*)
    fun slot S (sc: state) =
      (case params_of env (#tye sc) [S] of
        [] => sc
      | ps =>
          if skipping andalso exists (Vartab.defined skipped o #1) ps then sc
          else
            sc |> guarded (K ps) (fn sc =>
              let
                val F = top ();
                fun decided (st: state) =
                  (case
                    find_first (Vartab.defined (! bounds) o #1) (params_of env (#tye st) [S])
                   of
                    SOME (x as (xi, _)) =>
                      decided (head_from_bounds F x (#2 (the (Vartab.lookup (! bounds) xi))) st)
                  | NONE => st);
                (*the binder context reaches the slot also through the waiting equalities of F at
                  invariant places that have a side whose root is a parameter of the slot*)
                fun reach (st: state) =
                  (case ! (#waiting F) of
                    [] => st
                  | waiting =>
                      let
                        val mine = param_set env (#tye st) [S];
                        fun at_slot (({lhs, rhs, ...}: cstr), _, inv) =
                          (count pass_entries 1;
                           inv andalso
                             exists (fn T =>
                               (case Type_Infer.deref (#tye st) T of
                                 TVar (xi, _) => Vartab.defined mine xi
                               | _ => false)) [lhs, rhs]);
                        val (now, rest) = List.partition at_slot waiting;
                      in
                        if null now then st
                        else (#waiting F := rest; reach (make_waiting F now st))
                      end);
                val sc' = decided (reach sc);
              in if null (tl (! stack)) then close F [] NONE sc' else sc' end));

    fun item Enter sc =
          let val sc' = settled sc
          in count pass_events 1; stack := new_application () :: ! stack; sc' end
      | item Leave sc =
          let val sc' = settled sc in
            count pass_events 1;
            (case ! stack of
              A :: (rest as _ :: _) => (stack := rest; last := SOME A)
            | _ => raise Fail "first_use_pass");
            sc'
          end
      | item (Slot_Item S) sc = slot S (settled sc)
      | item (Fixed_Point c) sc = point true c sc
      | item (Param_Point c) sc = point false c sc;
    val sc =
      fold item items
        (st |> map_tye_idx (apfst (K start)) |> map_cs (K []) |> map_obls (K [])
          |> map_recs (K Origtab.empty) |> map_created (K 0))
      |> settled |> (fn sc => guarded (K []) (close (top ()) [] NONE) sc);
    val _ = count pass_created (#created sc);
    val no_type = ! no_type;
    (*no parameter that gives no type has a head, also through a chain*)
    val _ =
      Vartab.fold (fn (xi, _) => fn () =>
        (case Type_Infer.deref (#tye sc) (TVar (xi, [])) of
          Type _ => count pass_marked_heads 1
        | _ => ())) no_type ();
  in (sc, no_type, ! noted) end;

(*the types the pass gives the entries Ts, in reading order (first_use_reading), the items of the
  batch read on a copy of st, skipping each point with a parameter of a variable whose first-use
  type was not taken.  A parameter that gives no type becomes one of its own in each entry.
  Result: each entry with its type, whose remaining parameters are renamed to new ones of st (the
  same by the same); the index of st after them; under coercion_trace, of an entry, the marker
  noted for the parameter whose value gave it its type in the pass*)
fun first_use_types (env: env) start not_taken items Ts (st: state) =
  let
    val {first_use_passes, ...} = #counts env;
    val _ = count first_use_passes 1;
    val skipped = param_set env start not_taken;
    val (sc, no_type, noted) = first_use_pass env start skipped items st;
    fun holder (TVar (xi, _)) =
          (case Vartab.lookup (#tye sc) xi of
            SOME U => if is_TVar U orelse Vartab.defined start xi then holder U else SOME xi
          | NONE => NONE)
      | holder (Type (_, Us)) = get_first holder Us
      | holder _ = NONE;
    val Fs =
      norm_typs (#tye sc) Ts
      |> not (Vartab.is_empty no_type) ? map_index (fn (i, F) =>
          F |> Term.map_atyps (fn A as TVar ((x, j), _) =>
              if Vartab.defined no_type (x, j) then TVar ((x ^ "'" ^ string_of_int i, j), [])
              else A
            | A => A));
    val params =
      filter (Type_Infer.is_param o #1) (TVars.list_set (TVars.build (fold TVars.add_tvarsT Fs)));
    val (news, st') =
      fold_map (fn (_, S) => fresh_walk S) params (map_tye_idx (apsnd (K (#idx sc))) st);
    val renaming = TVars.make (params ~~ news);
    val rename =
      Term.map_atyps (fn A as TVar v => the_default A (TVars.lookup renaming v) | A => A);
  in (Ts ~~ map rename Fs, #idx st', Option.mapPartial (Vartab.lookup noted) o holder) end;


(* C0 (7.6) *)

(*step A: the parameters of the parts that wait on a node (waiting on an obligation does not
  count); view: st with its constraints, read only when a node is undecided*)
fun node_waiting env (st: state) view =
  parts_of_roots (fn () => parts_graph env (view ())) (node_roots env st);

(*for a parameter of sort S at a fixpoint: the test of a head (conditions 1 to 3, the first on every
  typed lower bound at or below it and on its head set, the third in both directions); and where a
  typed term flows in at it (at a covariant place it has a typed lower bound, at a contravariant one
  a typed upper bound), the heads among which the head it takes must be the least (true) or the
  greatest, in the order of the rounds.  From what the test reads: the heads of these lower
  bounds, its head set when it has a typed upper bound, condition 3 below it and above it*)
fun first_use_test (env: env) at S (lows, ups, room_below, room_above) : heads_test =
  let
    fun passes h =
      above_every env lows h andalso
      (case ups of SOME hs => member (op =) hs h | NONE => true) andalso
      admits env h S andalso room_below h andalso room_above h;
    val among =
      (case (at, lows, ups) of
        (COVARIANT, _ :: _, _) => SOME (true, heads_above_every env lows)
      | (CONTRAVARIANT, _, SOME hs) => SOME (false, hs)
      | _ => NONE);
  in {passes = passes, among = among} end;

(*first_use_test for a parameter X of st at a fixpoint, from the sweep of st; condition 3 above it
  also on each position it stands at directly*)
fun swept_first_use_heads (env: env) (sw: sweep) at (st: state) (TVar (x, S)) =
      let
        val {G, head_set, room, has_up, sort_of, ...} = sw;
        val visits = #first_use_visits (#counts env);
        (*each position x stands at directly keeps a head above h and above its own typed lower
          bounds, in its head set, that its sort admits*)
        fun position h p =
          let
            val lows = map (head_of (#tye st)) (typed_lows G p);
            val S' = sort_of p;
            val _ = count visits 1;
          in
            exists (fn g =>
                above_every env lows g andalso admits env g S' andalso
                  (not (has_up p) orelse member (op =) (head_set p) g))
              (heads_above env h)
          end;
        fun direct h = forall (position h) (Pgraph.immediate_succs G x);
      in
        if not (Pgraph.defined G x) then first_use_test env at S ([], NONE, K true, K true)
        else
          first_use_test env at S
           (map (head_of (#tye st)) (maps (typed_lows G) (x :: below G x)),
            if null (typed_ups G x) then NONE else SOME (head_set x),
            room visits true x, fn h => room visits false x h andalso direct h)
      end
  | swept_first_use_heads _ _ _ _ _ = raise Fail "swept_first_use_heads";

(*the same, st swept for this test alone*)
fun first_use_heads env at st X = swept_first_use_heads env (sweep env st) at st X;

(*f on st, then the forced steps; a clash: NONE, but the guard (6) ends the inference*)
fun forced_after (ops: 'st ops) f st =
  SOME (#forced ops (f st)) handle CLASH (code, msg) => if code = 6 then clash code msg else NONE;

(*step C: the first-use type F imposed on the type T of an entry from the outside in, on the trial
  tr at a fixpoint; at: the variance of the place, the top being covariant.  A head is tested by
  the bounds alone (conditions 1 to 3; where a typed term flows in, it must be the extremal head
  that passes them), and taken by its own forced steps on the trial.  A parameter of F states no
  type: nothing is imposed for it.  NONE: not taken.  heads: the parameters that got heads*)
fun impose (env: env) (ops: 'st ops) at (T, F) (tr, heads) =
  (case apply2 (Type_Infer.deref (#tye (#core ops tr))) (T, F) of
    (X as TVar (xi, _), Type (h, _)) =>
      if not (Type_Infer.is_param xi) then NONE
      else
        let
          val ({passes, among}, tr1) = #first_use_heads ops at tr X;
          val extremal_ok =
            (case among of
              NONE => true
            | SOME (upward, hs) =>
                extremal (#heads (#counts env)) (if upward then le_head env else le_head env o swap)
                  (fn (g, ()) => passes g) (map (rpair ()) hs) = [h]);
        in
          if passes h andalso extremal_ok then
            (case forced_after ops (#assign ops X h) tr1 of
              SOME tr2 => impose env ops at (T, F) (tr2, xi :: heads)
            | NONE => NONE)
          else NONE
        end
  | (Type (a, Ts), Type (b, Fs)) =>
      if a <> b then NONE
      else
        fold (fn (v, TF) => Option.mapPartial (impose env ops (inside at v) TF))
          (variances env a (length Ts) ~~ (Ts ~~ Fs)) (SOME (tr, heads))
  | (T', F') =>
      if T' = F' orelse Type_Infer.is_paramT F' then SOME (tr, heads)
      else if Type_Infer.is_paramT T' then
        (*F' a fixed type variable, as F4*)
        Option.map (rpair heads) (forced_after ops (#unify ops (T', F')) tr)
      else NONE);

(*coercion_trace: C0 took the entries Ts of its table, each with its first-use type, or not, each
  with the marker that place gives; heads: the parameters it chose*)
fun note_first_uses (env: env) place taken Ts heads =
  traced env (fn {choices, entries, ...} =>
    (Unsynchronized.change entries
      (fold (fn (T, F) => Typtab.update (T, (F, place T, taken))) Ts);
     Unsynchronized.change choices (fold (fn x => Vartab.update (x, (0, []))) heads)));

(*C0 at a fixpoint at which the examinations applied no answer, while the table has entries: step
  A takes those that wait on no node; step B runs the pass; step C imposes their first-use types one
  after another on a trial.  The trial becomes the state when all are taken; the first one not
  taken leaves the table for the variables not taken, and step B runs again.  Result: whether a
  trial became the state, the parameters chosen so far, the state*)
fun first_uses (env: env) (ops: 'st ops) chosen st =
  (case #first_use (#core ops st) of
    SOME {batch, table = table as _ :: _, not_taken = not_taken0, start} =>
      let
        val {first_use_tested, first_use_taken, ...} = #counts env;
        val core = #core ops st;
        val waiting = node_waiting env core (fn () => #view ops st);
        val (waits, free) =
          if Vartab.is_empty waiting then ([], table)
          else
            List.partition (fn T =>
              exists (Vartab.defined waiting o #1) (params_of env (#tye core) [T])) table;
        fun keep not_taken =
          apfst (K (SOME {batch = batch, table = waits, not_taken = not_taken, start = start}));
      in
        if null free then (false, chosen, st)
        else
          let
            val (items, ordered) = first_use_reading env start (pass_batch core batch) free;
            fun run not_taken [] st' = (false, chosen, #map_first_use_idx ops (keep not_taken) st')
              | run not_taken Ts st' =
                  let
                    val (entries, idx, place) =
                      first_use_types env start not_taken items Ts (#core ops st');
                    val st1 = #map_first_use_idx ops (apsnd (K idx)) st';
                    fun trial [] acc = (NONE, acc)
                      | trial ((T, F) :: rest) acc =
                          (count first_use_tested 1;
                           (case impose env ops COVARIANT (T, F) acc of
                             SOME acc' => trial rest acc'
                           | NONE => (SOME (T, F), acc)));
                  in
                    (case in_trial env (trial entries) (st1, []) of
                      (SOME (T, F), _) =>
                        (note_first_uses env place false [(T, F)] [];
                         run (T :: not_taken) (remove (op =) T Ts) st1)
                    | (NONE, (tr, heads)) =>
                        (count first_use_taken (length entries);
                         note_first_uses env place true entries heads;
                         (true, fold (fn x => Vartab.update (x, 0)) heads chosen,
                          #map_first_use_idx ops
                            (enter_first_use (#ctxt env) entries o keep not_taken) tr)))
                  end;
          in run not_taken0 ordered st end
      end
  | _ => (false, chosen, st));


(* the reference solver *)

(*the reference solver's state with its sweep, made when C0's test first asks for it (a round never
  does), so that the tests on one state sweep it once*)
fun with_sweep env st = (st, once (fn () => sweep env st));

fun reference_ops (env: env) : (state * (unit -> sweep)) ops =
  let fun lift f (st, _) = with_sweep env (f st) in
    {core = #1, view = #1,
     first_use_heads = fn at => fn (sst as (st, sw)) => fn X =>
       (swept_first_use_heads env (sw ()) at st X, sst),
     assign = fn X => fn h => lift (assign_head env X h), unify = lift o unify_eq env,
     map_first_use_idx = lift o map_first_use_idx, forced = lift (forced env)}
  end;

(*what a batch with deferred nodes adds to a solver (11.4, 11.5): the examination at a fixpoint
  (true: it applied an answer, and the forced steps go on), and the final round when no choice
  step selects a parameter*)
type 'st node_steps = {examination: 'st -> bool * 'st, final_round: 'st -> 'st};

(*at: called at each fixpoint from which another solver can go on, with the round, the parameters
  chosen so far and the state*)
fun solve_by (env: env) (nodes: state node_steps option) at =
  let
    (*the examinations on a state at a fixpoint of the forced steps*)
    fun examinations st1 =
      (case Option.map (fn {examination, ...} => examination st1) nodes of
        SOME (true, st2) => fixpoint st2
      | SOME (false, st2) => st2
      | NONE => st1)
    and fixpoint st = examinations (forced env st);
    (*settle: fixpoint, or examinations for a state that a round, a final round or C0 returns,
      which is at a fixpoint of the forced steps*)
    fun rounds settle n chosen st =
      let
        val st0 = settle st;
        val _ = at (n, chosen, st0);
      in
        (case first_uses env (reference_ops env) chosen (with_sweep env st0) of
          (true, chosen', (st1, _)) => rounds examinations n chosen' st1
        | (false, chosen', (st1, _)) => select n chosen' st1)
      end
    (*after C0*)
    and select n chosen st1 =
      let
        val final_round =
          (case nodes of
            SOME {final_round, ...} =>
              if null (open_nodes (#nodes st1)) then NONE else SOME final_round
          | NONE => NONE);
        fun choose (sel as {step, selected, ...}) =
          let
            val _ = trace_round env n sel;
            val st2 = #1 (round env (reference_ops env) chosen sel (with_sweep env st1));
          in
            count (#rounds (#counts env)) 1;
            rounds examinations (n + 1)
              (fold (fn x => Vartab.update (x, step)) selected chosen) st2
          end;
      in
        if null (#cs st1) andalso null (#obls st1) andalso is_none final_round then st1
        else
          (case sweep_selection env NONE st1 of
            SOME sel => choose sel
          | NONE =>
              if is_some final_round then rounds examinations n chosen (the final_round st1)
              else if not (null (#obls st1)) then
                (count (#operator_rounds (#counts env)) 1;
                 case sweep_selection env (SOME (operator_params env st1)) st1 of
                   SOME sel => (note_operators env st1 sel; choose sel)
                 | NONE =>
                     (*the default of waiting operators: they are functions*)
                     rounds fixpoint n chosen
                       (fold (fn {opT, dom, ran, ...} => unify_eq env (opT, dom --> ran))
                         (#obls st1) st1))
              else
                (*C4: no parameter has a typed bound*)
                rounds fixpoint n chosen
                  (fold (fn {lhs, rhs, ...} => unify_eq env (lhs, rhs)) (#cs st1) st1))
      end;
  in rounds fixpoint 0 Vartab.empty end;

fun solve env = solve_by env NONE (K ());


(** the incremental solver (7.5; 7.6 "how these rounds are computed") **)

(* its state *)

(*a write to the state; the maintained data take in the writes when the log is applied*)
datatype write =
  Added of int |
  Removed of int * cstr |
  Assigned of indexname |
  Obligation_Added of int |
  Obligation_Resolved of int * obligation |
  Node_Added of int list |
  Node_Stamped of int list * typ list |  (*with the types it was indexed under*)
  Node_Closed of int list * typ list |  (*decided, or dropped from the copy of a final round; with
    the types it was indexed under*)
  Variables_Added of typ list;  (*types whose parameters are variables' parameters (draft 4.2)*)

(*what C0's tests read of the regions of a parameter (7.6 C0), kept where a test computed it and
  dropped where an application of the log changes what it reads: the (sort, head set) pairs of the
  parameters above it and of those below it (room_pair), and the heads of the direct typed lower
  bounds of those below it.  A parameter that has one has it for those beyond it at its held
  constraints*)
type summaries =
 {above: (sort * string list option) list Vartab.table,
  below: (sort * string list option) list Vartab.table,
  lows: string list Vartab.table};

type maintained =
 {held: (indexname * indexname) Inttab.table,
    (*the constraints between two parameters held at the last application of the log*)
  succs: Inttab.set Vartab.table,  (*a parameter: the held constraints from it to a parameter*)
  preds: Inttab.set Vartab.table,  (*to it from a parameter*)
  lower: Vartab.set,
  upper: Vartab.set,
  counters: (int * int * int) Vartab.table,  (*for C1, C2, C3*)
  head_sets: string list Vartab.table,  (*none: every head*)
  above_lows: string list Vartab.table,  (*the heads above every direct typed lower bound, in the
    order of heads_above; none: every head.  Not propagated; it only shrinks, since such a bound
    leaves only when its parameter is assigned*)
  vars: Vartab.set,  (*the variables' parameters*)
  marks: Vartab.set,  (*the parameters of waiting parts*)
  ready: Vartab.set * Vartab.set * Vartab.set,
  ready_first: Vartab.set * Vartab.set * Vartab.set,  (*of each ready set, the parameters for which
    one of the heads that condition 1 leaves has type arguments (7.6 "the steps"); C1 reads
    above_lows, C2 and C3 the head set*)
  occ0: Inttab.set Vartab.table,  (*the occurrence indices at the last application*)
  oocc0: Inttab.set Vartab.table,
  nocc: Nodetab.set Vartab.table,  (*an unassigned parameter: the undecided nodes whose index types
    it occurs in*)
  touched_nodes: Nodetab.set,  (*the nodes touched since the last examination, which looks at
    these only and empties the set*)
  summaries: summaries};

(*the constraints are never rewritten: their sides are read with the substitution*)
type fields =
 {core: state,  (*substitution, records, counters, nodes; its constraints and obligations are empty
    (on_core)*)
  cstrs: cstr Inttab.table,
  next: int,
  obls: obligation Inttab.table,  (*the waiting obligations, by their markers*)
  occ: Inttab.set Vartab.table,  (*an unassigned parameter: the constraints it occurs in*)
  oocc: Inttab.set Vartab.table,  (*the obligations it occurs in*)
  sorts: sort Vartab.table,
  work: int list * int list,  (*the worklist of constraints: its front, and its back reversed*)
  queued: Inttab.set,
  owork: int list,  (*the worklist of obligations*)
  labels: int Vartab.table,  (*the topological order of the parameters: see order_base*)
  nexts: indexname Vartab.table,
  prevs: indexname Vartab.table,
  outs: Inttab.set Vartab.table,  (*a parameter: the constraints entered into the order from it*)
  ins: Inttab.set Vartab.table,  (*to it; an entry of either may be out of date*)
  direct: (Inttab.set Symtab.table * Inttab.set Symtab.table) Vartab.table,  (*an unassigned
    parameter: remaining constraints that bound it directly by a type with a head, below it and
    above it, by that head; every such constraint at rest is among them (F8)*)
  log: write list};

type fstate = {fields: fields, data: maintained};

(*the same, being edited*)
type machine =
 {core: state Unsynchronized.ref,
  cstrs: cstr Inttab.table Unsynchronized.ref,
  next: int Unsynchronized.ref,
  obls: obligation Inttab.table Unsynchronized.ref,
  occ: Inttab.set Vartab.table Unsynchronized.ref,
  oocc: Inttab.set Vartab.table Unsynchronized.ref,
  sorts: sort Vartab.table Unsynchronized.ref,
  work: (int list * int list) Unsynchronized.ref,
  queued: Inttab.set Unsynchronized.ref,
  owork: int list Unsynchronized.ref,
  labels: int Vartab.table Unsynchronized.ref,
  nexts: indexname Vartab.table Unsynchronized.ref,
  prevs: indexname Vartab.table Unsynchronized.ref,
  outs: Inttab.set Vartab.table Unsynchronized.ref,
  ins: Inttab.set Vartab.table Unsynchronized.ref,
  direct: (Inttab.set Symtab.table * Inttab.set Symtab.table) Vartab.table Unsynchronized.ref,
  log: write list Unsynchronized.ref};

(*a new state from an old one, which stays as it is*)
fun edit ({fields, data}: fstate) (body: machine -> unit) : fstate =
  let
    val {core, cstrs, next, obls, occ, oocc, sorts, work, queued, owork, labels, nexts, prevs,
      outs, ins, direct, log} = fields;
    val m: machine =
     {core = Unsynchronized.ref core, cstrs = Unsynchronized.ref cstrs,
      next = Unsynchronized.ref next, obls = Unsynchronized.ref obls,
      occ = Unsynchronized.ref occ, oocc = Unsynchronized.ref oocc,
      sorts = Unsynchronized.ref sorts, work = Unsynchronized.ref work,
      queued = Unsynchronized.ref queued, owork = Unsynchronized.ref owork,
      labels = Unsynchronized.ref labels, nexts = Unsynchronized.ref nexts,
      prevs = Unsynchronized.ref prevs, outs = Unsynchronized.ref outs,
      ins = Unsynchronized.ref ins, direct = Unsynchronized.ref direct,
      log = Unsynchronized.ref log};
    val _ = body m;
  in
    {fields =
      {core = ! (#core m), cstrs = ! (#cstrs m), next = ! (#next m), obls = ! (#obls m),
       occ = ! (#occ m), oocc = ! (#oocc m), sorts = ! (#sorts m), work = ! (#work m),
       queued = ! (#queued m), owork = ! (#owork m), labels = ! (#labels m),
       nexts = ! (#nexts m), prevs = ! (#prevs m), outs = ! (#outs m), ins = ! (#ins m),
       direct = ! (#direct m), log = ! (#log m)},
     data = data}
  end;

fun core_of ({fields, ...}: fstate) = #core fields;

(*the state as the reference version keeps it: for its sweeps*)
fun reference_view ({core, cstrs, obls, ...}: fields) : state =
  map_obls (K (Inttab.fold (cons o #2) obls []))
    (map_cs (K (Inttab.fold (cons o #2) cstrs [])) core);

fun deref_param tye xi = Type_Infer.deref tye (TVar (xi, []));

fun occurrences tab xi = the_default Inttab.empty (Vartab.lookup tab xi);

(* the index of F8 *)

(*a constraint between a parameter and a type with a head: the parameter, whether the type is
  below it, the head*)
fun direct_form tye ({lhs, rhs, ...}: cstr) =
  (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
    (Type (a, _), X as TVar (xi, _)) => if Type_Infer.is_param xi then SOME (X, true, a) else NONE
  | (X as TVar (xi, _), Type (a, _)) => if Type_Infer.is_param xi then SOME (X, false, a) else NONE
  | _ => NONE);

fun update_direct (env: env) f (m: machine) (xi, below, a) id =
  (count (#index_updates (#counts env)) 1;
   #direct m :=
    Vartab.map_default (xi, (Symtab.empty, Symtab.empty))
      (fn (lows, ups) =>
        let val g = Symtab.map_default (a, Inttab.empty) (f id)
        in if below then (g lows, ups) else (lows, g ups) end)
      (! (#direct m)));

(*F8 applies to xi: a remaining constraint bounds it directly by the head a from the given side*)
fun has_direct (m: machine) (xi, below, a) =
  (case Vartab.lookup (! (#direct m)) xi of
    SOME (lows, ups) =>
      not (Inttab.is_empty
        (the_default Inttab.empty (Symtab.lookup (if below then lows else ups) a)))
  | NONE => false);
fun node_occurrences tab xi = the_default Nodetab.empty (Vartab.lookup tab xi);

(*the topological order of the parameters is a circular list that starts after the element
  order_base; the place of an element is its label minus the label of order_base, modulo
  order_size (Dietz and Sleator)*)
val order_base: indexname = ("", ~1);
val order_size = 1152921504606846976;  (*2^60: above the square of the number of elements*)
val order_step = 1073741824;  (*2^30: between a new first or last element and the next*)

fun order_rank labels x =
  (the (Vartab.lookup labels x) - the (Vartab.lookup labels order_base)) mod order_size;


(* the occurrence index and the worklists *)

fun add_occ (env: env) (m: machine) tab id (xi, S) =
  if Inttab.defined (occurrences (! tab) xi) id then ()
  else
    (count (#index_updates (#counts env)) 1;
     tab := Vartab.map_default (xi, Inttab.empty) (Inttab.insert_set id) (! tab);
     #sorts m := Vartab.update (xi, S) (! (#sorts m)));

fun del_occ (env: env) tab id xi =
  if Inttab.defined (occurrences (! tab) xi) id then
    (count (#index_updates (#counts env)) 1;
     tab := Vartab.map_entry xi (Inttab.remove_set id) (! tab))
  else ();

(*the remaining constraints and waiting obligations xi occurs in; a size takes constant time*)
fun count_occ (m: machine) xi =
  Inttab.size (occurrences (! (#occ m)) xi) + Inttab.size (occurrences (! (#oocc m)) xi);

(*a new constraint is looked at next; one that an assignment puts back, after the others*)
fun push (m: machine) back id =
  if Inttab.defined (! (#queued m)) id then ()
  else
    let val (front, rear) = ! (#work m) in
      #work m := (if back then (front, id :: rear) else (id :: front, rear));
      #queued m := Inttab.insert_set id (! (#queued m))
    end;

fun pop (m: machine) =
  (case ! (#work m) of
    (id :: front, rear) =>
      (#work m := (front, rear); #queued m := Inttab.remove_set id (! (#queued m)); SOME id)
  | ([], []) => NONE
  | ([], rear) => (#work m := (rev rear, []); pop m));

fun add_constraint (env: env) (m: machine) (c as {lhs, rhs, ...}: cstr) =
  let val id = ! (#next m) in
    #next m := id + 1;
    #cstrs m := Inttab.update_new (id, c) (! (#cstrs m));
    List.app (add_occ env m (#occ m) id) (params_of env (#tye (! (#core m))) [lhs, rhs]);
    #log m := Added id :: ! (#log m);
    push m false id
  end;

fun remove_constraint (env: env) (m: machine) id =
  let val c as {lhs, rhs, ...} = the (Inttab.lookup (! (#cstrs m)) id) in
    (case direct_form (#tye (! (#core m))) c of
      SOME (TVar (xi, _), below, a) => update_direct env Inttab.remove_set m (xi, below, a) id
    | _ => ());
    #cstrs m := Inttab.delete id (! (#cstrs m));
    List.app (del_occ env (#occ m) id o #1) (params_of env (#tye (! (#core m))) [lhs, rhs]);
    #log m := Removed (id, c) :: ! (#log m)
  end;

fun add_obligation (env: env) (m: machine) (ob as {opT, dom, ran, marker}: obligation) =
  (#obls m := Inttab.update_new (marker, ob) (! (#obls m));
   List.app (add_occ env m (#oocc m) marker)
     (params_of env (#tye (! (#core m))) [opT, dom, ran]);
   #log m := Obligation_Added marker :: ! (#log m);
   #owork m := marker :: ! (#owork m));

fun remove_obligation (env: env) (m: machine) id =
  let val ob as {opT, dom, ran, ...} = the (Inttab.lookup (! (#obls m)) id) in
    #obls m := Inttab.delete id (! (#obls m));
    List.app (del_occ env (#oocc m) id o #1)
      (params_of env (#tye (! (#core m))) [opT, dom, ran]);
    #log m := Obligation_Resolved (id, ob) :: ! (#log m)
  end;

(*7.6, the direction of a merge: of two parameters, the one that occurs in fewer remaining
  constraints and waiting obligations is assigned*)
fun unify (env: env) (m: machine) =
  unify_eq_by env (fn (xi, yi) => count_occ m xi <= count_occ m yi);

(*y, which is not in the order, comes right after x.  Before, the labels of the elements after x
  are spread evenly, as far as the first element whose label lies more than j * j after that of x,
  where it is the j-th after x.  Then y takes the middle of the gap after x; a new first or last
  element stays order_step away from its neighbour while the gap allows.*)
fun insert_after (env: env) (m: machine) x y =
  let
    val {order_updates, ...} = #counts env;
    val labels = #labels m;
    fun label z = the (Vartab.lookup (! labels) z);
    fun next z = the (Vartab.lookup (! (#nexts m)) z);
    val l = label x;
    fun gap z = if z = x then order_size else (label z - l) mod order_size;
    fun span j z = if gap z > j * j then (j, gap z) else span (j + 1) (next z);
    val (j, width) = span 1 (next x);
    fun spread k z =
      if k = j then ()
      else
        (count order_updates 1;
         labels := Vartab.update (z, (l + k * width div j) mod order_size) (! labels);
         spread (k + 1) (next z));
    val _ = spread 1 (next x);
    val x' = next x;
    val place =
      if (x = order_base) = (x' = order_base) orelse gap x' <= 2 * order_step then gap x' div 2
      else if x = order_base then gap x' - order_step
      else order_step;
  in
    count order_updates 1;
    labels := Vartab.update (y, (l + place) mod order_size) (! labels);
    #nexts m := (! (#nexts m) |> Vartab.update (x, y) |> Vartab.update (y, x'));
    #prevs m := (! (#prevs m) |> Vartab.update (x', y) |> Vartab.update (y, x))
  end;

(*x leaves the order; the constraints entered at it stay*)
fun unlink (m: machine) x =
  (case Vartab.lookup (! (#nexts m)) x of
    NONE => ()
  | SOME n =>
      let val p = the (Vartab.lookup (! (#prevs m)) x) in
        #nexts m := (! (#nexts m) |> Vartab.delete x |> Vartab.update (p, n));
        #prevs m := (! (#prevs m) |> Vartab.delete x |> Vartab.update (n, p));
        #labels m := Vartab.delete x (! (#labels m))
      end);

(*after an operation on the core that may have assigned some of the candidates: the occurrence
  index, the worklists (7.5), the order, the log*)
fun note_assigned (env: env) (m: machine) tye0 candidates =
  let
    val {merge_entries, looks, ...} = #counts env;
    val tye = #tye (! (#core m));
    val assigned =
      filter (fn xi => not (Vartab.defined tye0 xi) andalso Vartab.defined tye xi) candidates;

    (*7.5: the constraints of xi a forced step may now apply to, and its obligations*)
    fun requeue xi =
      let
        val T = deref_param tye xi;
        fun top X = (case Type_Infer.deref tye0 X of TVar (yi, _) => yi = xi | _ => false);
        fun again (id, ()) () =
          (case (count looks 1; Inttab.lookup (! (#cstrs m)) id) of
            NONE => ()
          | SOME {lhs, rhs, ...} =>
              let
                val left = top lhs;
                val other = Type_Infer.deref tye (if left then rhs else lhs);
                (*a constraint to a parameter: F5 to it, or (by the head of T) F8 to the other
                  parameter, which it now bounds directly*)
                val back =
                  (left orelse top rhs) andalso
                    (case (T, other) of
                      (Type (a, _), TVar (yi, _)) =>
                        not (Type_Infer.is_param yi) orelse
                        not (if left then edge_out_of env a else edge_into env a) orelse
                        (update_direct env Inttab.insert_set m (yi, left, a) id;
                         has_direct m (yi, not left, a))
                    | _ => true);
              in
                if back then
                  (if Type_Infer.is_paramT T andalso Type_Infer.is_paramT other
                   then count merge_entries 1 else ();
                   push m true id)
                else ()
              end);
        fun again_obligation (id, ()) () =
          (case (count looks 1; Inttab.lookup (! (#obls m)) id) of
            SOME {opT, ...} => if top opT then #owork m := id :: ! (#owork m) else ()
          | NONE => ());
      in
        Inttab.fold again (occurrences (! (#occ m)) xi) ();
        Inttab.fold again_obligation (occurrences (! (#oocc m)) xi) ()
      end;

    (*a parameter without a place that an assigned one with a place now reads as (by a merge,
      or created by the unification with sorts) takes the place of the one that occurs in more
      remaining constraints*)
    val inherited =
      fold (fn xi =>
        (case (Vartab.defined (! (#labels m)) xi, deref_param tye xi) of
          (true, TVar (n, _)) =>
            if Vartab.defined (! (#labels m)) n orelse not (Type_Infer.is_param n) then I
            else
              Vartab.map_default (n, (count_occ m xi, xi))
                (fn (k, x) => if count_occ m xi > k then (count_occ m xi, xi) else (k, x))
        | _ => I)) assigned Vartab.empty;

    (*the constraints and obligations of xi now contain the parameters of its value*)
    fun move xi =
      let
        val ps = params_of env tye [TVar (xi, [])];
        fun copy tab (id, ()) () = List.app (add_occ env m tab id) ps;
      in
        Inttab.fold (copy (#occ m)) (occurrences (! (#occ m)) xi) ();
        Inttab.fold (copy (#oocc m)) (occurrences (! (#oocc m)) xi) ();
        #occ m := Vartab.delete_safe xi (! (#occ m));
        #oocc m := Vartab.delete_safe xi (! (#oocc m))
      end;
  in
    List.app requeue assigned;
    List.app move assigned;
    Vartab.fold (fn (n, (_, x)) => fn () => insert_after env m x n) inherited ();
    assigned |> List.app (fn xi =>
      (unlink m xi;
       #direct m := Vartab.delete_safe xi (! (#direct m));
       #outs m := Vartab.delete_safe xi (! (#outs m));
       #ins m := Vartab.delete_safe xi (! (#ins m))));
    #log m := fold (cons o Assigned) assigned (! (#log m))
  end;

(*an operation on the core, with the types whose parameters it may assign; the constraints and
  obligations it generates (the application of a decision, 11.4) enter the state*)
fun on_core_with (env: env) (m: machine) f =
  let
    val core0 = ! (#core m);
    val tye0 = #tye core0;
    val (core1, Ts) = f core0;
    val candidates = map #1 (params_of env tye0 Ts);
    val _ = #core m := map_cs (K []) (map_obls (K []) core1);
  in
    note_assigned env m tye0 candidates;
    List.app (add_constraint env m) (rev (#cs core1));
    List.app (add_obligation env m) (rev (#obls core1))
  end;

(*an operation on the core that may assign parameters of the types Ts*)
fun on_core env m Ts f = on_core_with env m (fn core => (f core, Ts));


(* F6: the maintained topological order *)

(*the other end of the constraint id entered at x, read with the substitution; NONE: it is no
  longer a constraint from x to a parameter (forward), or to x from a parameter, that has entered
  the order*)
fun other_end (m: machine) current forward x id =
  if id = current orelse Inttab.defined (! (#queued m)) id then NONE
  else
    (case Inttab.lookup (! (#cstrs m)) id of
      SOME {lhs, rhs, ...} =>
        let val tye = #tye (! (#core m)) in
          (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
            (L as TVar (a, _), R as TVar (b, _)) =>
              if a = b orelse not (Type_Infer.is_paramT L andalso Type_Infer.is_paramT R) then NONE
              else if forward then (if a = x then SOME b else NONE)
              else if b = x then SOME a
              else NONE
          | _ => NONE)
        end
    | NONE => NONE);

datatype search =
  Cycle of indexname list |
  (*the parameters visited forward and backward, and the least forward one with a constraint left*)
  Reached of indexname Vartab.table * indexname Vartab.table * indexname option;

(*the two-way search of Haeupler, Kavitha, Mathew, Sen and Tarjan (their sections 3 and 6), for the
  constraint current from v to w that enters against the order: forward from w and backward
  from v.  A step traverses a constraint from the least forward parameter that has one left, and
  one to the greatest backward parameter that has one left, while the former lies below the
  latter.*)
fun two_way_search (env: env) (m: machine) current (v, w) =
  let
    val {cycle_steps, ...} = #counts env;
    val rank = order_rank (! (#labels m));
    fun side forward (a, b) = if forward then a else b;
    (*for each direction: the visited parameters, each with the one it was reached from; their
      constraints not yet traversed; those with a constraint left, by rank*)
    val visited = (Unsynchronized.ref Vartab.empty, Unsynchronized.ref Vartab.empty);
    val rest = (Unsynchronized.ref Vartab.empty, Unsynchronized.ref Vartab.empty);
    val live = (Unsynchronized.ref Inttab.empty, Unsynchronized.ref Inttab.empty);
    fun entered forward = side forward (#outs m, #ins m);

    (*the next constraint of x to traverse; the entries out of date before it are dropped*)
    fun peek forward x =
      let
        val r = side forward rest;
        val ids = occurrences (! r) x;
      in
        (case Inttab.min ids of
          NONE => NONE
        | SOME (id, ()) =>
            (case other_end m current forward x id of
              SOME y => SOME (id, y)
            | NONE =>
                (count cycle_steps 1;
                 r := Vartab.update (x, Inttab.delete id ids) (! r);
                 entered forward := Vartab.map_entry x (Inttab.remove_set id) (! (entered forward));
                 peek forward x)))
      end;
    fun set_live forward x =
      let val l = side forward live in
        l := (if is_some (peek forward x) then Inttab.update (rank x, x) else
          Inttab.delete_safe (rank x)) (! l)
      end;
    fun visit forward from x =
      (side forward visited := Vartab.update (x, from) (! (side forward visited));
       side forward rest :=
         Vartab.update (x, occurrences (! (entered forward)) x) (! (side forward rest));
       set_live forward x);
    fun traverse forward x =
      let val (id, y) = the (peek forward x) in
        count cycle_steps 1;
        side forward rest := Vartab.map_entry x (Inttab.delete id) (! (side forward rest));
        set_live forward x;
        y
      end;
    fun seen forward = Vartab.defined (! (side forward visited));
    (*from x to where the search of its direction started*)
    fun path forward x =
      let val from = the (Vartab.lookup (! (side forward visited)) x)
      in if from = x then [x] else x :: path forward from end;

    fun loop () =
      (case (Inttab.min (! (#1 live)), Inttab.max (! (#2 live))) of
        (SOME (i, u), SOME (j, z)) =>
          if i < j then
            let
              val x = traverse true u;
              val y = traverse false z;
            in
              if seen false x then Cycle (path true u @ path false x)
              else if seen true y then Cycle (path true y @ path false z)
              (*one step reaches a new parameter from both sides: figure 7 of the paper puts it
                into both sets and goes on*)
              else if x = y then Cycle (path true u @ [x] @ path false z)
              else
                (if seen true x then () else visit true u x;
                 if seen false y then () else visit false z y;
                 loop ())
            end
          else finish ()
      | _ => finish ())
    and finish () =
      Reached (! (#1 visited), ! (#2 visited), Option.map #2 (Inttab.min (! (#1 live))));
  in visit true w w; visit false v v; loop () end;

(*after a search without a cycle.  t is the lower of v and the least forward parameter with a
  constraint left.  For t = v the forward parameters below v come right after v; otherwise the
  backward parameters above t, then the forward ones below t, come right before t.  Each group
  keeps its order.*)
fun reorder (env: env) (m: machine) v (forward, backward, least_live) =
  let
    val rank = order_rank (! (#labels m));
    val t =
      (case least_live of
        SOME x => if rank x < rank v then x else v
      | NONE => v);
    fun group pred xs =
      map #2 (sort (int_ord o apply2 #1)
        (map_filter (fn x => if pred (rank x) then SOME (rank x, x) else NONE) (Vartab.keys xs)));
    val below = group (fn i => i < rank t) forward;
    val above = if t = v then [] else group (fn i => i > rank t) backward;
    val moved = above @ below;
    val _ = List.app (unlink m) moved;
    val anchor = if t = v then v else the (Vartab.lookup (! (#prevs m)) t);
  in ignore (fold (fn x => fn a => (insert_after env m a x; x)) moved anchor) end;

(*a constraint between two parameters enters the order; the members of a cycle are unified*)
fun enter_order (env: env) (m: machine) id =
  let
    val tye = #tye (! (#core m));
    val {lhs, rhs, ...} = the (Inttab.lookup (! (#cstrs m)) id);
  in
    (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
      (TVar (v, _), TVar (w, _)) =>
        let
          fun present x = Vartab.defined (! (#labels m)) x;
          (*a parameter new to the order: below every other on the left, above on the right*)
          val _ = if present v then () else insert_after env m order_base v;
          val _ =
            if present w then ()
            else insert_after env m (the (Vartab.lookup (! (#prevs m)) order_base)) w;
          val rank = order_rank (! (#labels m));
          fun enter () =
            (#outs m := Vartab.map_default (v, Inttab.empty) (Inttab.insert_set id) (! (#outs m));
             #ins m := Vartab.map_default (w, Inttab.empty) (Inttab.insert_set id) (! (#ins m)));
        in
          if rank v < rank w then enter ()
          else
            (count (#against_order (#counts env)) 1;
             (case two_way_search env m id (v, w) of
               Cycle members =>
                 let
                   fun param x = TVar (x, the (Vartab.lookup (! (#sorts m)) x));
                   (*7.6: every other member is assigned to the one that occurs most, directly*)
                   val keep =
                     fold (fn x => fn y => if count_occ m x > count_occ m y then x else y)
                       (tl members) (hd members);
                 in
                   on_core env m (map param members)
                     (fold (fn x => unify env m (param x, param keep))
                       (remove (op =) keep members))
                 end
             | Reached reached => (reorder env m v reached; enter ())))
        end
    | _ => ())
  end;


(* the forced steps by a worklist *)

fun step_constraint (env: env) (m: machine) id =
  (case Inttab.lookup (! (#cstrs m)) id of
    NONE => ()
  | SOME (c as {lhs, rhs, ...}) =>
      let val {steps, trial_steps, in_trial, ...} = #counts env in
        count steps 1;
        if ! in_trial > 0 then count trial_steps 1 else ();
        (case forced_step env (unify env m) c (! (#core m)) of
          NONE =>
            (case direct_form (#tye (! (#core m))) c of
              SOME (X as TVar (xi, _), below, a) =>
                (update_direct env Inttab.insert_set m (xi, below, a) id;
                 if has_direct m (xi, not below, a) then
                   (*F8*)
                   let
                     (*read only at an error, from the machine as the clash left it*)
                     fun cs () =
                       c :: (case Vartab.lookup (! (#direct m)) xi of
                         SOME (lows, ups) =>
                           maps (fn sides =>
                             map_filter (Inttab.lookup (! (#cstrs m)))
                               (Inttab.keys (the_default Inttab.empty (Symtab.lookup sides a))))
                             [lows, ups]
                       | NONE => []);
                   in
                     remove_constraint env m id;
                     on_core env m [lhs, rhs] (same_head env cs X a);
                     add_constraint env m c
                   end
                 else enter_order env m id)
            | _ => enter_order env m id)
        | SOME (new, core') =>
            (remove_constraint env m id;
             on_core env m [lhs, rhs] (K core');
             List.app (add_constraint env m) (rev new)))
      end);

(*F7, in the order of the reference version*)
fun resolve_obligations (env: env) (m: machine) =
  let val ids = rev (sort_distinct int_ord (! (#owork m))) in
    #owork m := [];
    ids |> List.app (fn id =>
      (case Inttab.lookup (! (#obls m)) id of
        NONE => ()
      | SOME (ob as {opT, dom, ran, ...}) =>
          (count (#obligation_steps (#counts env)) 1;
           (case resolve_obligation env (unify env m) ob (! (#core m)) of
             NONE => ()
           | SOME (new, core') =>
               (remove_obligation env m id;
                on_core env m [opT, dom, ran] (K core');
                List.app (add_constraint env m) (rev new))))))
  end;

(*T14 (b): at a fixpoint, a full pass of the forced steps and Tarjan's algorithm find nothing*)
fun check_forced (env: env) (m: machine) =
  let
    val core = ! (#core m);
    val tye = #tye core;
    val cs = Inttab.fold (cons o #2) (! (#cstrs m)) [];
    fun undone c = is_some (forced_step env (unify_eq env) c core) handle CLASH _ => true;
    fun waits ob = is_none (resolve_obligation env (unify_eq env) ob core) handle CLASH _ => false;
  in
    (case find_first undone cs of
      SOME {lhs, rhs, ...} =>
        check_failure ("a forced step applies at a fixpoint to " ^ typ_string env tye lhs ^
          " <: " ^ typ_string env tye rhs)
    | NONE => ());
    if null (param_cycles tye cs) then () else check_failure "a cycle remains at a fixpoint";
    if null (same_heads tye cs) then ()
    else check_failure "a parameter has bounds of the same head at a fixpoint";
    if Inttab.forall (waits o #2) (! (#obls m)) then ()
    else check_failure "an obligation can be resolved at a fixpoint"
  end;

fun forced_fast (env: env) (fst: fstate) =
  edit fst (fn m =>
    let
      fun loop () =
        (case pop m of
          SOME id => (step_constraint env m id; loop ())
        | NONE => if null (! (#owork m)) then () else (resolve_obligations env m; loop ()));
    in loop (); if #check env = "against_sweep" then check_forced env m else () end);

(*the state of the generation: every constraint, obligation and node is added; vars: the variables'
  parameters; the maintained data have no other initialization*)
fun start (env: env) vars (st: state) : fstate =
  let
    val {cs, obls, nodes, ...} = st;
    val core = map_cs (K []) (map_obls (K []) st);
    val fields =
     {core = core, cstrs = Inttab.empty, next = 0, obls = Inttab.empty, occ = Vartab.empty,
      oocc = Vartab.empty, sorts = Vartab.empty, work = ([], []),
      queued = Inttab.empty, owork = [], labels = Vartab.make [(order_base, 0)],
      nexts = Vartab.make [(order_base, order_base)],
      prevs = Vartab.make [(order_base, order_base)], outs = Vartab.empty, ins = Vartab.empty,
      direct = Vartab.empty,
      log = []};
    val data =
     {held = Inttab.empty, succs = Vartab.empty, preds = Vartab.empty,
      lower = Vartab.empty, upper = Vartab.empty, counters = Vartab.empty,
      head_sets = Vartab.empty, above_lows = Vartab.empty, vars = vars, marks = Vartab.empty,
      ready = (Vartab.empty, Vartab.empty, Vartab.empty),
      ready_first = (Vartab.empty, Vartab.empty, Vartab.empty), occ0 = Vartab.empty,
      oocc0 = Vartab.empty, nocc = Vartab.empty, touched_nodes = Nodetab.empty,
      summaries = {above = Vartab.empty, below = Vartab.empty, lows = Vartab.empty}};
  in
    edit {fields = fields, data = data} (fn m =>
      (List.app (add_constraint env m) (rev cs); List.app (add_obligation env m) (rev obls);
       #log m := fold_rev (cons o Node_Added) (open_nodes nodes) (! (#log m))))
  end;


(* the maintained data: applying the log *)

fun drop_log fst = edit fst (fn m => #log m := []);

(*the two maintained data that change outside apply_log mapped: the nodes touched since the last
  examination (emptied by it) and C0's summaries (kept by its tests)*)
fun map_touched_summaries (f, g) ({fields, data}: fstate) : fstate =
  let
    val {held, succs, preds, lower, upper, counters, head_sets, above_lows, vars, marks, ready,
      ready_first, occ0, oocc0, nocc, touched_nodes, summaries} = data;
  in
    {fields = fields,
     data =
      {held = held, succs = succs, preds = preds, lower = lower, upper = upper,
       counters = counters, head_sets = head_sets, above_lows = above_lows, vars = vars,
       marks = marks, ready = ready, ready_first = ready_first,
       occ0 = occ0, oocc0 = oocc0, nocc = nocc, touched_nodes = f touched_nodes,
       summaries = g summaries}}
  end;

fun apply_log (env: env) (fst as {fields, data}: fstate) : fstate =
  let
    val {core, cstrs, obls, occ, oocc, log, ...} = fields;
    val tye = #tye core;
    val {updates, heads, touched, waiting_steps, index_updates, node_looks, ...} = #counts env;
    val {held = held0, succs = succs0, preds = preds0, lower = lower0, upper = upper0,
      counters = counters0, head_sets = head_sets0, above_lows = above_lows0, vars = vars0,
      marks = marks0, ready = (r1_0, r2_0, r3_0), ready_first = (f1_0, f2_0, f3_0), occ0, oocc0,
      nocc = nocc0, summaries = summaries0, ...} = data;
    (*the writes, and the constraints and obligations they touch*)
    val removed = fold (fn Removed (id, c) => Inttab.update (id, c) | _ => I) log Inttab.empty;
    val resolved =
      fold (fn Obligation_Resolved (id, ob) => Inttab.update (id, ob) | _ => I) log Inttab.empty;
    val assigned = fold (fn Assigned xi => cons xi | _ => I) log [];
    val changed_cs =
      fold (fn Added id => Inttab.insert_set id | Removed (id, _) => Inttab.insert_set id | _ => I)
        log Inttab.empty;
    val changed_os =
      fold (fn Obligation_Added id => Inttab.insert_set id
        | Obligation_Resolved (id, _) => Inttab.insert_set id | _ => I) log Inttab.empty;
    fun join tab =
      fold (fn xi => Inttab.fold (Inttab.insert_set o #1) (occurrences tab xi)) assigned;
    val touched_cs = join occ0 changed_cs;
    val touched_os = join oocc0 changed_os;
    val _ = count touched (Inttab.size touched_cs + Inttab.size touched_os);

    (*the index of the nodes takes in the assignments, then the new, the stamped and the closed
      nodes*)
    val node_at = Nodetab.lookup (#nodes core);
    val added_nodes = fold (fn Node_Added i => cons i | _ => I) log [];
    val stamped_nodes = fold (fn Node_Stamped node => cons node | _ => I) log [];
    val closed_nodes = fold (fn Node_Closed node => cons node | _ => I) log [];
    val nocc = Unsynchronized.ref nocc0;
    fun index f i p =
      (count index_updates 1;
       nocc := Vartab.map_default (p, Nodetab.empty) (f i) (! nocc));
    fun index_params Ts = map #1 (params_of env tye Ts);
    fun index_open f i =
      (case node_at i of
        SOME (node as (_, Open _)) => List.app (index f i) (node_params env tye node)
      | _ => ());
    val _ =
      assigned |> List.app (fn xi =>
        (case Vartab.lookup (! nocc) xi of
          NONE => ()
        | SOME ids =>
            (nocc := Vartab.delete xi (! nocc);
             params_of env tye [TVar (xi, [])] |> List.app (fn (p, _) =>
               Nodetab.fold (fn (i, ()) => fn () => index Nodetab.insert_set i p) ids ()))));
    val _ = List.app (index_open Nodetab.insert_set) added_nodes;
    val _ =
      stamped_nodes |> List.app (fn (i, Ts) =>
        (List.app (index Nodetab.remove_set i) (index_params Ts);
         index_open Nodetab.insert_set i));
    val _ =
      closed_nodes |> List.app (fn (i, Ts) =>
        List.app (index Nodetab.remove_set i) (index_params Ts));

    val held = Unsynchronized.ref held0;
    val succs = Unsynchronized.ref succs0;
    val preds = Unsynchronized.ref preds0;
    val lower = Unsynchronized.ref lower0;
    val upper = Unsynchronized.ref upper0;
    val counters = Unsynchronized.ref counters0;
    val head_sets = Unsynchronized.ref head_sets0;
    val above_lows = Unsynchronized.ref above_lows0;
    val vars = Unsynchronized.ref vars0;
    val marks = Unsynchronized.ref marks0;
    val r1 = Unsynchronized.ref r1_0;
    val r2 = Unsynchronized.ref r2_0;
    val r3 = Unsynchronized.ref r3_0;
    val f1 = Unsynchronized.ref f1_0;
    val f2 = Unsynchronized.ref f2_0;
    val f3 = Unsynchronized.ref f3_0;
    (*the parameters whose ready sets are to be judged again: after an update (touch, which counts
      it) or after their above_lows shrank*)
    val dirty = Unsynchronized.ref Vartab.empty;
    fun judge_again x = dirty := Vartab.insert_set x (! dirty);
    fun touch x = (judge_again x; count updates 1);
    (*for C0's summaries, while some are kept: the parameters from which those above (down: below
      them) and those below (up: above them) are dropped, and those whose head sets changed*)
    val tracked =
      not (Vartab.is_empty (#above summaries0) andalso Vartab.is_empty (#below summaries0) andalso
        Vartab.is_empty (#lows summaries0));
    fun note r x = if tracked then r := x :: ! r else ();
    val down_from = Unsynchronized.ref ([]: indexname list);
    val up_from = Unsynchronized.ref ([]: indexname list);
    val pairs_changed = Unsynchronized.ref ([]: indexname list);
    fun edge_changed x y = (note down_from x; note up_from y);

    fun has tab x = Vartab.defined (! tab) x;
    fun counter x = the_default (0, 0, 0) (Vartab.lookup (! counters) x);
    fun map_counter x f = (counters := Vartab.update (x, f (counter x)) (! counters); touch x);
    (*C2's property*)
    fun c2_property x = has vars x orelse #2 (counter x) > 0;
    fun ends tab x = Inttab.keys (occurrences (! tab) x);
    fun upper_end id = #2 (the (Inttab.lookup (! held) id));
    fun lower_end id = #1 (the (Inttab.lookup (! held) id));

    (*propagation: the lower flag and C2's property upward, the upper flag and the head set
      downward*)
    fun set_lower x =
      if has lower x then ()
      else
        (lower := Vartab.insert_set x (! lower); touch x;
         ends succs x |> List.app (fn id =>
           let val y = upper_end id in
             map_counter y (fn (c1, c2, c3) => (c1 + 1, c2, c3)); set_lower y
           end));
    fun set_upper x =
      if has upper x then ()
      else
        (upper := Vartab.insert_set x (! upper); touch x;
         List.app (set_upper o lower_end) (ends preds x));
    fun restrict _ NONE = ()
      | restrict x (SOME hs') =
          let
            val old = Vartab.lookup (! head_sets) x;
            val new =
              (case old of
                NONE => hs'
              | SOME hs => filter (Symtab.defined (Symtab.make_set hs')) hs);
            val _ = count heads (length hs' + (case old of NONE => 0 | SOME hs => length hs));
          in
            if old = SOME new then ()
            else
              (head_sets := Vartab.update (x, new) (! head_sets); touch x;
               note pairs_changed x;
               List.app (fn id => restrict (lower_end id) (SOME new)) (ends preds x))
          end;
    (*a direct typed lower bound with head a enters at y*)
    fun restrict_lows y a =
      let
        val old = Vartab.lookup (! above_lows) y;
        val new =
          (case old of
            NONE => heads_above env a
          | SOME hs => filter (fn h => le_head env (a, h)) hs);
      in
        if old = SOME new then ()
        else (above_lows := Vartab.update (y, new) (! above_lows); judge_again y)
      end;
    fun c2_change x delta =
      let
        val had = c2_property x;
        val _ = map_counter x (fn (c1, c2, c3) => (c1, c2 + delta, c3));
      in if had = c2_property x then () else c2_property_change x (not had) end
    and c2_property_change x gained =
      List.app (fn id => c2_change (upper_end id) (if gained then 1 else ~1)) (ends succs x);
    fun set_var x =
      if has vars x then ()
      else
        let val had = c2_property x in
          vars := Vartab.insert_set x (! vars); touch x;
          if had then () else c2_property_change x true
        end;

    (*what one constraint contributes.  Only one between two parameters is held: a bound with a
      head, and a waiting obligation, set a flag and shrink a head set, which leaving never undoes
      (7.6)*)
    fun enter id ({lhs, rhs, ...}: cstr) =
      (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
        (TVar (x, _), TVar (y, _)) =>
          (held := Inttab.update (id, (x, y)) (! held);
           succs := Vartab.map_default (x, Inttab.empty) (Inttab.insert_set id) (! succs);
           preds := Vartab.map_default (y, Inttab.empty) (Inttab.insert_set id) (! preds);
           edge_changed x y;
           map_counter y (fn (c1, c2, c3) => (if has lower x then c1 + 1 else c1, c2, c3 + 1));
           if c2_property x then c2_change y 1 else ();
           if has lower x then set_lower y else ();
           if has upper y then set_upper x else ();
           restrict x (Vartab.lookup (! head_sets) y))
      | (Type (a, _), TVar (y, _)) => (note up_from y; set_lower y; restrict_lows y a)
      | (TVar (x, _), Type (a, _)) => (set_upper x; restrict x (SOME (heads_below env a)))
      | _ => raise Fail "Coercion_Inference: a constraint without a parameter at a fixpoint");
    (*a held constraint leaves; a typed lower bound that leaves needs no note for the summaries:
      F5 and F8 remove it only by assigning its parameter*)
    fun leave id =
      (case Inttab.lookup (! held) id of
        NONE => ()
      | SOME (x, y) =>
          (held := Inttab.delete id (! held);
           succs := Vartab.map_entry x (Inttab.remove_set id) (! succs);
           preds := Vartab.map_entry y (Inttab.remove_set id) (! preds);
           edge_changed x y;
           map_counter y (fn (c1, c2, c3) => (if has lower x then c1 - 1 else c1, c2, c3 - 1));
           if c2_property x then c2_change y ~1 else ()));
    fun enter_obligation x = (set_upper x; restrict x (SOME (heads_below env "fun")));

    (*each leaves as it was held, then enters as it is now*)
    val _ = Inttab.fold (fn (id, ()) => fn () => leave id) touched_cs ();
    val _ =
      assigned |> List.app (fn xi =>
        if has vars xi then List.app (set_var o #1) (params_of env tye [TVar (xi, [])]) else ());
    val _ =
      log |> List.app (fn Variables_Added Ts => List.app (set_var o #1) (params_of env tye Ts)
        | _ => ());
    val _ =
      Inttab.fold (fn (id, ()) => fn () =>
        (case Inttab.lookup cstrs id of
          SOME c => enter id c
        | NONE => ())) touched_cs ();
    val _ =
      Inttab.fold (fn (id, ()) => fn () =>
        (case Inttab.lookup obls id of
          SOME {opT, ...} =>
            (case Type_Infer.deref tye opT of
              TVar (x, _) => enter_obligation x
            | _ => raise Fail "Coercion_Inference: a waiting obligation on a type")
        | NONE => ())) touched_os ();

    (*waiting: the parts that contain a touched parameter that was marked or is a root*)
    fun roots_of ({dom, ran, ...}: obligation) = map #1 (params_of env tye [dom, ran]);
    fun is_root p =
      Inttab.exists (fn (id, ()) =>
        (count waiting_steps 1;
         (case Inttab.lookup obls id of
           SOME ob => member (op =) (roots_of ob) p
         | NONE => false))) (occurrences oocc p) orelse
      Nodetab.exists (fn (i, ()) =>
        (count waiting_steps 1; member (op =) (result_only env tye (node_entry core i)) p))
        (node_occurrences (! nocc) p);
    fun cstr_params ({lhs, rhs, ...}: cstr) = map #1 (params_of env tye [lhs, rhs]);
    fun present tab gone id =
      (case Inttab.lookup tab id of SOME x => x | NONE => the (Inttab.lookup gone id));
    (*the touched parameters, by one traversal of what the log touched*)
    val (_, touched_params) =
      (Vartab.empty, Vartab.empty)
      |> Inttab.fold (fn (id, ()) =>
          let val c: cstr = present cstrs removed id
          in add_params env tye [#lhs c, #rhs c] end) touched_cs
      |> Inttab.fold (fn (id, ()) =>
          let val ob: obligation = present obls resolved id
          in add_params env tye [#dom ob, #ran ob] end) changed_os
      |> add_params env tye (map (fn xi => TVar (xi, [])) assigned)
      |> fold (fn i => add_params env tye (index_types (the (node_at i)))) added_nodes
      |> fold (add_params env tye o #2) closed_nodes;
    val swept = Unsynchronized.ref Vartab.empty;
    fun sweep p =
      if Vartab.defined (! swept) p then ()
      else
        let
          fun reach q part =
            if Vartab.defined part q then part
            else
              (count waiting_steps 1;
                Inttab.fold (fn (id, ()) => fn part' =>
                  (count waiting_steps 1;
                    fold reach (cstr_params (the (Inttab.lookup cstrs id))) part'))
                  (occurrences occ q) (Vartab.insert_set q part));
          val part = reach p Vartab.empty;
          val waits = Vartab.exists (is_root o #1) part;
        in
          Vartab.fold (fn (q, ()) => fn () =>
            (swept := Vartab.insert_set q (! swept);
             if waits = has marks q then ()
             else (marks := (if waits then Vartab.insert_set q else Vartab.remove_set q) (! marks);
               touch q))) part ()
        end;
    val _ =
      Vartab.fold (fn (p, ()) => fn () =>
        if Vartab.defined marks0 p orelse is_root p then sweep p else ()) touched_params ();

    (*the nodes whose examination may now be due (11.4), added to those touched since the last
      examination: the new ones, the stamped ones (their index types may have changed with this
      log), those whose index types the log assigned a parameter of, those decisions marked, and
      those of the touched parameters.  A parameter that leaves a remaining constraint is touched;
      one that leaves a waiting part without a constraint was a root, and is touched*)
    fun nodes_of tab p = Nodetab.fold (Nodetab.insert_set o #1) (node_occurrences tab p);
    fun marked (i, _) =
      if Nodetab.defined (#nodes core) i then
        fold Nodetab.insert_set
          (#1 (Deferred_Node.open_parents (count node_looks) i (#nodes core)))
      else I;  (*dropped from the copy of a final round*)
    val touched_nodes =
      #touched_nodes data
      |> fold Nodetab.insert_set added_nodes
      |> fold (Nodetab.insert_set o #1) stamped_nodes
      |> fold (nodes_of nocc0) assigned
      |> fold marked closed_nodes
      |> Vartab.fold (nodes_of (! nocc) o #1) touched_params;

    (*the ready sets*)
    fun judge x =
      let
        fun put r b = r := (if b then Vartab.insert_set x else Vartab.remove_set x) (! r);
        fun first tab = any_takes_arguments env (the (Vartab.lookup (! tab) x));
        val (c1, c2, c3) = counter x;
        val free = not (Vartab.defined tye x) andalso not (has marks x);
        val ready1 = free andalso has lower x andalso c1 = 0;
        val ready2 = free andalso has upper x andalso c2 = 0 andalso has vars x;
        val ready3 = free andalso has upper x andalso c3 = 0;
        val first23 = (ready2 orelse ready3) andalso first head_sets;
      in
        put r1 ready1; put f1 (ready1 andalso first above_lows);
        put r2 ready2; put f2 (ready2 andalso first23);
        put r3 ready3; put f3 (ready3 andalso first23)
      end;
    val _ = List.app judge assigned;
    val _ = Vartab.fold (fn (x, ()) => fn () => judge x) (! dirty) ();

    (*C0's summaries that read what changed, along the held constraints as they are now: those
      above a parameter from a changed one down, those below it from a changed one up; a walk ends
      where no summary is kept, since a parameter that has one has it for those beyond it*)
    val summaries =
      let
        val {above = above0, below = below0, lows = lows0} = summaries0;
        val visits = #first_use_visits (#counts env);
        fun lower_ends x = map lower_end (ends preds x);
        fun upper_ends x = map upper_end (ends succs x);
        fun drop_above x tab =
          if Vartab.defined tab x then
            (count visits 1; fold drop_above (lower_ends x) (Vartab.delete x tab))
          else tab;
        fun drop_below x (tab, tab') =
          if Vartab.defined tab x orelse Vartab.defined tab' x then
            (count visits 1;
             fold drop_below (upper_ends x) (Vartab.delete_safe x tab, Vartab.delete_safe x tab'))
          else (tab, tab');
        val changed = ! pairs_changed;
      in
        if not tracked then summaries0
        else
          let
            val above' =
              fold drop_above (! down_from @ maps lower_ends changed) above0
              |> fold Vartab.delete_safe assigned;
            val (below', lows') =
              fold drop_below (! up_from @ maps upper_ends changed) (below0, lows0);
          in
            {above = above', below = fold Vartab.delete_safe assigned below',
             lows = fold Vartab.delete_safe assigned lows'}
          end
      end;
  in
    {fields = #fields (drop_log fst),
     data =
      {held = ! held, succs = ! succs, preds = ! preds, lower = ! lower, upper = ! upper,
       counters = ! counters, head_sets = ! head_sets, above_lows = ! above_lows, vars = ! vars,
       marks = ! marks, ready = (! r1, ! r2, ! r3), ready_first = (! f1, ! f2, ! f3),
       occ0 = occ, oocc0 = oocc, nocc = ! nocc,
       touched_nodes = touched_nodes, summaries = summaries}}
  end;


(* what condition 3 and C0's test read of the maintained data *)

(*the parameters at one end of the held constraints in tab (preds, succs) at x: f picks the end*)
fun held_ends ({held, ...}: maintained) tab f x =
  Inttab.fold (fn (id, ()) => cons (f (the (Inttab.lookup held id)))) (occurrences tab x) [];

(*what condition 3 (7.6) reads of a parameter y beyond the selected one: its sort and its head set
  (none: every head); NONE for one above it (not upward) with the empty sort, which it skips*)
fun room_pair ({sorts, ...}: fields) ({head_sets, ...}: maintained) upward y =
  let val S = the_default [] (Vartab.lookup sorts y) in
    if upward orelse not (null S) then SOME (S, Vartab.lookup head_sets y) else NONE
  end;

(*the heads of the direct typed lower bounds of y, from the index of F8*)
fun direct_lows ({direct, ...}: fields) y =
  (case Vartab.lookup direct y of
    SOME (lows, _) => Symtab.fold (fn (a, ids) => not (Inttab.is_empty ids) ? cons a) lows []
  | NONE => []);

(*a summary of x in tab, as C0's summaries and condition 3 of a round keep them: the union of own y
  and the summary of y for the parameters y next to x, each computed once; visit is called for each
  parameter next to one whose summary is computed*)
fun summarize next own visit =
  let
    fun summary x tab =
      (case Vartab.lookup tab x of
        SOME v => (v, tab)
      | NONE =>
          let
            val (v, tab') =
              fold (fn y => fn (v, tab) =>
                  let
                    val _ = visit ();
                    val (w, tab') = summary y tab;
                  in (fold (insert (op =)) (own y @ w) v, tab') end)
                (next x) ([], tab);
          in (v, Vartab.update (x, v) tab') end);
  in summary end;


(* T14 (b): the maintained data against a sweep *)

fun check_maintained (env: env) ({fields, data}: fstate) =
  let
    val st = reference_view fields;
    val tye = #tye st;
    val {lower, upper, counters, head_sets, above_lows, vars, marks, ready = (r1, r2, r3),
      ready_first = (f1, f2, f3), ...} = data;
    val {G, waiting, is_var, has_low, has_up, selects, head_set, condition1, ...} =
      sweep (uncounted env) st;
    val keys = Pgraph.keys G;
    fun has_c2 x = exists is_var (Pgraph.all_preds G [x]);
    (*each constraint counted, parallel ones separately*)
    val swept_counters =
      fold (fn {lhs, rhs, ...} =>
        (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
          (TVar (x, _), TVar (y, _)) =>
            Vartab.map_default (y, (0, 0, 0)) (fn (c1, c2, c3) =>
              (if has_low x then c1 + 1 else c1, if has_c2 x then c2 + 1 else c2, c3 + 1))
        | _ => I)) (#cs st) Vartab.empty;
    fun in_G x = Pgraph.defined G x;
    fun bool b = if b then "true" else "false";
    fun triple (a, b, c) = "(" ^ commas (map string_of_int [a, b, c]) ^ ")";
    fun differ datum x maintained swept =
      check_failure ("the " ^ datum ^ " of " ^ Term.string_of_vname x ^ ": maintained " ^
        maintained ^ ", swept " ^ swept);
    fun compare datum show x (maintained, swept) =
      if maintained = swept then () else differ datum x (show maintained) (show swept);
    val unassigned = filter_out (Vartab.defined tye);
    val params =
      distinct (op =)
        (keys @ unassigned (Vartab.keys (waiting ()) @ Vartab.keys marks @ Vartab.keys lower @
          Vartab.keys upper @ Vartab.keys counters @ Vartab.keys r1 @ Vartab.keys r2 @
          Vartab.keys r3 @ Vartab.keys f1 @ Vartab.keys f2 @ Vartab.keys f3));
    fun show_heads NONE = "every head"
      | show_heads (SOME hs) = commas_quote hs;
    (*the parameters recorded in the ready set of step n; after a smaller head set, C2 and C3 may
      record fewer*)
    fun check_first n f x =
      let
        val (maintained, swept) =
          (Vartab.defined f x,
           in_G x andalso selects n x andalso any_takes_arguments env (condition1 n x));
      in
        if maintained = swept orelse
          n > 1 andalso not maintained andalso is_some (! (#smaller_head_set (#counts env)))
        then ()
        else
          differ ("record in the ready set of C" ^ string_of_int n) x (bool maintained)
            (bool swept)
      end;
    fun check_param x =
      (compare "waiting mark" bool x (Vartab.defined marks x, Vartab.defined (waiting ()) x);
       compare "lower flag" bool x (Vartab.defined lower x, in_G x andalso has_low x);
       compare "upper flag" bool x (Vartab.defined upper x, in_G x andalso has_up x);
       compare "counters" triple x
        (the_default (0, 0, 0) (Vartab.lookup counters x),
         the_default (0, 0, 0) (Vartab.lookup swept_counters x));
       compare "variable property" bool x (Vartab.defined vars x, is_var x);
       compare "C1 readiness" bool x (Vartab.defined r1 x, in_G x andalso selects 1 x);
       compare "C2 readiness" bool x (Vartab.defined r2 x, in_G x andalso selects 2 x);
       compare "C3 readiness" bool x (Vartab.defined r3 x, in_G x andalso selects 3 x);
       if in_G x andalso has_up x then
         let
           val swept = head_set x;
           val show = commas_quote;
         in
           (case Vartab.lookup head_sets x of
             NONE => differ "head set" x "every head" (show swept)
           | SOME hs =>
               if not (subset (op =) (hs, swept)) then differ "head set" x (show hs) (show swept)
               else if subset (op =) (swept, hs) then ()
               else
                 let val r = #smaller_head_set (#counts env) in
                   if is_some (! r) then ()
                   else
                     r := SOME ("Coercion_Inference check: a run with a reading had the head set " ^
                       show hs ^ " of " ^ Term.string_of_vname x ^ ", swept " ^ show swept)
                 end)
         end
       else ();
       (*in C1's ready set, the typed lower bounds are the direct ones (7.6)*)
       if Vartab.defined r1 x then
         compare "heads above every direct typed lower bound" show_heads x
           (Vartab.lookup above_lows x, SOME (condition1 1 x))
       else ();
       check_first 1 f1 x; check_first 2 f2 x; check_first 3 f3 x);
    (*the index of the nodes: each undecided node at the parameters of its index types*)
    val swept_nocc =
      Nodetab.fold_rev (fn (i, node as (_, Open _)) =>
          fold (fn p => Vartab.map_default (p, []) (cons i)) (node_params (uncounted env) tye node)
        | _ => I) (#nodes st) Vartab.empty;
    fun check_index p =
      compare "undecided nodes" (commas o map Deferred_Node.spell_numbers) p
        (Nodetab.keys (node_occurrences (#nocc data) p),
         the_default [] (Vartab.lookup swept_nocc p));
    val labels = #labels fields;
    (*a constraint between two parameters: they stand in this order, and it is entered at both*)
    fun check_order (id, {lhs, rhs, ...}: cstr) =
      (case (Type_Infer.deref tye lhs, Type_Infer.deref tye rhs) of
        (TVar (x, _), TVar (y, _)) =>
          let fun entered tab z = Inttab.defined (occurrences (tab fields) z) id in
            if not (Vartab.defined labels x andalso Vartab.defined labels y) then
              differ "order" x "no place" "a place"
            else if order_rank labels x >= order_rank labels y then
              differ "order" x ("not below " ^ Term.string_of_vname y) "below"
            else if not (entered #outs x andalso entered #ins y) then
              differ "order" x "a constraint not entered" "entered"
            else ()
          end
      | _ => ());
    (*the ordered list: from order_base, each labelled parameter once, in increasing rank*)
    fun check_list x n =
      let val y = the (Vartab.lookup (#nexts fields) x) in
        if Vartab.lookup (#prevs fields) y <> SOME x then
          check_failure ("the ordered list does not lead back from " ^ Term.string_of_vname y)
        else if y = order_base then
          if n = Vartab.size labels then ()
          else check_failure "a labelled parameter is not in the ordered list"
        else if not (Vartab.defined labels y) orelse order_rank labels x >= order_rank labels y
        then check_failure ("the ordered list leaves the order of labels at " ^
          Term.string_of_vname y)
        else check_list y (n + 1)
      end;
    (*C0's summaries where they are kept: those of the regions of G as they are now*)
    val sums = #summaries data;
    fun beyond region x = if in_G x then region G x else [];
    fun show_pairs ps =
      commas (ps |> map (fn (S, hs) =>
        "{" ^ commas S ^ "}: " ^ (case hs of NONE => "every head" | SOME hs => commas_quote hs)));
    fun check_summary datum show tab swept =
      Vartab.fold (fn (x, v) => fn () =>
        if Vartab.defined tye x then differ datum x "kept" "an assigned parameter"
        else
          let val v' = swept x in
            if subset (op =) (v, v') andalso subset (op =) (v', v) then ()
            else differ datum x (show v) (show v')
          end) tab ();
  in
    List.app check_param params; check_list order_base 1;
    Inttab.fold (K o check_order) (#cstrs fields) ();
    List.app check_index (distinct (op =) (Vartab.keys (#nocc data) @ Vartab.keys swept_nocc));
    check_summary "summary above" show_pairs (#above sums)
      (map_filter (room_pair fields data false) o beyond above);
    check_summary "summary below" show_pairs (#below sums)
      (map_filter (room_pair fields data true) o beyond below);
    check_summary "summary of the lower bounds below" commas_quote (#lows sums)
      (maps (map (head_of tye) o typed_lows G) o beyond below)
  end;


(* rounds from the maintained data *)

(*condition 3 for head h on such a pair: a head of the head set below h (upward) or above h that
  admits the sort*)
fun leaves_room (env: env) upward h (S, hs) =
  let
    val le = le_head env;
    val gs =
      (case hs of
        SOME gs => filter (fn g => if upward then le (g, h) else le (h, g)) gs
      | NONE => if upward then heads_below env h else heads_above env h);
    val _ = count (#heads (#counts env)) (length gs);
  in exists (fn g => admits env g S) gs end;

fun fast_selection (env: env) ({fields, data}: fstate) : selection option =
  let
    val {sorts, ...} = fields;
    val {succs, preds, head_sets, above_lows, ready = (r1, r2, r3), ready_first = (f1, f2, f3),
      ...} = data;
    val {region_visits, heads, sweep_reads, ...} = #counts env;
    fun sort_of x = the_default [] (Vartab.lookup sorts x);
    fun param x = TVar (x, sort_of x);
    (*a round whose values do not fit together reads the parts from a sweep*)
    val swept = Lazy.lazy (fn () =>
      let
        val st = reference_view fields;
        val _ = count sweep_reads (length (#cs st));
      in parts_graph env st end);

    (*7.6 "the steps": the parameters recorded in the ready set when there are any, else all of
      it*)
    fun selection step set first =
      let
        val upward = step = 1;
        (*condition 3, once per round over the union of the regions: the (sort, head set) pairs
          of the parameters beyond each parameter, kept for the round*)
        val memo = Unsynchronized.ref Vartab.empty;
        fun pairs x =
          let
            val (ps, tab) =
              summarize (if upward then held_ends data preds #1 else held_ends data succs #2)
                (the_list o room_pair fields data upward) (fn () => count region_visits 1) x
                (! memo);
          in memo := tab; ps end;
        (*the typed lower bounds of a parameter that C1 selects are its direct ones (7.6)*)
        fun candidates x =
          let
            val hs = the (Vartab.lookup (if upward then above_lows else head_sets) x);
            val _ = count heads (length hs);
            fun fits h =
              admits env h (sort_of x) andalso forall (leaves_room env upward h) (pairs x);
          in (hs, fits) end;
      in
        SOME
         {step = step, selected = Vartab.keys (if Vartab.is_empty first then set else first),
          param = param, candidates = candidates,
          part = fn x => part_of (Lazy.force swept) x}
      end;
  in
    if not (Vartab.is_empty r1) then selection 1 r1 f1
    else if not (Vartab.is_empty r2) then selection 2 r2 f2
    else if not (Vartab.is_empty r3) then selection 3 r3 f3
    else NONE
  end;

(*T14 (b): the type and the candidates of each selected parameter against a sweep, computed
  without counting (check_maintained has compared the selected parameters); fewer candidates only
  after a smaller head set*)
fun check_candidates (env: env) (fst: fstate) =
  let
    val env' = uncounted env;
    val smaller = is_some (! (#smaller_head_set (#counts env)));
    fun check (fast: selection) (swept: selection) x =
      let val (hs, hs') = (candidates_of fast x, candidates_of swept x) in
        if #param fast x <> #param swept x then
          check_failure ("the sort of " ^ Term.string_of_vname x ^ " is not the swept one")
        else if subset (op =) (hs, hs') andalso (smaller orelse subset (op =) (hs', hs)) then ()
        else
          check_failure ("the candidates of " ^ Term.string_of_vname x ^ ": maintained " ^
            commas_quote hs ^ ", swept " ^ commas_quote hs')
      end;
  in
    (case (fast_selection env' fst, sweep_selection env' NONE (reference_view (#fields fst))) of
      (SOME fast, SOME swept) => List.app (check fast swept) (#selected fast)
    | _ => ())
  end;


(* C0's test from the maintained data *)

(*first_use_test for a parameter X at a fixpoint of the forced steps: the log applied first, then
  from the maintained data and C0's summaries of the regions of X, those missing computed and kept
  (P11).  Result: the test, and the state with the log applied and the summaries*)
fun fast_first_use_heads (env: env) at (fst: fstate) (TVar (x, S)) =
      let
        val fst' as {fields, data} =
          if null (#log (#fields fst)) then fst else apply_log env fst;
        val {lower, upper, head_sets, preds, succs, summaries = sums, ...} = data;
        val {heads, first_use_visits, ...} = #counts env;
        fun visit () = count first_use_visits 1;
        fun lows_of y = let val hs = direct_lows fields y in count heads (length hs); hs end;
        val below_x = held_ends data preds #1;
        val above_x = held_ends data succs #2;
        val (lows, sums_lows) =
          if Vartab.defined lower x then
            summarize below_x lows_of visit x (#lows sums)
            |>> fold (insert (op =)) (lows_of x)
          else ([], #lows sums);
        val (pairs_below, sums_below) =
          summarize below_x (the_list o room_pair fields data true) visit x (#below sums);
        val (pairs_above, sums_above) =
          summarize above_x (the_list o room_pair fields data false) visit x (#above sums);
        val ups = if Vartab.defined upper x then SOME (the (Vartab.lookup head_sets x)) else NONE;
        fun room upward pairs h = forall (leaves_room env upward h) pairs;
        (*the positions x stands at directly, as swept_first_use_heads*)
        val direct = above_x x;
        fun position h p =
          let
            val lows_p = direct_lows fields p;
            val S' = the_default [] (Vartab.lookup (#sorts fields) p);
            val _ = visit ();
          in
            exists (fn g =>
                above_every env lows_p g andalso admits env g S' andalso
                  (case Vartab.lookup head_sets p of SOME hs => member (op =) hs g | NONE => true))
              (heads_above env h)
          end;
      in
        (first_use_test env at S
          (lows, ups, room true pairs_below,
           fn h => room false pairs_above h andalso forall (position h) direct),
         map_touched_summaries
          (I, K {above = sums_above, below = sums_below, lows = sums_lows}) fst')
      end
  | fast_first_use_heads _ _ _ _ = raise Fail "fast_first_use_heads";

(*T14 (b): C0's test from the maintained data against the one by a sweep, computed without
  counting, on every head it is asked about.  Only a smaller head set that check_maintained noted at
  a fixpoint of the solver (after which no reading exists) excuses a difference: other heads to
  choose among, or a head that fails*)
fun check_first_use_heads (env: env) at (fst: fstate) (X as TVar (x, _)) =
      let
        val ({passes, among}, fst') = fast_first_use_heads env at fst X;
        val {passes = passes', among = among'} =
          first_use_heads (uncounted env) at (reference_view (#fields fst')) X;
        val smaller = is_some (! (#smaller_head_set (#counts env)));
        fun failure what maintained swept =
          check_failure ("C0's test of " ^ Term.string_of_vname x ^ ", " ^ what ^ ": maintained " ^
            maintained ^ ", swept " ^ swept);
        fun show NONE = "none"
          | show (SOME (upward, hs)) =
              (if upward then "the least of " else "the greatest of ") ^ commas_quote hs;
        val sorted = Option.map (apsnd sort_strings);
        val _ =
          if sorted among = sorted among' orelse smaller then ()
          else failure "the heads among which it takes one" (show among) (show among');
        fun checked h =
          let val (p, p') = (passes h, passes' h) in
            if p = p' orelse (smaller andalso not p) then p
            else failure ("the head " ^ quote h) (Bool.toString p) (Bool.toString p')
          end;
      in ({passes = checked, among = among}, fst') end
  | check_first_use_heads _ _ _ _ = raise Fail "check_first_use_heads";


(* the solver *)

(*the log at a fixpoint of the forced steps: applied, or dropped when every round is computed by a
  sweep (T14 (c))*)
fun fixpoint_log (env: env) fst =
  if #check env = "rounds_by_sweep" then drop_log fst else apply_log env fst;

fun fast_ops (env: env) : fstate ops =
  {core = core_of,
   view = reference_view o #fields,
   first_use_heads = fn at => fn fst => fn X =>
     (case #check env of
       "rounds_by_sweep" => (first_use_heads env at (reference_view (#fields fst)) X, fst)
     | "against_sweep" => check_first_use_heads env at fst X
     | _ => fast_first_use_heads env at fst X),
   assign = fn X => fn h => fn fst =>
     edit fst (fn m => on_core env m [X] (assign_head env X h)),
   unify = fn (T, U) => fn fst => edit fst (fn m => on_core env m [T, U] (unify env m (T, U))),
   map_first_use_idx = fn f => fn fst =>
     edit fst (fn m => #core m := map_first_use_idx f (! (#core m))),
   forced = forced_fast env};

(*the nodes a fixpoint examines: of those touched since the last examination, from the maintained
  data; under T14 (c) by a sweep, and under T14 (b) compared with it.  Result: these, and the state
  with no node touched*)
fun examined_nodes (env: env) (fst as {fields, data}: fstate) =
  let
    val {core, occ, ...} = fields;
    val {marks, touched_nodes, ...} = data;
    fun maintained () =
      let
        fun blocked xi = not (Inttab.is_empty (occurrences occ xi)) orelse Vartab.defined marks xi;
        val ids = Nodetab.keys touched_nodes;
      in
        count (#node_looks (#counts env)) (length ids);
        filter (examined env (#tables core) (#tye core) blocked (#nodes core)) ids
      end;
    val ints = commas o map Deferred_Node.spell_numbers;
    val ids =
      (case #check env of
        "rounds_by_sweep" => due_nodes env (reference_view fields)
      | "against_sweep" =>
          let
            val (ids, swept) = (maintained (), due_nodes (uncounted env) (reference_view fields));
          in
            if ids = swept then ids
            else
              check_failure ("the nodes a fixpoint examines: maintained " ^ ints ids ^ ", swept " ^
                ints swept)
          end
      | _ => maintained ());
  in (ids, map_touched_summaries (K Nodetab.empty, I) fst) end;

fun fast_rounds (env: env) (nodes: fstate node_steps option) =
  let
    val by_sweep = #check env = "rounds_by_sweep";
    val against_sweep = #check env = "against_sweep";
    fun rounds n chosen fst =
      let
        val fst2 = fixpoint_log env (forced_fast env fst);
        val _ =
          if against_sweep then (check_maintained env fst2; check_candidates env fst2) else ();
      in
        (case Option.map (fn {examination, ...} => examination fst2) nodes of
          SOME (true, fst3) => rounds n chosen fst3
        | SOME (false, fst3) => c0 n chosen fst3
        | NONE => c0 n chosen fst2)
      end
    and c0 n chosen fst2 =
      (case first_uses env (fast_ops env) chosen fst2 of
        (true, chosen', fst3) => rounds n chosen' fst3
      | (false, chosen', fst3) => choose n chosen' fst3)
    and choose n chosen fst2 =
      let
        val {cstrs, obls, ...} = #fields fst2;
        (*a pass over the nodes: only at the end, and before a final round or a default*)
        val undecided =
          Lazy.lazy (fn () =>
            (count (#node_looks (#counts env)) (Nodetab.size (#nodes (core_of fst2)));
             open_nodes (#nodes (core_of fst2))));
      in
        if Inttab.is_empty cstrs andalso Inttab.is_empty obls andalso null (Lazy.force undecided)
        then core_of fst2
        else
          (case
            (if by_sweep then sweep_selection env NONE (reference_view (#fields fst2))
             else fast_selection env fst2)
           of
            SOME sel => choose_round n chosen sel fst2
          | NONE =>
              (case (nodes, Lazy.force undecided) of
                (SOME {final_round, ...}, _ :: _) => rounds n chosen (final_round fst2)
              | _ =>
                  if not (Inttab.is_empty obls) then
                    (*the waiting operators' own types are read off a sweep: the maintained data
                      hold no selection that disregards waiting*)
                    let
                      val _ = count (#operator_rounds (#counts env)) 1;
                      val st = reference_view (#fields fst2);
                    in
                      (case sweep_selection env (SOME (operator_params env st)) st of
                        SOME sel => (note_operators env st sel; choose_round n chosen sel fst2)
                      | NONE =>
                          (*the default of waiting operators: they are functions*)
                          rounds n chosen (edit fst2 (fn m =>
                            Inttab.fold_rev (fn (id, {opT, dom, ran, ...}) => fn () =>
                              (on_core env m [opT, dom, ran] (unify env m (opT, dom --> ran));
                               #owork m := id :: ! (#owork m))) obls ())))
                    end
                  else
                    (*C4: no parameter has a typed bound*)
                    rounds n chosen (edit fst2 (fn m =>
                      Inttab.fold_rev (fn (_, {lhs, rhs, ...}) => fn () =>
                        on_core env m [lhs, rhs] (unify env m (lhs, rhs))) cstrs ()))))
      end
    and choose_round n chosen (sel as {step, selected, ...}) fst2 =
      let
        val _ = trace_round env n sel;
        val fst3 = round env (fast_ops env) chosen sel fst2;
      in
        count (#rounds (#counts env)) 1;
        rounds (n + 1) (fold (fn x => Vartab.update (x, step)) selected chosen) fst3
      end;
  in rounds end;

(*from round n with the parameters chosen so far*)
fun solve_fast (env: env) nodes (n, chosen, st: state) =
  let
    val result = fast_rounds env nodes n chosen (start env (var_params env st) st);
  in
    (case ! (#smaller_head_set (#counts env)) of
      SOME msg => error msg
    | NONE => result)
  end;



(** preparation: declared types (step 2), types written on variables (step 2b) **)

(*the abstraction under constraints that state no type, and these constraints, outermost first*)
fun dest_abs_under _ (t as Abs _) = SOME ([], t)
  | dest_abs_under env (t as c $ u) =
      (case dest_constraint t of
        SOME (A, _) =>
          if is_open_typ env A then Option.map (apfst (cons c)) (dest_abs_under env u) else NONE
      | NONE => NONE)
  | dest_abs_under _ _ = NONE;

fun strip_open_constraints env t =
  (case dest_constraint t of
    SOME (A, u) => if is_open_param env A then strip_open_constraints env u else t
  | NONE => t);

(*a variable fixed without a type has the dummy type: its type is not declared (section 0)*)
fun declared_type ctxt xi =
  (case Proof_Context.def_type ctxt xi of
    SOME T => T <> dummyT
  | NONE => false);

fun declared ctxt (Free (x, _)) = declared_type ctxt (x, ~1)
  | declared ctxt (Var (xi, _)) = declared_type ctxt xi
  | declared _ _ = false;

(*step 2b; trial: the forced steps*)
fun written_types (env: env) trial ts st =
  let
    val ctxt = #ctxt env;
    fun add (P as TVar (xi, _)) W = Vartab.map_default (xi, (P, [])) (apsnd (insert (op =) W))
      | add _ _ = I;
    (*bs: the slot of each binder in scope, and whether its binder types it*)
    fun walk bs typed t tab =
      (case t of
        Abs (_, S, b) => walk ((S, typed) :: bs) false b tab
      | _ $ _ =>
          (case dest_constraint t of
            SOME (A, u) =>
              let
                val tab' =
                  if is_open_param env A then tab
                  else
                    (case strip_open_constraints env u of
                      v as Free (_, P) => if declared ctxt v then tab else add P A tab
                    | v as Var (_, P) => if declared ctxt v then tab else add P A tab
                    | Bound i =>
                        (case try (nth bs) i of
                          SOME (S, false) => if Type_Infer.is_paramT S then add S A tab else tab
                        | _ => tab)
                    | _ => tab);
                val typed' =
                  if is_open_typ env A then typed
                  else
                    (case A of
                      Type ("fun", [A1, _]) => not (is_open_param env A1)
                    | _ => false);
              in walk bs typed' u tab' end
          | NONE => let val (f, u) = Term.dest_comb t in walk bs false u (walk bs false f tab) end)
      | _ => tab);
    val tab = fold (walk [] false) ts Vartab.empty;

    fun fits Wi Wj =
      (count (#written_trials (#counts env)) 1;
        in_trial env trial (map_cs (K [{lhs = Wi, rhs = Wj, origin = (~1, [])}]) st); true)
        handle CLASH (code, msg) => if code = 6 then clash code msg else false;
    fun typ_of (_, (P, Ws)) st =
      (case Ws of
        [W] => unify_eq env (P, W) st
      | _ =>
          let
            val least = filter (fn Wi => forall (fn Wj => Wi = Wj orelse fits Wi Wj) Ws) Ws;
            fun none () =
              clash 0 (fn () =>
                "the types written on a variable have no least one: " ^
                  commas (map (typ_string env (#tye st)) Ws));
          in
            if null least then none ()
            else fold (fn W => unify_eq env (P, W)) least st handle CLASH _ => none ()
          end);
  in Vartab.fold typ_of tab st end;

(*f on the first occurrence, in reading order, of each variable without a declared type and of
  each bound variable whose binder does not type its slot, in the batch ts: on the variable, its
  parameter (a bound variable's: its slot) and the type written directly around it*)
fun fold_first_occurrences (env: env) f ts acc =
  let
    val ctxt = #ctxt env;
    fun first (Atom (v, written, bs)) (seen, acc) =
          (case
            (case v of
              Free (_, P as TVar _) => if declared ctxt v then NONE else SOME P
            | Var (_, P as TVar _) => if declared ctxt v then NONE else SOME P
            | Bound i =>
                (case try (nth bs) i of
                  SOME (S, false) => if Type_Infer.is_paramT S then SOME S else NONE
                | _ => NONE)
            | _ => NONE)
           of
            SOME (P as TVar (xi, _)) =>
              if Vartab.defined seen xi then (seen, acc)
              else (Vartab.insert_set xi seen, f (v, P, written) acc)
          | _ => (seen, acc))
      | first _ acc = acc;
  in #2 (fold (fold_reading env first) ts (Vartab.empty, acc)) end;

(*step 2b with first use (design audit D3): the type written on the first occurrence, in reading
  order, of a variable without a declared type, or of a bound variable whose binder does not type
  its slot, is its type; a type written on a later occurrence is only a coercion target (7.3)*)
fun first_written_types env =
  fold_first_occurrences env (fn (_, P, SOME W) => unify_eq env (P, W) | _ => I);


(** generation of constraints **)


(*the term with its insertion points marked, and its type, under the binders bs and below the nodes
  parents; coerce: coercions are permitted at the top.  detect: a deferred node is recorded, under
  the number that number gives, and a reference to it stands for it (11.4)*)
fun generate_by (env: env) detect number coerce bs parents =
  let
    (*f, whose clash gets the application of t to u under bs*)
    fun at_app st (bs, (t, T), (u, U)) =
      at_places env st (fn () =>
        let val write = Deferred_Node.user_text (#nodes st) (write_markers NONE) bs
        in [(bs, (write t, T), (write u, U))] end);

    (*a term of type T where U is expected*)
    fun expect coerce (T, U) t st =
      if coerce then insertion_point (T, U) t st else (t, equate env (T, U) st);

    fun gen bs coerce parents t st =
      (case if detect then node_of (#ctxt env) (#kinds env) t else NONE of
        SOME (kind, h, args) => node bs coerce parents kind h args st
      | NONE => gen' bs coerce parents t st)

    and gen' _ _ _ (t as Const (_, T)) st = (t, T, st)
      | gen' _ _ _ (t as Free (_, T)) st = (t, T, st)
      | gen' _ _ _ (t as Var (_, T)) st = (t, T, st)
      | gen' bs _ _ (t as Bound i) st =
          (t, #2 (nth bs i) handle General.Subscript =>
            error ("Loose bound variable: B." ^ string_of_int i), st)
      | gen' bs coerce parents (Abs (x, S, b)) st =
          let val (b', B, st') = gen ((x, S) :: bs) coerce parents b st
          in (Abs (x, S, b'), S --> B, st') end
      | gen' bs coerce parents (t as c $ u) st =
          (case dest_constraint t of
            SOME (A, _) =>
              (*step 2: the constraint directly around a declared variable is its type*)
              if declared (#ctxt env) u then constrained false bs coerce parents c A u st
              else if is_open_param env A then constrained false bs coerce parents c A u st
              else
                (case (A, dest_abs_under env u) of
                  (Type ("fun", [A1, A2]), SOME (cs, Abs (x, S, b))) =>
                    if is_open_typ env A then constrained false bs coerce parents c A u st
                    else
                      (*the binder rule*)
                      let
                        val (b', B, st1) =
                          gen ((x, S) :: bs) coerce parents b (equate env (S, A1) st);
                        val (b'', st2) =
                          at_app st1 (bs, (c, A --> A), (u, S --> B)) (fn () =>
                            expect (coerce andalso not (is_open_param env A2)) (B, A2) b' st1);
                        val st3 =
                          fold (fn Const (_, Type ("fun", [P, _])) => equate env (P, A)
                            | _ => I) cs st2;
                      in (c $ fold_rev (fn c' => fn t' => c' $ t') cs (Abs (x, S, b'')), A, st3) end
                | _ => constrained coerce bs coerce parents c A u st)
          | NONE => application bs coerce parents c u st)

    (*u under the written constraint c :: A; top: coercions are permitted at the constraint*)
    and constrained top bs coerce parents c A u st =
      let
        val (u', U, st1) = gen bs coerce parents u st;
        val (u'', st2) = at_app st1 (bs, (c, A --> A), (u, U)) (fn () => expect top (U, A) u' st1);
      in (c $ u'', A, st2) end

    and application bs coerce parents t u st =
      let val (t', T, st1) = gen bs coerce parents t st
      in #1 (operand bs coerce false parents (t, t', T) u st1) end

    (*the application of the operator t (generated t', of type T) to u: the application, its
      type, the state; and the operand as generated (without its own insertion point), its type,
      the type it is expected at.  of_node: u is an argument of a node, whose head's entry governs
      u itself only; inside u the node's own permission holds, as in E(C) (11.4)*)
    and operand bs coerce of_node parents (t, t', T) u st1 =
      let
        (*a pattern admits no coercion at its own place, as an argument forbidden by
          coercion_args; inside it, the general permission with first_use on, none with it off
          (7.3, plan 3.27 D2)*)
        val pattern = member pointer_eq (#patterns env) u;
        val general = Subtyping.update_coerce_arg (#ctxt env) coerce t;
        val coerce' = not pattern andalso general;
        val inside =
          if of_node then coerce
          else if pattern andalso Config.get (#ctxt env) first_use then general
          else coerce';
        val (u', U, st2) = gen bs inside parents u st1;
        val (d, st3) = fresh_walk [] st2;
        val (r, st4) = fresh_walk [] st3;
        fun here st = at_app st (bs, (t, T), (u, U));
        val (t'', st5) = here st4 (fn () =>
          (case (Type_Infer.deref (#tye st4) T, #fun_edges env) of
            (*d and r are assigned T's argument and result types, which stay the roots*)
            (Type ("fun", _), _) => (t', equate env (d --> r, T) st4)
          | (TVar (xi, _), true) =>
              if Type_Infer.is_param xi then
                (*the obligation waits; its insertion point is kept for F7*)
                let val i = #markers st4 in
                  (Free (marker_name i, T --> d --> r) $ t',
                    st4 |> map_obls (cons {opT = T, dom = d, ran = r, marker = i})
                    |> map_markers (Integer.add 1))
                end
              else (t', equate env (T, d --> r) st4)
          | (Type (a, _), true) =>
              if le_head env (a, "fun")
              then insertion_point (T, d --> r) t' st4
              else clash 1 (no_coercion env (#tye st4) (T, d --> r))
          | _ => (t', equate env (T, d --> r) st4)));
        val (u'', st6) = here st5 (fn () => expect coerce' (U, d) u' st5);
      in ((t'' $ u'', r, st6), (u', U, d)) end

    (*a node: its head is generated as a leaf, its arguments as the operands of its applications*)
    and node bs coerce parents kind h args st =
      let
        val i = number ();
        val (h', T, st1) = generate_by env false number coerce bs parents h st;
        fun arg a ((t, t', T), args', argTs, doms, st) =
          let val ((t'', r, st'), (a', A, d)) = operand bs coerce true [i] (t, t', T) a st
          in ((t $ a, t'', r), a' :: args', A :: argTs, d :: doms, st') end;
        val ((_, spine, R), args', argTs, doms, st2) = fold arg args ((h, h', T), [], [], [], st1);
        val entry =
          {kind = kind, head = Deferred_Node.strip_head h, spine = spine, args = rev args',
           argTs = rev argTs, headT = T, doms = rev doms, result = R, binders = bs,
           parents = parents, coerce = coerce};
      in
        (Deferred_Node.node_ref i R, R,
          st2 |> map_nodes (Nodetab.update (i, (entry, Open (NONE, false))))
          |> map_var_heads (Deferred_Node.add_var_head i (Deferred_Node.strip_head h)))
      end;
  in gen bs coerce parents end;

(*the batch: the nodes it has are numbered by walk order*)
fun generate env number = generate_by env true number true [] [];


(** deferred nodes in the two solvers (11.4 to 11.6) **)

(*the type slots of the abstractions of a term*)
fun slots (Abs (_, T, b)) = cons T #> slots b
  | slots (t $ u) = slots t #> slots u
  | slots _ = I;

(*the undecided nodes removed: the copy of a final round (11.5)*)
fun drop_open (nodes: nodes) =
  Nodetab.fold (fn (i, (_, Open _)) => Nodetab.delete i | _ => I) nodes nodes;

(*the copy of a final round: in the batch of the first-use pass and the decided nodes, each
  reference to an undecided node replaced by the node's application, as the copy no longer has
  those nodes*)
fun final_copy (st: state) =
  let val write = Deferred_Node.write_open (#nodes st) in
    st
    |> map_first_use (Option.map (fn {batch, table, not_taken, start} =>
      {batch = map write batch, table = table, not_taken = not_taken, start = start}))
    |> map_nodes
      (Nodetab.map (fn _ =>
        fn (entry, Done (t, app, final)) =>
            (Deferred_Node.map_node_entry (fn (spine, args) => (write spine, map write args)) I
              entry, Done (t, write app, final))
         | node => node)
      #> drop_open)
  end;

(*what the application of a decision did: the nodes it decided, those it found, the types whose
  parameters it may have assigned, and those it made variables' types*)
type applied = {decided: int list list, found: int list list, types: typ list, variables: typ list};

fun join_applied (a: applied) (b: applied) : applied =
  {decided = #decided a @ #decided b, found = #found a @ #found b, types = #types a @ #types b,
   variables = #variables a @ #variables b};

(*Decide t (11.4): t read at the node's place (read_decided), the types it writes on its outermost
  abstractions those of the head's operands, and the application of it to the node's arguments
  generates at the node's place what it would in E(C).  The node's own operand constraints stay,
  without their insertion points.  Then the other undecided nodes of its schematic-variable head,
  and the nodes found in it whose head has a decision, are decided*)
fun decide_node (env: env) i t (st: state) : state * applied =
  let
    val {argTs, doms, result, coerce, binders, ...} = node_entry st i;
    val head = is_some o node_of (#ctxt env) (#kinds env);
    val ((t', eqs, olds, news), st1) =
      let
        val (read, (tables, idx)) =
          Deferred_Node.read_decided (#ctxt env) head (length binders) t (#tables st, #idx st);
      in (read, map_tables_idx (K (tables, idx)) st) end;
    val slot_eqs =
      map (fn (k, T) => (T, nth doms k)) (Deferred_Node.slot_types (length argTs) t t');
    val app = Term.betapplys (t', map_index (Deferred_Node.arg_placeholder i) argTs);
    val (number, numbered) = Deferred_Node.numbering i;
    val (app', U, st2) =
      generate_by env true number coerce binders [i] app
        (fold (equate env) (eqs @ slot_eqs) st1);
    val found = numbered ();
    val variables = news @ slots app [];
    val st3 =
      at_places env st2
        (fn () => [Deferred_Node.decided_place (#nodes st2) (write_markers NONE) i U])
        (fn () => equate env (U, result) st2)
      |> map_nodes (Deferred_Node.reparent_arguments i app'
        #> Nodetab.map_entry i (apsnd (K (Done (t, app', false))))
        #> (#2 o Deferred_Node.mark_parents (count (#node_looks (#counts env))) i))
      |> map_var_types (append variables)
      |> map_first_use (Option.map (fn {batch, table, not_taken, start} =>
        {batch = batch, table = table @ untyped_entries env start variables,
         not_taken = not_taken, start = start}));
    val (others, var_heads) = Deferred_Node.head_decided i t (#var_heads st3) (#nodes st3);
    val st4 = map_var_heads (K var_heads) st3;
    val at_once =
      found |> map_filter (fn j =>
        Option.map (pair j) (Deferred_Node.head_decision var_heads (node_entry st4 j)));
    fun again (j, t_j) (st, a) =
      (case Nodetab.lookup (#nodes st) j of
        SOME (_, Open _) => decide_node env j t_j st ||> join_applied a
      | _ => (st, a));
  in
    fold again (map (rpair t) others @ at_once)
      (st4,
       {decided = [i], found = found,
        types =
          result :: argTs @ (if null slot_eqs then [] else doms) @
            (if Term.is_open t then map #2 binders else []) @ olds,
        variables = variables})
  end;

(*Refine U (11.4): U read by rule 2 (read_decided_typ), a new instance, unified into T, the new
  instance first: a T that is already an instance of U does not change.  Result: the state, and
  the parameters U took from the table*)
fun refine_node (env: env) i U (st: state) =
  let
    val _ = Deferred_Node.audit_refined (#ctxt env) (i, U);
    val (U', (_, olds, tables_idx)) =
      Deferred_Node.read_decided_typ U ([], [], (#tables st, #idx st));
  in (equate env (U', #headT (node_entry st i)) (map_tables_idx (K tables_idx) st), olds) end;

(*the operations on the state of either solver that the nodes need*)
type 'st node_ops =
 {core: 'st -> state,  (*its substitution and nodes*)
  map_nodes: (nodes -> nodes) -> 'st -> 'st,
  stamp: (int list * Deferred_Node.stamp) list -> tables * int -> 'st -> 'st,  (*an examination:
    its stamps, and the tables and the index after its calls of inst*)
  decide: int list -> term -> 'st -> 'st,
  refine: int list -> typ -> 'st -> 'st,
  forced: 'st -> 'st};

(*the stamps of an examination, and the tables and the index its calls of inst left*)
fun stamp_nodes stamps tables_idx =
  map_nodes (fold (fn (i, s) => Nodetab.map_entry i (apsnd (K (Open (SOME s, false))))) stamps)
  #> map_tables_idx (K tables_idx);

fun reference_node_ops (env: env) : state node_ops =
 {core = I, map_nodes = map_nodes, stamp = stamp_nodes, decide = fn i => #1 oo decide_node env i,
  refine = fn i => #1 oo refine_node env i, forced = forced env};

(*node i leaves the undecided nodes of the incremental state: decided, or dropped from a copy*)
fun close_node (m: machine) i =
  #log m := Node_Closed (i, index_types (the (Nodetab.lookup (#nodes (! (#core m))) i))) ::
    ! (#log m);

(*the incremental solver: every operation goes through its machine, so that the occurrence index,
  the worklists, the order and the log see it*)
fun fast_node_ops (env: env) : fstate node_ops =
 {core = core_of,
  map_nodes = fn f => fn fst => edit fst (fn m => on_core env m [] (map_nodes f)),
  stamp = fn stamps => fn tables_idx => fn fst => edit fst (fn m =>
    let
      val nodes = #nodes (! (#core m));
      (*a node whose stamps have read types moves in the index of the nodes*)
      val moved =
        map_filter (fn (i, (_, reads)) =>
          (case Nodetab.lookup nodes i of
            SOME (node as (_, Open (stamp, _))) =>
              if null reads andalso (case stamp of SOME (_, []) => true | NONE => true | _ => false)
              then NONE
              else SOME (i, index_types node)
          | _ => NONE)) stamps;
    in
      on_core env m [] (stamp_nodes stamps tables_idx);
      #log m := fold (cons o Node_Stamped) moved (! (#log m))
    end),
  decide = fn i => fn t => fn fst => edit fst (fn m =>
    let
      val nodes = #nodes (! (#core m));
      val applied = Unsynchronized.ref NONE;
      val _ =
        on_core_with env m (fn core =>
          let val (core', a) = decide_node env i t core
          in applied := SOME a; (core', #types a) end);
      val {decided, found, variables, ...} = the (! applied);
      val nodes' = #nodes (! (#core m));
      fun log w = #log m := w :: ! (#log m);
    in
      decided |> List.app (fn j =>
        Option.app (fn node => log (Node_Closed (j, index_types node))) (Nodetab.lookup nodes j));
      found |> List.app (fn j =>
        (case Nodetab.lookup nodes' j of SOME (_, Open _) => log (Node_Added j) | _ => ()));
      if null variables then () else log (Variables_Added variables)
    end),
  refine = fn i => fn U => fn fst => edit fst (fn m =>
    on_core_with env m (fn core =>
      let val (core', olds) = refine_node env i U core
      in (core', #headT (node_entry core i) :: olds) end)),
  forced = forced_fast env};

(*Decide t applied to node i, for the audit too*)
fun audited_decide (env: env) (ops: 'st node_ops) i t st =
  let
    val _ = audit_tried (#ctxt env) (i, t);
    val st' = #decide ops i t st;
  in audit_state (#ctxt env) (#core ops st'); st' end;

(*the examination of the nodes ids at a fixpoint (11.4): each is stamped with its type and what inst
  read, and the Decide and Refine answers are applied together, each to a node that is still
  undecided; true: one was applied*)
fun examine_nodes (env: env) (ops: 'st node_ops) ids st =
  if null ids then (false, st)
  else
    let
      val {tye, nodes, tables, idx, ...} = #core ops st;
      val (answers, tables_idx) =
        fold_map (fn i =>
            Deferred_Node.examine_node (#node_env env) (write_markers NONE) tye nodes i #>> pair i)
          ids (tables, idx);
      val stamps =
        map (fn (i, (_, reads)) => (i, (norm_typ tye (#headT (#1 (the (Nodetab.lookup nodes i)))),
          reads))) answers;
      fun undecided i st =
        (case Nodetab.lookup (#nodes (#core ops st)) i of SOME (_, Open _) => true | _ => false);
      fun apply (i, (Deferred_Node.Decide t, _)) (changed, st) =
            if undecided i st then (true, audited_decide env ops i t st) else (changed, st)
        | apply (i, (Deferred_Node.Refine U, _)) (changed, st) =
            if undecided i st then (true, #refine ops i U st) else (changed, st)
        | apply (_, (Deferred_Node.Wait, _)) result = result;
    in fold apply answers (false, #stamp ops stamps tables_idx st) end;


(*the coercions of the insertion points: a function of the marker and its two types*)
fun coercion_builder (env: env) (st: state) =
  let
    val thy = Proof_Context.theory_of (#ctxt env);
    val tmaps = #tmaps env;
    val norm = norm_typ (#tye st);
    fun identity T = Abs (Name.uu, T, Bound 0);
    fun closed t = Envir.eta_contract (Envir.beta_norm t);
    fun app NONE t = t
      | app (SOME co) t = Term.betapply (co, t);

    (*the coercion from S to T at an origin; NONE: the identity*)
    fun build (m, path) (S, T) =
      if S = T then NONE
      else
        (case Origtab.lookup (#recs st) (m, path) of
          SOME (co, src, tgt) =>
            let
              val inner = build (m, ~1 :: path) (S, norm src);
              val outer = build (m, ~2 :: path) (norm tgt, T);
              val co' = Term.map_types norm co;
            in
              SOME (closed (Abs (Name.uu, S, app outer (Term.betapply (co', app inner (Bound 0))))))
            end
        | NONE =>
            (case (S, T) of
              (Type (a, As), Type (b, Bs)) =>
                (case (a = b, Symtab.lookup tmaps a) of
                  (true, SOME (tmap, vs)) =>
                    let
                      fun arg (i, (v, (A, B))) =
                        (case v of
                          COVARIANT =>
                            SOME (the_default (identity A) (build (m, i :: path) (A, B)), A --> B)
                        | CONTRAVARIANT =>
                            SOME (the_default (identity B) (build (m, i :: path) (B, A)), B --> A)
                        | _ => NONE);
                      val args = map_filter I (map_index arg (vs ~~ (As ~~ Bs)));
                      val tyenv =
                        Sign.typ_match thy (fastype_of tmap, map snd args ---> S --> T)
                          Vartab.empty;
                      val tmap' = Envir.subst_term_types tyenv tmap;
                    in SOME (closed (Term.betapplys (tmap', map fst args))) end
                | _ => raise Fail "Coercion_Inference: no coercion recorded at an insertion point")
            | _ => raise Fail "Coercion_Inference: no coercion recorded at an insertion point"));
  in fn (m, S, T) => build (m, []) (norm S, norm T) end;

(*11.5 at -100: the kinds see copy, the state st solved to the end with the undecided nodes'
  results as plain parameters (an error of the copy is the error of the batch), and its batch with
  the coercions inserted; what inst enters in the copy's tables is discarded; the answers apply to
  st itself, each to a node that is still undecided.  batch: the working batch*)
fun final_round (env: env) (ops: 'st node_ops) batch (copy: state) st =
  let
    val {nodes, ...} = #core ops st;
    val {node_looks, copies, final_rounds, ...} = #counts env;
    val build = coercion_builder env copy;
    fun the_batch ids () =
      Deferred_Node.kind_batch (#ctxt env) (#tye copy) nodes (write_markers (SOME build)) batch ids;
    fun undecided st i =
      (case Nodetab.lookup (#nodes (#core ops st)) i of SOME (_, Open _) => true | _ => false);
    (*the nodes to which it applies answers are those the last check asks about (11.6)*)
    fun apply decides _ st =
      let
        val (applied, st') =
          fold (fn (i, t) => fn (is, st) =>
              if undecided st i then (i :: is, audited_decide env ops i t st) else (is, st))
            decides ([], st);
      in #forced ops (#map_nodes ops (fold Deferred_Node.set_final applied) st') end;
  in
    count copies 1; count final_rounds 1; count node_looks (Nodetab.size nodes);
    Deferred_Node.final_round_by (#node_env env) (write_markers NONE) true (#tye copy) nodes
      the_batch apply (open_nodes nodes) (#tables copy, #idx copy) st
  end;

(*the reference solver: the nodes a fixpoint examines by a sweep*)
fun reference_nodes (env: env) batch : state node_steps =
  let val ops = reference_node_ops env in
   {examination = fn st => examine_nodes env ops (due_nodes env st) st,
    final_round = fn st =>
      let val copy = aside env (solve env) (final_copy st)
      in final_round env ops batch copy st end}
  end;

(*the incremental solver: the copy of a final round is an incremental state, solved by it*)
fun fast_nodes (env: env) batch : fstate node_steps =
  let val ops = fast_node_ops env in
   {examination = fn fst => uncurry (examine_nodes env ops) (examined_nodes env fst),
    final_round = fn fst =>
      let
        val copy =
          aside env (fast_rounds env NONE 0 Vartab.empty) (edit fst (fn m =>
            let val core = ! (#core m) in
              count (#node_looks (#counts env)) (Nodetab.size (#nodes core));
              List.app (close_node m) (open_nodes (#nodes core));
              on_core env m [] final_copy
            end));
      in final_round env ops batch copy fst end}
  end;

(*11.6: every kind, on its nodes decided by answers of final rounds, at their final types, answers
  the term it decided*)
fun last_check (env: env) batch (st: state) =
  let
    val decided = Nodetab.make (Deferred_Node.decisions (#nodes st));
    val build = coercion_builder env st;
    fun the_batch ids () =
      Deferred_Node.kind_batch (#ctxt env) (#tye st) (#nodes st) (write_markers (SOME build))
        batch ids;
    fun confirmed (i, Deferred_Node.Decide t) = t aconv the (Nodetab.lookup decided i)
      | confirmed _ = false;
    fun check (kind, ids) =
      let
        val answers =
          #1 (Deferred_Node.examine_final (#node_env env) (write_markers NONE) (#tye st)
            (#nodes st) (the_batch ids) kind ids (#tables st, #idx st));
      in
        (case find_first (not o confirmed) (ids ~~ answers) of
          NONE => ()
        | SOME (i, _) =>
            clash 7
              (Deferred_Node.last_check_text (#ctxt env) (write_markers NONE) (#tye st) (#nodes st)
                (i, the (Nodetab.lookup decided i))))
      end;
  in
    List.app check
      (Deferred_Node.by_kind (#kinds env) (#nodes st) (Deferred_Node.final_decided (#nodes st)))
  end;


(** insertion **)

fun insert_coercions (env: env) (st: state) =
  Deferred_Node.write_batch (#nodes st) (write_markers (SOME (coercion_builder env st))) (K false)
    (fn _ => raise Fail "Coercion_Inference: an undecided node at the insertion");


(** the message of coercion_trace (12) **)

(*on a batch that the solver read: ts, the batch as prepared; ts', as generated; us, the reading
  before Type_Infer.finish; st1, the state after step 2b; st, the final state*)
fun trace_message (env: env) ({choices, operators, entries}: trace_data) ts ts' us (st1: state)
    (st: state) =
  let
    val ctxt = #ctxt env;
    val tye = #tye st;
    val (choices, operators, entries) = (! choices, ! operators, ! entries);

    (*a text of terms and types that are finished with those of the whole message: its packs, and
      its text of their outputs*)
    fun text s = ([], K s);
    fun term_text_in ctxt' bs t =
      ([(bs, [t], [])],
        fn [([u], _)] => Syntax.string_of_term ctxt' u | _ => raise Fail "term_text");
    val term_text = term_text_in ctxt;
    fun typ_text T =
      ([([], [], [T])], fn [(_, [U])] => Syntax.string_of_typ ctxt U | _ => raise Fail "typ_text");
    fun combine f xs =
      (maps #1 xs, fn outs =>
        f (#1 (fold_map (fn (packs, g) => fn outs' =>
          let val (mine, rest) = chop (length packs) outs' in (g mine, rest) end) xs outs)));
    val concat = combine implode;
    val quoted = combine (quote o implode);

    (*the application at the marker m; at a constraint, its term, at the priority of the operand
      of "_::_" (Pure_Thy), and type*)
    val bts = place_terms st ts';
    val operand_ctxt = Config.put Printer.pretty_priority 4 ctxt;
    fun place m =
      find_application m bts |> Option.map (fn (bs, app, _, _) =>
        (case dest_constraint app of
          SOME (A, u) =>
            quoted [term_text_in operand_ctxt bs (strip_points u), text " :: ", typ_text A]
        | NONE => quoted [term_text bs (strip_points app)]));
    fun placed pre post m =
      (case Option.mapPartial place m of
        SOME p => concat [text pre, p, text post]
      | NONE => text "");

    (*the inserted coercions, in the order of their markers*)
    val build = coercion_builder env st;
    val coercions =
      fold (fold_points (fn ((m, S, T), bs, u) =>
          (case build (m, S, T) of
            SOME co =>
              cons (m,
                concat
                 [term_text bs (apply_coercion co (strip_points u)), text "   (", typ_text S,
                  text " to ", typ_text T, text ")", placed ", at " "" (SOME m)])
          | NONE => I)) []) (working_batch st ts') []
      |> sort_distinct (int_ord o apply2 #1) |> map #2;

    (*the variables without a type written on them, in the order of their first occurrences*)
    fun binders (Abs (x, TVar (xi, _), b)) = Vartab.update (xi, x) #> binders b
      | binders (Abs (_, _, b)) = binders b
      | binders (t $ u) = binders t #> binders u
      | binders _ = I;
    val binder_names = fold binders ts Vartab.empty;
    fun name (Free (x, _)) _ = Variable.revert_fixed ctxt x
      | name (Var (xi, _)) _ = Term.string_of_vname xi
      | name _ (TVar (xi, _)) = the_default "" (Vartab.lookup binder_names xi)
      | name _ _ = "";
    val variables =
      rev (fold_first_occurrences env (fn (v, P, _) =>
        if Type_Infer.is_paramT (Type_Infer.deref (#tye st1) P) then cons (name v P, P) else I)
        ts []);

    (*how the type of a variable of type P was found; subject: the type of the part of it that a
      round chose*)
    fun bounds_text subject upward bounds =
      concat
       [(case subject of SOME X => concat [typ_text X, text " is "] | NONE => text ""),
        text (if upward then "the least type above " else "the greatest type below "),
        combine (commas o distinct (op =))
          (map (fn (m, T) => concat [typ_text T, placed " (at " ")" (SOME m)]) bounds),
        text "."];
    fun round_line subject ((step, bounds), operator) =
      concat
       [(case Option.mapPartial place operator of
          SOME p => concat [text "As the operator of ", p, text ": "]
        | NONE => text "From all its uses: "),
        bounds_text subject (step = 1) bounds];
    (*the chosen parameters in the value of T from left to right, each with whether it is all of
      T: a walk through the parameters T is assigned and the arguments of types, which stops at a
      chosen parameter unless it is all of T*)
    fun chosen_in whole (X as TVar (xi, _)) =
          let
            val chosen = Vartab.defined choices xi;
            val inside =
              if chosen andalso not whole then []
              else maps (chosen_in whole) (the_list (Vartab.lookup tye xi));
          in if chosen then (X, xi, whole) :: inside else inside end
      | chosen_in _ (Type (_, Ts)) = maps (chosen_in false) Ts
      | chosen_in _ _ = [];
    fun how P =
      let
        val first_use = Typtab.lookup entries P;
        val chosen =
          distinct (op =) (chosen_in true P) |> map (fn (X, xi, whole) =>
            (X, whole, the (Vartab.lookup choices xi), Vartab.lookup operators xi));
        val not_fitting =
          (case first_use of
            SOME (F, m, false) =>
              [concat
                [text "The type of its first use, ", typ_text F, placed " (at " ")" m,
                 text ", does not fit all its uses."]]
          | _ => []);
        val by_first_use =
          (case first_use of
            SOME (_, m, true) =>
              if exists (fn (_, _, (step, _), _) => step = 0) chosen then
                [concat [text "The type of its first use", placed ", at " "" m, text "."]]
              else []
          | _ => []);
        val by_rounds =
          chosen |> map_filter (fn (X, whole, choice as (step, _), operator) =>
            if step = 0 then NONE
            else SOME (round_line (if whole then NONE else SOME X) (choice, operator)));
      in
        not_fitting @
          (case by_first_use @ by_rounds of
            [] =>
              [text
                (if Type_Infer.is_paramT (Type_Infer.deref tye P)
                 then "No use gives it a type." else "Fixed by its uses.")]
          | lines => lines)
      end;
    val variable_lines =
      variables |> maps (fn (x, P) =>
        concat [text (x ^ " :: "), typ_text P] :: map (fn l => concat [text "  ", l]) (how P));

    (*the nodes decided by final rounds*)
    val nodes = #nodes st;
    val decided = Nodetab.make (Deferred_Node.decisions nodes);
    val notations =
      Deferred_Node.final_decided nodes |> map (fn i =>
        let
          val {written, reading, ...} =
            Deferred_Node.node_text ctxt (write_markers NONE) tye nodes i
              (Nodetab.lookup decided i);
        in text (written ^ " as " ^ the reading) end);

    fun section _ [] = []
      | section title lines = text title :: map (fn l => concat [text "  ", l]) lines;
    val (packs, message) =
      combine cat_lines
        (combine (fn ss => "Coercion inference for " ^ Deferred_Node.enumerate ss ^ ":")
          (map (fn t => quoted [term_text [] t])
            (filter_out (can (Logic.dest_type o Type.strip_constraints)) ts)) ::
         section "Coercions:" coercions @
         section "Types of variables without a written type:" variable_lines @
         section "Notations decided after the other types were chosen:" notations);

    (*the outputs of the packs, finished with the reading us and fixated as the checks fixate it
      (Proof_Context.standard_term_check_finish): the reading first, so that its parameters get
      the names it gets there*)
    val outputs = Type_Infer_Context.prep_outputs ctxt tye (([], us, []) :: packs);
    fun unflatten (ts, Ts) rest =
      let
        val (ts', rest') = chop (length ts) rest;
        val (Ts', rest'') = chop (length Ts) rest';
      in ((ts', map Logic.dest_type Ts'), rest'') end;
    val fixed =
      Type_Infer.fixate ctxt false (maps (fn (ts, Ts) => ts @ map Logic.mk_type Ts) outputs);
  in message (tl (#1 (fold_map unflatten outputs fixed))) end;


(** the inference of a batch **)

(*the types of the free and schematic variables and the type slots of a prepared batch (section
  0); kinds: those whose nodes the inference handles*)
fun variable_types ctxt kinds ts =
  let
    (*a term binding is typed like a constant, a schematic variable that heads nodes is no
      variable (11.4)*)
    fun add_types (Free (_, T)) = cons T
      | add_types (v as Var (xi, T)) =
          (case Proof_Context.def_type ctxt xi of
            SOME (Type ("_polymorphic_", _)) => I
          | _ => if is_some (node_of ctxt kinds v) then I else cons T)
      | add_types (Abs (_, T, b)) = cons T #> add_types b
      | add_types (t $ u) = add_types t #> add_types u
      | add_types _ = I;
  in fold add_types ts [] end;

(*the parameters that state types expected of terms (7.3): those of the table of the preparation of
  raw_ts, without those of the position constraints, which the trailing TYPE terms carry
  (Syntax_Phases.check_terms)*)
fun expected_params ({params, ...}: tables) raw_ts =
  let
    fun position t =
      (case try Logic.dest_type t of
        SOME (TVar (xi, _)) => if Type_Infer.is_param xi then SOME xi else NONE
      | _ => NONE);
    val positions = Vartab.make_set (map the (take_prefix is_some (map position (rev raw_ts))));
  in
    Vartab.fold (fn (xi, TVar (xi', _)) =>
        if Vartab.defined positions xi then I else Vartab.insert_set xi'
      | _ => I) params Vartab.empty
  end;

(*7.3: in a batch that a specification reads (Specification.specified_vars), the pattern of each
  member: the first operand of its conclusion (under its binders, premises and the judgment of the
  object logic), when it is a variable being specified or an application of one*)
fun spec_patterns ctxt ts =
  (case Specification.specified_vars ctxt of
    [] => []
  | xs =>
      let
        val judgment = try Object_Logic.judgment_name ctxt;
        fun conclusion t =
          let val t' = Deferred_Node.strip_head t in
            (case Deferred_Node.dest_spine t' of
              (h, args) =>
                (case (Deferred_Node.strip_head h, map Deferred_Node.strip_head args) of
                  (Const ("Pure.all", _), [Abs (_, _, b)]) => conclusion b
                | (Const ("Pure.imp", _), [_, b]) => conclusion b
                | (Const (c, _), [b]) => if SOME c = judgment then conclusion b else t'
                | _ => t'))
          end;
        fun specified u =
          (case Term.head_of (Type.strip_constraints u) of
            Free (x, _) => member (op =) xs x
          | _ => false);
        fun pattern t =
          (case Deferred_Node.dest_spine (conclusion t) of
            (_, a :: _) => if specified a then SOME a else NONE
          | _ => NONE);
      in map_filter pattern ts end);

fun make_env ctxt kinds memo counts expected trace ts : env =
  let
    val {coercion_step, closed, above, below, fun_edges, depth} = Subtyping.derived_of ctxt;
    (*the deepest type of the batch, and the size of its types*)
    fun limit () =
      let
        val (batch_depth, size) =
          fold (fold_types (fn T => fn (d, n) =>
            (Integer.max (Subtyping.typ_depth T) d, n + Term.size_of_typ T))) ts (0, 0);
      in (batch_depth + depth + 1) * (size + 1) end;
  in
    {ctxt = ctxt, tmaps = Subtyping.tmaps_of ctxt,
     coercion_step = coercion_step, closed = closed, above = above, below = below,
     fun_edges = fun_edges,
     expected = expected,
     patterns = spec_patterns ctxt ts,
     limit = once limit,
     solver = Config.get ctxt solver, check = Config.get ctxt check_mode, kinds = kinds,
     node_env = node_env ctxt kinds memo counts, counts = counts, trace = trace}
  end;

(*report: what to do with the operation counts of the solver, when it ran: those of both versions
  (with the counts of the deferred nodes when the batch has some), and those of the incremental
  one; they are made when report asks for them.  out: what to do with the message of
  coercion_trace, when the solver read the batch.  Result: the reading, the decided terms of the
  nodes by number, the reports of decided (11.6).  tables: those of the preparation; expected:
  expected_params*)
fun infer_prepared report out ctxt expected tables (idx, ts) =
  let
    fun finish tye us = #2 (Type_Infer.finish ctxt tye ([], us));
    val kinds = Deferred_Node.active_kinds ctxt;
    val with_nodes = exists (Deferred_Node.has_node ctxt kinds) ts;
    val memo = Unsynchronized.ref [];
    (*of the whole check: the attempt and the solver*)
    val counts = new_counts ();
    (*7.1: with nodes, the inference that handles them, with its final rounds*)
    val attempt =
      if with_nodes then
        SOME (Deferred_Node.infer_nodes (node_env ctxt kinds memo counts) false tables (ts, idx))
          handle CLASH _ => NONE
      else
        SOME (#1 (plain_infer ctxt ts idx), ts, [], NONE) handle PLAIN_FAILED => NONE;
  in
    (case attempt of
      SOME (tye, us, decisions, reports) =>
        (if with_nodes then
          report (fn () =>
            let
              val {final_rounds, examinations, node_looks, ...} = counts;
              val cs =
                [("final rounds", ! final_rounds), ("examinations", ! examinations),
                 ("deferred nodes looked at", ! node_looks)];
            in (cs, cs) end)
         else ();
         (finish tye us, decisions, reports))
    | NONE =>
        let
          val record: trace_data option =
            Option.map (fn _ =>
              {choices = Unsynchronized.ref Vartab.empty,
               operators = Unsynchronized.ref Vartab.empty,
               entries = Unsynchronized.ref Typtab.empty}) out;
          val env =
            make_env ctxt (if with_nodes then kinds else []) memo counts expected record ts;
          val st0: state =
            {tye = Vartab.empty, idx = idx, cs = [], obls = [], recs = Origtab.empty,
             markers = 0, created = 0, nodes = Nodetab.empty, var_heads = Vartab.empty,
             tables = tables, var_types = variable_types ctxt (#kinds env) ts, first_use = NONE};
          val {rounds, trials, region_visits, written_trials, steps, index_updates, looks,
            trial_steps, updates, heads, cycle_steps, against_order, order_updates, merge_entries,
            touched, waiting_steps, obligation_steps, type_nodes, sweep_reads, pass_reads,
            budget, examinations, node_looks, final_rounds, copies, first_use_passes,
            first_use_reads, first_use_tested, first_use_taken, first_use_visits, operator_rounds,
            pass_created, pass_stopped, pass_events, pass_entries, pass_types, pass_marked_heads,
            ...} = #counts env;
          val generated = Unsynchronized.ref 0;
          val first_use_on = Config.get ctxt first_use;
          fun first_use_counts () =
            if first_use_on then
              [("first-use passes", ! first_use_passes),
               ("insertion points read by first-use passes", ! first_use_reads),
               ("first-use types tested", ! first_use_tested),
               ("first-use types taken", ! first_use_taken)]
            else [];
          (*the work of the passes beside their unifications and forced steps*)
          fun pass_counts () =
            if first_use_on then
              [("parameters created by first-use passes", ! pass_created),
               ("points at which a first-use pass reached the limit on created parameters",
                 ! pass_stopped),
               ("applications entered or left by first-use passes", ! pass_events),
               ("table entries examined by first-use passes", ! pass_entries),
               ("type nodes read by first-use passes", ! pass_types),
               ("parameters marked as giving no type that have a head after a first-use pass",
                 ! pass_marked_heads)]
            else [];
          fun counts created =
            report (fn () =>
             (the_list (Option.map (pair "parameters created") created) @
              [("is the limit on created parameters", #limit env ()), ("rounds", ! rounds),
               ("rounds among the operators' types", ! operator_rounds), ("fit trials", ! trials),
               ("parameters visited for condition 3", ! region_visits)] @
              (if first_use_on then first_use_counts ()
               else [("trial constraints of step 2b", ! written_trials)]) @
              (if with_nodes then
                [("solves", 1 + ! copies), ("final rounds", ! final_rounds),
                 ("examinations", ! examinations)]
               else []),
              [("subtype constraints generated", ! generated)] @
              the_list (Option.map (pair "parameters created") created) @
              [("rounds", ! rounds), ("rounds among the operators' types", ! operator_rounds),
               ("fit trials", ! trials), ("constraint steps", ! steps),
               ("constraint steps in trials", ! trial_steps),
               ("updates of the occurrence index", ! index_updates),
               ("constraints and obligations the worklist rule looks at", ! looks),
               ("counter, flag, property and mark updates", ! updates),
               ("heads looked at", ! heads),
               ("parameters visited for condition 3", ! region_visits),
               ("steps of the search of the order", ! cycle_steps),
               ("constraints that enter against the order", ! against_order),
               ("labels of the order written", ! order_updates),
               ("constraints a merge enters into the order", ! merge_entries),
               ("constraints and obligations touched by applying a log", ! touched),
               ("steps of sweeps of waiting parts", ! waiting_steps),
               ("obligation steps", ! obligation_steps),
               ("type nodes normalized", ! type_nodes),
               ("constraints and parameters read by a sweep of G", ! sweep_reads),
               ("constraints read by passes of the forced steps", ! pass_reads)] @
              first_use_counts () @ pass_counts () @
              (if first_use_on then [("parameters visited for C0's tests", ! first_use_visits)]
               else []) @
              (if with_nodes then
                [("copies solved for final rounds", ! copies), ("final rounds", ! final_rounds),
                 ("examinations", ! examinations), ("deferred nodes looked at", ! node_looks)]
               else [])));
          val fast = #solver env = "fast";
          val st1 =
            if first_use_on then first_written_types env ts st0
            else
              written_types env
                (if fast then core_of o forced_fast env o start env Vartab.empty else forced env)
                ts st0;
          val (number, _) = Deferred_Node.numbering [];
          (*the generated batch and state with what the first-use pass starts from (7.3)*)
          fun with_first_use (us, st: state) =
            (us,
             map_first_use (K (SOME
              {batch = us, table = untyped_entries env (#tye st) (#var_types st), not_taken = [],
               start = #tye st})) st);
          val (ts', st2) =
            fold_map (fn t => fn st =>
              let val (t', _, st') = generate env number t st in (t', st') end) ts st1
            |> first_use_on ? with_first_use;
          val _ = generated := length (#cs st2);
          val _ = audit_start ctxt "solver" (K (#nodes st2)) expected ts';
          fun nodes_of steps = if with_nodes then SOME (steps env ts') else NONE;
          (*auto: a small batch by the sweeps of the reference solver, while they have read at
            most a bound proportional to its constraints, and while C0 at a fixpoint would not read
            past it; then, and for a batch that is not small, the incremental solver, which goes
            on from the last fixpoint of the sweeps*)
          fun solve_auto st =
            let
              val n = length (#cs st);
              (*the last fixpoint of the sweeps, and the counts at it*)
              fun at p = (p, saved_counts (#counts env));
              val point = Unsynchronized.ref (at (0, Vartab.empty: chosen, st));
              fun incremental () = solve_fast env (nodes_of fast_nodes) (#1 (! point));
              val left = Unsynchronized.ref (Config.get ctxt takeover);
              (*an estimate, not a bound, of what C0 at a fixpoint reads by sweeps: three reads of
                the constraints for each entry of its table, waiting ones included, as for an
                entry of one step (the sweep of the state it tests, which the tests on that state
                share; two passes of forced after its step, one that makes the forced steps and
                one that finds none).  An entry reads more for each further step; F is not known
                at the fixpoint.  C0 that reads more stops at the budget all the same*)
              fun c0_reads ((_, _, st): int * chosen * state) =
                (case #first_use st of
                  SOME {table, ...} => 3 * length table * length (#cs st)
                | NONE => 0);
              (*the incremental solver goes on from a fixpoint whose C0 would exceed the budget*)
              fun fixpoint p =
                (point := at p;
                 if ! left = 0 orelse budgeted_reads (#counts env) + c0_reads p > ! budget
                 then raise OVER_BUDGET
                 else left := ! left - 1);
            in
              if n > Config.get ctxt small then incremental ()
              else
                (budget :=
                  budgeted_reads (#counts env) + Config.get ctxt sweeps * n +
                    Config.get ctxt sweeps0;
                 solve_by env (nodes_of reference_nodes) fixpoint st
                   handle OVER_BUDGET => (budget := ~1; #2 (! point) (); incremental ()))
            end;
          val st3 =
            (case #solver env of
              "fast" => solve_fast env (nodes_of fast_nodes) (0, Vartab.empty, st2)
            | "auto" => solve_auto st2
            | _ => solve_by env (nodes_of reference_nodes) (K ()) st2)
            |> with_nodes ? tap (last_check env ts')
            handle CLASH (code, msg) =>
              (counts NONE;
               if code = 6 then clash code (fn () => msg () ^ guard_text env st2)
               else clash code msg);
          val ts'' = insert_coercions env st3 ts';
          val _ = counts (SOME (#created st3));
          val _ =
            (case (out, record) of
              (SOME f, SOME r) => f (trace_message env r ts ts' ts'' st1 st3)
            | _ => ());
        in
          (finish (#tye st3) ts'', Deferred_Node.decisions (#nodes st3),
           Deferred_Node.decided_reports (#node_env env) (write_markers NONE) (#tye st3)
            (#nodes st3) (#tables st3, #idx st3))
        end)
  end;

fun infer_decisions report out ctxt raw_ts =
  let val (prepared, tables) = Type_Infer_Context.prepare_tables ctxt raw_ts
  in infer_prepared report out ctxt (expected_params tables raw_ts) tables prepared end;

fun infer_report report ctxt = #1 o infer_decisions report NONE ctxt;

fun trace_counts ctxt counts =
  if Config.get ctxt trace then
    tracing ("coercion inference: " ^
      commas (map (fn (name, n) => string_of_int n ^ " " ^ name) (#1 (counts ()))))
  else ();

fun infer_clash ctxt = infer_report (trace_counts ctxt) ctxt;

(*the reading, and the reports of decided (11.6); out: where the message of coercion_trace goes*)
fun infer_traced out ctxt ts =
  let val (us, _, reports) = infer_decisions (trace_counts ctxt) out ctxt ts
  in (us, reports) end
  handle CLASH (_, msg) => error ("Type unification failed: " ^ msg ());

fun tracing_out ctxt = if Config.get ctxt coercion_trace then SOME tracing else NONE;

fun infer_reports ctxt = infer_traced (tracing_out ctxt) ctxt;

fun infer ctxt = #1 o infer_reports ctxt;

(*the message of coercion_trace on a batch, as the check at -100 is given it: none when the
  attempt (7.1) reads it*)
fun trace_text ctxt ts =
  let val message = Unsynchronized.ref NONE
  in infer_traced (SOME (fn s => message := SOME s)) ctxt ts; ! message end;

(*empty when plain type inference reads the batch; the attempt's counts on the nodes when it reads
  a batch with nodes*)
fun gen_infer_counts which ctxt ts =
  let
    val result = Unsynchronized.ref [];
    val _ =
      (infer_report (fn counts => result := which (counts ())) ctxt ts; ()) handle CLASH _ => ();
  in ! result end;

val infer_counts = gen_infer_counts #1;
val infer_operation_counts = gen_infer_counts #2;

(** the audit of R1 (draft 4.5) **)

(*plain E(C) read by the engine (check 2) where the solver ran (it read the batch or ended in its
  error), in the shape of the engine's working batch, with fresh parameters and no substitution: the
  prepared batch with each node a reference to it, numbered as the inferences number them, generated
  by 7.3; each decided node's head generated as a leaf, whose type, with the node's answers Refine
  (refined), gives the node's operand and result types; its arguments once, at its binders and at
  the permission the solver recorded for it (nodes); its decided term read at its place
  (read_decided, the types on its outermost abstractions those of the head's operands) and applied
  to placeholders of the arguments' types (11.1 (a) to (c)); an argument that the decided term does
  not use keeps its own operand constraint (11.1 (d)); the decided application of the node's result
  type.  NONE when a node has no decision*)
fun plain_reading ctxt decided refined (nodes: nodes) raw_ts =
  let
    val ((idx, ts), tables) = Type_Infer_Context.prepare_tables ctxt raw_ts;
    val kinds = Deferred_Node.active_kinds ctxt;
    val head = is_some o node_of ctxt kinds;
    (*a decided node as a reference to it; entered: by number, the node's head, arguments and
      binders, its decided term read and applied to placeholders, the placeholders' and its
      result's types, the equations of the reading, the arguments used*)
    fun split {number = i, kind, head = h, args, binders = bs, decided = u, walk}
        (entered, (tables, idx)) =
      let
        val ((t', eqs, _, news), (tables', idx')) =
          Deferred_Node.read_decided ctxt head (length bs) u (tables, idx);
        val n = length args;
        val Ps = map (fn k => Type_Infer.mk_param (idx' + k) []) (0 upto n - 1);
        val R = Type_Infer.mk_param (idx' + n) [];
        val app = Term.betapplys (t', map_index (Deferred_Node.arg_placeholder i) Ps);
        val (app', (entered', tables_idx')) = walk app (entered, (tables', idx' + n + 1));
        val used =
          filter (fn k => Term.exists_subterm (fn Free (x, _) =>
              Deferred_Node.dest_placeholder i x = SOME k | _ => false) app) (0 upto n - 1);
        val node =
         {kind = kind, head = h, args = args, binders = bs, app = app', Ps = Ps, result = R,
          eqs = eqs, slots = Deferred_Node.slot_types n u t', news = news, decided = u,
          used = used};
      in (Deferred_Node.node_ref i R, (Nodetab.update (i, node) entered', tables_idx')) end;
  in
    (case Deferred_Node.fold_map_decided ctxt decided split ts (Nodetab.empty, (tables, idx)) of
      NONE => NONE
    | SOME (us, (entered, (tables', idx'))) =>
        let
          val env =
            make_env ctxt [] (Unsynchronized.ref []) (new_counts ()) (expected_params tables raw_ts)
              NONE us;
          fun gen coerce bs t st =
            generate_by env false (#1 (Deferred_Node.numbering [])) coerce bs [] t st;
          (*a node found in a decision whose application failed is not in the solver's table*)
          fun coerce_of i =
            (case Nodetab.lookup nodes i of SOME (entry, _) => #coerce entry | NONE => true);
          (*the nodes as written, for the places of an error before they are generated*)
          val written =
            Nodetab.map (fn i => fn {kind, head = h, args, binders, Ps, result, ...} =>
              ({kind = kind, head = Deferred_Node.strip_head h, spine = Term.list_comb (h, args),
                args = args, argTs = Ps, headT = dummyT, doms = [], result = result,
                binders = binders, parents = [], coerce = coerce_of i}, Open (NONE, false)))
              entered;
          val st0: state =
            {tye = Vartab.empty, idx = idx', cs = [], obls = [], recs = Origtab.empty,
             markers = 0, created = 0, nodes = written, var_heads = Vartab.empty,
             tables = tables', var_types = variable_types ctxt kinds ts, first_use = NONE};
          val first_use_on = Config.get ctxt first_use;
          val st1 =
            if first_use_on then first_written_types env ts st0
            else written_types env (forced env) ts st0;
          val (us', st2) =
            fold_map (fn u => fn st => let val (u', _, st') = gen true [] u st in (u', st') end)
              us st1;
          fun node (i, {kind, head = h, args, binders, app, Ps, result, eqs, slots = slot_eqs,
              news, decided = u, used}) st =
            let
              val coerce = coerce_of i;
              val (h', T, st1) = gen coerce binders h st;
              val (ds, st2) = fold_map (fn _ => fresh_walk []) Ps st1;
              val (args', st3) =
                fold_map (fn (a, P) => fn st =>
                    let val (a', A, st') = gen coerce binders a st
                    in (a', equate env (A, P) st') end)
                  (args ~~ Ps) (equate env (ds ---> result, T) st2);
              (*an argument that the decided term does not use: its operand constraint, at an
                insertion point on the spine (read by the first-use pass only, as in the engine)*)
              fun operand (k, ((a', P), D)) st =
                if member (op =) used k then (a', st)
                else if Subtyping.update_coerce_arg ctxt coerce (Term.list_comb (h, take k args))
                then insertion_point (P, D) a' st
                else (a', equate env (P, D) st);
              val (operands, st4) =
                fold_map operand (map_index I (args' ~~ Ps ~~ ds)) st3
                ||> fold (equate env) (eqs @ map (fn (k, S) => (S, nth ds k)) slot_eqs);
              val (app', U, st5) = gen coerce binders app st4;
              val entry: Deferred_Node.node_entry =
               {kind = kind, head = Deferred_Node.strip_head h,
                spine = Term.list_comb (h', operands), args = args',
                argTs = Ps, headT = T, doms = ds, result = result, binders = binders,
                parents = [], coerce = coerce};
            in
              equate env (U, result) st5
              |> map_nodes (Nodetab.update (i, (entry, Done (u, app', false))))
              |> fold (fn (j, A) => j = i ? (#1 o refine_node env i A)) refined
              |> map_var_types (append (news @ slots app' []))
            end;
          val st3 = Nodetab.fold node entered st2;
          val st4 =
            if first_use_on then
              map_first_use (K (SOME
                {batch = us', table = untyped_entries env (#tye st3) (#var_types st3),
                 not_taken = [], start = #tye st3})) st3
            else st3;
          val st5 = solve env st4;
        in SOME (#2 (Type_Infer.finish ctxt (#tye st5) ([], insert_coercions env st5 us'))) end)
  end handle CLASH (_, msg) => error ("Type unification failed: " ^ msg ());

(*the reading of E(C) relative to the choices made before the decisions (check 1): the solver's
  working batch and its decided nodes generated again by 7.3 from the engine's node table, under the
  substitution of st, the solver's state at its last decision: each decided node's arguments once,
  at its binders and permission, each of the type the engine gave it (11.1 (a), (b)), its decided
  application as the engine generated it, over the placeholders, of the node's result type; each
  decided node's operand types bound its arguments' types, without insertion points; F3 taking the
  instance that the records of st hold at the place where the engine generated the same
  constraint; written by the writer of the reading and solved from scratch by the reference solver,
  with the first-use data of st (the equations of the generation entered, the batch generated
  here)*)
fun relative_reading ctxt expected generated (st: state) =
  let
    val nodes = #nodes st;
    val plain = map strip_points generated;
    val env = make_env ctxt [] (Unsynchronized.ref []) (new_counts ()) expected NONE plain;
    val st0 =
      st |> map_cs (K []) |> map_obls (K []) |> map_recs (K Origtab.empty) |> map_created (K 0)
      |> map_var_heads (K Vartab.empty);
    fun gen coerce bs t st =
      generate_by env false (#1 (Deferred_Node.numbering [])) coerce bs [] t st;
    val (ts, st1) =
      fold_map (fn t => fn st => let val (t', _, st') = gen true [] t st in (t', st') end)
        plain st0;
    fun again (i, ({args, argTs, result, binders, coerce, ...}, Done (_, app, _))) st =
          let
            val (args', st') =
              fold_map (fn (a, A) => fn st =>
                  let val (a', A', st') = gen coerce binders (strip_points a) st
                  in (a', equate env (A', A) st') end)
                (args ~~ argTs) st;
            val (app', U, st'') = gen coerce binders (strip_points app) st';
          in ((i, (args', app')), equate env (U, result) st'') end
      | again (i, _) _ =
          raise Fail ("relative_reading: node " ^ Deferred_Node.spell_numbers i ^ " undecided");
    val (regenerated, st2) = fold_map again (Nodetab.dest nodes) st1;
    (*the engine's marker at each marker of the generation*)
    fun marker_of (Free (x, Type ("fun", _)) $ u) = Option.map (rpair u) (dest_marker x)
      | marker_of _ = NONE;
    fun pairs t t' =
      (case (marker_of t, marker_of t') of
        (SOME (m, u), SOME (m', u')) => cons (m, m') #> pairs u u'
      | (SOME (_, u), NONE) => pairs u t'
      | (NONE, SOME (_, u')) => pairs t u'
      | (NONE, NONE) =>
          (case (t, t') of
            (f $ u, f' $ u') => pairs f f' #> pairs u u'
          | (Abs (_, _, b), Abs (_, _, b')) => pairs b b'
          | _ => I));
    fun node_pairs (i, (args', app')) =
      (case Nodetab.lookup nodes i of
        SOME ({args, ...}, Done (_, app, _)) => fold2 pairs args args' #> pairs app app'
      | _ => I);
    (*the markers of the operands of a node's spine*)
    fun operand_markers spine n =
      map (Option.map #1 o marker_of) (Deferred_Node.spine_operands (write_markers NONE) n spine);
    fun operands (_, ({spine, args, argTs, doms, ...}, Done _)) =
          fold2 (fn (A, D) => fn m => fn (cs, (k, ps)) =>
              ({lhs = A, rhs = D, origin = (k, [])} :: cs,
               (k + 1, (case m of SOME m' => (m', k) :: ps | NONE => ps))))
            (argTs ~~ doms) (operand_markers spine (length args))
      | operands _ = I;
    val (operand_cs, (next, ps)) =
      Nodetab.fold operands nodes
        ([], (#markers st2, fold node_pairs regenerated (fold2 pairs generated ts [])));
    val regen = fold Inttab.update ps Inttab.empty;
    val recs =
      Origtab.fold (fn ((m, path), r) =>
          (case Inttab.lookup regen m of
            SOME m' => Origtab.update ((m', path), r)
          | NONE => I))
        (#recs st) Origtab.empty;
    val nodes' =
      fold (fn (i, (args', app')) =>
          Nodetab.map_entry i (fn (entry, Done (t, _, final)) =>
              (Deferred_Node.map_node_entry (fn (spine, _) => (spine, args')) I entry,
               Done (t, app', final))
            | node => node))
        regenerated nodes;
    val st3 =
      st2 |> map_recs (K recs) |> map_cs (append operand_cs) |> map_markers (K next)
      |> map_nodes (K nodes')
      |> map_first_use (Option.map (fn {batch = _, table, not_taken, start} =>
        {batch = ts, table = table, not_taken = not_taken, start = start}));
    val st4 = solve env st3;
  in #2 (Type_Infer.finish ctxt (#tye st4) ([], insert_coercions env st4 ts)) end;

(*a reading by check (the engine's check at -100, or stage 0) with what the audit needs: the
  inference that read the batch or ended in its error, its decisions (with the decisions whose
  application failed, after those of the decided nodes), the answers Refine it applied; when the
  solver read it, the reading of E(C) relative to the choices (check 1); when the solver ran (it
  read the batch or ended in its error), plain E(C) read by the engine (check 2)*)
fun audit_reading check ctxt ts =
  let
    val a: Deferred_Node.audit =
     {inference = Unsynchronized.ref "", nodes = Unsynchronized.ref (K Nodetab.empty),
      tried = Unsynchronized.ref [], refined = Unsynchronized.ref []};
    val b: audit =
      {generated = Unsynchronized.ref [], expected = Unsynchronized.ref Vartab.empty,
       states = Unsynchronized.ref []};
    val reading =
      Exn.result (check (ctxt |> Deferred_Node.put_audit (SOME a) |> Audit_Data.put (SOME b))) ts;
    val nodes = ! (#nodes a) ();
    val decided = Deferred_Node.decisions nodes;
    val failed =
      fold (fn (i, t) => fn ds =>
          if AList.defined (op =) decided i orelse AList.defined (op =) ds i then ds
          else ds @ [(i, t)])
        (rev (! (#tried a))) [];
    val refined = rev (! (#refined a));
    val relative =
      (case (reading, ! (#inference a), ! (#states b)) of
        (Exn.Res _, "solver", st :: _) =>
          SOME (fn () => relative_reading ctxt (! (#expected b)) (! (#generated b)) st)
      | _ => NONE);
    (*only the solver's entries carry the permission at the node's place; a batch that the
      attempt reads is read as (X1) says*)
    val plain =
      if ! (#inference a) = "solver"
      then SOME (fn () => plain_reading ctxt (decided @ failed) refined nodes ts)
      else NONE;
  in
   {reading = reading, inference = ! (#inference a), decisions = decided @ failed,
    failed = map #1 failed, refined = refined, relative = relative, plain = plain}
  end;


(** census (10.3) **)

(* comparison *)

(*the atomic types that sel selects renamed by their order of occurrence: the remaining parameters
  of the results of a batch, the type variables of an instance type*)
fun rename_in_order sel (fold_typs, map_typs) x =
  let
    val vars = rev (fold_typs (fold_atyps (fn A => sel A ? insert (op =) A)) x []);
    fun rename A =
      (case find_index (equal A) vars of
        ~1 => raise Same.SAME
      | i => TVar (("'c", i), Type.sort_of_atyp A));
  in map_typs (Term.map_atyps rename) x end;

val rename_params = rename_in_order Type_Infer.is_paramT (fold o fold_types, map o Term.map_types);
val rename_tvars = rename_in_order (K true) (I, I);

fun pattern_mode ctxt = pointer_eq (Proof_Context.get_mode ctxt, Proof_Context.mode_pattern);

(*as stage 0 compares: beta normal outside pattern mode*)
fun normal ctxt = if pattern_mode ctxt then I else map Envir.beta_norm;

fun census_string pretty = Print_Mode.setmp [] (Pretty.unformatted_string_of o pretty);

(*for a "changed" difference: the free variables of different types; the instances of constants
  only on one side, as multisets, without the constants of coercions and map functions*)
fun census_details ctxt us vs =
  let
    val typ = census_string (Syntax.pretty_typ ctxt);
    val vfrees = fold Term.add_frees vs [];
    val frees =
      rev (fold Term.add_frees us []) |> map_filter (fn (x, T) =>
        (case AList.lookup (op =) vfrees x of
          SOME U =>
            if rename_tvars T = rename_tvars U then NONE
            else
              SOME ("free " ^ Variable.revert_fixed ctxt x ^ ": " ^ typ T ^ " (original), " ^
                typ U ^ " (engine)")
        | NONE => NONE));
    val excluded =
      Symtab.make_set
        (Symreltab.fold (fn (_, (co, _)) => Term.add_const_names co) (Subtyping.coes_of ctxt)
          (Symtab.fold (fn (_, (tmap, _)) => Term.add_const_names tmap)
            (Subtyping.tmaps_of ctxt) []));
    fun instances ts =
      rev ((fold o Term.fold_aterms)
        (fn Const (c, T) => not (Symtab.defined excluded c) ? cons (c, rename_tvars T) | _ => I)
        ts []);
    (*ys without xs, as multisets*)
    fun without xs ys = fold (remove1 (op =)) xs ys;
    fun only side xs ys = map (fn (c, T) => "only in the " ^ side ^ ": " ^ c ^ " :: " ^ typ T)
      (without ys xs);
    val (is, js) = (instances us, instances vs);
    (*in pattern mode: the printer contracts them*)
    fun redexes (Abs (_, _, b) $ u) = 1 + redexes b + redexes u
      | redexes (t $ u) = redexes t + redexes u
      | redexes (Abs (_, _, b)) = redexes b
      | redexes _ = 0;
    val (m, n) = apply2 (fn ts => fold (Integer.add o redexes) ts 0) (us, vs);
    val redex_lines =
      if m = n then []
      else ["redexes: " ^ string_of_int m ^ " (original), " ^ string_of_int n ^ " (engine)"];
  in frees @ only "original" is js @ only "engine" js is @ redex_lines end;

(*the category of the difference of the two results (10.3); NONE: no difference*)
fun census_category ctxt original engine =
  (case (original, engine) of
    (Exn.Exn _, Exn.Exn _) => NONE
  | (Exn.Exn _, Exn.Res _) => SOME "gain"
  | (Exn.Res _, Exn.Exn _) => SOME "loss"
  | (Exn.Res us, Exn.Res vs) =>
      let val (us', vs') = apply2 (normal ctxt) (us, vs) in
        if eq_list (op =) (us', vs') then NONE
        else if eq_list (op aconv) (rename_params us', rename_params vs') then SOME "names"
        else SOME "changed"
      end);


(* records *)

(*per term (its remaining parameters fixed as stage 100 does) a line that reads back: its
  variables with their types; the sorts where reading would not give a type variable its sort*)
fun reading_line ctxt t =
  let
    val thy = Proof_Context.theory_of ctxt;
    fun lost xi S = not (Sign.subsort thy (Proof_Context.default_sort ctxt xi, S));
    val sorts =
      (Term.exists_type o Term.exists_subtype)
        (fn TFree (a, S) => lost (a, ~1) S | TVar (xi, S) => lost xi S | _ => false) t;
    val ctxt' = ctxt |> Config.put show_types true |> Config.put show_sorts sorts;
  in census_string (Syntax.pretty_term ctxt') t end;

fun error_line exn =
  "error: " ^
    the_default "" (try hd (split_lines (Protocol_Message.clean_output (Runtime.exn_message exn))));

fun microseconds (timing: Timing.timing) = Time.toMicroseconds (#elapsed timing);

(*the readings fixed once per side, for their lines and for the details*)
fun census_record ctxt category (original_timing, original) (engine_timing, engine) =
  let
    val pos = Position.thread_data ();
    val fix = Exn.map_res (Type_Infer.fixate ctxt (pattern_mode ctxt));
    val (original', engine') = (fix original, fix engine);
    fun result name timing res =
      (name ^ ", " ^ string_of_int (microseconds timing) ^ " us:") ::
        map (prefix "  ")
          (case res of
            Exn.Res us => map (reading_line ctxt) us
          | Exn.Exn exn => [error_line exn]);
    val details =
      (case (category, original', engine') of
        ("changed", Exn.Res us, Exn.Res vs) =>
          census_details ctxt (normal ctxt us) (normal ctxt vs)
      | _ => []);
  in
    [category ^ ": " ^ Context.theory_long_name (Proof_Context.theory_of ctxt),
     "position: " ^ the_default "" (Position.file_of pos) ^ ":" ^
      the_default "" (Option.map string_of_int (Position.line_of pos))] @
    result "original" original_timing original' @ result "engine" engine_timing engine' @
    details @ [""]
  end;

(*the session directories this process has written: forked proofs check concurrently; the first
  write of a build of the session removes what an earlier build of it left*)
val census_lock = Synchronized.var "Coercion_Inference.census" ([]: string list);

fun census_append dir thy lines =
  let
    val session = (case Session.get_name () of "" => "unnamed" | name => name);
    val session_dir = Path.explode dir + Path.basic session;
    val path = session_dir + Path.basic (Context.theory_long_name thy ^ ".census");
  in
    Synchronized.change census_lock (fn written =>
      let
        val key = Path.implode session_dir;
        val written' =
          if member (op =) written key then written
          else
            ((if File.is_dir session_dir then Isabelle_System.rm_tree session_dir else ());
             Isabelle_System.make_directory session_dir;
             key :: written);
        val _ = File.append path (cat_lines lines ^ "\n");
      in written' end)
  end;


(* counts for gate 1 (13.4) *)

(*per theory: the batches; the engine's time on them; those it read by the solver; of these, those
  whose reading plain type inference reads with every type left to it (the text with the coercions
  written out); the engine's time on these, and plain type inference's on the written text*)
val count_names =
  ["batches", "engine (us)", "solver", "written out", "engine on those (us)",
   "plain on those (us)"];

val census_counts =
  Synchronized.var "Coercion_Inference.census_counts" (Symtab.empty: int list Symtab.table);

fun census_count thy ns =
  Synchronized.change census_counts
    (Symtab.map_default (Context.theory_long_name thy, map (K 0) count_names)
      (map2 (curry op +) ns));

fun written_timing ctxt us =
  let
    val (timing, result) =
      Timing.timing (Exn.result (fn () =>
        let
          val ((idx, ts), _) =
            Type_Infer_Context.prepare_tables ctxt (map (Term.map_types (K dummyT)) us);
        in Type_Infer.finish ctxt (#1 (plain_infer ctxt ts idx)) ([], ts) end)) ();
  in (case result of Exn.Res _ => SOME timing | Exn.Exn _ => NONE) end;

(*when the session's proofs are done: the theory's counts, also when it has no batch*)
val _ =
  Theory.setup (Thy_Presentation.add_hook (fn _ => fn thy =>
    (case Config.get_global thy census of
      "" => ()
    | dir =>
        let
          val name = Context.theory_long_name thy;
          val ns =
            Synchronized.change_result census_counts (fn tab =>
              (the_default (map (K 0) count_names) (Symtab.lookup tab name),
               Symtab.delete_safe name tab));
        in
          census_append dir thy
            ["summary: " ^ commas (map2 (fn a => fn n => a ^ " " ^ string_of_int n) count_names ns),
             ""]
        end)));


(* both inferences *)

val infer_original = Subtyping.coercion_infer_types;

(*a batch with a node of an active kind: the original has no reading for it, so the engine reads it
  under either setting (11.7)*)
fun has_nodes ctxt ts =
  let val kinds = Deferred_Node.active_kinds ctxt
  in exists (Deferred_Node.has_node ctxt kinds) ts end;

(*a result without the types of the positions, which the check of a batch appends to it
  (Syntax_Phases.check_terms): they differ only where the terms differ*)
val proper_terms = Exn.map_res (filter_out (can Logic.dest_type));

(*the reading under the current setting, from both inferences: a record when they differ; with
  the engine's reports of decided (11.6) when the engine's reading is the one returned*)
fun census_reading dir legacy ctxt ts =
  let
    val with_nodes = has_nodes ctxt ts;
    val original =
      if with_nodes then
        (Timing.zero, Exn.Exn (ERROR "a batch with deferred nodes: the original has no reading"))
      else Timing.timing (Exn.result (infer_original ctxt)) ts;
    val audit: Deferred_Node.audit =
     {inference = Unsynchronized.ref "", nodes = Unsynchronized.ref (K Nodetab.empty),
      tried = Unsynchronized.ref [], refined = Unsynchronized.ref []};
    val (engine_timing, engine_result) =
      Timing.timing (Exn.result
        (infer_traced (if legacy then NONE else tracing_out ctxt)
          (Deferred_Node.put_audit (SOME audit) ctxt))) ts;
    val engine = (engine_timing, Exn.map_res #1 engine_result);
    val solver = ! (#inference audit) = "solver";
    val written =
      (case (solver, engine_result) of
        (true, Exn.Res (us, _)) => written_timing ctxt us
      | _ => NONE);
    val thy = Proof_Context.theory_of ctxt;
    val _ =
      census_count thy
        [1, microseconds engine_timing, if solver then 1 else 0,
         if is_some written then 1 else 0,
         if is_some written then microseconds engine_timing else 0,
         (case written of SOME timing => microseconds timing | NONE => 0)];
    val (original', engine') = apply2 (apsnd proper_terms) (original, engine);
    val _ =
      census_category ctxt (#2 original') (#2 engine') |> Option.app (fn category =>
        census_append dir thy (census_record ctxt category original' engine'));
  in
    if legacy andalso not with_nodes then (Exn.release (#2 original), NONE)
    else Exn.release engine_result
  end;


(** the check at stage -100 (10.2) **)

(*its own output: the check runs again on it in the same stage*)
structure Own_Output = Proof_Data (type T = term list option; fun init _ = NONE);

fun check ts ctxt =
  if not (Config.get ctxt Subtyping.coercion_enabled) then NONE
  else if (case Own_Output.get ctxt of SOME us => eq_list pointer_eq (ts, us) | NONE => false)
  then NONE
  else
    let
      val legacy = Config.get ctxt coercion_legacy andalso not (has_nodes ctxt ts);
      val dir = Config.get ctxt census;
      (*the original reads its own output again*)
      val marked = not legacy orelse dir <> "";
      val (ts', reports) =
        if dir <> "" then census_reading dir legacy ctxt ts
        else if legacy then (infer_original ctxt ts, NONE)
        else infer_reports ctxt ts;
    in
      if eq_list (op aconv) (ts, ts') then NONE
      else
        SOME (ts',
          ctxt
          |> marked ? Own_Output.put (SOME ts')
          |> fold Syntax_Phases.add_term_check_reports (the_list reports))
    end;

val _ =
  Theory.setup (Context.theory_map
    (Syntax_Phases.term_check' ~100 "coercions" check));

end;
