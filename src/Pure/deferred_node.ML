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
    examine: Proof.context -> {rigid: indexname -> bool} -> node -> decision,
    examine_final: Proof.context -> {rigid: indexname -> bool, batch: unit -> term list} ->
      node list -> decision list,
    report: Proof.context -> node list -> unit,
    decided: Proof.context -> (node * term) list -> Position.report_text list}
  val add_node_kind: string -> node_kind -> Context.generic -> Context.generic
  val active_kinds: Proof.context -> (string * node_kind) list
  val set_permission: (Proof.context -> bool -> term -> bool) -> Context.generic -> Context.generic
  val infer_types: Proof.context -> term list -> term list
  val infer_types_reports: Proof.context -> term list ->
    term list * (unit -> Position.report_text list) option
  val explicit: Proof.context -> (int list * term) list -> term list -> term list option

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
    doms: typ list, result: typ, binders: (string * typ) list, parent: int list option,
    coerce: bool}
  type stamp = typ * (typ * typ) list
  datatype node_status = Open of stamp option * bool | Done of term * term
  type nodes = (node_entry * node_status) Nodetab.table
  val map_node_entry: (term * term list -> term * term list) ->
    (int list option -> int list option) -> node_entry -> node_entry
  val open_parent: (int -> unit) -> int list -> nodes -> int list option * nodes
  val mark_parent: (int -> unit) -> int list -> nodes -> int list option * nodes
  val open_nodes: nodes -> int list list
  val decisions: nodes -> (int list * term) list
  type tables = {params: typ Vartab.table, vars: typ Vartab.table}
  type var_heads = (int list list * term option) Vartab.table
  val due_again: tables -> typ Vartab.table -> node_entry * node_status -> bool
  type audit =
   {inference: string Unsynchronized.ref,
    nodes: (unit -> nodes) Unsynchronized.ref,
    tried: (int list * term) list Unsynchronized.ref}
  val put_audit: audit option -> Proof.context -> Proof.context
  val audit_start: Proof.context -> string -> (unit -> nodes) -> unit
  val audit_tried: Proof.context -> int list * term -> unit
  val audit_nodes: Proof.context -> nodes -> unit
  val dest_constraint: term -> (typ * term) option
  val dest_spine: term -> term * term list
  val strip_head: term -> term
  val node_of: Proof.context -> (string * node_kind) list -> term ->
    (string * term * term list) option
  val has_node: Proof.context -> (string * node_kind) list -> term -> bool
  val node_ref: int list -> typ -> term
  val arg_placeholder: int list -> int * typ -> term
  val numbering: int list -> (unit -> int list) * (unit -> int list list)
  val read_decided_typ: typ -> (indexname * typ) list * typ list * (tables * int) ->
    typ * ((indexname * typ) list * typ list * (tables * int))
  val read_decided: Proof.context -> (term -> bool) -> int -> term -> tables * int ->
    (term * (typ * typ) list * typ list * typ list) * (tables * int)
  val add_var_head: int list -> term -> var_heads -> var_heads
  val head_decision: var_heads -> node_entry -> term option
  val head_decided: int list -> term -> var_heads -> nodes -> int list list * var_heads
  val place_arguments: int list -> int list list -> nodes -> nodes
  type markers = term -> (term * (term -> term)) option
  val write_batch_by: bool -> nodes -> markers -> (int list -> bool) ->
    (int list -> term -> term list -> term) -> term list -> term list
  val write_batch: nodes -> markers -> (int list -> bool) ->
    (int list -> term -> term list -> term) -> term list -> term list
  val user_text: nodes -> markers -> int list option -> (string * typ) list -> term -> term
  val decided_place: nodes -> markers -> int list -> typ ->
    (string * typ) list * (term * typ) * (term * typ)
  val norm_term: typ Vartab.table -> term -> term
  val examine_node: env -> markers -> typ Vartab.table -> nodes -> int list -> tables * int ->
    (decision * (typ * typ) list) * (tables * int)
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
  val update_coerce_arg: Proof.context -> bool -> term -> bool
  val last_check_text: Proof.context -> markers -> typ Vartab.table -> nodes -> int list * term ->
    unit -> string
  val permission_text: Proof.context -> markers -> typ Vartab.table -> nodes -> int list -> term ->
    int -> unit -> string
  val check_permission: (int -> unit -> string) -> int list -> bool -> bool -> string -> unit
  val decided_reports: env -> markers -> typ Vartab.table -> nodes -> tables * int ->
    (unit -> Position.report_text list) option
  val infer_nodes: env -> bool -> tables -> term list * int ->
    typ Vartab.table * term list * (int list * term) list *
      (unit -> Position.report_text list) option
  val write_out: Proof.context -> (int list -> term option) ->
    (int list -> int -> term -> int -> 'a -> term * 'a) -> term list -> 'a ->
    term list * int list list * 'a
  val placeholders: int list -> int -> term list
end;

structure Deferred_Node: DEFERRED_NODE =
struct

(** the registry of node kinds (11.2) **)

datatype decision =
  Decide of term
| Refine of typ
| Wait;

type node = {head: term, typ: typ, args: unit -> term list, inst: typ -> typ};

type node_kind =
 {active: Proof.context -> bool,
  recognize: Proof.context -> term -> bool,
  examine: Proof.context -> {rigid: indexname -> bool} -> node -> decision,
  examine_final: Proof.context -> {rigid: indexname -> bool, batch: unit -> term list} ->
    node list -> decision list,
  report: Proof.context -> node list -> unit,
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
  parent: int list option,  (*the nearest node that contains it in its arguments*)
  coerce: bool};  (*coercions are permitted where it stands*)

fun map_node_entry f g
    ({kind, head, spine, args, argTs, headT, doms, result, binders, parent, coerce}: node_entry) =
  let val (spine', args') = f (spine, args) in
   {kind = kind, head = head, spine = spine', args = args', argTs = argTs, headT = headT,
    doms = doms, result = result, binders = binders, parent = g parent, coerce = coerce}
  end;

(*what an examination read (11.4): the node's type, and each type asked through inst with its
  answer*)
type stamp = typ * (typ * typ) list;

(*Open (the stamp of its last examination, marked); Done (the term the kind decided, the application
  generated for it: its arguments are placeholders, see arg_placeholder)*)
datatype node_status = Open of stamp option * bool | Done of term * term;

(*by number*)
type nodes = (node_entry * node_status) Nodetab.table;

(*the nearest undecided node that contains node i in its arguments, past decided ones (11.4).  The
  path is compressed: node i and the decided nodes passed point to the last decided node passed, so
  that only the direct children of an undecided node point to it.  looked: given the number of nodes
  looked at*)
fun open_parent looked i (nodes: nodes) =
  let
    fun up passed (p as SOME j) =
          (case Nodetab.lookup nodes j of
            SOME ({parent, ...}, Done _) => up (j :: passed) parent
          | _ => (p, passed))  (*NONE: the arguments of j are still being walked (11.3)*)
      | up passed NONE = (NONE, passed);
    val (p, passed) = up [i] (#parent (#1 (the (Nodetab.lookup nodes i))));
    val _ = looked (length passed);
    val point = apfst (map_node_entry I (K (SOME (hd passed))));
  in (p, fold (fn k => Nodetab.map_entry k point) (tl passed) nodes) end;

(*the node that the decision of node i marks, if any, and the nodes with it marked*)
fun mark_parent looked i nodes =
  (case open_parent looked i nodes of
    (SOME j, nodes') =>
      (case Nodetab.lookup nodes' j of
        SOME (entry, Open (stamp, _)) =>
          (SOME j, Nodetab.update (j, (entry, Open (stamp, true))) nodes')
      | _ => (NONE, nodes'))
  | (NONE, nodes') => (NONE, nodes'));

(*the undecided nodes, by number*)
fun open_nodes (nodes: nodes) = Nodetab.fold_rev (fn (i, (_, Open _)) => cons i | _ => I) nodes [];

(*the terms the decided nodes were decided to, by number*)
fun decisions (nodes: nodes) =
  Nodetab.fold_rev (fn (i, (_, Done (t, _))) => cons (i, t) | _ => I) nodes [];

(*the tables of the preparation (draft 4.7): a written parameter, the parameter that stands for it;
  a free or schematic variable, its parameter*)
type tables = {params: typ Vartab.table, vars: typ Vartab.table};

(*a schematic variable that heads deferred nodes: its nodes, and its decision once it has one
  (11.4)*)
type var_heads = (int list list * term option) Vartab.table;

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
  node table, and the decisions it applied or began to apply (the latest first: one whose node is
  not decided failed); the solver adds its own part (Coercion_Inference)*)
type audit =
 {inference: string Unsynchronized.ref,
  nodes: (unit -> nodes) Unsynchronized.ref,
  tried: (int list * term) list Unsynchronized.ref};

structure Audit_Data = Proof_Data(type T = audit option; fun init _ = NONE);

val put_audit = Audit_Data.put;

fun audited ctxt f = (case Audit_Data.get ctxt of SOME a => f a | NONE => ());

fun audit_start ctxt inference nodes =
  audited ctxt (fn {inference = name, nodes = nodes', tried} =>
    (name := inference; nodes' := nodes; tried := []));

fun audit_tried ctxt decision =
  audited ctxt (fn a => Unsynchronized.change (#tried a) (cons decision));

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

fun arg_prefix i = "_coercion_arg_" ^ spell_numbers i ^ "_";
fun arg_placeholder i (k, T) = Free (arg_prefix i ^ string_of_int k, T);
fun dest_placeholder i = dest_index (arg_prefix i);

(*the placeholders of the arguments of node i in t replaced by args, t standing m binders below
  the node*)
fun subst_args_below m i args =
  let
    val prefix = arg_prefix i;
    fun subst lev (u as Free (x, _)) =
          (case dest_index prefix x of
            SOME k => Term.incr_boundvars lev (nth args k)
          | NONE => u)
      | subst lev (Abs (x, T, b)) = Abs (x, T, subst (lev + 1) b)
      | subst lev (t $ u) = subst lev t $ subst lev u
      | subst _ u = u;
  in subst m end;

fun subst_args i args = subst_args_below 0 i args;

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

(*a term at depth d with its loose bound variables written as levels, or with levels written as
  indices: one map does both (11.2)*)
fun flip_levels d =
  let
    fun flip lev (Bound i) = if i >= lev then Bound (2 * lev + d - 1 - i) else Bound i
      | flip lev (Abs (x, T, b)) = Abs (x, T, flip (lev + 1) b)
      | flip lev (t $ u) = flip lev t $ flip lev u
      | flip _ t = t;
  in flip 0 end;

(*the decided term t of a node at depth d, read as text at the node's place (11.2; draft 4.2 rules 1
  to 4): its levels become indices; a written parameter is read through the table of the
  preparation, and entered there when it is not in it; another schematic type variable, and dummyT,
  become new parameters; a constant gets a new instance of its declared type, equated with the type
  written on it; a free or schematic variable is the batch's, and one the batch does not have is
  entered in the table, under the constraint of its declared type.  head: whether a schematic
  variable heads nodes (its parameter is no variable's).  Result: the term, the equations, the
  parameters of the batch it reads, the types of its new variables; the tables and the index*)
fun read_decided ctxt head d t (tables, idx) =
  let
    val state = Unsynchronized.ref (tables: tables, idx: int);
    val eqs = Unsynchronized.ref ([]: (typ * typ) list);
    val olds = Unsynchronized.ref ([]: typ list);
    val news = Unsynchronized.ref ([]: typ list);
    val schematic = Unsynchronized.ref ([]: (indexname * typ) list);
    fun new S =
      let val (tabs, i) = ! state in state := (tabs, i + 1); Type_Infer.mk_param i S end;
    fun equate (T, U) = Unsynchronized.change eqs (cons (T, U));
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
        val _ = if T = dummyT then () else equate (P, typ T);
        val _ = if entered andalso not (head v) then Unsynchronized.change news (cons P) else ();
      in
        (case (entered, Proof_Context.def_type ctxt xi) of
          (true, SOME D) =>
            let val (D', st') = read_written D (! state) in state := st'; Type.constraint D' v end
        | _ => v)
      end;
    fun term lev (Const ("_type_constraint_", T) $ u) =
          let val A = typ (domain_type T) in Const ("_type_constraint_", A --> A) $ term lev u end
      | term _ (Const (c, T)) =
          (case Type_Infer_Context.const_type ctxt c of
            SOME D =>
              let val D' = instance D
              in if T = dummyT then () else equate (D', typ T); Const (c, D') end
          | NONE => error ("Undeclared constant: " ^ quote c))
      | term _ (Free (x, T)) = variable (fn P => Free (x, P)) (x, ~1) T
      | term _ (Var (xi, T)) =
          (case Proof_Context.def_type ctxt xi of
            SOME (Type ("_polymorphic_", [U])) => Var (xi, instance U)
          | _ => variable (fn P => Var (xi, P)) xi T)
      | term lev (Bound i) = if i >= lev then Bound (2 * lev + d - 1 - i) else Bound i
      | term lev (Abs (x, T, b)) = Abs (x, typ T, term (lev + 1) b)
      | term lev (f $ u) = term lev f $ term lev u;
    val t' = term 0 t;
  in ((t', rev (! eqs), ! olds, rev (! news)), ! state) end;


(* the nodes of a decision *)

(*a new node whose head is a schematic variable joins the nodes of that head*)
fun add_var_head i (Var (xi, _)) = Vartab.map_default (xi, ([], NONE)) (apfst (fn is => is @ [i]))
  | add_var_head _ _ = I;

(*the decision of the schematic-variable head of a node, once it has one (11.4)*)
fun head_decision (var_heads: var_heads) ({head, ...}: node_entry) =
  (case head of
    Var (xi, _) => Option.mapPartial #2 (Vartab.lookup var_heads xi)
  | _ => NONE);

(*after the decision of node i on t: the other undecided nodes of its schematic-variable head, if
  this is the head's first decision, with the decision recorded*)
fun head_decided i t (var_heads: var_heads) (nodes: nodes) =
  (case #head (#1 (the (Nodetab.lookup nodes i))) of
    Var (xi, _) =>
      (case Vartab.lookup var_heads xi of
        SOME (is, NONE) =>
          (filter (fn j => j <> i andalso
              (case Nodetab.lookup nodes j of SOME (_, Open _) => true | _ => false)) is,
           Vartab.update (xi, (is, SOME t)) var_heads)
      | _ => ([], var_heads))
  | _ => ([], var_heads));

(*the nodes found in the decided term of node i (draft 4.2 rule 6): in the arguments of each, the
  placeholders of i's arguments are replaced by these arguments, raised over the binders of the term
  between, and the nodes in such an argument whose parent is i take the found node as theirs*)
fun place_arguments i found (nodes: nodes) =
  let
    val ({args, binders, ...}, _) = the (Nodetab.lookup nodes i);
    fun refs t =
      Term.fold_aterms (fn Free (x, _) => (case dest_node_ref x of SOME c => cons c | NONE => I)
        | _ => I) t [];
    fun place j nodes =
      let
        val ({args = args_j, binders = binders_j, ...}, _) = the (Nodetab.lookup nodes j);
        val ks =
          fold (Term.fold_aterms (fn Free (x, _) =>
              (case dest_placeholder i x of SOME k => insert (op =) k | NONE => I)
            | _ => I)) args_j [];
        val subst = subst_args_below (length binders_j - length binders) i args;
        fun reparent c = Nodetab.map_entry c (apfst (map_node_entry I (K (SOME j))));
      in
        if null ks then nodes
        else
          nodes
          |> Nodetab.map_entry j
            (apfst (map_node_entry (fn (spine, us) => (subst spine, map subst us)) I))
          |> fold reparent (maps (refs o nth args) ks)
      end;
  in fold place found nodes end;


(* writing the batch out *)

(*the markers of the solver's insertion points (7.3), as the solver writes them: for a marker
  around u, u and what the marker becomes on u written out; stage 0 has none*)
type markers = term -> (term * (term -> term)) option;

val no_markers: markers = K NONE;

(*the batch, its constraints kept or not; a marker is written by markers; a reference becomes its
  node: an undecided one, or a decided one i that kept holds for, with head h and arguments args as
  node i h args; any other decided one written out with its arguments in place (E(C))*)
fun write_batch_by constraints (nodes: nodes) (markers: markers) kept node =
  let
    fun write (Const ("_type_constraint_", T) $ t) =
          if constraints then Const ("_type_constraint_", T) $ write t else write t
      | write (t as f $ u) =
          (case markers t of
            SOME (v, mark) => mark (write v)
          | NONE => write f $ write u)
      | write (Abs (x, T, b)) = Abs (x, T, write b)
      | write (t as Free (x, _)) =
          (case dest_node_ref x of
            NONE => t
          | SOME i =>
              (case the (Nodetab.lookup nodes i) of
                ({args, spine, ...}, Done (_, app)) =>
                  if kept i then as_node i spine
                  else write (subst_args i args app)
              | ({spine, ...}, Open _) => as_node i spine))
      | write t = t
    and as_node i spine = uncurry (node i) (Term.strip_comb (write spine));
  in map write end;

val write_batch = write_batch_by false;

(*t under the binders bs as the user wrote it: a node as written; while node i is decided
  (deciding), the arguments of i as written for their placeholders in its decided application*)
fun user_text (nodes: nodes) markers deciding bs t =
  let
    fun write u =
      the_single (write_batch_by true nodes markers (K true) (K (curry Term.list_comb)) [u]);
  in
    (case deciding of
      NONE => write t
    | SOME i =>
        let val ({args, binders, ...}, _) = the (Nodetab.lookup nodes i)
        in subst_args_below (length bs - length binders) i (map write args) (write t) end)
  end;

(*where the decided application of node i, of type U, must have the node's type: the node as
  written under the constraint to that type (12)*)
fun decided_place (nodes: nodes) markers i U =
  let val ({spine, result, binders, ...}, _) = the (Nodetab.lookup nodes i) in
    (binders, (Const ("_type_constraint_", result --> result), result --> result),
      (user_text nodes markers NONE binders spine, U))
  end;


(* the texts of errors (12) *)

(*node i as written, its arguments, and the decided term t read at its place and applied to them,
  all quoted*)
fun node_text ctxt markers tye (nodes: nodes) i t =
  let
    val ({spine, args, binders, ...}, _) = the (Nodetab.lookup nodes i);
    val write = write_batch_by false nodes markers (K true) (K (curry Term.list_comb));
    val args' = write args;
    val reading =
      the_list (Option.map (fn t => Term.betapplys (flip_levels (length binders) t, args')) t);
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

(*draft 4.2 rule 5: the decision t of node i puts its argument k where the permission differs*)
fun permission_text ctxt markers tye nodes i t k () =
  let val {written, reading, args} = node_text ctxt markers tye nodes i (SOME t) in
    written ^ " cannot be read as " ^ the reading ^ ": only one of them allows coercions on " ^
      nth args k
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

(*the arguments of node i as in E(C): no coercion, no marker, an inner undecided node as a node,
  a bound variable of the surrounding text as its level; the types read are counted.  markers: they
  drop the solver's markers*)
fun node_args markers (counts: counts) tye (nodes: nodes) i =
  let val ({args, binders, ...}, _) = the (Nodetab.lookup nodes i) in
    map (flip_levels (length binders) o norm_term tye)
      (write_batch nodes markers (K false) (K (curry Term.list_comb))
        args)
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
  tables_idx: what inst reads through; the result has what it entered*)
fun examine_node ({ctxt, kinds, counts, ...}: env) markers tye (nodes: nodes) i tables_idx =
  let
    val reader = Unsynchronized.ref tables_idx;
    val reads = Unsynchronized.ref [];
    val _ = count (#examinations counts) 1;
    val decision =
      #examine (the (AList.lookup (op =) kinds (#kind (#1 (the (Nodetab.lookup nodes i))))))
        ctxt {rigid = rigid} (recording reads (node_view markers counts tye nodes reader i));
  in ((decision, rev (! reads)), ! reader) end;

(*batch () for a call of examine_final on the nodes ids (all undecided nodes of its kind in a final
  round, all its decided ones at the last check): they stay nodes; the head of any other undecided
  node becomes a free variable named after its number, new to the batch and the context.
  markers: they write the coercions of the solver's state*)
fun kind_batch ctxt tye (nodes: nodes) markers ts ids =
  let
    val asked = Nodetab.defined (fold Nodetab.insert_set ids Nodetab.empty);
    val used = fold Term.declare_free_names ts (Variable.names_of ctxt);
    fun node i h args =
      if asked i then Term.list_comb (h, args)
      else
        Term.list_comb
          (Free (#1 (Name.variant ("node" ^ spell_numbers i) used), fastype_of h), args);
  in #2 (Type_Infer.finish ctxt tye ([], write_batch nodes markers asked node ts)) end;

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
  decided (reporting: the kinds' report gives the text of the error)*)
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
        let val reader = Unsynchronized.ref tables_idx' in
          calls |> List.app (fn ((_, kind), ids') =>
            #report kind ctxt (map (node_view markers counts tye nodes reader) ids'))
        end
       else ();
       clash 7 (undecided_text ctxt markers tye nodes ids))
  end;


(* coercion permissions (7.3) *)

(*the permission at the operand of the operator t, where the permission is old: what the
  coercion_args entry of t's head gives for this operand.  HOL fills this slot with a lookup into
  the table of Subtyping; without it the permission stays as it is*)
structure Permission = Generic_Data
(
  type T = (Proof.context -> bool -> term -> bool) option;
  val empty = NONE;
  fun merge (permission, permission') = if is_some permission then permission else permission';
);

fun set_permission f = Permission.put (SOME f);

fun update_coerce_arg ctxt =
  (case Permission.get (Context.Proof ctxt) of
    SOME f => f ctxt
  | NONE => K);

(*draft 4.2 rule 5, wherever a decision of node i is applied (stage 0, the attempt of 7.1, the
  solver): the free variable x, reached where the permission is c, is an argument of node i, whose
  permission is coerce; text k: the error for argument k*)
fun check_permission text i coerce c x =
  if c <> coerce then
    (case dest_placeholder i x of
      SOME k => clash 7 (text k)
    | NONE => ())
  else ();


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
    val coerce_arg = update_coerce_arg ctxt;
    val tye_idx = Unsynchronized.ref (Vartab.empty, idx);
    val tables = Unsynchronized.ref (tables0: tables);
    val nodes = Unsynchronized.ref (Nodetab.empty: nodes);
    val var_heads = Unsynchronized.ref (Vartab.empty: var_heads);
    (*the waiting index: a parameter, the undecided nodes that wait on it*)
    val waiting = Unsynchronized.ref (Vartab.empty: Nodetab.set Vartab.table);
    (*the nodes to look at: entered, marked, or a parameter they wait on bound*)
    val due = Unsynchronized.ref Nodetab.empty;
    (*the node whose decided application is walked; meanwhile nothing is looked at: its nodes have
      their arguments only after the walk*)
    val deciding = Unsynchronized.ref (NONE: int list option);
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
    fun user_text' bs = user_text (! nodes) no_markers (! deciding) bs;
    (*at stage 0 a conflict is reported at the place that place gives, as plain type inference
      reports it*)
    fun unify_at place =
      unify_by (fn msg => fn tye =>
        if reporting then
          let val (bs, (t, T), (u, U)) = place ()
          in Type_Infer_Context.err_appl ctxt msg tye bs t T u U end
        else clash 0 msg);
    (*t, of type T, applied to u, of type U, under the binders bs, with result V*)
    fun unify_appl bs (t, T) (u, U) V =
      unify_at (fn () => (bs, (user_text' bs t, T), (user_text' bs u, U))) (U --> V, T);
    (*the type U of the decided application of node i and the node's type*)
    fun unify_result i U =
      unify_at (fn () => decided_place (! nodes) no_markers i U) (U, #result (#1 (node_at i)));
    fun set_status i status =
      Unsynchronized.change nodes (Nodetab.map_entry i (apsnd (K status)));

    (*Decide: t read at the node's place, and the decided application walked (11.3, 11.4); then
      the other nodes of its schematic-variable head, and the nodes found in it whose head has a
      decision, are decided*)
    fun decide i t =
      (case node_at i of
        ({argTs, result, binders, coerce, ...}, Open _) =>
          let
            val _ = audit_tried ctxt (i, t);
            val (t', eqs, _, _) = on_tables (read_decided ctxt head (length binders) t);
            val _ = List.app unify eqs;
            val (number, numbered) = numbering i;
            val _ = deciding := SOME i;
            val (app, U) =
              walk number
                (check_permission (permission_text ctxt no_markers (tye ()) (! nodes) i t) i coerce)
                true coerce binders (SOME i)
                (Term.betapplys (t', map_index (arg_placeholder i) argTs));
            val found = numbered ();
            val _ = Unsynchronized.change nodes (place_arguments i found);
            val _ = set_status i (Done (t, app));
            val _ = deciding := NONE;
            val _ = unify_result i U;
            val (marked, nodes') = mark_parent (count node_looks) i (! nodes);
            val _ = nodes := nodes';
            val _ = Option.app look marked;
            val (others, var_heads') = head_decided i t (! var_heads) (! nodes);
            val _ = var_heads := var_heads';
          in
            List.app (fn j => decide j t) others;
            found |> List.app (fn j =>
              Option.app (decide j) (head_decision (! var_heads) (#1 (node_at j))))
          end
      | _ => ())
    and refine i U =
      let
        val U' =
          on_tables (fn st =>
            let val (U', (_, _, st')) = read_decided_typ U ([], [], st) in (U', st') end);
      in unify (U', #headT (#1 (the (Nodetab.lookup (! nodes) i)))) end

    (*a node left undecided waits on the parameters of its stamp; before its Refine is applied, so
      that a Refine that changes the type has it looked at again*)
    and examine i =
      let
        val (decision, reads) = on_tables (examine_node env no_markers (tye ()) (! nodes) i);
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
      end

    (*the nodes looked at, least number first; each is examined when it is due again (11.4)*)
    and settle () =
      if is_some (! deciding) then ()
      else
        (case Nodetab.min (! due) of
          NONE => ()
        | SOME (i, ()) =>
            (Unsynchronized.change due (Nodetab.delete i);
             count node_looks 1;
             if due_again (! tables) (tye ()) (node_at i) then examine i else ();
             settle ()))

    (*coerce: the permission of 7.3 where t stands, as the generation computes it; at_free c x: a
      free variable x is reached where the permission is c*)
    and walk number at_free detect coerce bs parent t =
      (case if detect then node_of ctxt kinds t else NONE of
        SOME (kind, h, args) => walk_node number at_free coerce bs parent kind h args
      | NONE =>
          (case t of
            Const (_, T) => (t, T)
          | Free (x, T) => (at_free coerce x; (t, T))
          | Var (_, T) => (t, T)
          | Bound i =>
              (t, #2 (nth bs i) handle General.Subscript =>
                error ("Loose bound variable: B." ^ string_of_int i))
          | Abs (x, T, b) =>
              let val (b', U) = walk number at_free detect coerce ((x, T) :: bs) parent b
              in (Abs (x, T, b'), T --> U) end
          | f $ u =>
              let
                val (f', T) = walk number at_free detect coerce bs parent f;
                val (u', U) =
                  walk number at_free detect (coerce_arg coerce f) bs parent u;
                val (V, ()) = fresh [] ();
              in unify_appl bs (f', T) (u', U) V; settle (); (f' $ u', V) end))
    (*inside the arguments of a node its own permission holds (11.4)*)
    and walk_node number at_free coerce bs parent kind h args =
      let
        val i = number ();
        val (h', T) = walk number at_free false coerce bs parent h;
        fun arg a (args', argTs, F) =
          let
            val (a', A) = walk number at_free true coerce bs (SOME i) a;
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
           binders = bs, parent = parent, coerce = coerce};
      in
        Unsynchronized.change nodes (Nodetab.update (i, (entry, Open (NONE, false))));
        Unsynchronized.change var_heads (add_var_head i (strip_head h));
        look i;
        settle ();
        (node_ref i R, R)
      end;
    val (number, _) = numbering [];
    val ts' = map (#1 o walk number (K (K ())) true true [] NONE) ts;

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

(*the batch ts with every node that has a decision written out (E(C)), nodes found in decided terms
  included, numbered as the inferences number them; write i d t n acc: the decided term t of node i
  at depth d applied to placeholders for its n arguments.  Result: the batch, the nodes without a
  decision, acc*)
fun write_out ctxt decided write ts acc =
  let
    val kinds = active_kinds ctxt;
    fun walk number d t (undecided, acc) =
      (case node_of ctxt kinds t of
        SOME (_, h, args) =>
          let
            val i = number ();
            val (args', (undecided', acc')) = fold_map (walk number d) args (undecided, acc);
          in
            (case decided i of
              NONE => (Term.list_comb (h, args'), (i :: undecided', acc'))
            | SOME u =>
                let
                  val (app, acc'') = write i d u (length args) acc';
                  val (app', state) = walk (#1 (numbering i)) d app (undecided', acc'');
                in (subst_args i args' app', state) end)
          end
      | NONE =>
          (case t of
            f $ u =>
              let
                val (f', state) = walk number d f (undecided, acc);
                val (u', state') = walk number d u state;
              in (f' $ u', state') end
          | Abs (x, T, b) =>
              let val (b', state) = walk number (d + 1) b (undecided, acc)
              in (Abs (x, T, b'), state) end
          | _ => (t, (undecided, acc))));
    val (ts', (undecided, acc')) = fold_map (walk (#1 (numbering [])) 0) ts ([], acc);
  in (ts', rev undecided, acc') end;

fun placeholders i n = map (fn k => arg_placeholder i (k, dummyT)) (0 upto n - 1);

(*E(C) as a term for ordinary type inference (check 3): each decided term as its kind wrote it, its
  levels as indices, and each of its type variables that is no parameter a written parameter of its
  own at this node (rule 2's new instance); NONE when a node has no decision*)
fun explicit ctxt decided ts =
  let
    fun rename i =
      Term.map_types (Term.map_atyps (fn T as TVar (xi as (a, j), S) =>
          if Type_Infer.is_param xi then T else TVar (("?" ^ a ^ "_ec" ^ spell_numbers i, j), S)
        | T => T));
    fun write i d u n () = (Term.betapplys (rename i (flip_levels d u), placeholders i n), ());
    val (ts', undecided, ()) = write_out ctxt (AList.lookup (op =) decided) write ts ();
  in if null undecided then SOME ts' else NONE end;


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
