(*  Title:      Pure/deferred_node.ML

Deferred nodes: applications whose meaning waits for types (field access, notations decided by
type).  The registry of node kinds, the inference that handles nodes (stage 0), and what the
coercion inference (Tools/coercion_inference.ML) shares with it.
*)

signature DEFERRED_NODE =
sig
  datatype decision =
    Decide of term
  | Refine of typ
  | Wait
  type node = {head: term, typ: typ, args: unit -> term list, inst: typ -> typ}
  type node_kind =
   {active: Proof.context -> bool,
    recognize: Proof.context -> term -> bool,
    examine: Proof.context -> {rigid: indexname -> bool, fits: term -> bool} -> node ->
      decision,
    examine_final: Proof.context -> {rigid: indexname -> bool, batch: unit -> term list} ->
      node list -> decision list,
    report: Proof.context -> (node * (string * typ) list) list -> unit,
    decided: Proof.context -> (node * term) list -> Position.report_text list}
  val add_node_kind: string -> node_kind -> Context.generic -> Context.generic
  val active_kinds: Proof.context -> (string * node_kind) list
  val infer_types: Proof.context -> term list -> term list
  val infer_types_reports: Proof.context -> term list ->
    term list * (unit -> Position.report_text list) option
  val fold_map_decided: Proof.context -> (int list * term) list ->
    ({number: int list, kind: string, head: term, args: term list, binders: (string * typ) list,
      decided: term, walk: term -> 'a -> term * 'a} -> 'a -> term * 'a) ->
    term list -> 'a -> (term list * 'a) option
  val explicit: Proof.context -> (int list * term) list -> (int list * typ) list -> term list ->
    term list option
  val contract_explicit: term -> term

  (*for the coercion inference (Tools/coercion_inference.ML)*)
  exception CLASH of int * (unit -> string)
  val clash: int -> (unit -> string) -> 'a
  val norm_typ: typ Vartab.table -> typ -> typ
  val count: int Unsynchronized.ref -> int -> unit
  structure Nodetab: TABLE
  val spell_numbers: int list -> string
  val enumerate: string list -> string
  val dest_index: string -> string -> int option
  type counts =
   {examinations: int Unsynchronized.ref,
    node_looks: int Unsynchronized.ref,
    final_rounds: int Unsynchronized.ref,
    type_nodes: int Unsynchronized.ref}
  type memo_entry =
   {kind: string, size: int, used: int list, asked: typ list list, key: typ list * term list,
    batch: term list option, answers: decision list}
  type env =
   {ctxt: Proof.context, kinds: (string * node_kind) list,
    memo: memo_entry list Unsynchronized.ref, counts: counts}
  type node_entry =
   {kind: string, head: term, spine: term, args: term list, argTs: typ list, headT: typ,
    doms: typ list, result: typ, binders: (string * typ) list, parents: int list list,
    coerce: bool}
  type stamp = typ * (typ * typ) list
  datatype node_status = Open of stamp option * bool | Done of term * term * bool
  type nodes = (node_entry * node_status) Nodetab.table
  val map_node_entry: (term * term list -> term * term list) ->
    (int list list -> int list list) -> node_entry -> node_entry
  val open_parents: (int -> unit) -> int list -> nodes -> int list list * nodes
  val mark_parents: (int -> unit) -> int list -> nodes -> int list list * nodes
  val open_nodes: nodes -> int list list
  val decisions: nodes -> (int list * term) list
  val set_final: int list -> nodes -> nodes
  val final_decided: nodes -> int list list
  type tables = {params: typ Vartab.table, vars: typ Vartab.table}
  type var_heads = (int list list * (term * term) option) Vartab.table
  val due_again: tables -> typ Vartab.table -> node_entry * node_status -> bool
  type audit =
   {inference: string Unsynchronized.ref,
    nodes: (unit -> nodes) Unsynchronized.ref,
    tried: (int list * term) list Unsynchronized.ref,
    refined: (int list * typ) list Unsynchronized.ref}
  val put_audit: audit option -> Proof.context -> Proof.context
  val audit_start: Proof.context -> string -> (unit -> nodes) -> unit
  val audit_tried: Proof.context -> int list * term -> unit
  val audit_refined: Proof.context -> int list * typ -> unit
  val audit_nodes: Proof.context -> nodes -> unit
  val dest_constraint: term -> (typ * term) option
  val dest_spine: term -> term * term list
  val strip_head: term -> term
  val node_of: Proof.context -> (string * node_kind) list -> term ->
    (string * term * term list) option
  val has_node: Proof.context -> (string * node_kind) list -> term -> bool
  val node_ref: int list -> typ -> term
  val dest_node_ref: string -> int list option
  val arg_placeholder: int list -> int * typ -> term
  val dest_placeholder: int list -> string -> int option
  val numbering: int list -> (unit -> int list) * (unit -> int list list)
  val read_decided_typ: typ -> (indexname * typ) list * typ list * (tables * int) ->
    typ * ((indexname * typ) list * typ list * (tables * int))
  val slot_equations: int list -> typ list -> term -> term -> (term * typ * typ) list
  val add_var_head: int list -> term -> var_heads -> var_heads
  val head_decision: var_heads -> node_entry -> (term * term) option
  val head_decided: int list -> term * term -> var_heads -> nodes -> int list list * var_heads
  val node_reading: Proof.context -> (term -> bool) -> (term * term) option -> term ->
    tables * int -> (term * (term * typ * typ) list * typ list * typ list) * (tables * int)
  val reparent_arguments: int list -> term -> nodes -> nodes
  type markers = term -> (term * (term -> term)) option
  datatype form = Reading | Unreduced | Unreduced_Points
  val write_terms_by: form -> bool -> nodes -> markers -> (int list -> bool) ->
    (int list -> term -> term list -> term) -> int -> term list -> term list
  val write_open: nodes -> term -> term
  val spine_operands: markers -> int -> term -> term list
  val write_batch: nodes -> markers -> (int list -> bool) ->
    (int list -> term -> term list -> term) -> term list -> term list
  val user_text: nodes -> markers -> (string * typ) list -> term -> term
  val constraint_place: nodes -> markers -> (string * typ) list -> term * typ * typ ->
    (string * typ) list * (term * typ) * (term * typ)
  val norm_term: typ Vartab.table -> term -> term
  val examine_node: env -> markers -> typ Vartab.table -> nodes -> (term -> bool) -> int list ->
    tables * int -> (decision * (typ * typ) list) * (tables * int)
  val kind_batch: Proof.context -> typ Vartab.table -> nodes -> markers -> term list ->
    int list list -> term list
  val examine_final: env -> markers -> typ Vartab.table -> nodes -> (unit -> term list) ->
    string * node_kind -> int list list -> tables * int -> decision list * (tables * int)
  val by_kind: (string * node_kind) list -> nodes -> int list list ->
    ((string * node_kind) * int list list) list
  val final_round_by: env -> markers -> bool -> typ Vartab.table -> nodes ->
    (int list list -> unit -> term list) ->
    ((int list * term) list -> tables * int -> 'a -> 'a) -> int list list -> tables * int ->
    'a -> 'a
  val node_text: Proof.context -> markers -> typ Vartab.table -> nodes -> int list ->
    term option -> {written: string, reading: string option, args: string list}
  val last_check_text: Proof.context -> markers -> typ Vartab.table -> nodes -> int list * term ->
    unit -> string
  val decided_reports: env -> markers -> typ Vartab.table -> nodes -> tables * int ->
    (unit -> Position.report_text list) option
  val infer_nodes: env -> bool -> tables -> term list * int ->
    typ Vartab.table * term list * (int list * term) list *
      (unit -> Position.report_text list) option
end;

structure Deferred_Node: DEFERRED_NODE =
struct

(** the registry of node kinds (11.2) **)

(*Decide t: the node becomes t applied to its arguments.  t has no loose bound variable (the kind
  guarantees it; not checked): a bound variable of the surrounding text that the decision needs is
  an argument of the node*)
datatype decision =
  Decide of term
| Refine of typ
| Wait;

(*the view of a node that its kind is given.  args (): a bound variable of the surrounding text is
  an index at the node's place, which refers to the same binder only among the arguments of the
  same node; the deciding entries get no node depth, report gets the binders at each node*)
type node = {head: term, typ: typ, args: unit -> term list, inst: typ -> typ};

type node_kind =
 {active: Proof.context -> bool,
  recognize: Proof.context -> term -> bool,
  examine: Proof.context -> {rigid: indexname -> bool, fits: term -> bool} -> node -> decision,
  examine_final: Proof.context -> {rigid: indexname -> bool, batch: unit -> term list} ->
    node list -> decision list,
  report: Proof.context -> (node * (string * typ) list) list -> unit,
  decided: Proof.context -> (node * term) list -> Position.report_text list};

structure Kinds = Generic_Data
(
  type T = node_kind Symtab.table;
  val empty = Symtab.empty;
  val merge = Symtab.merge (K true);
);

fun add_node_kind name kind = Kinds.map (Symtab.update (name, kind));

(*by name*)
fun active_kinds ctxt =
  Symtab.fold_rev (fn (name, kind) => #active kind ctxt ? cons (name, kind))
    (Kinds.get (Context.Proof ctxt)) [];



(** basics **)

(*an error of the inference: its kind (the n of "En" in the plan) and its text*)
exception CLASH of int * (unit -> string);
fun clash code msg = raise CLASH (code, msg);

fun norm_typ tye T =
  (case Type_Infer.deref tye T of
    Type (a, Ts) => Type (a, map (norm_typ tye) Ts)
  | U => U);

fun count (r: int Unsynchronized.ref) n = r := ! r + n;

(*the number of a deferred node (11.2, 11.4): its walk order in the batch, or the number of the node
  in whose decided term it was found followed by its walk order there; compared lexicographically*)
structure Nodetab = Table(type key = int list val ord = dict_ord int_ord);

(*the numbers, separated by "_", in a name that was made of the prefix and them*)
fun dest_numbers prefix x =
  if String.isPrefix prefix x then
    let val ns = space_explode "_" (String.extract (x, size prefix, NONE)) in
      if not (null ns) andalso
        forall (fn n => n <> "" andalso forall Symbol.is_ascii_digit (raw_explode n)) ns
      then SOME (map (the o Int.fromString) ns) else NONE
    end
  else NONE;

fun spell_numbers ns = space_implode "_" (map string_of_int ns);

(*"a", "a and b", "a, b and c"*)
fun enumerate [] = ""
  | enumerate [x] = x
  | enumerate xs = let val (ys, y) = split_last xs in commas ys ^ " and " ^ y end;

fun dest_index prefix x = (case dest_numbers prefix x of SOME [n] => SOME n | _ => NONE);

(*the counts of the node code; an inference's counts include them*)
type counts =
 {examinations: int Unsynchronized.ref,  (*a call of examine*)
  node_looks: int Unsynchronized.ref,  (*a deferred node looked at: whether a fixpoint examines it,
    whether it is undecided, on the way to the node a decision marks*)
  final_rounds: int Unsynchronized.ref,
  type_nodes: int Unsynchronized.ref};  (*a node of a type read with the substitution*)

fun new_counts () : counts =
 {examinations = Unsynchronized.ref 0, node_looks = Unsynchronized.ref 0,
  final_rounds = Unsynchronized.ref 0, type_nodes = Unsynchronized.ref 0};

(*an answer of examine_final, with what it read (11.5): the arguments of the nodes at the
  positions used, and the answers of inst to the types each node asked, finished with the nodes'
  types and heads into key; the batch, if it read it, as kind_batch gave it (already finished)*)
type memo_entry =
 {kind: string, size: int, used: int list, asked: typ list list, key: typ list * term list,
  batch: term list option, answers: decision list};

(*the fixed surroundings of the node code in one check: the active kinds, the memo of
  examine_final, the counts*)
type env =
 {ctxt: Proof.context, kinds: (string * node_kind) list,
  memo: memo_entry list Unsynchronized.ref, counts: counts};


(** the nodes of an inference **)

(*a deferred node (section 11) as the walk over the text records it; in the working batch, the
  application is a reference to it (node_ref)*)
type node_entry =
 {kind: string,
  head: term,  (*as the kind recognized it: without the constraints around it*)
  spine: term,  (*the application as generated*)
  args: term list,  (*as generated, without the insertion points of the node's own operands*)
  argTs: typ list,
  headT: typ,  (*T*)
  doms: typ list,  (*the types its operands are expected at*)
  result: typ,
  binders: (string * typ) list,  (*the binders in scope, innermost first*)
  parents: int list list,  (*the nearest nodes that contain it in their arguments*)
  coerce: bool};  (*coercions are permitted where it stands*)

fun map_node_entry f g
    ({kind, head, spine, args, argTs, headT, doms, result, binders, parents, coerce}: node_entry) =
  let val (spine', args') = f (spine, args) in
   {kind = kind, head = head, spine = spine', args = args', argTs = argTs, headT = headT,
    doms = doms, result = result, binders = binders, parents = g parents, coerce = coerce}
  end;

(*what an examination read (11.4): the node's type, and each type asked through inst with its
  answer*)
type stamp = typ * (typ * typ) list;

(*Open (the stamp of its last examination, marked); Done (the term the kind decided, the application
  generated for it: its arguments are placeholders, see arg_placeholder; decided by an answer of a
  final round)*)
datatype node_status = Open of stamp option * bool | Done of term * term * bool;

(*by number*)
type nodes = (node_entry * node_status) Nodetab.table;

(*the nodes js as a set, by number*)
fun node_set js = Nodetab.keys (Nodetab.make_set js);

(*the nearest undecided nodes that contain node i in their arguments, past decided ones (11.4), by
  number.  The paths are compressed: node i and each decided node passed whose containers are all
  decided then point to the last decided nodes passed, those that an undecided node contains
  directly or that nothing contains, so that only the direct children of an undecided node point to
  it.  looked: given the number of nodes looked at*)
fun open_parents looked i (nodes: nodes) =
  let
    fun parents_of j = #parents (#1 (the (Nodetab.lookup nodes j)));
    (*NONE: the arguments of j are still being walked (11.3)*)
    fun done j = (case Nodetab.lookup nodes j of SOME (_, Done _) => true | _ => false);
    (*for each node passed: the undecided nodes reached, and the last decided nodes passed that it
      reaches (itself when it is one)*)
    fun visit j memo =
      if Nodetab.defined memo j then memo
      else
        let
          val ps = parents_of j;
          val memo' = fold (fn p => done p ? visit p) ps memo;
          val (opens, lasts) =
            fold (fn p => fn (opens, lasts) =>
                if done p then
                  let val (opens', lasts') = the (Nodetab.lookup memo' p)
                  in (node_set (opens' @ opens), node_set (lasts' @ lasts)) end
                else (node_set (p :: opens), lasts))
              ps ([], []);
        in
          Nodetab.update (j, (opens, if not (null ps) andalso forall done ps then lasts else [j]))
            memo'
        end;
    val memo = visit i Nodetab.empty;
    val _ = looked (Nodetab.size memo);
    fun point (j, (_, lasts)) =
      if lasts = [j] then I else Nodetab.map_entry j (apfst (map_node_entry I (K lasts)));
  in (#1 (the (Nodetab.lookup memo i)), Nodetab.fold point memo nodes) end;

(*the nodes that the decision of node i marks, and the nodes with them marked*)
fun mark_parents looked i nodes =
  let
    val (opens, nodes') = open_parents looked i nodes;
    fun mark j (marked, nodes) =
      (case Nodetab.lookup nodes j of
        SOME (entry, Open (stamp, _)) =>
          (j :: marked, Nodetab.update (j, (entry, Open (stamp, true))) nodes)
      | _ => (marked, nodes));
    val (marked, nodes'') = fold mark opens ([], nodes');
  in (rev marked, nodes'') end;

(*the undecided nodes, by number*)
fun open_nodes (nodes: nodes) = Nodetab.fold_rev (fn (i, (_, Open _)) => cons i | _ => I) nodes [];

(*the terms the decided nodes were decided to, by number*)
fun decisions (nodes: nodes) =
  Nodetab.fold_rev (fn (i, (_, Done (t, _, _))) => cons (i, t) | _ => I) nodes [];

(*node i, now decided, was decided by an answer of a final round*)
fun set_final i =
  Nodetab.map_entry i (apsnd (fn Done (t, app, _) => Done (t, app, true) | status => status));

(*the nodes decided by answers of final rounds, by number*)
fun final_decided (nodes: nodes) =
  Nodetab.fold_rev (fn (i, (_, Done (_, _, true))) => cons i | _ => I) nodes [];

(*the tables of the preparation (draft 4.7): a written parameter, the parameter that stands for it;
  a free or schematic variable, its parameter*)
type tables = {params: typ Vartab.table, vars: typ Vartab.table};

(*a schematic variable that heads deferred nodes: its nodes, and once it has a decision, the decided
  term and its one reading (read_decided), which all its nodes share (11.2, 11.4)*)
type var_heads = (int list list * (term * term) option) Vartab.table;

(*a written parameter (11.2) read through the table of the preparation; one that is not in it is
  entered with a new parameter (draft 4.2 rule 2)*)
fun written_param (xi, S) (st as ({params, vars}: tables, idx)) =
  (case Vartab.lookup params xi of
    SOME U => (U, st)
  | NONE =>
      let val U = Type_Infer.mk_param idx S
      in (U, ({params = Vartab.update (xi, U) params, vars = vars}, idx + 1)) end);

(*a type written with written parameters, its parameters read through the table*)
fun read_written (Type (a, Ts)) st =
      let val (Us, st') = fold_map read_written Ts st in (Type (a, Us), st') end
  | read_written (T as TVar (xi, S)) st =
      if Type_Infer.is_param xi then written_param (xi, S) st else (T, st)
  | read_written T st = (T, st);

(*11.4: an undecided node is examined again only when it is marked or its stamp changed since its
  last examination: its type, or the answer of inst to a type it asked*)
fun due_again ({params, ...}: tables) tye ({headT, ...}: node_entry, Open (stamp, marked)) =
      marked orelse
        (case stamp of
          NONE => true
        | SOME (T, reads) =>
            T <> norm_typ tye headT orelse
              exists (fn (A, U) =>
                norm_typ tye (Term.map_atyps (fn B as TVar (xi, _) =>
                  the_default B (Vartab.lookup params xi) | B => B) A) <> U) reads)
  | due_again _ _ (_, Done _) = false;


(* what an inference hands out for the audit of R1 (draft 4.5) *)

(*the inference that read the batch or ended in its error ("stage 0", "attempt" or "solver"), its
  node table, the decisions it applied or began to apply (the latest first: one whose node is not
  decided failed), and the answers Refine it applied; the solver adds its own part
  (Coercion_Inference)*)
type audit =
 {inference: string Unsynchronized.ref,
  nodes: (unit -> nodes) Unsynchronized.ref,
  tried: (int list * term) list Unsynchronized.ref,
  refined: (int list * typ) list Unsynchronized.ref};

structure Audit_Data = Proof_Data(type T = audit option; fun init _ = NONE);

val put_audit = Audit_Data.put;

fun audited ctxt f = (case Audit_Data.get ctxt of SOME a => f a | NONE => ());

fun audit_start ctxt inference nodes =
  audited ctxt (fn {inference = name, nodes = nodes', tried, refined} =>
    (name := inference; nodes' := nodes; tried := []; refined := []));

fun audit_tried ctxt decision =
  audited ctxt (fn a => Unsynchronized.change (#tried a) (cons decision));

fun audit_refined ctxt answer =
  audited ctxt (fn a => Unsynchronized.change (#refined a) (cons answer));

fun audit_nodes ctxt nodes = audited ctxt (fn a => #nodes a := K nodes);


(** deferred nodes (section 11): what the two inferences share **)

(* recognition *)

fun dest_constraint (Const ("_type_constraint_", Type ("fun", [A, _])) $ u) = SOME (A, u)
  | dest_constraint _ = NONE;

(*an application spine: its head, with the constraints around it, and its arguments*)
fun dest_spine t =
  let
    fun dest (t as f $ u) args =
          if is_some (dest_constraint t) then (t, args) else dest f (u :: args)
      | dest t args = (t, args);
  in dest t [] end;

fun strip_head t = (case dest_constraint t of SOME (_, u) => strip_head u | NONE => t);

(*the node at t: the kind whose recognize accepts the head of the spine at t (a constant or a
  schematic variable under its constraints), the head with its constraints, the arguments (any
  number)*)
fun node_of ctxt (kinds: (string * node_kind) list) t =
  if null kinds then NONE
  else
    let
      val (h, args) = dest_spine t;
      val h0 = strip_head h;
      fun recognize () =
        Option.map (fn (name, _) => (name, h, args))
          (find_first (fn (_, kind) => #recognize kind ctxt h0) kinds);
    in (case h0 of Const _ => recognize () | Var _ => recognize () | _ => NONE) end;

fun has_node ctxt kinds t =
  not (null kinds) andalso
    (is_some (node_of ctxt kinds t) orelse
      (case t of
        u $ v => has_node ctxt kinds u orelse has_node ctxt kinds v
      | Abs (_, _, b) => has_node ctxt kinds b
      | _ => false));


(* the working batch: a reference stands for a node; a decided node is the application generated
   for its decision, with placeholders for the node's arguments *)

val node_prefix = "_coercion_node_";
fun node_ref i T = Free (node_prefix ^ spell_numbers i, T);
val dest_node_ref = dest_numbers node_prefix;

val arg_prefix = "_coercion_arg_";
fun arg_placeholder i (k, T) = Free (arg_prefix ^ spell_numbers (i @ [k]), T);

(*the placeholder of argument k of node i: i and k*)
fun dest_arg x =
  (case dest_numbers arg_prefix x of
    SOME (ns as _ :: _ :: _) => SOME (split_last ns)
  | _ => NONE);

fun dest_placeholder i x =
  (case dest_arg x of SOME (j, k) => if j = i then SOME k else NONE | NONE => NONE);

(*the numbers of the nodes that a walk finds, the prefix followed by their walk order; and the
  numbers given so far*)
fun numbering prefix =
  let val next = Unsynchronized.ref 0 in
    (fn () => (next := ! next + 1; prefix @ [! next - 1]),
     fn () => map (fn k => prefix @ [k]) (0 upto ! next - 1))
  end;


(* reading a decided term *)

(*a type of a decided term or of an answer Refine read by rule 2 of the draft's 4.2: a written
  parameter is read through the table of the preparation, and entered there when it is not in it;
  another schematic type variable (the same one throughout, by schematic), and dummyT, become new
  parameters: a new instance.  olds: the parameters taken from the table*)
fun read_decided_typ (Type ("dummy", [])) (schematic, olds, (tables, idx)) =
      (Type_Infer.mk_param idx [], (schematic, olds, (tables, idx + 1)))
  | read_decided_typ (Type (a, Ts)) acc =
      let val (Us, acc') = fold_map read_decided_typ Ts acc in (Type (a, Us), acc') end
  | read_decided_typ (TVar (xi, S)) (acc as (schematic, olds, st as ({params, ...}: tables, idx))) =
      if Type_Infer.is_param xi then
        (case Vartab.lookup params xi of
          SOME U => (U, (schematic, U :: olds, st))
        | NONE => let val (U, st') = written_param (xi, S) st in (U, (schematic, olds, st')) end)
      else
        (case AList.lookup (op =) schematic xi of
          SOME U => (U, acc)
        | NONE =>
            let val U = Type_Infer.mk_param idx S
            in (U, ((xi, U) :: schematic, olds, (#1 st, idx + 1))) end)
  | read_decided_typ (TFree ("'_dummy_", S)) (schematic, olds, (tables, idx)) =
      (Type_Infer.mk_param idx S, (schematic, olds, (tables, idx + 1)))
  | read_decided_typ T acc = (T, acc);

(*the decided term t of a node, read as text (11.2; draft 4.2 rules 2 to 4): a written parameter is
  read through the table of the preparation, and entered there when it is not in it; another
  schematic type variable, and dummyT, become new parameters; a constant gets a new instance of its
  declared type, equated with the type written on it, and so does a term binding; a free or
  schematic variable is the batch's, equated with the type written on it, and one the batch does
  not have is entered in the table; a declared one stands under the constraint of its declared type
  at every occurrence.  head: whether a schematic variable heads nodes (its parameter is no
  variable's).  Result: the term, the equations (each a term of the reading, its type and the type
  written on it), the parameters of the batch it reads, the types of its new variables; the tables
  and the index*)
fun read_decided ctxt head t (tables, idx) =
  let
    val state = Unsynchronized.ref (tables: tables, idx: int);
    val eqs = Unsynchronized.ref ([]: (term * typ * typ) list);
    val olds = Unsynchronized.ref ([]: typ list);
    val news = Unsynchronized.ref ([]: typ list);
    val schematic = Unsynchronized.ref ([]: (indexname * typ) list);
    fun new S =
      let val (tabs, i) = ! state in state := (tabs, i + 1); Type_Infer.mk_param i S end;
    fun equate eq = Unsynchronized.change eqs (cons eq);
    fun typ T =
      let val (U, (schematic', olds', st')) = read_decided_typ T (! schematic, ! olds, ! state)
      in schematic := schematic'; olds := olds'; state := st'; U end;
    fun instance T =
      Term.typ_subst_TVars (map (fn (xi, S) => (xi, new S)) (Term.add_tvarsT T [])) T;
    fun variable mk xi T =
      let
        val ({params, vars}, i) = ! state;
        val (P, entered) =
          (case Vartab.lookup vars xi of
            SOME P => (Unsynchronized.change olds (cons P); (P, false))
          | NONE =>
              let val P = Type_Infer.mk_param i []
              in
                state := ({params = params, vars = Vartab.update (xi, P) vars}, i + 1); (P, true)
              end);
        val v = mk P;
        val _ = if T = dummyT then () else equate (v, P, typ T);
        val _ = if entered andalso not (head v) then Unsynchronized.change news (cons P) else ();
      in
        (case Proof_Context.def_type ctxt xi of
          SOME D =>
            let val (D', st') = read_written D (! state) in state := st'; Type.constraint D' v end
        | NONE => v)
      end;
    fun term (Const ("_type_constraint_", T) $ u) =
          let val A = typ (domain_type T) in Const ("_type_constraint_", A --> A) $ term u end
      | term (Const (c, T)) =
          (case Type_Infer_Context.const_type ctxt c of
            SOME D =>
              let val D' = instance D
              in if T = dummyT then () else equate (Const (c, D'), D', typ T); Const (c, D') end
          | NONE => error ("Undeclared constant: " ^ quote c))
      | term (Free (x, T)) = variable (fn P => Free (x, P)) (x, ~1) T
      | term (Var (xi, T)) =
          (case Proof_Context.def_type ctxt xi of
            SOME (Type ("_polymorphic_", [U])) =>
              let val U' = instance U
              in if T = dummyT then () else equate (Var (xi, U'), U', typ T); Var (xi, U') end
          | _ => variable (fn P => Var (xi, P)) xi T)
      | term (Bound i) = Bound i
      | term (Abs (x, T, b)) = Abs (x, typ T, term b)
      | term (f $ u) = term f $ term u;
    val t' = term t;
  in ((t', rev (! eqs), ! olds, rev (! news)), ! state) end;

(*the types that the decided term t of node i writes on its outermost abstractions, as t' (t read
  by read_decided) has them, each the type of that operand in the head's type, doms (11.4): as
  read_decided's equations, argument k at the type of the head's operand k and the slot's type.
  The operand type comes first, as plain inference unifies E(C)'s unreduced application of t, so
  a parameter of the operand type may take the slot's type*)
fun slot_equations i doms t t' =
  let
    fun slots (k, D :: Ds) (Abs (_, T, b)) (Abs (_, T', b')) =
          (if T = dummyT then I else cons (arg_placeholder i (k, D), D, T'))
            (slots (k + 1, Ds) b b')
      | slots _ _ _ = [];
  in slots (0, doms) t t' end;


(* the nodes of a decision *)

(*a new node whose head is a schematic variable joins the nodes of that head*)
fun add_var_head i (Var (xi, _)) = Vartab.map_default (xi, ([], NONE)) (apfst (fn is => is @ [i]))
  | add_var_head _ _ = I;

(*the decision of the schematic-variable head of a node and its reading, once it has one (11.4)*)
fun head_decision (var_heads: var_heads) ({head, ...}: node_entry) =
  (case head of
    Var (xi, _) => Option.mapPartial #2 (Vartab.lookup var_heads xi)
  | _ => NONE);

(*after the decision of node i on t, read as t': the other undecided nodes of its
  schematic-variable head, if this is the head's first decision, with the decision recorded*)
fun head_decided i (t, t') (var_heads: var_heads) (nodes: nodes) =
  (case #head (#1 (the (Nodetab.lookup nodes i))) of
    Var (xi, _) =>
      (case Vartab.lookup var_heads xi of
        SOME (is, NONE) =>
          (filter (fn j => j <> i andalso
              (case Nodetab.lookup nodes j of SOME (_, Open _) => true | _ => false)) is,
           Vartab.update (xi, (is, SOME (t, t'))) var_heads)
      | _ => ([], var_heads))
  | _ => ([], var_heads));

(*the reading of the decided term t of a node, as read_decided gives it.  decision: that of its
  schematic-variable head (head_decision), whose one reading it then is (11.2): it enters no
  equation and no variable, its parameters are all the batch's.  Else t is read now*)
fun node_reading ctxt head decision t tables_idx =
  (case decision of
    SOME (_, t') => ((t', [], map TVar (Term.add_tvars t' []), []), tables_idx)
  | NONE => read_decided ctxt head t tables_idx);

(*the terms that hold the placeholders of node i directly, with the indices of those placeholders:
  the nodes found in its decided application app, met through app, and i itself for app outside
  them (draft 4.2 rule 6)*)
fun arg_holders (nodes: nodes) i app =
  let
    fun found j = length j = length i + 1 andalso take (length i) j = i;
    fun scan t (ks, holders) =
      Term.fold_aterms (fn Free (x, _) => (fn (ks, holders) =>
          (case dest_placeholder i x of
            SOME k => (insert (op =) k ks, holders)
          | NONE =>
              (case dest_node_ref x of
                SOME j =>
                  if found j then
                    let val (ks', holders') =
                      fold scan (#args (#1 (the (Nodetab.lookup nodes j)))) ([], holders)
                    in (ks, (j, ks') :: holders') end
                  else (ks, holders)
              | NONE => (ks, holders))))
        | _ => I) t (ks, holders);
    val (ks, holders) = scan app ([], []);
  in (i, ks) :: holders end;

(*the arguments of node i that its decided application app uses*)
fun used_args nodes i app = distinct (op =) (maps #2 (arg_holders nodes i app));

(*after the decision of node i, whose decided application app holds the nodes found: each node
  that lies directly in argument k of i, seen through the placeholders of the nodes whose decided
  applications hold i, takes as its containers, instead of i, the holders of the placeholder of
  argument k (11.4); a node in an argument that app does not use takes none*)
fun reparent_arguments i app (nodes: nodes) =
  let
    fun entry j = #1 (the (Nodetab.lookup nodes j));
    val holders = arg_holders nodes i app;
    fun containers k =
      map_filter (fn (j, ks) => if member (op =) ks k then SOME j else NONE) holders;
    fun refs t =
      Term.fold_aterms (fn Free (x, _) =>
          (case dest_node_ref x of
            SOME c => insert (op =) c
          | NONE =>
              (case dest_arg x of
                SOME (j, m) => fold (insert (op =)) (refs (nth (#args (entry j)) m))
              | NONE => I))
        | _ => I) t [];
    val adopted =
      fold (fn (k, a) =>
          fold (fn c => AList.map_default (op =) (c, []) (append (containers k))) (refs a))
        (map_index I (#args (entry i))) [];
    fun adopt (c, js) =
      Nodetab.map_entry c (apfst (map_node_entry I (fn ps =>
        if member (op =) ps i then node_set (js @ remove (op =) i ps) else ps)));
  in fold adopt adopted nodes end;


(* writing the batch out *)

(*the markers of the solver's insertion points (7.3), as the solver writes them: for a marker
  around u, u and what the marker becomes on u written out; stage 0 has none*)
type markers = term -> (term * (term -> term)) option;

val no_markers: markers = K NONE;

(*the last n operands of the spine of a node, with their insertion points*)
fun spine_operands (markers: markers) n spine =
  let
    fun dest t us =
      if length us = n then us
      else
        (case markers t of
          SOME (v, _) => dest v us
        | NONE => (case t of f $ u => dest f (u :: us) | _ => us));
  in dest spine [] end;

(*how a decided node not kept is written: as its decided application (the reading); or unreduced,
  (\<lambda>y1 \<dots> yn. app) a1 \<dots> an, the slots the arguments' types, an argument that app does
  not use with the node's insertion point at it (Unreduced_Points) or without (Unreduced)*)
datatype form = Reading | Unreduced | Unreduced_Points;

(*terms of the working batch at depth d written out in the form given: a marker is written by
  markers, the constraints are kept or not; a reference becomes its node: an undecided one, or a
  decided one i that kept holds for, with head h and arguments args, as node i h args; any other
  decided one as form says.  The arguments of a decided node are written once, at their place; in
  the reading, the placeholder of an argument becomes the argument written, its loose bound
  variables raised over the binders between*)
fun write_terms_by form constraints (nodes: nodes) (markers: markers) kept node d ts =
  let
    val unreduced = form <> Reading;
    val written = Unsynchronized.ref (Nodetab.empty: term list Nodetab.table);
    fun entry i = #1 (the (Nodetab.lookup nodes i));
    fun depth i = length (#binders (entry i));
    fun args_of i =
      (case Nodetab.lookup (! written) i of
        SOME us => us
      | NONE =>
          let val us = map (write (depth i)) (#args (entry i))
          in Unsynchronized.change written (Nodetab.update (i, us)); us end)
    and write d (Const ("_type_constraint_", T) $ t) =
          if constraints then Const ("_type_constraint_", T) $ write d t else write d t
      | write d (t as f $ u) =
          (case markers t of
            SOME (v, mark) => mark (write d v)
          | NONE => write d f $ write d u)
      | write d (Abs (x, T, b)) = Abs (x, T, write (d + 1) b)
      | write d (t as Free (x, _)) =
          (case dest_node_ref x of
            SOME i =>
              (case the (Nodetab.lookup nodes i) of
                ({spine, ...}, Done (_, app, _)) =>
                  if kept i then as_node i spine
                  else if unreduced then redex i app
                  else write (depth i) app
              | ({spine, ...}, Open _) => as_node i spine)
          | NONE =>
              (case if unreduced then NONE else dest_arg x of
                SOME (i, k) => Term.incr_boundvars (d - depth i) (nth (args_of i) k)
              | NONE => t))
      | write _ t = t
    and as_node i spine = uncurry (node i) (Term.strip_comb (write (depth i) spine))
    and redex i app =
      let
        val {argTs, spine, ...} = entry i;
        fun abs (k, T) = Term.lambda_name ("y" ^ string_of_int (k + 1), arg_placeholder i (k, T));
        val args =
          if form = Unreduced_Points then
            let
              val used = used_args nodes i app;
              val operands = spine_operands markers (length argTs) spine;
            in
              map2 (fn k => fn a =>
                  if member (op =) used k then a
                  else (case markers (nth operands k) of SOME (_, mark) => mark a | NONE => a))
                (0 upto length argTs - 1) (args_of i)
            end
          else args_of i;
      in Term.list_comb (fold_rev abs (map_index I argTs) (write (depth i) app), args) end;
  in map (write d) ts end;

(*the batch as read: its constraints dropped, decided nodes written as their decided applications*)
fun write_batch nodes markers kept node = write_terms_by Reading false nodes markers kept node 0;

(*t with each reference to an undecided node replaced by the node's application as generated
  (for the copy of a final round, which does not have those nodes)*)
fun write_open (nodes: nodes) =
  let
    fun write (t as Free (x, _)) =
          (case Option.mapPartial (Nodetab.lookup nodes) (dest_node_ref x) of
            SOME ({spine, ...}, Open _) => write spine
          | _ => t)
      | write (t $ u) = write t $ write u
      | write (Abs (x, T, b)) = Abs (x, T, write b)
      | write t = t;
  in write end;

(*t under the binders bs as the user wrote it: a node as written, the placeholder of an argument
  as the argument written*)
fun user_text (nodes: nodes) markers bs t =
  the_single
    (write_terms_by Reading true nodes markers (K true) (K (curry Term.list_comb)) (length bs) [t]);

(*where the term u, of type U under the binders bs, must have the type W: u as the user wrote it
  under the constraint to W (12).  For a type written in a decided term, and for the node's type
  that its decided application must have, its spine standing for it*)
fun constraint_place (nodes: nodes) markers bs (u, U, W) =
  (bs, (Const ("_type_constraint_", W --> W), W --> W), (user_text nodes markers bs u, U));


(* the texts of errors (12) *)

(*node i as written, its arguments, and the decided term t applied to them, all quoted*)
fun node_text ctxt markers tye (nodes: nodes) i t =
  let
    val ({spine, args, binders, ...}, _) = the (Nodetab.lookup nodes i);
    val write =
      write_terms_by Reading false nodes markers (K true) (K (curry Term.list_comb))
        (length binders);
    val args' = write args;
    val reading = the_list (Option.map (fn t => Term.betapplys (t, args')) t);
    val (ts, _) =
      the_single (Type_Infer_Context.prep_outputs ctxt tye
        [(binders, write [spine] @ args' @ reading, [])]);
    val show = quote o Syntax.string_of_term ctxt;
    val (written, ts') = (hd ts, tl ts);
    val (args'', reading') = chop (length args') ts';
  in
    {written = show written, reading = Option.map show (try hd reading'), args = map show args''}
  end;

(*11.6: the last check does not confirm the decision t of node i*)
fun last_check_text ctxt markers tye nodes (i, t) () =
  let val {written, reading, ...} = node_text ctxt markers tye nodes i (SOME t) in
    "The meaning of " ^ written ^ " is not clear\n\
    \It was read as " ^ the reading ^ ", but with the types inferred for the whole text it would \
    \be read differently.\n\
    \Writing types in it may resolve this error."
  end;

(*the decisions of a final round that do not fit*)
fun conflict_text ctxt markers tye nodes decides () =
  let
    fun texts (i, t) =
      let val {written, reading, ...} = node_text ctxt markers tye nodes i (SOME t)
      in (written, the reading) end;
  in
    (case map texts decides of
      [(written, reading)] => "The reading of " ^ written ^ " as " ^ reading ^ " does not fit"
    | readings =>
        "These readings do not fit together:" ^
          implode
            (map (fn (written, reading) => "\n  " ^ written ^ " read as " ^ reading) readings))
  end;

(*nodes without a decision after a final round*)
fun undecided_text ctxt markers tye nodes ids () =
  let val written = map (fn i => #written (node_text ctxt markers tye nodes i NONE)) ids in
    "Cannot determine the " ^ (if length written = 1 then "meaning" else "meanings") ^ " of " ^
      enumerate written
  end;


(* what a kind is given (11.2) *)

val rigid = not o Type_Infer.is_param;

fun norm_term tye = Term.map_types (norm_typ tye);

(*the arguments of node i as they stand in the reading: no coercion, no marker, an inner
  undecided node as a node, a bound variable of the surrounding text as its index at the node's
  place; the types read are counted.  markers: they drop the solver's markers*)
fun node_args markers (counts: counts) tye (nodes: nodes) i =
  let val ({args, binders, ...}, _) = the (Nodetab.lookup nodes i) in
    map (norm_term tye)
      (write_terms_by Reading false nodes markers (K false) (K (curry Term.list_comb))
        (length binders) args)
    |> tap (fn ts =>
      count (#type_nodes counts) (fold (fold_types (Integer.add o Term.size_of_typ)) ts 0))
  end;

(*the view of node i; its inst reads through the tables and the index in reader, which it may
  extend*)
fun node_view markers counts tye (nodes: nodes) reader i : node =
  let
    val ({head, headT, ...}, _) = the (Nodetab.lookup nodes i);
    fun inst T =
      let
        val (U, st') = read_written T (! reader);
        val A = norm_typ tye U;
      in reader := st'; count (#type_nodes counts) (Term.size_of_typ A); A end;
  in
    {head = norm_term tye head, typ = norm_typ tye headT,
     args = fn () => node_args markers counts tye nodes i, inst = inst}
  end;

(*the same view, its calls of inst recorded in reads, the latest first*)
fun recording reads ({head, typ, args, inst}: node) : node =
  {head = head, typ = typ, args = args,
   inst = fn T => let val A = inst T in Unsynchronized.change reads (cons (T, A)); A end};

(*a call of examine of the kind of node i (11.2), with the types inst read and their answers.
  fits: the inference's trial of a decision of node i in the state of this examination;
  tables_idx: what inst reads through; the result has what it entered*)
fun examine_node ({ctxt, kinds, counts, ...}: env) markers tye (nodes: nodes) fits i tables_idx =
  let
    val reader = Unsynchronized.ref tables_idx;
    val reads = Unsynchronized.ref [];
    val _ = count (#examinations counts) 1;
    val decision =
      #examine (the (AList.lookup (op =) kinds (#kind (#1 (the (Nodetab.lookup nodes i))))))
        ctxt {rigid = rigid, fits = fits}
        (recording reads (node_view markers counts tye nodes reader i));
  in ((decision, rev (! reads)), ! reader) end;

(*batch () for a call of examine_final on the nodes ids (all undecided nodes of its kind in a final
  round, its nodes decided in final rounds at the last check): they stay nodes; the head of any
  other undecided node becomes a free variable named after its number, new to the batch and the
  context; any other decided node is written unreduced, so that a dropped or copied argument
  loses or repeats no node (11.2).
  markers: they write the coercions of the solver's state*)
fun kind_batch ctxt tye (nodes: nodes) markers ts ids =
  let
    val asked = Nodetab.defined (Nodetab.make_set ids);
    val used = fold Term.declare_free_names ts (Variable.names_of ctxt);
    fun node i h args =
      if asked i then Term.list_comb (h, args)
      else
        Term.list_comb
          (Free (#1 (Name.variant ("node" ^ spell_numbers i) used), fastype_of h), args);
  in
    #2 (Type_Infer.finish ctxt tye
      ([], write_terms_by Unreduced false nodes markers asked node 0 ts))
  end;

(*examine_final of a kind on its nodes ids, through the memo (11.5): a remembered answer is taken
  when the key of the remembered call is the key of this one, formed from what that call read.
  tables_idx: as for examine_node; forming a key reads through it as well*)
fun examine_final ({ctxt, memo, counts, ...}: env) markers tye nodes batch (name, kind: node_kind)
    ids tables_idx =
  let
    val reader = Unsynchronized.ref tables_idx;
    val views = map (node_view markers counts tye nodes reader) ids;
    val args = map (fn {args, ...}: node => Lazy.lazy args) views;
    val the_batch = Lazy.lazy batch;
    fun key used answers =
      Type_Infer.finish ctxt tye
        (map #typ views @ flat answers, map #head views @ maps (Lazy.force o nth args) used);
    fun remembered ({kind, size, used, asked, key = k, batch, ...}: memo_entry) =
      kind = name andalso size = length ids andalso
        key used (map2 (fn {inst, ...}: node => map inst) views asked) = k andalso
        (case batch of NONE => true | SOME b => b = Lazy.force the_batch);
    val answers =
      (case find_first remembered (! memo) of
        SOME {answers, ...} => answers
      | NONE =>
          let
            val used = Unsynchronized.ref ([]: int list);
            val read_batch = Unsynchronized.ref false;
            val reads = map (K (Unsynchronized.ref [])) ids;
            val views' =
              views |> map_index (fn (k, view) =>
                let val {head, typ, inst, ...} = recording (nth reads k) view in
                  {head = head, typ = typ, inst = inst,
                   args = fn () =>
                    (Unsynchronized.change used (insert (op =) k); Lazy.force (nth args k))}
                end);
            val answers =
              #examine_final kind ctxt
                {rigid = rigid, batch = fn () => (read_batch := true; Lazy.force the_batch)}
                views';
            val used' = sort int_ord (! used);
            val reads' = map (rev o !) reads;
          in
            Unsynchronized.change memo (cons
              {kind = name, size = length ids, used = used', asked = map (map #1) reads',
               key = key used' (map (map #2) reads'),
               batch = if ! read_batch then SOME (Lazy.force the_batch) else NONE,
               answers = answers});
            answers
          end);
  in (answers, ! reader) end;

(*the kinds of the nodes ids, each with its nodes, in the order of its first node*)
fun by_kind kinds (nodes: nodes) ids =
  let
    fun kind_of i = #kind (#1 (the (Nodetab.lookup nodes i)));
    fun group name =
      ((name, the (AList.lookup (op =) kinds name)), filter (fn i => kind_of i = name) ids);
  in map group (distinct (op =) (map kind_of ids)) end;

(*11.6: the reports of decided on the decided nodes of an inference's final state (substitution,
  nodes, tables and index), their views as at the last check; NONE without a decided node*)
fun decided_reports ({ctxt, kinds, ...}: env) markers tye (nodes: nodes) tables_idx =
  (case decisions nodes of
    [] => NONE
  | decided =>
      SOME (fn () =>
        let
          val reader = Unsynchronized.ref tables_idx;
          val counts = new_counts ();
          fun item i =
            (node_view markers counts tye nodes reader i,
             the (AList.lookup (op =) decided i));
        in
          by_kind kinds nodes (map #1 decided)
          |> maps (fn ((_, kind), ids) => #decided kind ctxt (map item ids))
        end));

(*a final round on the undecided nodes ids (11.5) on the state the kinds see (tye, nodes,
  tables_idx, batch for the nodes asked about): its Decide answers are applied to st by apply,
  which is given what inst entered and raises CLASH at a conflict; without one, the nodes are not
  decided (reporting: the kinds' report gives the text of the error, each node with its binders
  as written, innermost first, their types read as typ is)*)
fun final_round_by (env as {ctxt, kinds, counts, ...}: env) markers reporting tye nodes batch apply
    ids tables_idx st =
  let
    val calls = by_kind kinds nodes ids;
    val (answers, tables_idx') =
      fold_map (fn (kind, ids') =>
          examine_final env markers tye nodes (batch ids') kind ids' #>> curry (op ~~) ids')
        calls tables_idx
      |>> flat;
    val decides =
      map_filter (fn (i, Decide t) => SOME (i, t) | _ => NONE) answers;
  in
    if not (null decides) then
      (apply decides tables_idx' st
        handle CLASH (6, msg) => clash 6 msg
          | CLASH _ => clash 7 (conflict_text ctxt markers tye nodes decides))
    else
      (if reporting then
        let
          val reader = Unsynchronized.ref tables_idx';
          fun item i =
            (node_view markers counts tye nodes reader i,
             map (apsnd (norm_typ tye)) (#binders (#1 (the (Nodetab.lookup nodes i)))));
        in calls |> List.app (fn ((_, kind), ids') => #report kind ctxt (map item ids')) end
       else ();
       clash 7 (undecided_text ctxt markers tye nodes ids))
  end;


(* the inference that handles nodes (11.3): the walk of plain type inference; a node is examined
   when its arguments are walked, and again when it is marked or a parameter it waits on is bound;
   final rounds follow the walk *)

(*reporting: the kinds' report gives the text of an error (else the inference fails with CLASH
  only: the attempt of 7.1); tables0: the tables of the preparation.  Result: the substitution, the
  batch written out, the decided terms by number, the reports of decided (11.6)*)
fun infer_nodes
    (env as {ctxt, kinds, counts = {node_looks, final_rounds = rounds, ...}, ...}: env)
    reporting tables0 (ts, idx) =
  let
    val tye_idx = Unsynchronized.ref (Vartab.empty, idx);
    val tables = Unsynchronized.ref (tables0: tables);
    val nodes = Unsynchronized.ref (Nodetab.empty: nodes);
    val var_heads = Unsynchronized.ref (Vartab.empty: var_heads);
    (*the waiting index: a parameter, the undecided nodes that wait on it*)
    val waiting = Unsynchronized.ref (Vartab.empty: Nodetab.set Vartab.table);
    (*the nodes to look at: entered, marked, or a parameter they wait on bound*)
    val due = Unsynchronized.ref Nodetab.empty;
    (*a decided application is being walked; meanwhile nothing is looked at: its nodes have their
      arguments only after the walk*)
    val deciding = Unsynchronized.ref false;
    (*a trial of fits: a conflict raises CLASH, nothing is reported or audited*)
    val trying = Unsynchronized.ref false;
    val _ = audit_start ctxt (if reporting then "stage 0" else "attempt") (fn () => ! nodes);
    fun tye () = #1 (! tye_idx);
    fun fresh S () =
      let val (tye, idx) = ! tye_idx
      in tye_idx := (tye, idx + 1); (Type_Infer.mk_param idx S, ()) end;
    fun look i = Unsynchronized.change due (Nodetab.insert_set i);
    (*f on the tables and the index of the parameters*)
    fun on_tables f =
      let
        val (tye, idx) = ! tye_idx;
        val (x, (tables', idx')) = f (! tables, idx);
      in tables := tables'; tye_idx := (tye, idx'); x end;
    fun head v = is_some (node_of ctxt kinds v);
    (*conflict: the action at a failure, given its text and the substitution reached; a parameter
      that the unification binds occurs in T or U as they read before it*)
    fun unify_by conflict (T, U) =
      let
        val candidates =
          if Vartab.is_empty (! waiting) then []
          else Term.add_tvarsT (norm_typ (tye ()) (T --> U)) [];
      in
        Unsynchronized.change tye_idx (Type_Infer_Context.unify ctxt (K true) (T, U))
          handle Type_Infer_Context.NO_UNIFIER (msg, tye) => conflict msg tye;
        candidates |> List.app (fn (xi, _) =>
          (case Vartab.lookup (! waiting) xi of
            SOME ids =>
              if Vartab.defined (tye ()) xi then
                (Unsynchronized.change waiting (Vartab.delete xi);
                 Nodetab.fold (fn (i, ()) => fn () => look i) ids ())
              else ()
          | NONE => ()))
      end;
    val unify = unify_by (fn msg => fn _ => clash 0 msg);
    fun node_at i = the (Nodetab.lookup (! nodes) i);
    fun user_text' bs = user_text (! nodes) no_markers bs;
    (*at stage 0 a conflict is reported at the place that place gives, as plain type inference
      reports it*)
    fun unify_at place =
      unify_by (fn msg => fn tye =>
        if reporting andalso not (! trying) then
          let val (bs, (t, T), (u, U)) = place ()
          in Type_Infer_Context.err_appl ctxt msg tye bs t T u U end
        else clash 0 msg);
    (*t, of type T, applied to u, of type U, under the binders bs, with result V*)
    fun unify_appl bs (t, T) (u, U) V =
      unify_at (fn () => (bs, (user_text' bs t, T), (user_text' bs u, U))) (U --> V, T);
    (*u, of type U under the binders bs, and the type W it must have*)
    fun unify_constraint bs (eq as (_, U, W)) =
      unify_at (fn () => constraint_place (! nodes) no_markers bs eq) (U, W);
    fun set_status i status =
      Unsynchronized.change nodes (Nodetab.map_entry i (apsnd (K status)));

    (*Decide: t read, once for its schematic-variable head (node_reading); at the node, the types
      on its outermost abstractions those of the head's operands, and the decided application
      walked at the node's place (11.3, 11.4); then the other nodes of its schematic-variable
      head, and the nodes found in it whose head has a decision, are decided*)
    fun decide i t =
      (case node_at i of
        (entry as {spine, argTs, doms, result, binders, ...}, Open _) =>
          let
            val decision = head_decision (! var_heads) entry;
            val _ = if ! trying then () else audit_tried ctxt (i, t);
            val (t', eqs, _, _) = on_tables (node_reading ctxt head decision t);
            val _ = List.app (unify_constraint binders) (eqs @ slot_equations i doms t t');
            val (number, numbered) = numbering i;
            val _ = deciding := true;
            val (app, U) =
              walk number true binders [i]
                (Term.betapplys (t', map_index (arg_placeholder i) argTs));
            val found = numbered ();
            val _ = Unsynchronized.change nodes (reparent_arguments i app);
            val _ = set_status i (Done (t, app, false));
            val _ = deciding := false;
            val _ = unify_constraint binders (spine, U, result);
            val (marked, nodes') = mark_parents (count node_looks) i (! nodes);
            val _ = nodes := nodes';
            val _ = List.app look marked;
            val (others, var_heads') = head_decided i (t, t') (! var_heads) (! nodes);
            val _ = var_heads := var_heads';
          in
            List.app (fn j => decide j t) others;
            found |> List.app (fn j =>
              Option.app (decide j o #1) (head_decision (! var_heads) (#1 (node_at j))))
          end
      | _ => ())
    and refine i U =
      let
        val _ = audit_refined ctxt (i, U);
        val U' =
          on_tables (fn st =>
            let val (U', (_, _, st')) = read_decided_typ U ([], [], st) in (U', st') end);
      in unify (U', #headT (#1 (the (Nodetab.lookup (! nodes) i)))) end

    (*fits of an examination of node i (11.3): its decision t tried on the state, which is then
      restored; examine runs only while deciding is false*)
    and fits i t =
      let
        val saved = (! tye_idx, ! tables, ! nodes, ! var_heads, ! waiting, ! due);
        fun restore () =
          let val (tye_idx', tables', nodes', var_heads', waiting', due') = saved in
            tye_idx := tye_idx'; tables := tables'; nodes := nodes'; var_heads := var_heads';
            waiting := waiting'; due := due'; deciding := false; trying := false
          end;
        val result = (trying := true; (decide i t; true) handle CLASH _ => false);
      in restore (); result end

    (*a node whose schematic-variable head has a decision (a node of the batch walked after it)
      takes that decision without an examination (draft 4.3); a node left undecided waits on the
      parameters of its stamp; before its Refine is applied, so that a Refine that changes the type
      has it looked at again*)
    and examine i =
      (case head_decision (! var_heads) (#1 (node_at i)) of
        SOME (t, _) => decide i t
      | NONE =>
          let
            val (decision, reads) =
              on_tables (examine_node env no_markers (tye ()) (! nodes) (fits i) i);
            val T = norm_typ (tye ()) (#headT (#1 (node_at i)));
            fun wait () =
              Unsynchronized.change waiting
                (fold (fn (xi, _) =>
                    if Type_Infer.is_param xi
                    then Vartab.map_default (xi, Nodetab.empty) (Nodetab.insert_set i) else I)
                  (fold Term.add_tvarsT (T :: map #2 reads) []));
          in
            set_status i (Open (SOME (T, reads), false));
            (case decision of
              Decide t => decide i t
            | Refine U => (wait (); refine i U)
            | Wait => wait ())
          end)

    (*the nodes looked at, least number first; each is examined when it is due again (11.4)*)
    and settle () =
      if ! deciding then ()
      else
        (case Nodetab.min (! due) of
          NONE => ()
        | SOME (i, ()) =>
            (Unsynchronized.change due (Nodetab.delete i);
             count node_looks 1;
             if due_again (! tables) (tye ()) (node_at i) then examine i else ();
             settle ()))

    (*parents: the nearest nodes whose arguments hold t*)
    and walk number detect bs parents t =
      (case if detect then node_of ctxt kinds t else NONE of
        SOME (kind, h, args) => walk_node number bs parents kind h args
      | NONE =>
          (case t of
            Const (_, T) => (t, T)
          | Free (_, T) => (t, T)
          | Var (_, T) => (t, T)
          | Bound i =>
              (t, #2 (nth bs i) handle General.Subscript =>
                error ("Loose bound variable: B." ^ string_of_int i))
          | Abs (x, T, b) =>
              let val (b', U) = walk number detect ((x, T) :: bs) parents b
              in (Abs (x, T, b'), T --> U) end
          | f $ u =>
              let
                val (f', T) = walk number detect bs parents f;
                val (u', U) = walk number detect bs parents u;
                val (V, ()) = fresh [] ();
              in unify_appl bs (f', T) (u', U) V; settle (); (f' $ u', V) end))
    and walk_node number bs parents kind h args =
      let
        val i = number ();
        val (h', T) = walk number false bs parents h;
        fun arg a (args', argTs, F) =
          let
            val (a', A) = walk number true bs [i] a;
            val (V, ()) = fresh [] ();
          in
            unify_appl bs (Term.list_comb (h', rev args'), F) (a', A) V;
            settle ();
            (a' :: args', A :: argTs, V)
          end;
        val (args', argTs, R) = fold arg args ([], [], T);
        val entry =
          {kind = kind, head = strip_head h, spine = Term.list_comb (h', rev args'),
           args = rev args', argTs = rev argTs, headT = T, doms = rev argTs, result = R,
           binders = bs, parents = parents, coerce = false};  (*stage 0 inserts no coercion*)
      in
        Unsynchronized.change nodes (Nodetab.update (i, (entry, Open (NONE, false))));
        Unsynchronized.change var_heads (add_var_head i (strip_head h));
        look i;
        settle ();
        (node_ref i R, R)
      end;
    val (number, _) = numbering [];
    val ts' = map (#1 o walk number true [] []) ts;

    (*on the current substitution: plain type inference has no choice step*)
    fun final_rounds () =
      (count node_looks (Nodetab.size (! nodes));
       (case open_nodes (! nodes) of
         [] => ()
       | ids =>
          (count rounds 1;
           final_round_by env no_markers reporting (tye ()) (! nodes)
             (fn ids' => fn () => kind_batch ctxt (tye ()) (! nodes) no_markers ts' ids')
             (fn decides => fn tables_idx => fn () =>
               (on_tables (K ((), tables_idx)); List.app (uncurry decide) decides))
             ids (! tables, #2 (! tye_idx)) ();
           settle ();
           final_rounds ())));
    val _ = final_rounds ();
  in
    (tye (), write_batch (! nodes) no_markers (K false) (fn _ => raise Fail "infer_nodes") ts',
     decisions (! nodes),
     decided_reports env no_markers (tye ()) (! nodes) (! tables, #2 (! tye_idx)))
  end;


(** E(C) **)

(*the numbered walk of E(C) over ts (draft 4.5): each node, nodes found in decided terms included
  and numbered as the inferences number them, its arguments first; for a decided node, f is given
  its number, kind, head, arguments as walked, binders and decided term, and the walk of the terms
  found in that decided term.  NONE when a node has no decision*)
fun fold_map_decided ctxt decided f ts acc =
  let
    val kinds = active_kinds ctxt;
    exception UNDECIDED;
    fun walk number bs t acc =
      (case node_of ctxt kinds t of
        SOME (kind, h, args) =>
          let
            val i = number ();
            val (args', acc') = fold_map (walk number bs) args acc;
            val u = (case AList.lookup (op =) decided i of SOME u => u | NONE => raise UNDECIDED);
          in
            f {number = i, kind = kind, head = h, args = args', binders = bs, decided = u,
              walk = walk (#1 (numbering i)) bs} acc'
          end
      | NONE =>
          (case t of
            g $ u =>
              let
                val (g', acc') = walk number bs g acc;
                val (u', acc'') = walk number bs u acc';
              in (g' $ u', acc'') end
          | Abs (x, T, b) =>
              let val (b', acc') = walk number ((x, T) :: bs) b acc
              in (Abs (x, T, b'), acc') end
          | _ => (t, acc)));
  in SOME (fold_map (walk (#1 (numbering [])) []) ts acc) handle UNDECIDED => NONE end;

(*E(C) as a term for ordinary type inference (check 3 of the audit, draft 4.5): each decided node
  unreduced as (\<lambda>y1 \<dots> yn. t y1 \<dots> yn) a1 \<dots> an, which contract_explicit contracts.  t
  is the decided term as its kind wrote it, each of its type variables that is no parameter, and
  each dummy type in it, a written parameter of its reading (rule 2's new instances): one reading
  for a schematic-variable head, its nodes sharing these by name (11.2), else one at each node;
  the slots are the types t writes on its outermost abstractions.  Where t leaves an argument
  unused, and always at a node found in a decided term (the instance of its head belongs to that
  term's reading), the abstraction stands under the type of the node's head (a new instance of its
  declared type, the types written on it or in it) and a new instance of each answer Refine the
  node got (11.1 (d)).  NONE when a node has no decision*)
fun explicit ctxt decided refined ts =
  let
    fun rename tag =
      Term.map_atyps (fn T as TVar (xi as (a, j), S) =>
          if Type_Infer.is_param xi then T else TVar (("?" ^ a ^ "_ec" ^ tag, j), S)
        | T => T);
    (*u with the written parameters of its reading tagged by tag; its dummy types numbered in the
      order of a walk, the same for every node of a head*)
    fun reading tag u =
      let
        val next = Unsynchronized.ref 0;
        fun dummy S = (next := ! next + 1; TVar (("?'_ec" ^ tag, ! next - 1), S));
        fun typ (Type ("dummy", [])) = dummy []
          | typ (Type (a, Ts)) = Type (a, map typ Ts)
          | typ (TFree ("'_dummy_", S)) = dummy S
          | typ T = rename tag T;
        fun term (Const ("_type_constraint_", T) $ t) =
              let val A = typ (domain_type T) in Const ("_type_constraint_", A --> A) $ term t end
          | term (Const (c, T)) = Const (c, typ T)
          | term (Free (x, T)) = Free (x, typ T)
          | term (Var (xi, T)) = Var (xi, typ T)
          | term (Abs (x, T, b)) = Abs (x, typ T, term b)
          | term (t $ u) = term t $ term u
          | term t = t;
      in term u end;
    fun head_types tag h =
      (case dest_constraint h of
        SOME (A, h') => A :: head_types tag h'
      | NONE =>
          (case h of
            Const (c, T) =>
              T ::
                the_list (Option.map (rename (tag ^ "_h")) (Type_Infer_Context.const_type ctxt c))
          | Var (_, T) => [T]
          | _ => []));
    fun slots n (Abs (_, T, b)) = if n > 0 then T :: slots (n - 1) b else []
      | slots n _ = replicate n dummyT;
    fun node {number = i, head = h, args, decided = u, walk, ...} () =
      let
        val tag = spell_numbers i;
        val u' =
          reading (case strip_head h of Var (xi, _) => Term.string_of_vname xi | _ => tag) u;
        val phs = map_index (fn (k, _) => arg_placeholder i (k, dummyT)) args;
        val (body, ()) = walk (Term.betapplys (u', phs)) ();
        fun abs (ph, S) b = Abs ("_ec_y", S, Term.abstract_over (ph, b));
        val ec = fold_rev abs (phs ~~ slots (length phs) u') body;
        val Ts =
          if length i = 1 andalso forall (fn ph => Term.exists_subterm (equal ph) body) phs
          then []
          else
            head_types tag h @
              map_index (fn (k, U) => rename (tag ^ "_r" ^ string_of_int k) U)
                (rev (map #2 (filter (equal i o #1) refined)));
      in (Term.list_comb (fold Type.constraint Ts ec, args), ()) end;
  in Option.map #1 (fold_map_decided ctxt decided node ts ()) end;

(*the redexes of explicit contracted, and no other*)
fun contract_explicit t =
  (case Term.strip_comb t of
    (f as Abs ("_ec_y", _, _), args as _ :: _) =>
      contract_explicit (Term.betapplys (f, map contract_explicit args))
  | (Abs (x, T, b), args) =>
      Term.list_comb (Abs (x, T, contract_explicit b), map contract_explicit args)
  | (h, args) => Term.list_comb (h, map contract_explicit args));


(** the checks **)

(*11.3, the standard check at stage 0, with the reports of decided (11.6): without an active kind
  or a node in the batch, plain type inference*)
fun infer_types_reports ctxt ts =
  let val kinds = active_kinds ctxt in
    if not (exists (has_node ctxt kinds) ts) then (Type_Infer_Context.infer_types ctxt ts, NONE)
    else
      let
        val ((idx, ts1), tables) = Type_Infer_Context.prepare_tables ctxt ts;
        val env =
          {ctxt = ctxt, kinds = kinds, memo = Unsynchronized.ref [], counts = new_counts ()};
        val (tye, ts2, _, reports) =
          infer_nodes env true tables (ts1, idx)
            handle CLASH (_, msg) => error ("Type unification failed: " ^ msg ());
      in (#2 (Type_Infer.finish ctxt tye ([], ts2)), reports) end
  end;

fun infer_types ctxt = #1 o infer_types_reports ctxt;

end;
