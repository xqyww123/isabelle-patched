(*  Title:      Pure/raw_simplifier.ML
    Author:     Tobias Nipkow and Stefan Berghofer, TU Muenchen

Higher-order Simplification.
*)

signature BASIC_RAW_SIMPLIFIER =
sig
  type cong_name = bool * string
  type rrule
  type proc = Proof.context -> cterm -> thm option
  type simproc
  type solver
  type simpset
  val simpset_of: Proof.context -> simpset
  val put_simpset: simpset -> Proof.context -> Proof.context

  val rewrite_rule: Proof.context -> thm list -> thm -> thm
  val rewrite_goals_rule: Proof.context -> thm list -> thm -> thm
  val rewrite_goals_tac: Proof.context -> thm list -> tactic
  val rewrite_goal_tac: Proof.context -> thm list -> int -> tactic
end;

signature RAW_SIMPLIFIER =
sig
  include BASIC_RAW_SIMPLIFIER
  val empty_ss: simpset
  val merge_ss: simpset * simpset -> simpset
  val dest_ss: simpset ->
   {simps: (Thm_Name.T * thm) list,
    simprocs: (string * term list) list,
    congprocs: (string * {lhss: term list, proc: proc Morphism.entity}) list,
    congs: (cong_name * thm) list,
    weak_congs: cong_name list,
    loopers: string list,
    unsafe_solvers: string list,
    safe_solvers: string list,
    mksimps_handlers:
      (string * {patterns: term list, priority: int, kept_by_clear_simpset: bool}) list}
  val dest_extended: simpset ->
   {extended_congs: (cong_name * thm list) list,
    relation_simps: (Thm_Name.T * thm) list,
    condition_solvers: (string * {priority: int, has_solver: bool}) list}
  val dest_simps: simpset -> (Thm_Name.T * thm) list
  val dest_congs: simpset -> (cong_name * thm) list
  val simpset_map: Proof.context -> (Proof.context -> Proof.context) -> simpset -> simpset
  val map_simpset: (Proof.context -> Proof.context) -> Context.generic -> Context.generic
  val map_theory_simpset: (Proof.context -> Proof.context) -> theory -> theory
  val empty_simpset: Proof.context -> Proof.context
  val clear_simpset: Proof.context -> Proof.context
  val init_simpset: thm list -> Proof.context -> Proof.context
  val eq_rrule: rrule * rrule -> bool
  val mk_rrules: Proof.context -> thm -> rrule list
  val mksimps: Proof.context -> thm -> thm list
  val get_mksimps_context: Proof.context -> (thm -> Proof.context -> thm list * Proof.context)
  val set_mksimps_context: (thm -> Proof.context -> thm list * Proof.context) ->
    Proof.context -> Proof.context
  type mksimps_handler
  val make_mksimps_handler: {patterns: term list, priority: int, kept_by_clear_simpset: bool,
    handler: Proof.context -> thm -> (thm list * Proof.context) option} -> mksimps_handler
  (*Before a theorem becomes rewrite rules (a simp rule given explicitly, or a premise
    assumed while simplifying), mksimps_context matches the conclusion of the theorem after
    Variable.gen_all against the patterns of the handlers in the simpset, and calls the
    matching handlers by decreasing priority, equal priorities by name.  The first that
    returns SOME (rules, ctxt') gives all rules of the theorem; NONE passes to the next.  If
    none matches or all return NONE, the mksimps function of the simpset
    (get_mksimps_context) gets the original theorem.  Handlers are identified by name: add
    replaces a handler of the same name; merge keeps the one of the first simpset.
    Pitfalls:
    (1) Patterns are propositions (with Trueprop), written with free variables like simproc
      lhss (\<^prop> rejects ?x).  As in Simplifier.make_simproc, free variables not fixed and
      type variables not declared in the context of add_mksimps_handler become schematic,
      except in a proof body (Variable.is_body: Isar goals, Goal.prove, the context a handler
      or simproc gets during simplification), where unfixed free variables and the type
      variables of their types stay as written; fixed variables always stay.  So register
      from a theory or local theory context.  The handler gets the whole theorem after
      Variable.gen_all, possibly with premises and schematic variables; its maxidx is exact,
      so Thm.maxidx_of th >= 0 iff it has schematic (type) variables.
    (2) SOME means the handler gives all rules of the theorem: the mksimps function is not
      run.  To keep the default rules, call get_mksimps_context ctxt th ctxt yourself.  That
      function does not consult the handlers (HOL's mksimps function splits conjunctions etc.
      internally), so call it only on a theorem not to be split further; otherwise split it
      and call mksimps_context on each part.  Context changes of a handler returning NONE
      are lost.
    (3) After a handler returns SOME, those of lower priority are not called.  Priorities
      are arbitrary integers, higher first; HOL's connective handlers have priority 0.
    (4) clear_simpset (simp only:, the simplified attribute with arguments) keeps only
      handlers with kept_by_clear_simpset = true; set it only for handlers giving no more
      rules than the mksimps function would.  empty_simpset removes all handlers.
    (5) Call mksimps_context recursively only on smaller theorems, or it loops.
    (6) Explicit simp rules (simp add:, [simp], add_simps, del_simps, mksimps) go through the
      handlers too, but their context changes are lost.  del_simps calls the handlers again,
      so a handler must give the same rules for the same theorem.
    (7) In mutual mode (asm_full_simp_tac: simp, auto, clarsimp), context data written while
      assuming premise P stays visible but must not be used while P itself is simplified,
      after P is rewritten, and when P \<Longrightarrow> C is rebuilt.  Code taking theorems from such
      data (simprocs, solvers, loopers, subgoalers) must check simproc_can_use_thm first;
      within one simplification it always holds in sequential mode (asm_lr_simp_tac).*)
  val add_mksimps_handler: string (*name*) * mksimps_handler -> Proof.context -> Proof.context
  val del_mksimps_handler: string (*name*) -> Proof.context -> Proof.context
  val mksimps_context: thm -> Proof.context -> thm list * Proof.context
  (*simproc_can_use_thm ctxt th: every hypothesis h of th is assumed by a premise in
    prems_of ctxt, i.e. one stating h with h among its own hypotheses (pitfall 7 above); a
    proved fact stating h, as put there by add_prems, does not count.
    (8) Only for theorems whose hypotheses all come from simplifier premises: hypotheses from
      elsewhere (e.g. Isar assume) make it false.
    (9) A nested simplification with another simpset (put_simpset, clear_simpset,
      empty_simpset) has its own prems_of, usually empty, so outer premises fail the check;
      to keep them, add_prems (prems_of outer_ctxt) after the switch, which also hands them
      to the nested solver.*)
  val simproc_can_use_thm: Proof.context -> thm -> bool
  (*assumed_prems ctxt: the premises in prems_of ctxt that simproc_can_use_thm counts, in the
    order of prems_of.  (9) above applies too.*)
  val assumed_prems: Proof.context -> thm list
  val default_mk_sym: Proof.context -> thm -> thm option
  val set_mksym: (Proof.context -> thm -> thm option) -> Proof.context -> Proof.context
  val set_mkeqTrue: (Proof.context -> thm -> thm option) -> Proof.context -> Proof.context
  val set_term_ord: term ord -> Proof.context -> Proof.context
  val set_reorient: (Proof.context -> term list -> term -> term -> bool) ->
    Proof.context -> Proof.context
  val add_simps: thm list -> Proof.context -> Proof.context
  val add_simp: thm -> Proof.context -> Proof.context
  val del_simps: thm list -> Proof.context -> Proof.context
  val del_simp: thm -> Proof.context -> Proof.context
  val flip_simps: thm list -> Proof.context -> Proof.context
  val flip_simp: thm -> Proof.context -> Proof.context
  val mk_cong: Proof.context -> thm -> thm
  val set_mkcong: (Proof.context -> thm -> thm) -> Proof.context -> Proof.context
  val add_eqcong: thm -> Proof.context -> Proof.context
  val del_eqcong: thm -> Proof.context -> Proof.context
  val add_cong: thm -> Proof.context -> Proof.context
  val del_cong: thm -> Proof.context -> Proof.context
  (*extended_cong: the extended congruence rules, read by Simplifier.read_cong*)
  type premise =
   {arg: int, index: int, params: (string * typ) list, hyps: term list, rel: term,
    new: indexname * typ, hyp_vars: int list}
  type ext_cong =
   {thm: thm, name: Thm_Name.T, id: serial, lhs: term, concl: term, conds: int list,
    premises: premise list, frozen: int list, reads: int list, hyp_reads: int list,
    position_fixed: bool}
  val add_ext_cong: ext_cong -> Proof.context -> Proof.context
  val del_ext_cong: ext_cong -> Proof.context -> Proof.context
  (*extended_cong: the slot for the conditions of extended congruence rules, reflexivity and
    transitivity rules and entailment paths; an item under an existing name replaces it*)
  type condition_solver =
   {priority: int, accepts: Proof.context -> term -> bool,
    solve: (Proof.context -> cterm -> thm option) option}
  val add_condition_solver: string * condition_solver -> Proof.context -> Proof.context
  val del_condition_solver: string -> Proof.context -> Proof.context
  val condition_accepted: Proof.context -> term -> bool
  (*the premises of a theorem, each proved as a condition, with one new cache; NONE when one
    fails*)
  val prove_conditions: (Proof.context -> thm -> thm option) -> Proof.context -> thm ->
    thm option
  val lhs_of_rrule: rrule -> term
  datatype proc_kind = Simproc | Congproc of bool
  val cert_simproc: theory ->
    {name: string, kind: proc_kind, lhss: term list,
      proc: proc Morphism.entity, identifier: thm list} -> simproc
  val transform_simproc: morphism -> simproc -> simproc
  val trim_context_simproc: simproc -> simproc
  val add_proc: simproc -> Proof.context -> Proof.context
  val del_proc: simproc -> Proof.context -> Proof.context
  val subgoal_tac: Proof.context -> int -> tactic
  val set_subgoaler: (Proof.context -> int -> tactic) -> Proof.context -> Proof.context
  val loop_tac: Proof.context -> int -> tactic
  val set_loop: (Proof.context -> int -> tactic) -> Proof.context -> Proof.context
  val add_loop: string * (Proof.context -> int -> tactic) -> Proof.context -> Proof.context
  val del_loop: string -> Proof.context -> Proof.context
  val mk_solver: string -> (Proof.context -> int -> tactic) -> solver
  val solver_name: solver -> string
  val eq_solver: solver * solver -> bool
  val solvers: Proof.context -> solver list * solver list
  val solver: Proof.context -> solver -> int -> tactic
  val set_safe_solver: solver -> Proof.context -> Proof.context
  val add_safe_solver: solver -> Proof.context -> Proof.context
  val set_unsafe_solver: solver -> Proof.context -> Proof.context
  val add_unsafe_solver: solver -> Proof.context -> Proof.context
  val set_solvers: solver list -> Proof.context -> Proof.context
  val prems_of: Proof.context -> thm list
  val add_prems: thm list -> Proof.context -> Proof.context
  type trace_ops
  val set_trace_ops: trace_ops -> theory -> theory
  val rewrite_cterm: bool * bool * bool ->
    (Proof.context -> thm -> thm option) -> Proof.context -> conv
  val rewrite_term: theory -> thm list -> (term -> term option) list -> term -> term
  val rewrite_thm: bool * bool * bool ->
    (Proof.context -> thm -> thm option) -> Proof.context -> thm -> thm
  val generic_rewrite_goal_tac: bool * bool * bool ->
    (Proof.context -> tactic) -> Proof.context -> int -> tactic
  val rewrite0: Proof.context -> bool -> conv
  val rewrite_wrt: Proof.context -> bool -> thm list -> conv
  val rewrite0_rule: Proof.context -> thm -> thm
  val fold_rule: Proof.context -> thm list -> thm -> thm
  val fold_goals_tac: Proof.context -> thm list -> tactic
  val norm_hhf: Proof.context -> thm -> thm
  val norm_hhf_protect: Proof.context -> thm -> thm
  exception SIMPLIFIER of string * thm list
  val simp_depth_limit: int Config.T
  val simp_extended_cong_merge: bool Config.T
  val simp_trace_depth_limit: int Config.T
  (*reset_simp_depth ctxt: ctxt with its simpset at simp depth 0, as outside any simplification,
    and a new exceeded flag.  A simplification started with it inside another one counts its
    depth from 0 again, so simp_depth_limit treats it as one started outside, and its tracing
    leaves the flag of the one around alone.  So simp_depth_limit does not cut a recursion
    through it: a simproc, solver or handler that starts it again must end by itself.*)
  val reset_simp_depth: Proof.context -> Proof.context
  val simp_debug: bool Config.T
  val simp_trace: bool Config.T
end;

structure Raw_Simplifier: RAW_SIMPLIFIER =
struct

(*extended_cong, for measurement: app_congprocs does nothing when the simpset has no congproc*)
val congproc_guard = true;

(** datatype simpset **)

(* congruence rules *)

type cong_name = bool * string;

fun cong_name (Const (a, _)) = SOME (true, a)
  | cong_name (Free (a, _)) = SOME (false, a)
  | cong_name _ = NONE;

structure Congtab = Table(type key = cong_name val ord = prod_ord bool_ord fast_string_ord);


(* rewrite rules *)

type rrule =
 {thm: thm,         (*the rewrite rule*)
  name: Thm_Name.T, (*name of theorem from which rewrite rule was extracted*)
  lhs: term,        (*the left-hand side*)
  elhs: cterm,      (*the eta-contracted lhs*)
  extra: bool,      (*extra variables outside of elhs*)
  fo: bool,         (*use first-order matching*)
  perm: bool,       (*the rewrite rule is permutative*)
  uncond: bool,     (*the rewrite rule has no conditions*)
  relation: {rel: term, rhs: term, position_fixed: bool} option};
    (*extended_cong: SOME for a rule  conds \<Longrightarrow> U lhs rhs  of a registered
      relation U; position_fixed: U has a variable that lhs lacks.  NONE: a rule of \<equiv>*)

fun trim_context_rrule ({thm, name, lhs, elhs, extra, fo, perm, uncond, relation}: rrule) =
  {thm = Thm.trim_context thm, name = name, lhs = lhs, elhs = Thm.trim_context_cterm elhs,
    extra = extra, fo = fo, perm = perm, uncond = uncond, relation = relation};

(*
Remarks:
  - elhs is used for matching,
    lhs only for preservation of bound variable names;
  - fo is set iff
    either elhs is first-order (no Var is applied),
      in which case fo-matching is complete,
    or elhs is not a pattern,
      in which case there is nothing better to do;
*)

fun eq_rrule ({thm = thm1, ...}: rrule, {thm = thm2, ...}: rrule) =
  Thm.eq_thm_prop (thm1, thm2);

(* FIXME: it seems that the conditions on extra variables are too liberal if
prems are nonempty: does solving the prems really guarantee instantiation of
all its Vars? Better: a dynamic check each time a rule is applied.
*)
fun rewrite_rule_extra_vars prems elhs erhs =
  let
    val elhss = elhs :: prems;
    val tvars = TVars.build (fold TVars.add_tvars elhss);
    val vars = Vars.build (fold Vars.add_vars elhss);
  in
    erhs |> Term.exists_type (Term.exists_subtype
      (fn TVar v => not (TVars.defined tvars v) | _ => false)) orelse
    erhs |> Term.exists_subterm
      (fn Var v => not (Vars.defined vars v) | _ => false)
  end;

fun rrule_extra_vars elhs thm =
  rewrite_rule_extra_vars [] (Thm.term_of elhs) (Thm.full_prop_of thm);

fun mk_rrule2 {thm, name, lhs, elhs, perm, relation} =
  let
    val t = Thm.term_of elhs;
    val fo = Pattern.first_order t orelse not (Pattern.pattern t);
    val extra = rrule_extra_vars elhs thm;
    val uncond = Logic.no_prems (Thm.prop_of thm);
  in
    {thm = thm, name = name, lhs = lhs, elhs = elhs, extra = extra, fo = fo, perm = perm,
      uncond = uncond, relation = relation}
  end;

(*simple test for looping rewrite rules and stupid orientations*)
fun default_reorient ctxt prems lhs rhs =
  rewrite_rule_extra_vars prems lhs rhs
    orelse
  is_Var (head_of lhs)
    orelse
(* turns t = x around, which causes a headache if x is a local variable -
   usually it is very useful :-(
  is_Free rhs andalso not(is_Free lhs) andalso not(Logic.occs(rhs,lhs))
  andalso not(exists_subterm is_Var lhs)
    orelse
*)
  exists (fn t => Logic.occs (lhs, t)) (rhs :: prems)
    orelse
  null prems andalso Pattern.matches (Proof_Context.theory_of ctxt) (lhs, rhs)
    (*the condition "null prems" is necessary because conditional rewrites
      with extra variables in the conditions may terminate although
      the rhs is an instance of the lhs; example: ?m < ?n \<Longrightarrow> f ?n \<equiv> f ?m *)
    orelse
  is_Const lhs andalso not (is_Const rhs);


(* simplification procedures *)

datatype proc_kind = Simproc | Congproc of bool;

val is_congproc = fn Congproc _ => true | _ => false;
val is_weak_congproc = fn Congproc weak => weak | _ => false;

fun map_procs kind f (simprocs, congprocs) =
  if is_congproc kind then (simprocs, f congprocs) else (f simprocs, congprocs);

fun print_proc_kind Simproc = "simplification procedure"
  | print_proc_kind (Congproc false) = "simplification procedure (cong)"
  | print_proc_kind (Congproc true) = "simplification procedure (weak cong)";

type proc = Proof.context -> cterm -> thm option;

datatype 'lhs procedure =
  Procedure of
   {name: string,
    kind: proc_kind,
    lhs: 'lhs,
    proc: proc Morphism.entity,
    id: stamp * thm list};

fun procedure_kind (Procedure {kind, ...}) = kind;
fun procedure_lhs (Procedure {lhs, ...}) = lhs;

fun eq_procedure_id (Procedure {id = (s1, ths1), ...}, Procedure {id = (s2, ths2), ...}) =
  s1 = s2 andalso eq_list Thm.eq_thm_prop (ths1, ths2);


(* solvers *)

datatype solver =
  Solver of
   {name: string,
    solver: Proof.context -> int -> tactic,
    id: stamp};

fun mk_solver name solver = Solver {name = name, solver = solver, id = stamp ()};

fun solver_name (Solver {name, ...}) = name;
fun solver ctxt (Solver {solver = tac, ...}) = tac ctxt;
fun eq_solver (Solver {id = id1, ...}, Solver {id = id2, ...}) = (id1 = id2);


(* mksimps handlers *)

datatype mksimps_handler =
  Mksimps_Handler of
   {patterns: term list,
    priority: int,
    kept_by_clear_simpset: bool,
    handler: Proof.context -> thm -> (thm list * Proof.context) option};

val make_mksimps_handler = Mksimps_Handler;

(*one per pattern; the entries of one handler share its name*)
type mksimps_entry =
 {name: string,
  pattern: term,
  priority: int,
  kept_by_clear_simpset: bool,
  handler: Proof.context -> thm -> (thm list * Proof.context) option};

fun eq_mksimps_entry ({name = name1, pattern = pattern1, ...}: mksimps_entry,
    {name = name2, pattern = pattern2, ...}: mksimps_entry) =
  name1 = name2 andalso pattern1 aconv pattern2;

(*calling order: decreasing priority, then name; equal for the entries of one handler*)
fun mksimps_entry_ord ({name = name1, priority = priority1, ...}: mksimps_entry,
    {name = name2, priority = priority2, ...}: mksimps_entry) =
  (case int_ord (priority2, priority1) of
    EQUAL => string_ord (name1, name2)
  | ord => ord);

fun remove_mksimps_entries pred (handlers: mksimps_entry Net.net) =
  fold (fn entry as {pattern, ...}: mksimps_entry =>
      Net.delete_term eq_mksimps_entry (pattern, entry))
    (filter pred (Net.entries handlers)) handlers;

fun has_mk_handler name (handlers: mksimps_entry Net.net) =
  exists (fn {name = name', ...}: mksimps_entry => name = name') (Net.entries handlers);

(*the handlers of the first net win for names present in both*)
fun merge_mk_handlers (handlers1: mksimps_entry Net.net, handlers2) =
  if pointer_eq (handlers1, handlers2) then handlers1
  else
    let val names1 = Symtab.make_set (map #name (Net.entries handlers1))
    in
      Net.merge eq_mksimps_entry
        (handlers1, remove_mksimps_entries (Symtab.defined names1 o #name) handlers2)
    end;


(* extended congruence rules (extended_cong) *)

(*a premise  \<And>z. H \<Longrightarrow> S (t z) (u z)  of an extended cong rule*)
type premise =
 {arg: int,                       (*the argument it relates, from 0*)
  index: int,                     (*its place among the theorem's premises*)
  params: (string * typ) list,    (*its \<And>-variables*)
  hyps: term list,                (*its hypotheses, over the rule's variables; its own
                                    \<And>-variables loose, as Logic.strip_assums_hyp gives them*)
  rel: term,                      (*its relation pattern; Pure.eq for \<equiv>*)
  new: indexname * typ,           (*the variable of the new value*)
  hyp_vars: int list};            (*arguments whose left-side variable or new value occurs in
                                    its hypotheses (way S)*)

type ext_cong =
 {thm: thm,                       (*as declared, its statements of \<equiv> converted, trimmed*)
  name: Thm_Name.T,
  id: serial,                     (*key of the run's cache of incremented rules*)
  lhs: term,                      (*f t1 ... tn*)
  concl: term,                    (*the conclusion relation pattern; Pure.eq for \<equiv>*)
  conds: int list,                (*the places of its conditions among the premises*)
  premises: premise list,         (*in the theorem's premise order*)
  frozen: int list,               (*arguments without a premise*)
  reads: int list,                (*its read arguments*)
  hyp_reads: int list,            (*arguments whose left-side variable occurs in a hypothesis*)
  position_fixed: bool};          (*its conclusion relation has a variable that lhs lacks*)

(*the extended cong rules of one head*)
type ext_entry =
 {to_eq: ext_cong Item_Net.T,     (*rules concluding \<equiv>, indexed by lhs*)
  to_rel: ext_cong Item_Net.T,    (*rules concluding a registered relation*)
  reads_eq: int list,             (*union of #reads over to_eq*)
  reads_all: int list};           (*union of #reads over both nets*)

fun merge_ext_entry (e1: ext_entry, e2: ext_entry) : ext_entry =
  {to_eq = Item_Net.merge (#to_eq e1, #to_eq e2),
   to_rel = Item_Net.merge (#to_rel e1, #to_rel e2),
   reads_eq = merge (op =) (#reads_eq e1, #reads_eq e2),
   reads_all = merge (op =) (#reads_all e1, #reads_all e2)};

(*the table of entries by head, and the heads whose to_eq is not empty*)
fun merge_ext_congs (ext1 as (tab1, heads1), ext2 as (tab2, heads2)) =
  if Congtab.is_empty tab2 then ext1
  else if Congtab.is_empty tab1 then ext2
  else (Congtab.join (K merge_ext_entry) (tab1, tab2), merge (op =) (heads1, heads2));

(*the rules of one net: indexed by lhs, one per proposition*)
val ext_net: ext_cong Item_Net.T =
  Item_Net.init (fn (r1: ext_cong, r2: ext_cong) => Thm.eq_thm_prop (#thm r1, #thm r2))
    (single o #lhs);

fun is_eq_relation (Const ("Pure.eq", _)) = true
  | is_eq_relation _ = false;

fun concludes_eq ({concl, ...}: ext_cong) = is_eq_relation concl;

fun make_ext_entry to_eq to_rel : ext_entry =
  let
    fun reads net = fold (fn rule: ext_cong => union (op =) (#reads rule)) (Item_Net.content net);
    val reads_eq = reads to_eq [];
  in {to_eq = to_eq, to_rel = to_rel, reads_eq = reads_eq, reads_all = reads to_rel reads_eq} end;

val empty_ext_entry = make_ext_entry ext_net ext_net;

fun ext_head (rule: ext_cong) = the (cong_name (head_of (#lhs rule)));

fun insert_ext_cong rule (ext as (tab, heads)) =
  let
    val a = ext_head rule;
    val {to_eq, to_rel, ...} = the_default empty_ext_entry (Congtab.lookup tab a);
    val to_eq_rule = concludes_eq rule;
  in
    if Item_Net.member (if to_eq_rule then to_eq else to_rel) rule then ext
    else
      (Congtab.update (a,
          if to_eq_rule then make_ext_entry (Item_Net.update rule to_eq) to_rel
          else make_ext_entry to_eq (Item_Net.update rule to_rel)) tab,
        if to_eq_rule then insert (op =) a heads else heads)
  end;

(*the rule with the same proposition; an entry left empty is dropped*)
fun remove_ext_cong rule (ext as (tab, heads)) =
  let val a = ext_head rule in
    (case Congtab.lookup tab a of
      NONE => ext
    | SOME {to_eq, to_rel, ...} =>
        let
          val to_eq' = Item_Net.remove rule to_eq;
          val to_rel' = Item_Net.remove rule to_rel;
          val heads' = if Item_Net.is_empty to_eq' then remove (op =) a heads else heads;
        in
          if Item_Net.is_empty to_eq' andalso Item_Net.is_empty to_rel'
          then (Congtab.delete_safe a tab, heads')
          else (Congtab.update (a, make_ext_entry to_eq' to_rel') tab, heads')
        end)
  end;


(* the slot for conditions of extended cong rules, reflexivity, transitivity (extended_cong) *)

type condition_solver =
 {priority: int,
  accepts: Proof.context -> term -> bool,                (*by shape*)
  solve: (Proof.context -> cterm -> thm option) option}; (*NONE: the prover*)

(*decreasing priority, then name*)
fun condition_solver_ord ((name1, s1: condition_solver), (name2, s2: condition_solver)) =
  (case int_ord (#priority s2, #priority s1) of
    EQUAL => string_ord (name1, name2)
  | ord => ord);

fun merge_condition_solvers (solvers1, []) = solvers1
  | merge_condition_solvers ([], solvers2) = solvers2
  | merge_condition_solvers (solvers1, solvers2) =
      sort condition_solver_ord (AList.merge (op =) (K true) (solvers1, solvers2));


(* simplification sets *)

(*A simpset contains data required during conversion:
    rules: discrimination net of rewrite rules;
    prems: current premises;
    depth: simp_depth and exceeded flag;
    congs: association list of congruence rules and
           a list of `weak' congruence constants.
           A congruence is `weak' if it avoids normalization of some argument.
    ext_congs: extended congruence rules by head, and the heads with a rule concluding \<equiv>
      (extended_cong);
    procs: simplification procedures indexed via discrimination net
      simprocs: functions that prove rewrite rules on the fly;
      congprocs: functions that prove congruence rules on the fly;
    mk_rews:
      mk: turn simplification thms into rewrite rules (and update context);
      mk_handlers: mksimps handlers indexed via discrimination net, tried before mk;
      mk_cong: prepare congruence rules;
      mk_sym: turn \<equiv> around;
      mk_eq_True: turn P into P \<equiv> True;
    term_ord: for ordered rewriting;
    condition_solvers: the slot for conditions of extended cong rules (extended_cong);*)

datatype simpset =
  Simpset of
   {rules: rrule Net.net,
    prems: thm list,
    depth: int * bool Unsynchronized.ref} *
   {congs: thm Congtab.table * cong_name list,
    ext_congs: ext_entry Congtab.table * cong_name list,
    procs: term procedure Net.net * term procedure Net.net,
    mk_rews:
     {mk: thm -> Proof.context -> thm list * Proof.context,
      mk_handlers: mksimps_entry Net.net,
      mk_cong: Proof.context -> thm -> thm,
      mk_sym: Proof.context -> thm -> thm option,
      mk_eq_True: Proof.context -> thm -> thm option,
      reorient: Proof.context -> term list -> term -> term -> bool},
    term_ord: term ord,
    subgoal_tac: Proof.context -> int -> tactic,
    loop_tacs: (string * (Proof.context -> int -> tactic)) list,
    solvers: solver list * solver list,
    condition_solvers: (string * condition_solver) list};

fun internal_ss (Simpset (_, ss2)) = ss2;

fun make_ss1 (rules, prems, depth) = {rules = rules, prems = prems, depth = depth};

fun map_ss1 f {rules, prems, depth} = make_ss1 (f (rules, prems, depth));

fun make_ss2 (congs, ext_congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers,
    condition_solvers) =
  {congs = congs, ext_congs = ext_congs, procs = procs, mk_rews = mk_rews, term_ord = term_ord,
    subgoal_tac = subgoal_tac, loop_tacs = loop_tacs, solvers = solvers,
    condition_solvers = condition_solvers};

(*ext_congs and condition_solvers pass through unchanged*)
fun map_ss2 f {congs, ext_congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers,
    condition_solvers} =
  let
    val (congs', procs', mk_rews', term_ord', subgoal_tac', loop_tacs', solvers') =
      f (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers);
  in
    make_ss2 (congs', ext_congs, procs', mk_rews', term_ord', subgoal_tac', loop_tacs', solvers',
      condition_solvers)
  end;

fun make_simpset (args1, args2) = Simpset (make_ss1 args1, make_ss2 args2);

fun map_mk_handlers f {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, reorient} =
  {mk = mk, mk_handlers = f mk_handlers, mk_cong = mk_cong, mk_sym = mk_sym,
    mk_eq_True = mk_eq_True, reorient = reorient};

(*the rules of \<equiv> (extended_cong, F8.4: not the rules of relations)*)
fun dest_simps (Simpset ({rules, ...}, _)) =
  Net.entries rules
  |> filter (fn {relation, ...} => is_none relation)
  |> map (fn {name, thm, ...} => (name, thm));

fun dest_congs (Simpset (_, {congs, ...})) = Congtab.dest (#1 congs);

fun dest_procs procs =
  Net.entries procs
  |> partition_eq eq_procedure_id
  |> map (fn ps as Procedure {name, proc, ...} :: _ =>
      (name, {lhss = map (fn Procedure {lhs, ...} => lhs) ps, proc = proc}));

fun dest_mk_handlers handlers =
  Net.entries handlers
  |> sort mksimps_entry_ord
  |> partition_eq (fn ({name = name1, ...}: mksimps_entry, {name = name2, ...}) => name1 = name2)
  |> map (fn hs as {name, priority, kept_by_clear_simpset, ...} :: _ =>
      (name, {patterns = map #pattern hs, priority = priority,
        kept_by_clear_simpset = kept_by_clear_simpset}));

fun dest_ss (ss as Simpset (_,
    {congs, procs = (simprocs, congprocs), mk_rews, loop_tacs, solvers, ...})) =
 {simps = dest_simps ss,
  simprocs = map (apsnd #lhss) (dest_procs simprocs),
  congprocs = dest_procs congprocs,
  congs = dest_congs ss,
  weak_congs = #2 congs,
  loopers = map fst loop_tacs,
  unsafe_solvers = map solver_name (#1 solvers),
  safe_solvers = map solver_name (#2 solvers),
  mksimps_handlers = dest_mk_handlers (#mk_handlers mk_rews)};

(*what the extended congruence rules add to a simpset; dest_ss keeps its type*)
fun dest_extended (Simpset ({rules, ...}, {ext_congs, condition_solvers, ...})) =
 {extended_congs =
    Congtab.dest (#1 ext_congs) |> map (fn (a, {to_eq, to_rel, ...}: ext_entry) =>
      (a, map #thm (Item_Net.content to_eq @ Item_Net.content to_rel))),
  relation_simps =
    Net.entries rules
    |> filter (fn {relation, ...} => is_some relation)
    |> map (fn {name, thm, ...} => (name, thm)),
  condition_solvers =
    condition_solvers |> map (fn (name, {priority, solve, ...}: condition_solver) =>
      (name, {priority = priority, has_solver = is_some solve}))};


(* empty *)

fun init_ss depth mk_rews term_ord subgoal_tac solvers ext_congs condition_solvers =
  make_simpset ((Net.empty, [], depth),
    ((Congtab.empty, []), ext_congs, (Net.empty, Net.empty), mk_rews, term_ord, subgoal_tac, [],
      solvers, condition_solvers));

fun default_mk_sym _ th = SOME (th RS Drule.symmetric_thm);

val empty_ss =
  init_ss (0, Unsynchronized.ref false)
    {mk = fn th => pair (if can Logic.dest_equals (Thm.concl_of th) then [th] else []),
      mk_handlers = Net.empty,
      mk_cong = K I,
      mk_sym = default_mk_sym,
      mk_eq_True = K (K NONE),
      reorient = default_reorient}
    Term_Ord.term_ord (K (K no_tac)) ([], []) (Congtab.empty, []) [];


(* merge *)  (*NOTE: ignores some fields of 2nd simpset*)

fun merge_ss (ss1, ss2) =
  if pointer_eq (ss1, ss2) then ss1
  else
    let
      val Simpset ({rules = rules1, prems = prems1, depth = depth1},
       {congs = (congs1, weak1), ext_congs = ext_congs1, procs = (simprocs1, congprocs1),
        mk_rews = mk_rews1, term_ord, subgoal_tac, loop_tacs = loop_tacs1,
        solvers = (unsafe_solvers1, solvers1), condition_solvers = condition_solvers1}) = ss1;
      val Simpset ({rules = rules2, prems = prems2, depth = depth2},
       {congs = (congs2, weak2), ext_congs = ext_congs2, procs = (simprocs2, congprocs2),
        mk_rews = mk_rews2, loop_tacs = loop_tacs2, solvers = (unsafe_solvers2, solvers2),
        condition_solvers = condition_solvers2, ...}) = ss2;

      val rules' = Net.merge eq_rrule (rules1, rules2);
      val prems' = Thm.merge_thms (prems1, prems2);
      val depth' = if #1 depth1 < #1 depth2 then depth2 else depth1;
      val congs' = Congtab.merge (K true) (congs1, congs2);
      val weak' = merge (op =) (weak1, weak2);
      val simprocs' = Net.merge eq_procedure_id (simprocs1, simprocs2);
      val congprocs' = Net.merge eq_procedure_id (congprocs1, congprocs2);
      val loop_tacs' = AList.merge (op =) (K true) (loop_tacs1, loop_tacs2);
      val unsafe_solvers' = merge eq_solver (unsafe_solvers1, unsafe_solvers2);
      val solvers' = merge eq_solver (solvers1, solvers2);
      val mk_rews' =
        mk_rews1 |> map_mk_handlers (fn handlers1 =>
          merge_mk_handlers (handlers1, #mk_handlers mk_rews2));
      val ext_congs' = merge_ext_congs (ext_congs1, ext_congs2);
      val condition_solvers' = merge_condition_solvers (condition_solvers1, condition_solvers2);
    in
      make_simpset ((rules', prems', depth'), ((congs', weak'), ext_congs',
        (simprocs', congprocs'), mk_rews', term_ord, subgoal_tac, loop_tacs',
        (unsafe_solvers', solvers'), condition_solvers'))
    end;



(** context data **)

structure Simpset = Generic_Data
(
  type T = simpset;
  val empty = empty_ss;
  val merge = merge_ss;
);

val simpset_of = Simpset.get o Context.Proof;

fun map_ss' f = Context.proof_map (Simpset.map f);
fun map_ss1' f = map_ss' (fn Simpset (ss1, ss2) => Simpset (map_ss1 f ss1, ss2));
fun map_ss2' f = map_ss' (fn Simpset (ss1, ss2) => Simpset (ss1, map_ss2 f ss2));

fun put_simpset ss = map_ss' (K ss);

fun simpset_map ctxt f ss = ctxt |> put_simpset ss |> f |> simpset_of;

val empty_simpset = put_simpset empty_ss;

fun map_theory_simpset f thy =
  let
    val ctxt' = f (Proof_Context.init_global thy);
    val thy' = Proof_Context.theory_of ctxt';
  in Context.theory_map (Simpset.map (K (simpset_of ctxt'))) thy' end;

fun map_simpset f = Context.mapping (map_theory_simpset (f o Context_Position.not_really)) f;

(*keeps the extended cong rules and the slot (extended_cong)*)
val clear_simpset =
  map_ss' (fn Simpset ({depth, ...},
      {mk_rews, term_ord, subgoal_tac, solvers, ext_congs, condition_solvers, ...}) =>
    let
      val mk_rews' =
        mk_rews |> map_mk_handlers
          (remove_mksimps_entries (fn {kept_by_clear_simpset, ...} => not kept_by_clear_simpset));
    in init_ss depth mk_rews' term_ord subgoal_tac solvers ext_congs condition_solvers end);

val get_mk_rews = simpset_of #> (fn Simpset (_, {mk_rews, ...}) => mk_rews);


(* accessors for tactis *)

fun subgoal_tac ctxt = (#subgoal_tac o internal_ss o simpset_of) ctxt ctxt;

fun loop_tac ctxt =
  FIRST' (map (fn (_, tac) => tac ctxt) (rev ((#loop_tacs o internal_ss o simpset_of) ctxt)));

val solvers = #solvers o internal_ss o simpset_of


(* simp depth *)

(*
The simp_depth_limit is meant to abort infinite recursion of the simplifier
early but should not terminate "normal" executions.
As of 2017, 25 would suffice; 40 builds in a safety margin.
*)

val simp_depth_limit = Config.declare_int ("simp_depth_limit", \<^here>) (K 40);

(*extended_cong: several taken rules at a node are merged (M), or applied one at a time (S)*)
val simp_extended_cong_merge =
  Config.declare_bool ("simp_extended_cong_merge", \<^here>) (K false);

val simp_trace_depth_limit = Config.declare_int ("simp_trace_depth_limit", \<^here>) (K 1);

fun inc_simp_depth ctxt =
  ctxt |> map_ss1' (fn (rules, prems, (depth, exceeded)) =>
    (rules, prems,
      (depth + 1,
        if depth = Config.get ctxt simp_trace_depth_limit
        then Unsynchronized.ref false else exceeded)));

fun simp_depth ctxt =
  let val Simpset ({depth = (depth, _), ...}, _) = simpset_of ctxt
  in depth end;

fun reset_simp_depth ctxt =
  ctxt |> map_ss1' (fn (rules, prems, _) => (rules, prems, (0, Unsynchronized.ref false)));


(* diagnostics *)

exception SIMPLIFIER of string * thm list;

val simp_debug = Config.declare_bool ("simp_debug", \<^here>) (K false);
val simp_trace = Config.declare_bool ("simp_trace", \<^here>) (K false);

fun cond_warning ctxt msg =
  if Context_Position.is_really_visible ctxt then warning (msg ()) else ();

fun cond_tracing' ctxt flag msg =
  if Config.get ctxt flag then
    let
      val Simpset ({depth = (depth, exceeded), ...}, _) = simpset_of ctxt;
      val depth_limit = Config.get ctxt simp_trace_depth_limit;
    in
      if depth > depth_limit then
        if ! exceeded then () else (tracing "simp_trace_depth_limit exceeded!"; exceeded := true)
      else (tracing (enclose "[" "]" (string_of_int depth) ^ msg ()); exceeded := false)
    end
  else ();

fun cond_tracing ctxt = cond_tracing' ctxt simp_trace;

fun print_term ctxt s t =
  s ^ "\n" ^ Syntax.string_of_term ctxt t;

fun print_thm ctxt msg (name, th) =
  let
    val sffx =
      if Thm_Name.is_empty name then ""
      else " " ^ quote (Global_Theory.print_thm_name ctxt name) ^ ":";
  in print_term ctxt (msg ^ sffx) (Thm.full_prop_of th) end;

fun print_thm0 ctxt msg th = print_thm ctxt msg (Thm_Name.empty, th);



(** simpset operations **)

(* prems *)

fun prems_of ctxt =
  let val Simpset ({prems, ...}, _) = simpset_of ctxt in prems end;

fun add_prems ths =
  map_ss1' (fn (rules, prems, depth) => (rules, ths @ prems, depth));

(*premises that assume their own proposition, unlike proved facts put by add_prems*)
fun assumed_prems ctxt =
  prems_of ctxt |> filter (fn prem =>
    member (op aconv) (Thm.hyps_of prem) (Thm.prop_of prem));

(*the propositions of such premises in a given list of premises*)
fun assumed_props_of prems =
  prems |> map_filter (fn prem =>
    let val t = Thm.prop_of prem
    in if member (op aconv) (Thm.hyps_of prem) t then SOME t else NONE end);

fun simproc_can_use_thm ctxt th =
  let val assumed = map Thm.prop_of (assumed_prems ctxt)
  in forall (member (op aconv) assumed) (Thm.hyps_of th) end;


(* maintain simp rules *)

fun del_rrule loud (rrule as {thm, elhs, ...}) ctxt =
  ctxt |> map_ss1' (fn (rules, prems, depth) =>
    (Net.delete_term eq_rrule (Thm.term_of elhs, rrule) rules, prems, depth))
  handle Net.DELETE =>
    (if not loud then ()
     else cond_warning ctxt (fn () => print_thm0 ctxt "Rewrite rule not in simpset:" thm);
     ctxt);

fun insert_rrule (rrule as {thm, name, ...}) ctxt =
 (cond_tracing ctxt (fn () => print_thm ctxt "Adding rewrite rule" (name, thm));
  ctxt |> map_ss1' (fn (rules, prems, depth) =>
    let
      val rrule2 as {elhs, ...} = mk_rrule2 rrule;
      val rules' = Net.insert_term eq_rrule (Thm.term_of elhs, trim_context_rrule rrule2) rules;
    in (rules', prems, depth) end)
  handle Net.INSERT =>
    (cond_warning ctxt (fn () => print_thm0 ctxt "Ignoring duplicate rewrite rule:" thm); ctxt));

val vars_set = Vars.build o Vars.add_vars;

local

fun vperm (Var _, Var _) = true
  | vperm (Abs (_, _, s), Abs (_, _, t)) = vperm (s, t)
  | vperm (t1 $ t2, u1 $ u2) = vperm (t1, u1) andalso vperm (t2, u2)
  | vperm (t, u) = (t = u);

fun var_perm (t, u) = vperm (t, u) andalso Vars.eq_set (apply2 vars_set (t, u));

in

(*a permutative rule, from its eta-contracted sides*)
fun is_perm elhs erhs =
  var_perm (elhs, erhs) andalso not (elhs aconv erhs) andalso not (is_Var elhs);

fun decomp_simp thm =
  let
    val prop = Thm.prop_of thm;
    val prems = Logic.strip_imp_prems prop;
    val concl = Drule.strip_imp_concl (Thm.cprop_of thm);
    val (lhs, rhs) = Thm.dest_equals concl handle TERM _ =>
      raise SIMPLIFIER ("Rewrite rule not a meta-equality", [thm]);
    val elhs = Thm.dest_arg (Thm.cprop_of (Thm.eta_conversion lhs));
    val erhs = Envir.eta_contract (Thm.term_of rhs);
    val perm = is_perm (Thm.term_of elhs) erhs;
  in (prems, Thm.term_of lhs, elhs, Thm.term_of rhs, perm) end;

end;

fun decomp_simp' thm =
  let val (_, lhs, _, rhs, _) = decomp_simp thm in
    if Thm.nprems_of thm > 0 then raise SIMPLIFIER ("Bad conditional rewrite rule", [thm])
    else (lhs, rhs)
  end;

fun mk_eq_True ctxt (thm, name) =
  (case #mk_eq_True (get_mk_rews ctxt) ctxt thm of
    NONE => []
  | SOME eq_True =>
      let val (_, lhs, elhs, _, _) = decomp_simp eq_True;
      in [{thm = eq_True, name = name, lhs = lhs, elhs = elhs, perm = false, relation = NONE}]
      end);

(*create the rewrite rule and possibly also the eq_True variant,
  in case there are extra vars on the rhs*)
fun rrule_eq_True ctxt thm name lhs elhs rhs thm2 =
  let
    val rrule =
      {thm = thm, name = name, lhs = lhs, elhs = elhs, perm = false, relation = NONE};
  in
    if rewrite_rule_extra_vars [] lhs rhs then
      mk_eq_True ctxt (thm2, name) @ [rrule]
    else [rrule]
  end;

(*extended_cong (F7.2): the conclusion is \<equiv>; otherwise it may state a relation*)
fun concl_is_eq thm =
  (case Thm.concl_of thm of
    Const ("Pure.eq", _) $ _ $ _ => true
  | _ => false);

(*extended_cong (F7.2): the rules of a relation U from  conds \<Longrightarrow> U l r;  orient: for
  a premise (orient_rrule).  Without a registered relation reading it, today's error.  No rule
  when r has variables that l, conds and U lack, when l is a variable, and for a premise that
  reorient would turn round: the companion (l U r) \<equiv> True of the mksimps function remains*)
fun rel_rrules {orient} ctxt (thm, name) =
  (case
    if Cong_Entailment.has_relations ctxt
    then Cong_Entailment.read_statement ctxt (Thm.concl_of thm) else NONE
   of
    NONE => raise SIMPLIFIER ("Rewrite rule not a meta-equality", [thm])
  | SOME (U, (l, r)) =>
      let
        val prems = Logic.strip_imp_prems (Thm.prop_of thm);
        val elhs = Thm.dest_arg (Thm.cprop_of (Thm.eta_conversion (Thm.cterm_of ctxt l)));
        val perm = is_perm (Thm.term_of elhs) (Envir.eta_contract r);
        val lvars = Term.add_vars l [];
        val position_fixed = exists (fn v => not (member (op =) lvars v)) (Term.add_vars U []);
        val rrule =
          {thm = thm, name = name, lhs = l, elhs = elhs, perm = perm,
            relation = SOME {rel = U, rhs = r, position_fixed = position_fixed}};
      in
        if perm then [rrule]
        else if rewrite_rule_extra_vars (U :: prems) l r orelse is_Var (Thm.term_of elhs) then []
        else if orient andalso #reorient (get_mk_rews ctxt) ctxt prems l r then []
        else [rrule]
      end);

fun mk_rrule ctxt (thm, name) =
  (if not (concl_is_eq thm) then rel_rrules {orient = false} ctxt (thm, name)
   else
    let val (prems, lhs, elhs, rhs, perm) = decomp_simp thm in
      if perm
      then [{thm = thm, name = name, lhs = lhs, elhs = elhs, perm = true, relation = NONE}]
      else
        (*weak test for loops*)
        if rewrite_rule_extra_vars prems lhs rhs orelse is_Var (Thm.term_of elhs)
        then mk_eq_True ctxt (thm, name)
        else rrule_eq_True ctxt thm name lhs elhs rhs thm
    end) |> map (fn {thm, name, lhs, elhs, perm, relation} =>
    {thm = Thm.trim_context thm, name = name, lhs = lhs,
      elhs = Thm.trim_context_cterm elhs, perm = perm, relation = relation});

fun orient_rrule ctxt (thm, name) =
  if not (concl_is_eq thm) then rel_rrules {orient = true} ctxt (thm, name)
  else
    let
      val (prems, lhs, elhs, rhs, perm) = decomp_simp thm;
      val {reorient, mk_sym, ...} = get_mk_rews ctxt;
    in
      if perm
      then [{thm = thm, name = name, lhs = lhs, elhs = elhs, perm = true, relation = NONE}]
      else if reorient ctxt prems lhs rhs then
        if reorient ctxt prems rhs lhs
        then mk_eq_True ctxt (thm, name)
        else
          (case mk_sym ctxt thm of
            NONE => []
          | SOME thm' =>
              let val (_, lhs', elhs', rhs', _) = decomp_simp thm'
              in rrule_eq_True ctxt thm' name lhs' elhs' rhs' thm end)
      else rrule_eq_True ctxt thm name lhs elhs rhs thm
    end;

(*the proposition states a registered relation other than \<equiv>*)
fun states_relation ctxt prop =
  (case Cong_Entailment.read_statement ctxt prop of
    SOME (U, _) => not (is_eq_relation U)
  | NONE => false);

(*the first matching handler returning SOME gives the rules, otherwise the mksimps function;
  extended_cong (F7.2): a statement of a registered relation is also a rule of that relation*)
fun mksimps_context thm ctxt =
  let
    val res =
      let val {mk, mk_handlers, ...} = get_mk_rews ctxt in
        if Net.is_empty mk_handlers then mk thm ctxt
        else
          let
            val thy = Proof_Context.theory_of ctxt;
            val thm' = Variable.gen_all ctxt thm;
            val concl = Envir.eta_contract (Thm.concl_of thm');
            fun call [] = NONE
              | call entries =
                  let val thm'' = Thm.adjust_maxidx_thm ~1 thm' in
                    get_first (fn {handler, ...}: mksimps_entry => handler ctxt thm'') entries
                  end;
          in
            (case
              Net.match_term mk_handlers concl
              |> filter (fn {pattern, ...}: mksimps_entry => Pattern.matches thy (pattern, concl))
              |> sort_distinct mksimps_entry_ord
              |> call of
              SOME res => res
            | NONE => mk thm ctxt)
          end
      end;
  in
    if not (Cong_Entailment.has_relations ctxt) then res
    else
      let
        val (rews, ctxt') = res;
        val thm' = Variable.gen_all ctxt thm;
      in
        if states_relation ctxt (Thm.concl_of thm') andalso
          not (member Thm.eq_thm_prop rews thm')
        then (thm' :: rews, ctxt') else res
      end
  end;

fun extract_rews {sym} thm ctxt =
  let
    val (rews, ctxt') = mksimps_context thm ctxt;
    val rews' = if sym then rews RL [Drule.symmetric_thm] else rews;
  in (map (rpair (Thm.get_name_hint thm)) rews', ctxt') end;

fun extract_safe_rrules thm ctxt =
  extract_rews {sym = false} thm ctxt |>> maps (orient_rrule ctxt);

fun mk_rrules ctxt thm =
  let
    val rews = #1 (extract_rews {sym = false} thm ctxt);
    val raw_rrules = maps (mk_rrule ctxt) rews;
  in map mk_rrule2 raw_rrules end;


(* add/del rules explicitly *)

local

fun comb_simps comb mk_rrule sym thms ctxt =
  let
    val rews = thms
      |> maps (fn thm => #1 (extract_rews sym (Thm.transfer' ctxt thm) ctxt));
  in fold (fold comb o mk_rrule) rews ctxt end;

in

fun add_simps thms ctxt =
  comb_simps insert_rrule (mk_rrule ctxt) {sym = false} thms ctxt;

fun add_flipped_simps thms ctxt =
  comb_simps insert_rrule (mk_rrule ctxt) {sym = true} thms ctxt;

fun add_simp thm = add_simps [thm];

fun del_simps thms ctxt =
  comb_simps (del_rrule true) (map mk_rrule2 o mk_rrule ctxt) {sym = false} thms ctxt;

fun del_simps_quiet thms ctxt =
  comb_simps (del_rrule false) (map mk_rrule2 o mk_rrule ctxt) {sym = false} thms ctxt;

fun del_simp thm = del_simps [thm];

fun flip_simps thms = del_simps_quiet thms #> add_flipped_simps thms;

fun flip_simp thm = flip_simps [thm];

(*
This code checks if the symetric version of a rule is already in the simpset.
However, the variable names in the two versions of the rule may differ.
Thus the current test modulo eq_rrule is too weak to be useful
and needs to be refined.

fun present ctxt rules (rrule as {thm, elhs, ...}) =
  (Net.insert_term eq_rrule (Thm.term_of elhs, trim_context_rrule rrule) rules;
   false)
  handle Net.INSERT =>
    (cond_warning ctxt
       (fn () => print_thm0 ctxt "Symmetric rewrite rule already in simpset:" thm);
     true);

fun sym_present ctxt thms =
  let
    val rews = extract_rews ctxt true (map (Thm.transfer' ctxt) thms);
    val rrules = map mk_rrule2 (flat(map (mk_rrule ctxt) rews))
    val Simpset({rules, ...},_) = simpset_of ctxt
  in exists (present ctxt rules) rrules end
*)

(*
with check for presence of symmetric version:
  if sym_present ctxt [thm]
  then (cond_warning ctxt (fn () => print_thm0 ctxt "Ignoring rewrite rule:" thm); ctxt)
  else ctxt addsimps [thm];
*)

end;

fun init_simpset thms ctxt = ctxt
  |> Context_Position.set_visible false
  |> empty_simpset
  |> add_simps thms
  |> Context_Position.restore_visible ctxt;


(* congs *)

(*a premise  ?v z \<equiv> ?v' z  (its hypotheses stripped), z distinct bound variables: the pair*)
fun full_cong_prem p =
  (case Logic.strip_assums_concl p of
    Const ("Pure.eq", _) $ lhs $ rhs =>
      let val (x, xs) = strip_comb lhs and (y, ys) = strip_comb rhs in
        if is_Var x andalso forall is_Bound xs andalso
          not (has_duplicates (op =) xs) andalso xs = ys
        then SOME (x, y) else NONE
      end
  | _ => NONE);

local

fun is_full_cong_prems [] [] = true
  | is_full_cong_prems [] _ = false
  | is_full_cong_prems (p :: prems) varpairs =
      (case full_cong_prem p of
        SOME xy =>
          member (op =) varpairs xy andalso is_full_cong_prems prems (remove (op =) xy varpairs)
      | NONE => false);

fun is_full_cong thm =
  let
    val prems = Thm.prems_of thm and concl = Thm.concl_of thm;
    val (lhs, rhs) = Logic.dest_equals concl;
    val (f, xs) = strip_comb lhs and (g, ys) = strip_comb rhs;
  in
    f = g andalso not (has_duplicates (op =) (xs @ ys)) andalso length xs = length ys andalso
    is_full_cong_prems prems (xs ~~ ys)
  end;

in

fun mk_cong ctxt = #mk_cong (get_mk_rews ctxt) ctxt;

fun add_eqcong thm ctxt = ctxt |> map_ss2'
  (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
    let
      val (lhs, _) = Logic.dest_equals (Thm.concl_of thm)
        handle TERM _ => raise SIMPLIFIER ("Congruence not a meta-equality", [thm]);
    (*val lhs = Envir.eta_contract lhs;*)
      val a = the (cong_name (head_of lhs)) handle Option.Option =>
        raise SIMPLIFIER ("Congruence must start with a constant or free variable", [thm]);
      val (xs, weak) = congs;
      val xs' = Congtab.update (a, Thm.trim_context thm) xs;
      val weak' = if is_full_cong thm then weak else a :: weak;
    in ((xs', weak'), procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) end);

fun del_eqcong thm ctxt = ctxt |> map_ss2'
  (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
    let
      val (lhs, _) = Logic.dest_equals (Thm.concl_of thm)
        handle TERM _ => raise SIMPLIFIER ("Congruence not a meta-equality", [thm]);
    (*val lhs = Envir.eta_contract lhs;*)
      val a = the (cong_name (head_of lhs)) handle Option.Option =>
        raise SIMPLIFIER ("Congruence must start with a constant", [thm]);
      val (xs, _) = congs;
      val xs' = Congtab.delete_safe a xs;
      val weak' = Congtab.fold (fn (a, th) => if is_full_cong th then I else insert (op =) a) xs' [];
    in ((xs', weak'), procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) end);

fun add_cong thm ctxt = add_eqcong (mk_cong ctxt thm) ctxt;
fun del_cong thm ctxt = del_eqcong (mk_cong ctxt thm) ctxt;

end;


(* extended_cong: extended congruence rules and the slot *)

fun map_ext f =
  map_ss' (fn Simpset (ss1, {congs, ext_congs, procs, mk_rews, term_ord, subgoal_tac,
      loop_tacs, solvers, condition_solvers}) =>
    let val (ext_congs', condition_solvers') = f (ext_congs, condition_solvers) in
      Simpset (ss1, make_ss2 (congs, ext_congs', procs, mk_rews, term_ord, subgoal_tac,
        loop_tacs, solvers, condition_solvers'))
    end);

fun add_ext_cong rule = map_ext (apfst (insert_ext_cong rule));
fun del_ext_cong rule = map_ext (apfst (remove_ext_cong rule));

fun add_condition_solver (name, solver) =
  map_ext (apsnd (sort condition_solver_ord o AList.update (op =) (name, solver)));

fun del_condition_solver name = map_ext (apsnd (AList.delete (op =) name));

val condition_solvers_of = #condition_solvers o internal_ss o simpset_of;

fun condition_accepted ctxt t =
  exists (fn (_, {accepts, ...}: condition_solver) => accepts ctxt t) (condition_solvers_of ctxt);

fun lhs_of_rrule ({lhs, ...}: rrule) = lhs;


(* simprocs *)

type simproc = term list procedure;

fun cert_simproc thy {name, kind, lhss, proc, identifier} : simproc =
  Procedure
   {name = name,
    kind = kind,
    lhs = map (Sign.cert_term thy) lhss,
    proc = proc,
    id = (stamp (), map (Thm.transfer thy) identifier)};

fun transform_simproc phi (Procedure {name, kind, lhs, proc, id = (stamp, identifier)}) : simproc =
  Procedure
   {name = name,
    kind = kind,
    lhs = map (Morphism.term phi) lhs,
    proc = Morphism.transform phi proc,
    id = (stamp, Morphism.fact phi identifier)};

fun trim_context_simproc (Procedure {name, kind, lhs, proc, id = (stamp, identifier)}) : simproc =
  Procedure
   {name = name,
    kind = kind,
    lhs = lhs,
    proc = Morphism.entity_reset_context proc,
    id = (stamp, map Thm.trim_context identifier)};

local

fun add_proc1 (proc as Procedure {name, kind, lhs, ...}) ctxt =
 (cond_tracing ctxt (fn () =>
    print_term ctxt ("Adding " ^ print_proc_kind kind ^ " " ^ quote name ^ " for") lhs);
  ctxt |> map_ss2'
    (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
      (congs, map_procs kind (Net.insert_term eq_procedure_id (lhs, proc)) procs,
        mk_rews, term_ord, subgoal_tac, loop_tacs, solvers))
  handle Net.INSERT =>
    (cond_warning ctxt (fn () =>
      "Ignoring duplicate " ^ print_proc_kind kind ^ " " ^ quote name);
      ctxt));

fun del_proc1 (proc as Procedure {name, kind, lhs, ...}) ctxt =
  ctxt |> map_ss2'
    (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
      (congs, map_procs kind (Net.delete_term eq_procedure_id (lhs, proc)) procs,
        mk_rews, term_ord, subgoal_tac, loop_tacs, solvers))
  handle Net.DELETE =>
    (cond_warning ctxt (fn () => "No " ^ print_proc_kind kind ^ " " ^ quote name ^ " in simpset");
      ctxt);

fun split_proc (Procedure {name, kind, lhs = lhss, proc, id} : simproc) =
  lhss |> map (fn lhs => Procedure {name = name, kind = kind, lhs = lhs, proc = proc, id = id});

in

val add_proc = fold add_proc1 o split_proc;
val del_proc = fold del_proc1 o split_proc;

end;


(* mk_rews *)

local

fun map_mk_rews' f =
  map_ss2' (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
    (congs, procs, f mk_rews, term_ord, subgoal_tac, loop_tacs, solvers));

fun map_mk_rews f =
  map_mk_rews' (fn {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, reorient} =>
    let
      val (mk', mk_cong', mk_sym', mk_eq_True', reorient') =
        f (mk, mk_cong, mk_sym, mk_eq_True, reorient);
    in
      {mk = mk', mk_handlers = mk_handlers, mk_cong = mk_cong', mk_sym = mk_sym',
        mk_eq_True = mk_eq_True', reorient = reorient'}
    end);

fun remove_mk_handlers_named name =
  remove_mksimps_entries (fn {name = name', ...} => name = name');

in

val get_mksimps_context = #mk o get_mk_rews;

(*the rules of \<equiv> only (extended_cong, F7.2)*)
fun mksimps ctxt thm =
  #1 (mksimps_context thm ctxt) |> Cong_Entailment.has_relations ctxt ? filter concl_is_eq;

(*patterns generalized as in Simplifier.make_simproc*)
fun add_mksimps_handler
    (name, Mksimps_Handler {patterns, priority, kept_by_clear_simpset, handler}) ctxt =
  let
    val thy = Proof_Context.theory_of ctxt;
    val ctxt' =
      fold (fn t => Variable.add_fixes_implicit t #> Variable.declare_term t) patterns ctxt;
    val patterns' = map (Sign.cert_prop thy) (Variable.export_terms ctxt' ctxt patterns);
    fun add_entry pattern =
      Net.insert_term_safe eq_mksimps_entry (pattern,
        {name = name, pattern = pattern, priority = priority,
          kept_by_clear_simpset = kept_by_clear_simpset, handler = handler});
  in
    ctxt |> map_mk_rews' (map_mk_handlers
      (remove_mk_handlers_named name #> fold add_entry patterns'))
  end;

fun del_mksimps_handler name ctxt =
  if has_mk_handler name (#mk_handlers (get_mk_rews ctxt)) then
    ctxt |> map_mk_rews' (map_mk_handlers (remove_mk_handlers_named name))
  else (cond_warning ctxt (fn () => "No such mksimps handler in simpset: " ^ quote name); ctxt);

fun set_mksimps_context mk = map_mk_rews (fn (_, mk_cong, mk_sym, mk_eq_True, reorient) =>
  (mk, mk_cong, mk_sym, mk_eq_True, reorient));

fun set_mkcong mk_cong = map_mk_rews (fn (mk, _, mk_sym, mk_eq_True, reorient) =>
  (mk, mk_cong, mk_sym, mk_eq_True, reorient));

fun set_mksym mk_sym = map_mk_rews (fn (mk, mk_cong, _, mk_eq_True, reorient) =>
  (mk, mk_cong, mk_sym, mk_eq_True, reorient));

fun set_mkeqTrue mk_eq_True = map_mk_rews (fn (mk, mk_cong, mk_sym, _, reorient) =>
  (mk, mk_cong, mk_sym, mk_eq_True, reorient));

fun set_reorient reorient = map_mk_rews (fn (mk, mk_cong, mk_sym, mk_eq_True, _) =>
  (mk, mk_cong, mk_sym, mk_eq_True, reorient));

end;


(* term_ord *)

fun set_term_ord term_ord =
  map_ss2' (fn (congs, procs, mk_rews, _, subgoal_tac, loop_tacs, solvers) =>
   (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers));


(* tactics *)

fun set_subgoaler subgoal_tac =
  map_ss2' (fn (congs, procs, mk_rews, term_ord, _, loop_tacs, solvers) =>
   (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers));

fun set_loop tac =
  map_ss2' (fn (congs, procs, mk_rews, term_ord, subgoal_tac, _, solvers) =>
   (congs, procs, mk_rews, term_ord, subgoal_tac, [("", tac)], solvers));

fun add_loop (name, tac) =
  map_ss2' (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
    (congs, procs, mk_rews, term_ord, subgoal_tac,
     AList.update (op =) (name, tac) loop_tacs, solvers));

fun del_loop name ctxt = ctxt |>
  map_ss2' (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =>
    (congs, procs, mk_rews, term_ord, subgoal_tac,
     (if AList.defined (op =) loop_tacs name then ()
      else cond_warning ctxt (fn () => "No such looper in simpset: " ^ quote name);
      AList.delete (op =) name loop_tacs), solvers));

fun set_safe_solver solver = map_ss2'
  (fn (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, (unsafe_solvers, _)) =>
    (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, (unsafe_solvers, [solver])));

fun add_safe_solver solver = map_ss2' (fn (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, (unsafe_solvers, solvers)) => (congs, procs, mk_rews, term_ord,
    subgoal_tac, loop_tacs, (unsafe_solvers, insert eq_solver solver solvers)));

fun set_unsafe_solver solver = map_ss2' (fn (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, (_, solvers)) => (congs, procs, mk_rews, term_ord,
    subgoal_tac, loop_tacs, ([solver], solvers)));

fun add_unsafe_solver solver = map_ss2' (fn (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, (unsafe_solvers, solvers)) => (congs, procs, mk_rews, term_ord,
    subgoal_tac, loop_tacs, (insert eq_solver solver unsafe_solvers, solvers)));

fun set_solvers solvers = map_ss2' (fn (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, _) => (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, (solvers, solvers)));


(* trace operations *)

type trace_ops =
 {trace_invoke: {depth: int, cterm: cterm} -> Proof.context -> Proof.context,
  trace_rrule: {unconditional: bool, cterm: cterm, thm: thm, rrule: rrule} ->
    Proof.context -> (Proof.context -> (thm * term) option) -> (thm * term) option,
  trace_simproc: {name: string, cterm: cterm} ->
    Proof.context -> (Proof.context -> thm option) -> thm option};

structure Trace_Ops = Theory_Data
(
  type T = trace_ops;
  val empty: T =
   {trace_invoke = fn _ => fn ctxt => ctxt,
    trace_rrule = fn _ => fn ctxt => fn cont => cont ctxt,
    trace_simproc = fn _ => fn ctxt => fn cont => cont ctxt};
  fun merge (trace_ops, _) = trace_ops;
);

val set_trace_ops = Trace_Ops.put;

val trace_ops = Trace_Ops.get o Proof_Context.theory_of;
fun trace_invoke args ctxt = #trace_invoke (trace_ops ctxt) args ctxt;
fun trace_rrule args ctxt = #trace_rrule (trace_ops ctxt) args ctxt;
fun trace_simproc args ctxt = #trace_simproc (trace_ops ctxt) args ctxt;



(** rewriting **)

(*
  Uses conversions, see:
    L C Paulson, A higher-order implementation of rewriting,
    Science of Computer Programming 3 (1983), pages 119-149.
*)

fun check_conv ctxt msg thm thm' =
  let
    val thm'' = Thm.transitive thm thm' handle THM _ =>
      let
        val nthm' =
          Thm.transitive (Thm.symmetric (Drule.beta_eta_conversion (Thm.lhs_of thm'))) thm'
      in Thm.transitive thm nthm' handle THM _ =>
           let
             val nthm =
               Thm.transitive thm (Drule.beta_eta_conversion (Thm.rhs_of thm))
           in Thm.transitive nthm nthm' end
      end
    val _ = if msg then cond_tracing ctxt (fn () => print_thm0 ctxt "SUCCEEDED" thm') else ();
  in SOME thm'' end
  handle THM _ =>
    let
      val _ $ _ $ prop0 = Thm.prop_of thm;
      val _ =
        cond_tracing ctxt (fn () =>
          print_thm0 ctxt "Proved wrong theorem (bad subgoaler?)" thm' ^ "\n" ^
          print_term ctxt "Should have proved:" prop0);
    in NONE end;


(* mk_procrule *)

fun mk_procrule ctxt thm =
  let
    val (prems, lhs, elhs, rhs, _) = decomp_simp thm
    val thm' = Thm.close_derivation \<^here> thm;
  in
    if rewrite_rule_extra_vars prems lhs rhs
    then (cond_warning ctxt (fn () => print_thm0 ctxt "Extra vars on rhs:" thm); [])
    else
      [mk_rrule2 {thm = thm', name = Thm_Name.empty, lhs = lhs, elhs = elhs, perm = false,
        relation = NONE}]
  end;


(* rewritec: conversion to apply the meta simpset to a term *)

(*Since the rewriting strategy is bottom-up, we avoid re-normalizing already
  normalized terms by carrying around the rhs of the rewrite rule just
  applied. This is called the `skeleton'. It is decomposed in parallel
  with the term. Once a Var is encountered, the corresponding term is
  already in normal form.
  skel0 is a dummy skeleton that is to enforce complete normalization.*)

val skel0 = Bound 0;
val skel_fun = fn skel $ _ => skel | _ => skel0;
val skel_arg = fn _ $ skel => skel | _ => skel0;
val skel_body = fn Abs (_, _, skel) => skel | _ => skel0;

(*Use rhs as skeleton only if the lhs does not contain unnormalized bits.
  The latter may happen iff there are weak congruence rules for constants
  in the lhs.*)

fun weak_cong weak lhs =
  if null weak then false  (*optimization*)
  else exists_subterm
    (fn Const (a, _) => member (op =) weak (true, a)
      | Free (a, _) => member (op =) weak (false, a)
      | _ => false) lhs

fun uncond_skel ((_, weak), congprocs, (lhs, rhs)) =
  if weak_cong weak lhs then skel0
  else if Net.is_empty congprocs then rhs  (*optimization*)
  else if exists (is_weak_congproc o procedure_kind) (Net.match_term congprocs lhs) then skel0
  else rhs;

(*Behaves like unconditional rule if rhs does not contain vars not in the lhs.
  Otherwise those vars may become instantiated with unnormalized terms
  while the premises are solved.*)

fun cond_skel (args as (_, _, (lhs, rhs))) =
  if Vars.subset (vars_set rhs, vars_set lhs) then uncond_skel args
  else skel0;


(** extended_cong: relations of positions, results, marks **)

(* the relation of a position *)

(*a member: an instance of a registered relation, made only by member_of*)
type member =
 {rel: cterm,                    (*the instance*)
  refl: thm,                     (*rel ?x ?x, its conditions discharged, ?x above maxidx*)
  trans: thm,                    (*its transitivity, conditions discharged*)
  of_eq: cterm * cterm -> thm,   (*(t, u) gives  t \<equiv> u \<Longrightarrow> rel t u*)
  refl_at: cterm -> thm,         (*t gives  rel t t*)
  trans_at: cterm * cterm * cterm -> thm,
                                 (*(a, b, c) gives  rel a b \<Longrightarrow> rel b c \<Longrightarrow> rel a c*)
  dep: term list};               (*the locally assumed hypotheses refl and trans rest on*)

(*[]: \<equiv>.  One member: that instance.  Several (way M, a group's join): in the order
  Cong_Entailment.join returns them*)
type rel = member list;

(*what a mark records for the relation of a position (not \<equiv>): its member, or for several
  members one term of the head "extended_cong join", which no relation has*)
fun rel_term [n: member] = Thm.term_of (#rel n)
  | rel_term rel =
      Term.list_comb (Const ("extended_cong join", dummyT), map (Thm.term_of o #rel) rel);

(*f holds for a member of the relation a mark records*)
fun exists_member f key =
  (case head_of key of
    Const ("extended_cong join", _) => exists f (snd (strip_comb key))
  | _ => f key);

fun same_member (n1: member, n2: member) =
  pointer_eq (n1, n2) orelse Thm.term_of (#rel n1) aconv Thm.term_of (#rel n2);


(* marks *)

(*the knowledge handed down with a subterm (as two arguments skel, ext), and the mark handed back
  up with a result (Mark (skel, ext)); a mark never enters a theorem*)
datatype ext =
    Today                     (*skel is today's skeleton: skel0 fresh, a Var plain*)
  | Env of mark Vars.table    (*skel is part of a right side; a Var is read in the table,
                                plain when absent*)
  | Open of form              (*skel = skel0; no claim at the root; the parts as the form says*)
  | Done of node              (*skel = skel0; a recorded mark*)
  | Kept of mark              (*skel = skel0; a leaf of the post-processing walk*)
and form =
    Parts_plain               (*the parts are those a plain mark of this term gives*)
  | App of mark * mark        (*function part, argument*)
  | Body of mark              (*the body of an abstraction*)
and mark = Mark of term * ext (*a datatype, not a pair: a pair argument of Same, Kept, Skip would
                                be packed into the constructor's cell and rebuilt by a match*)
withtype node =
 {rels: term list,            (*the relations at which this very term is known to make no step
                                here (MQ 2.8); [] when it was left at \<equiv>*)
  eq_complete: bool,          (*simplifying the term at \<equiv> also makes no step*)
  descent: bool,              (*today's descent handled the node*)
  dep: term list,             (*assumed propositions the decisions below rest on*)
  prems: thm list,            (*prems_of where the mark was made*)
  form: form};

val dVar = Var (("", 0), dummyT);

(*marks are compared by pointer: a value read from a reference is one object, which the
  optimiser cannot copy into each use as it may copy a constant*)
fun shared x = ! (Unsynchronized.ref x);

val fresh = shared (Mark (skel0, Today));  (*nothing known: today's skel0*)
val plain = shared (Mark (dVar, Today));   (*simplified at \<equiv>, nothing recorded: today's Var*)

fun is_plain m = pointer_eq (m, plain);

fun app m1 m2 =
  if is_plain m1 andalso is_plain m2 then plain else Mark (skel0, Open (App (m1, m2)));
fun body m = if is_plain m then plain else Mark (skel0, Open (Body m));
fun imp_mark mA mB = app (app plain mA) mB;

val app_plain = shared (App (plain, plain));
val app_fresh = shared (App (fresh, fresh));

fun all_plain Parts_plain = true
  | all_plain (App (m1, m2)) = is_plain m1 andalso is_plain m2
  | all_plain (Body m) = is_plain m;

fun kept_arg (App (_, Mark (_, Kept _))) = true
  | kept_arg _ = false;

fun map_form f (App (m1, m2)) = App (f m1, f m2)
  | map_form f (Body m) = Body (f m)
  | map_form _ Parts_plain = Parts_plain;

(*the walk's result, along its spine*)
fun unkept (Mark (_, Kept m)) = m
  | unkept (m as Mark (_, Open (App (f, a)))) =
      let val f' = unkept f and a' = unkept a
      in if pointer_eq (f', f) andalso pointer_eq (a', a) then m else app f' a' end
  | unkept m = m;

(*check_3: the predicate of 6.3 (e), along the spine*)
fun arg_holds_at_eq m =
  is_plain m orelse
  (case m of
    Mark (_, Done {rels, eq_complete, ...}) => null rels orelse eq_complete
  | Mark (_, Open (Body m')) => arg_holds_at_eq m'
  | Mark (_, Kept _) => true
  | _ => false);

fun holds_at_eq m =
  is_plain m orelse
  (case m of
    Mark (_, Open (App (f, a))) => arg_holds_at_eq a andalso holds_at_eq f
  | _ => arg_holds_at_eq m);

fun mark_deps (Mark (_, Done {dep, ...})) = dep
  | mark_deps (Mark (_, Open form)) = form_deps form
  | mark_deps (Mark (_, Kept m)) = mark_deps m
  | mark_deps _ = []
and form_deps (App (m1, m2)) = mark_deps m1 @ mark_deps m2
  | form_deps (Body m) = mark_deps m
  | form_deps Parts_plain = [];


(* results *)

(*thm: S lhs rhs, S = #rel member*)
type step = {member: member, thm: thm, lhs: cterm, rhs: cterm};

(*steps in their order with both ends at hand, so that joining two costs nothing: one, or
  the first, those between, the last*)
datatype inner = No_inner | Inner of step | Inners of inner * inner;
datatype steps = Single of step | Ends of step * inner * step;

fun first_step (Single s) = s
  | first_step (Ends (s, _, _)) = s;

fun last_step (Single s) = s
  | last_step (Ends (_, _, s)) = s;

fun map_first_step f (Single s) = Single (f s)
  | map_first_step f (Ends (a, i, z)) = Ends (f a, i, z);

fun map_last_step f (Single s) = Single (f s)
  | map_last_step f (Ends (a, i, z)) = Ends (a, i, f z);

fun inners No_inner i = i
  | inners i No_inner = i
  | inners i1 i2 = Inners (i1, i2);

fun steps_list (Single s) = [s]
  | steps_list (Ends (a, i, z)) =
      let
        fun add No_inner acc = acc
          | add (Inner s) acc = s :: acc
          | add (Inners (i1, i2)) acc = add i1 (add i2 acc);
      in a :: add i [z] end;

datatype result =
    Same of mark                (*the term is unchanged; its mark*)
  | Eq of thm * mark            (*t \<equiv> t'; the mark of t'*)
  | Steps of steps * mark;      (*t S1 t1 ... Sk t', k >= 1, each in one member; the mark of t'*)

val same_plain = shared (Same plain);    (*today's NONE*)

fun same m = if is_plain m then same_plain else Same m;

fun mark_of (Same m) = m
  | mark_of (Eq (_, m)) = m
  | mark_of (Steps (_, m)) = m;

fun is_same (Same _) = true
  | is_same _ = false;

fun rhs_of t (Same _) = t
  | rhs_of _ (Eq (th, _)) = Thm.rhs_of th
  | rhs_of _ (Steps (steps, _)) = #rhs (last_step steps);

fun with_mark (r as Same m0) m = if pointer_eq (m0, m) then r else same m
  | with_mark (r as Eq (th, m0)) m = if pointer_eq (m0, m) then r else Eq (th, m)
  | with_mark (r as Steps (steps, m0)) m = if pointer_eq (m0, m) then r else Steps (steps, m);

fun of_option NONE m = same m
  | of_option (SOME th) m = Eq (th, m);

(*th as a theorem of exactly ct: the same proposition, or the same after beta-eta*)
fun conform ct th =
  let val t = Thm.term_of ct and p = Thm.prop_of th in
    if p aconv t then SOME th
    else if Envir.beta_eta_contract p aconv Envir.beta_eta_contract t then
      SOME (Thm.equal_elim (Thm.symmetric (Drule.beta_eta_conversion ct))
        (Thm.equal_elim (Drule.beta_eta_conversion (Thm.cprop_of th)) th))
    else NONE
  end;

(*th as a theorem of ct when it states it up to beta-eta; else th itself*)
fun fit ct th = the_default th (conform ct th);

(*Thm.implies_elim with the minor premise taken up to beta-eta: a rule instance keeps the
  term's subterms as they are (an eta-redex in a relation's parameter, an argument its pattern
  matched only up to eta), a member's theorems are about the beta-eta normal relation*)
fun implies_elim_fit th1 th2 =
  Thm.implies_elim th1 th2
    handle THM _ => Thm.implies_elim th1 (fit (Thm.cprem_of th1 1) th2);

fun implies_elim_list_fit th ths = fold (fn th2 => fn th1 => implies_elim_fit th1 th2) ths th;

(*t \<equiv> u as a step of the member n*)
fun eq_step (n: member) th =
  let val (ct, cu) = Thm.dest_equals (Thm.cprop_of th)
  in {member = n, thm = Thm.implies_elim (#of_eq n (ct, cu)) th, lhs = ct, rhs = cu} end;

fun trans_step ({member, thm = th1, lhs, rhs = mid}: step) ({thm = th2, rhs, ...}: step) : step =
  {member = member, lhs = lhs, rhs = rhs,
    thm = implies_elim_fit (implies_elim_fit (#trans_at member (lhs, mid, rhs)) th1) th2};

(*an \<equiv> piece next to a step, or two neighbouring steps of one member: joined by its of_eq
  and trans; steps of two members stay apart (F2.2)*)
fun join_steps (Eq (th, _)) (Steps (ss, m)) =
      Steps (map_first_step (fn s => trans_step (eq_step (#member s) th) s) ss, m)
  | join_steps (Steps (ss, _)) (Eq (th, m)) =
      Steps (map_last_step (fn s => trans_step s (eq_step (#member s) th)) ss, m)
  | join_steps (Steps (ss1, _)) (Steps (ss2, m)) =
      let val s1 = last_step ss1 and s2 = first_step ss2 in
        if same_member (#member s1, #member s2) then
          let val s = trans_step s1 s2 in
            Steps
             (case (ss1, ss2) of
                (Single _, _) => map_first_step (K s) ss2
              | (_, Single _) => map_last_step (K s) ss1
              | (Ends (a, i1, _), Ends (_, i2, z)) =>
                  Ends (a, inners i1 (inners (Inner s) i2), z), m)
          end
        else
          Steps
           (case (ss1, ss2) of
              (Single a, Single z) => Ends (a, No_inner, z)
            | (Single a, Ends (b, i, z)) => Ends (a, inners (Inner b) i, z)
            | (Ends (a, i, y), Single z) => Ends (a, inners i (Inner y), z)
            | (Ends (a, i1, y), Ends (b, i2, z)) =>
                Ends (a, inners i1 (inners (Inner y) (inners (Inner b) i2)), z), m)
      end
  | join_steps _ _ = raise Fail "join_steps";

(*at \<equiv> only the first three clauses are reachable: today's transitive1/2*)
fun compose (Same _) r = r
  | compose (r1 as Eq (th1, m1)) (Same m) = if pointer_eq (m1, m) then r1 else Eq (th1, m)
  | compose (Eq (th1, _)) (Eq (th2, m)) = Eq (Thm.transitive th1 th2, m)
  | compose (r1 as Steps (steps, m1)) (Same m) =
      if pointer_eq (m1, m) then r1 else Steps (steps, m)
  | compose r1 r2 = join_steps r1 r2;

fun eq_then th (Same m) = Eq (th, m)
  | eq_then th (Eq (th2, m)) = Eq (Thm.transitive th th2, m)
  | eq_then th r = join_steps (Eq (th, plain)) r;

fun eq_opt_then NONE r = r
  | eq_opt_then (SOME th) r = eq_then th r;


(* what a call of rewrite_cterm carries, and its cache *)

(*an answer of the engine (Cong_Entailment.entailment)*)
type entailment =
 {member: int, conditions: term list, hyps: term list, thm: cterm * cterm -> thm};

(*way M, the plan of a merge (F5.5)*)

(*how a run in a member of a group's relation is lifted: the taken rule (its index), its
  premise for the argument, the conversion from the member to that premise's relation*)
type lifting = {taken: int, premise: premise, conv: (cterm * cterm -> thm) option};

type pass =
 {arg: int,
  first: int * premise,    (*the group's first premise in the visiting order: its hypotheses*)
  rel: rel,                (*the group's relation*)
  lifting: lifting list,   (*per member; for \<equiv> one*)
  hyp_args: int list};     (*the other arguments whose placeholder its hypotheses mention*)

datatype 'a record =
    Theorem of 'a * term list        (*valid where these assumed propositions are assumed*)
  | Answer of 'a * int * int         (*valid under exactly this set of assumed propositions
                                       (its number in this call) and at this depth*)

type cache =
 {conditions: thm option record list Termtab.table,    (*key: the condition, beta-eta contracted*)
  normal_forms: thm option record list Termtab.table,  (*key: the relation*)
  members: member option record list Termtab.table,    (*key: the relation term*)
  joins: (term list * entailment list) Termtab.table,  (*key: the input list as a term*)
  rthms: (thm * (cterm * cterm) * bool) Inttab.table,
    (*incremented extended rules with the two sides of their conclusion, by id*)
  assumed: (thm list * term list * int) option,
    (*memo: the last prems_of list, its assumed propositions sorted by fast_term_ord, and the
      number of that set*)
  covers: (thm list * thm list * term list) option,
    (*memo: a pair of premise lists (a mark's, here) and the propositions of the second that
      the first does not hold*)
  memos:
    term list option record list Termtab.table *      (*entails_here; key: the two relations*)
    (pass list * term list) record list Termtab.table *
      (*merge_plan; key: the taken rules with what their frames read of the node*)
    int Termtab.table};
      (*the sets of assumed propositions met in this call, numbered; key: the set as a term*)

fun make_cache (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) : cache =
  {conditions = conditions, normal_forms = normal_forms, members = members, joins = joins,
    rthms = rthms, assumed = assumed, covers = covers, memos = memos};

fun map_cache f
    ({conditions, normal_forms, members, joins, rthms, assumed, covers, memos}: cache) =
  make_cache (f (conditions, normal_forms, members, joins, rthms, assumed, covers, memos));

val empty_cache =
  make_cache (Termtab.empty, Termtab.empty, Termtab.empty, Termtab.empty, Inttab.empty, NONE,
    NONE, (Termtab.empty, Termtab.empty, Termtab.empty));

fun put_cache_assumed assumed =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, _, covers, memos) =>
    (conditions, normal_forms, members, joins, rthms, assumed, covers, memos));

fun put_cache_covers covers =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, _, memos) =>
    (conditions, normal_forms, members, joins, rthms, assumed, covers, memos));

fun map_cache_conditions f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (f conditions, normal_forms, members, joins, rthms, assumed, covers, memos));

fun map_cache_normal_forms f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (conditions, f normal_forms, members, joins, rthms, assumed, covers, memos));

fun map_cache_members f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (conditions, normal_forms, f members, joins, rthms, assumed, covers, memos));

fun map_cache_joins f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (conditions, normal_forms, members, f joins, rthms, assumed, covers, memos));

fun map_cache_rthms f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (conditions, normal_forms, members, joins, f rthms, assumed, covers, memos));

fun map_cache_memos f =
  map_cache (fn (conditions, normal_forms, members, joins, rthms, assumed, covers, memos) =>
    (conditions, normal_forms, members, joins, rthms, assumed, covers, f memos));

type run =
 {prover: Proof.context -> thm -> thm option,   (*rewrite_cterm's prover*)
  maxidx: int,                                  (*of the term being simplified*)
  cache: cache Unsynchronized.ref,              (*one per call, never in a context*)
  eq_conv: Proof.context -> conv,               (*this call's own traversal at \<equiv>*)
  stats: Simp_Stats.T option,                   (*the counters; NONE: not counting*)
  merge: bool};                                 (*simp_extended_cong_merge*)

fun update_cache (run: run) f = #cache run := f (! (#cache run));

fun tick (run: run) counter = Simp_Stats.tick (#stats run) counter;


(* what a selection gives (way S: MQ 2.2) *)

datatype target =
    To_Eq                                       (*the conclusion relation is \<equiv>*)
  | Into of member * (cterm * cterm -> thm) option
      (*the member it reaches; NONE: the conclusion is that member; SOME f: f (t, u) gives
        kappa t u \<Longrightarrow> N t u with every condition discharged*)

(*th: kappa L R, the conclusion of a rule instance, as the result at the position*)
fun target_result To_Eq _ th = Eq (th, plain)
  | target_result (Into (n, opt_f)) (cL, cR) th =
      Steps (Single {member = n, lhs = cL, rhs = cR,
        thm = (case opt_f of NONE => th | SOME f => implies_elim_fit (f (cL, cR)) th)}, plain);

datatype arg_use =
    Frozen                                      (*the rule gives the argument no premise*)
  | Fill of premise * rel                       (*dominated (MQ 2.4): discharged by refl*)
  | Enter of premise * rel;                     (*simplified at rel under its hypotheses*)

type taken =
 {rule: ext_cong,
  rthm: thm,                                    (*incremented above maxidx, cached by id*)
  sides: cterm * cterm,                         (*the two sides of rthm's conclusion*)
  inst: ctyp TVars.table * cterm Vars.table,    (*from Thm.match and the position match*)
  conds: thm list,                              (*proved, in the order of #conds*)
  args: arg_use list,                           (*per argument*)
  hyp_args: int list,                           (*arguments the hyps of its entered premises
                                                  mention*)
  target: target};

type report =
 {eq_matched: bool,      (*a rule of to_eq had its left side match the node*)
  dep: term list};       (*the locally assumed hypotheses of every theorem the selection used*)

fun entered ({args, ...}: taken) =
  map_filter I (map_index (fn (i, Enter _) => SOME i | _ => NONE) args);


(* reading a plain mark *)

fun weak_node ctxt u =
  let val Simpset (_, {congs = (_, weak), procs = (_, congprocs), ...}) = simpset_of ctxt in
    (case cong_name (head_of u) of SOME a => member (op =) weak a | NONE => false) orelse
    (not (Net.is_empty congprocs) andalso
      exists (is_weak_congproc o procedure_kind) (Net.match_term congprocs u))
  end;

(*a rule of the head's to_eq matches u: a simplification may have taken it here*)
fun eq_node (run: run) ctxt u =
  let val Simpset (_, {ext_congs = (tab, heads), ...}) = simpset_of ctxt in
    not (null heads) andalso
    (case cong_name (head_of u) of
      SOME a =>
        member (op =) heads a andalso
        (case Congtab.lookup tab a of
          SOME ({to_eq, ...}: ext_entry) =>
            (*under a binder of a rule's left side u has loose bound variables, which a
              match cannot take: then any retrieved rule counts*)
            (case Item_Net.retrieve_matching to_eq (Envir.eta_contract u) of
              [] => false
            | rules =>
                Term.is_open u orelse
                exists (fn rule: ext_cong =>
                  Pattern.matches (Proof_Context.theory_of ctxt) (#lhs rule, u)) rules)
        | NONE => false)
    | NONE => false)
  end;

(*the same for every part of u*)
fun plain_parts run ctxt u =
  if weak_node ctxt u orelse eq_node run ctxt u then fresh else plain;

(*a head of the list below the root of a rule's left side*)
fun eq_head_below_root [] _ = false
  | eq_head_below_root heads lhs =
      exists (exists_subterm
        (fn Const (a, _) => member (op =) heads (true, a)
          | Free (a, _) => member (op =) heads (false, a)
          | _ => false)) (snd (strip_comb lhs));


(* the knowledge of the parts of a node u, given its knowledge *)

fun form_fun _ _ _ (App (f, _)) = f
  | form_fun run ctxt u Parts_plain = plain_parts run ctxt u
  | form_fun _ _ _ (Body _) = fresh;

fun form_arg _ _ _ (App (_, a)) = a
  | form_arg run ctxt u Parts_plain = plain_parts run ctxt u
  | form_arg _ _ _ (Body _) = fresh;

fun form_body _ _ _ (Body m) = m
  | form_body run ctxt u Parts_plain = plain_parts run ctxt u
  | form_body _ _ _ (App _) = fresh;

(*a Var of today's skeleton is a plain mark, whose parts are those of 6.2; a Var of an Env is
  read in its table*)
fun know_part part skel_part run ctxt u skel ext =
  (case ext of
    Today =>
      if is_Var skel then part run ctxt u Parts_plain else Mark (skel_part skel, ext)
  | Env tab =>
      if is_Var skel then
        (case Vars.lookup tab (dest_Var skel) of
          SOME (Mark (s, e)) => know_part part skel_part run ctxt u s e
        | NONE => part run ctxt u Parts_plain)
      else Mark (skel_part skel, ext)
  | Open form => part run ctxt u form
  | Done {form, ...} => part run ctxt u form
  | Kept _ => fresh);

val know_fun = know_part form_fun skel_fun;
val know_arg = know_part form_arg skel_arg;
val know_body = know_part form_body skel_body;

(*the beta-redex a higher-order pattern variable leaves keeps the mark of the body*)
fun know_beta (Var v $ _) (Env tab) =
      (case Vars.lookup tab v of
        SOME (Mark (_, Open (Body m))) => m
      | SOME (Mark (_, Done {form = Body m, ...})) => m
      | _ => fresh)
  | know_beta _ _ = fresh;

(*the knowledge of the n premises and of the conclusion of an implication u*)
fun imp_parts run ctxt u n skel ext =
  if n = 0 then ([], Mark (skel, ext))
  else
    (case u of
      (f as Const ("Pure.imp", _) $ _) $ b =>
        let
          val Mark (fs, fe) = know_fun run ctxt u skel ext;
          val prem = know_arg run ctxt f fs fe;
          val Mark (rs, re) = know_arg run ctxt u skel ext;
          val (prems, concl) = imp_parts run ctxt b (n - 1) rs re;
        in (prem :: prems, concl) end
    | _ => raise Fail "imp_parts");


(* hypotheses: entering, and the validity of a recorded mark *)

(*what records no premises is forgotten*)
fun under_hyps (m as Mark (skel, ext)) =
  (case ext of
    Today => fresh
  | Env tab =>
      if is_Var skel then
        (case Vars.lookup tab (dest_Var skel) of
          SOME m' => under_hyps m'
        | NONE => fresh)
      else
        Mark (skel, Env (Term.fold_aterms
          (fn Var v =>
              Vars.update (v, (case Vars.lookup tab v of SOME m' => under_hyps m' | NONE => fresh))
            | _ => I) skel Vars.empty))
  | Open Parts_plain => fresh
  | Open form => Mark (skel0, Open (map_form under_hyps form))
  | Done _ => m
  | Kept m' => under_hyps m');

(*the assumed propositions of the premises of ctxt, sorted, and the number of that set in
  this call (equal sets have one number, so a record is tested by comparing two numbers);
  memoised by the premise list*)
fun assumed_here (run: run) ctxt =
  let
    val prems = prems_of ctxt;
    fun compute () =
      let
        val props = sort_distinct Term_Ord.fast_term_ord (assumed_props_of prems);
        val key = Term.list_comb (Const ("extended_cong assumed", dummyT), props);
        val id =
          (case Termtab.lookup (#3 (#memos (! (#cache run)))) key of
            SOME id => id
          | NONE =>
              let
                val id = serial ();
                val _ =
                  update_cache run
                    (map_cache_memos (fn (a, b, sets) => (a, b, Termtab.update (key, id) sets)));
              in id end);
      in update_cache run (put_cache_assumed (SOME (prems, props, id))); (props, id) end;
  in
    (case #assumed (! (#cache run)) of
      SOME (prems', props, id) => if pointer_eq (prems', prems) then (props, id) else compute ()
    | NONE => compute ())
  end;

fun assumed_props run ctxt = #1 (assumed_here run ctxt);

fun dep_assumed run ctxt dep =
  null dep orelse
    let val props = assumed_props run ctxt
    in forall (member (op aconv) props) dep end;

(*the node's own dep and its parts' deps, as far as assumed at the node*)
fun assumed_part run ctxt own_dep form =
  (case own_dep @ form_deps form of
    [] => []
  | deps =>
      let val props = assumed_props run ctxt
      in distinct (op aconv) (filter (member (op aconv) props) deps) end);

(*xs is a tail of ys, by pointer*)
fun is_tail xs ys =
  pointer_eq (xs, ys) orelse (case ys of [] => false | _ :: ys' => is_tail xs ys');

(*the elements of ys before its tail xs, by pointer*)
fun tail_prefix xs ys =
  let
    fun walk acc zs =
      if pointer_eq (zs, xs) then SOME (rev acc)
      else (case zs of [] => NONE | z :: zs' => walk (z :: acc) zs');
  in walk [] ys end;

(*every premise held here is, as a proposition, held where the mark was made (check_7: the
  difference of two base lists memoised)*)
fun covers (run: run) made here =
  is_tail here made orelse
    let
      fun held ths th = exists (fn th' => Thm.prop_of th' aconv Thm.prop_of th) ths;
      fun from_memo (base1, base2, diff) =
        (case (tail_prefix base1 made, tail_prefix base2 here) of
          (SOME hs1, SOME hs2) =>
            SOME (forall (held made) hs2 andalso
              forall (fn p => exists (fn th => Thm.prop_of th aconv p) hs1) diff)
        | _ => NONE);
    in
      (case Option.mapPartial from_memo (#covers (! (#cache run))) of
        SOME b => b
      | NONE =>
          let val diff = map Thm.prop_of (filter_out (held made) here)
          in update_cache run (put_cache_covers (SOME (made, here, diff))); null diff end)
    end;


(* conditions, members, normal forms (F7.3-7.5, F2.1) *)

(*the first record valid here (F7.4): a theorem where its locally assumed propositions are
  assumed; any other answer under the same set of assumed propositions and the same depth*)
fun lookup_record run ctxt tab key =
  (case Termtab.lookup tab key of
    NONE => NONE
  | SOME records =>
      let
        fun valid (Theorem (x, dep)) = if dep_assumed run ctxt dep then SOME x else NONE
          | valid (Answer (x, id, depth)) =
              if depth = simp_depth ctxt andalso id = #2 (assumed_here run ctxt)
              then SOME x else NONE;
      in get_first valid records end);

(*the hypotheses that are among the propositions assumed here*)
fun locally_assumed run ctxt hyps =
  if null hyps then [] else filter (member (op aconv) (assumed_props run ctxt)) hyps;

fun answer_record run ctxt x = Answer (x, #2 (assumed_here run ctxt), simp_depth ctxt);

(*the newest records of a key first, and no more than 64: under ever new sets of assumed
  propositions the list of a key would grow without bound and every lookup would walk it; a
  record that is dropped is computed again when it is needed*)
fun add_record key record =
  Termtab.map_default (key, []) (fn records => record :: take 63 records);

fun check_proposition ctxt ct th =
  (case conform ct th of
    NONE =>
     (cond_tracing ctxt (fn () =>
        print_thm0 ctxt "Proved wrong theorem (bad subgoaler?)" th ^ "\n" ^
        print_term ctxt "Should have proved:" (Thm.term_of ct));
      NONE)
  | some => some);

(*R \<equiv> R', or NONE when R is in normal form: Cong_Entailment.normal_form with this call's
  traversal at \<equiv>, cached*)
fun normal_form (run: run) ctxt R =
  (case lookup_record run ctxt (#normal_forms (! (#cache run))) R of
    SOME eq => eq
  | NONE =>
      let
        val _ = tick run Simp_Stats.Normal_Forms;
        val eq = Cong_Entailment.normal_form ctxt (#eq_conv run) R;
        val _ =
          update_cache run (map_cache_normal_forms (add_record R (answer_record run ctxt eq)));
      in eq end);

fun normal_term R NONE = R
  | normal_term _ (SOME eq) = Thm.term_of (Thm.rhs_of eq);

(*R x y \<equiv> R' x y from R \<equiv> R', for variables x, y: both sides statements (beta-eta normal)*)
fun statement_eq eq (cx, cy) =
  Drule.fun_cong_rule (Drule.fun_cong_rule eq cx) cy
  |> Conv.fconv_rule (Conv.binop_conv Drule.beta_eta_conversion);

(*A \<Longrightarrow> B from A \<equiv> A', B \<equiv> B' and p: A' \<Longrightarrow> B' (up to beta-eta); nothing is assumed, so A
  and B may hold schematic variables, which Thm.assume refuses*)
fun convert_implication eA eB p =
  Thm.equal_elim (Drule.imp_cong_rule (Thm.symmetric eA) (Thm.symmetric eB))
    (fit (Drule.mk_implies (Thm.rhs_of eA, Thm.rhs_of eB)) p);

(*a condition  \<And>x y. A x y \<Longrightarrow> B x y  (F7.3 item 3), A and B registered relations or \<equiv>
  not mentioning x, y: the focused context, x and y, the premise A x y, A and B*)
fun entailment_condition ctxt ct =
  (case Thm.term_of ct of
    Const ("Pure.all", _) $ Abs (_, T, Const ("Pure.all", _) $ Abs (_, U,
        Const ("Pure.imp", _) $ _ $ _)) =>
      if T <> U then NONE
      else
        let val ((params, body), ctxt') = Variable.focus_cterm NONE ct ctxt in
          (case (params, Thm.term_of body) of
            ([(_, cx), (_, cy)], Const ("Pure.imp", _) $ prem $ concl) =>
              let
                val x = Thm.term_of cx and y = Thm.term_of cy;
                fun related t = t aconv x orelse t aconv y;
                fun read prop =
                  (case Cong_Entailment.read_statement ctxt' prop of
                    SOME (R, (a, b)) =>
                      if a aconv x andalso b aconv y andalso not (Term.exists_subterm related R)
                      then SOME R else NONE
                  | NONE => NONE);
              in
                (case (read prem, read concl) of
                  (SOME A, SOME B) => SOME (Thm.dest_arg1 body, (cx, cy), A, B)
                | _ => NONE)
              end
          | _ => NONE)
        end
  | _ => NONE);

(*the first n premises of th, each proved as a condition*)
fun discharge run ctxt n th =
  if n = 0 then SOME th
  else
    (case prove_condition run ctxt (Thm.cprem_of th 1) of
      SOME c => discharge run ctxt (n - 1) (Thm.implies_elim th c)
    | NONE => NONE)

(*the only constructor of a member (F2.1); NONE when a condition fails or the relation is
  no instance of a registered pattern*)
and member_of (run: run) ctxt cR =
  let val R = Thm.term_of cR in
    (case lookup_record run ctxt (#members (! (#cache run))) R of
      SOME m => m
    | NONE =>
        let
          val maxidx = Int.max (#maxidx run, Thm.maxidx_of_cterm cR);
          fun build () =
            (case (Cong_Entailment.reflexivity ctxt maxidx R,
                Cong_Entailment.transitivity ctxt maxidx R) of
              (SOME refl0, SOME trans0) =>
                (case discharge run ctxt (Thm.nprems_of refl0) refl0 of
                  NONE => NONE
                | SOME refl =>
                    (case discharge run ctxt (Thm.nprems_of trans0 - 2) trans0 of
                      NONE => NONE
                    | SOME trans =>
                        let
                          (*the related variables: rel ?a ?a, and rel ?x ?y, rel ?y ?z, rel ?x ?z*)
                          fun related t =
                            subtract (op =) (Term.add_vars R []) (Term.add_vars t []);
                          val a = (case related (Thm.concl_of refl) of [a] => a
                            | _ => raise THM ("member_of: reflexivity", 0, [refl]));
                          val (x, y, z) =
                            (case (related (Thm.prop_of trans |> Logic.strip_imp_prems |> hd),
                                related (Thm.concl_of trans)) of
                              ([v1, v2], [w1, w2]) =>
                                if v1 = w1 then (v1, v2, w2) else if v1 = w2 then (v1, v2, w1)
                                else if v2 = w1 then (v2, v1, w2) else (v2, v1, w1)
                            | _ => raise THM ("member_of: transitivity", 0, [trans]));
                        in
                          SOME {rel = cR, refl = refl, trans = trans,
                            of_eq = Cong_Entailment.entailment_of_reflexivity cR refl,
                            refl_at = fn ct =>
                              Thm.instantiate (TVars.empty, Vars.make1 (a, ct)) refl,
                            trans_at = fn (ca, cb, cc) =>
                              Thm.instantiate (TVars.empty, Vars.make3 (x, ca) (y, cb) (z, cc))
                                trans,
                            dep = locally_assumed run ctxt (Thm.hyps_of refl @ Thm.hyps_of trans)}
                        end))
            | _ => NONE);
          val _ = tick run Simp_Stats.Refl_Trans_Proofs;
          val result: member option =
            Simp_Stats.timed (#stats run) Simp_Stats.Refl_Trans_Time build;
          val record =
            (case result of
              SOME m => Theorem (result, #dep m)
            | NONE => (tick run Simp_Stats.Refl_Trans_Failures; answer_record run ctxt NONE));
          val _ = update_cache run (map_cache_members (add_record R record));
        in result end)
  end

(*the theorem of an entailment-shaped condition, at depth + 1: the route starts no
  simplification (F7.3 item 3)*)
and prove_entailment run ctxt (cprem, (cx, cy), A, B) =
  let
    val ctxt1 = inc_simp_depth ctxt;
    (*A x y \<Longrightarrow> B x y from the normal-form equations and a theorem of A' x y \<Longrightarrow> B' x y,
      NONE when A' and B' are the same*)
    fun lift eqA eqB opt_th =
      let
        val eA = (case eqA of SOME eq => statement_eq eq (cx, cy) | NONE => Thm.reflexive cprem);
        val p = (case opt_th of SOME th => th | NONE => Thm.trivial (Thm.rhs_of eA));
        val eB =
          (case eqB of
            SOME eq => statement_eq eq (cx, cy)
          | NONE => Thm.reflexive (Thm.dest_arg (Thm.cprop_of p)));
      in convert_implication eA eB p end;
    val normal = normal_term;
    val result =
      if A aconv B then SOME (Thm.trivial cprem)
      else if is_eq_relation A then
        Option.map (fn {of_eq, ...}: member => of_eq (cx, cy))
          (member_of run ctxt1 (Thm.cterm_of ctxt B))
      else if is_eq_relation B then NONE
      else
        let
          val eqA = normal_form run ctxt A and eqB = normal_form run ctxt B;
          val A' = normal A eqA and B' = normal B eqB;
        in
          if A' aconv B' then SOME (lift eqA eqB NONE)
          else
            (tick run Simp_Stats.Engine_Questions;
             case Cong_Entailment.entailed ctxt [B'] [A'] of
              [Cong_Entailment.Entails e] =>
                proved_path run ctxt1 e (cx, cy) |> Option.map (lift eqA eqB o SOME)
            | _ => NONE)
        end;
  in Option.map (Thm.forall_intr cx o Thm.forall_intr cy) result end

(*an engine path with its conditions proved (first, then each of the ties), at (cx, cy); with
  the member it ends at*)
and proved_member_path run ctxt {first, ties} (cx, cy) =
  let
    fun path ({member, conditions, thm, ...}: Cong_Entailment.entailment) =
      Option.map (pair member) (discharge run ctxt (length conditions) (thm (cx, cy)));
  in (case path first of SOME x => SOME x | NONE => get_first path (ties ())) end

and proved_path run ctxt e xy = Option.map #2 (proved_member_path run ctxt e xy)

(*conditions of extended cong rules, reflexivity and transitivity instances, engine paths
  (F7.3): the depth limit, the cache, an entailment by the engine, the slot, the prover; the
  theorem counts only if it states the condition asked*)
and prove_condition (run: run) ctxt ct =
  if simp_depth ctxt > Config.get ctxt simp_depth_limit then NONE
  else
    let val key = Envir.beta_eta_contract (Thm.term_of ct) in
      (case lookup_record run ctxt (#conditions (! (#cache run))) key of
        SOME answer =>
          (*the answer states the first request, equal to ct up to beta-eta*)
          (tick run Simp_Stats.Condition_Cache_Hits; Option.mapPartial (conform ct) answer)
      | NONE =>
          let
            val _ = tick run Simp_Stats.Condition_Proofs;
            fun slot_or_prover () =
              (case find_first (fn (_, {accepts, ...}: condition_solver) => accepts ctxt key)
                  (condition_solvers_of ctxt) of
                SOME (_, {solve = SOME solve, ...}) => solve ctxt ct
              | _ => #prover run ctxt (Thm.trivial ct));
            fun prove () =
              (case
                (case entailment_condition ctxt ct of
                  SOME e => prove_entailment run ctxt e
                | NONE => NONE) of
                SOME th => SOME th
              | NONE => slot_or_prover ())
              |> Option.mapPartial (check_proposition ctxt ct);
            val result = Simp_Stats.timed (#stats run) Simp_Stats.Condition_Time prove;
            val record =
              (case result of
                SOME th => Theorem (result, locally_assumed run ctxt (Thm.hyps_of th))
              | NONE => (tick run Simp_Stats.Condition_Failures; answer_record run ctxt NONE));
            val _ = update_cache run (map_cache_conditions (add_record key record));
          in result end)
    end;


(* relations compared at a place (F5.1 step 3, F5.2, F7.5) *)

(*a relation instance, beta-eta normal as the engine keeps relations (a value matched in the
  term may be an eta-redex); the same term when it is normal already; applied to the
  instantiation alone it prepares it once for several relations*)
fun inst_relation (instT, insts) =
  let val inst = (TVars.map (K Thm.typ_of) instT, Vars.map (K Thm.term_of) insts)
  in fn R => Envir.beta_eta_contract (Term_Subst.instantiate inst R) end;

fun incr_var inc ((x, i), T) = ((x, i + inc), Logic.incr_tvar inc T);

(*an environment from matching a rule's relation against a position's: it may bind the rule's
  own variables, which lie above maxidx; the term's variables are constants to every match
  (F5.1 step 2, F7.1 step 2).  The match binds a variable of the term that stands under a
  binder to its own eta-expansion: that is the variable itself*)
fun own_env maxidx (tyenv, tenv) =
  Vartab.forall (fn (ai as (_, i), (S, T)) => i > maxidx orelse T = TVar (ai, S)) tyenv andalso
  Vartab.forall (fn (xi as (_, i), (T, u)) =>
    i > maxidx orelse Envir.eta_contract u aconv Var (xi, T)) tenv;

(*an instantiation extended by a match of its remaining variables (a position-fixed relation)*)
fun extend_inst ctxt (tyenv, tenv) (instT, insts) =
  let
    val normT = Envir.norm_type tyenv;
    val instT' =
      Vartab.fold (fn (ai, (S, T)) => TVars.update ((ai, S), Thm.ctyp_of ctxt (normT T))) tyenv
        instT;
    val insts' =
      if Vartab.is_empty tyenv then insts
      else Vars.build (Vars.fold (fn ((xi, T), ct) => Vars.update ((xi, normT T), ct)) insts);
  in
    (instT', Vartab.fold (fn (xi, (T, u)) =>
      Vars.update ((xi, normT T), Thm.cterm_of ctxt u)) tenv insts')
  end;

(*two new free variables of the type the relations relate*)
fun related_frees ctxt Rs =
  let
    val T = Term.domain_type (Term.fastype_of (hd Rs));
    val [x, y] = Name.invent (fold Term.declare_free_names Rs (Variable.names_of ctxt)) "x" 2;
  in (Free (x, T), Free (y, T)) end;

(*(j, f, dep) with f (t, u):  kappa t u \<Longrightarrow> N_j t u,  from the normal-form equation
  of kappa, a way from kappa' x y to some N_j' x y, and the normal-form equation of N_j (F7.5
  item 4: made once about two variables, instantiated at each use); Ns: the relations N_j with
  their equations; dep: the locally assumed hypotheses used.  NONE: the way fails*)
fun into_fn run ctxt kappa eqK (Ns: (term * thm option) list) reach =
  let
    val (fx, fy) = related_frees ctxt (kappa :: map #1 Ns);
    val (cx, cy) = (Thm.cterm_of ctxt fx, Thm.cterm_of ctxt fy);
    val eK =
      (case eqK of
        SOME eq => statement_eq eq (cx, cy)
      | NONE => Thm.reflexive (Thm.cterm_of ctxt (Envir.beta_eta_contract (kappa $ fx $ fy))));
  in
    reach (cx, cy) (Thm.rhs_of eK) |> Option.map (fn (j, p) =>
      let
        val eN =
          (case #2 (nth Ns j) of
            SOME eq => statement_eq eq (cx, cy)
          | NONE => Thm.reflexive (Thm.dest_arg (Thm.cprop_of p)));
        val th = convert_implication eK eN p;
        val idx = Thm.maxidx_of th + 1;
        val (x, T) = dest_Free fx and (y, _) = dest_Free fy;
        val th' = Thm.generalize (Names.empty, Names.make2_set x y) idx th;
      in
        (j, fn (ct, cu) =>
          Thm.instantiate (TVars.empty, Vars.make2 (((x, idx), T), ct) (((y, idx), T), cu)) th',
         locally_assumed run ctxt (Thm.hyps_of th))
      end)
  end;

(*the ways of into_fn, from kappa' x y to some N_j' x y: straight to the member j; an engine
  path with its conditions proved*)
fun reach_member j _ ck = SOME (j, Thm.trivial ck);

fun reach_path run ctxt e xy _ = proved_member_path run ctxt e xy;

(*A entails B here (F5.2), with the locally assumed hypotheses of what was used*)
fun entails_here run ctxt A B : term list option =
  if A aconv B then SOME []
  else if is_eq_relation B then NONE
  else if is_eq_relation A then Option.map #dep (member_of run ctxt (Thm.cterm_of ctxt B))
  else
    let val key = Term.list_comb (Const ("extended_cong entails", dummyT), [A, B]) in
      (case lookup_record run ctxt (#1 (#memos (! (#cache run)))) key of
        SOME answer => answer
      | NONE =>
          let
            val eqA = normal_form run ctxt A and eqB = normal_form run ctxt B;
            val A' = normal_term A eqA and B' = normal_term B eqB;
            val deps =
              locally_assumed run ctxt (maps Thm.hyps_of (the_list eqA @ the_list eqB));
            val answer =
              if A' aconv B' then SOME deps
              else
                (tick run Simp_Stats.Engine_Questions;
                 case Cong_Entailment.entailed ctxt [B'] [A'] of
                  [Cong_Entailment.Entails e] =>
                    let val (fx, fy) = related_frees ctxt [A', B'] in
                      proved_path run ctxt e (Thm.cterm_of ctxt fx, Thm.cterm_of ctxt fy)
                      |> Option.map (fn th => deps @ locally_assumed run ctxt (Thm.hyps_of th))
                    end
                | _ => NONE);
            (*a proved entailment holds where its hypotheses are assumed; a failure is kept
              for this set of assumed propositions and this depth only (F7.4)*)
            val record =
              (case answer of
                SOME dep => Theorem (answer, dep)
              | NONE => answer_record run ctxt answer);
            val _ =
              update_cache run
                (map_cache_memos (fn (a, b, sets) => (add_record key record a, b, sets)));
          in answer end)
    end;

(*how a closed relation U reaches the relation of a position, member j*)
datatype route =
    Route_Eq                                      (*U is \<equiv>*)
  | Route_Same of int                             (*U is the member j*)
  | Route_Normal of int * thm option * thm option list
      (*equal normal forms with the member j; U's and the members' normal-form equations*)
  | Route_Path of
      thm option * thm option list * {first: entailment, ties: unit -> entailment list};

(*the routes of the relations Us into rel: one question to the engine for those whose normal
  forms differ from every member's (F5.1 step 3); NONE: no path*)
fun routes run ctxt (rel: rel) Us =
  (case rel of
    [] => map (fn U => if is_eq_relation U then SOME Route_Eq else NONE) Us
  | _ =>
      let
        val Ns = map (Thm.term_of o #rel) rel;
        fun member_index U = (case find_index (fn N => U aconv N) Ns of ~1 => NONE | j => SOME j);
        val pre =
          map (fn U =>
            if is_eq_relation U then SOME Route_Eq else Option.map Route_Same (member_index U))
          Us;
      in
        if forall is_some pre then pre
        else
          let
            val eqNs = map (normal_form run ctxt) Ns;
            val Ns' = map2 normal_term Ns eqNs;
            fun meets U' = find_index (fn N' => U' aconv N') Ns';
            val normals =
              map2 (fn U => fn r =>
                  if is_some r then NONE
                  else let val eqU = normal_form run ctxt U in SOME (eqU, normal_term U eqU) end)
                Us pre;
            val asks =
              distinct (op aconv)
                (map_filter
                  (fn SOME (_, U') => if meets U' >= 0 then NONE else SOME U' | NONE => NONE)
                  normals);
            val answers =
              if null asks then []
              else (tick run Simp_Stats.Engine_Questions; Cong_Entailment.entailed ctxt Ns' asks);
            val table = asks ~~ answers;
          in
            map2 (fn r => fn normal =>
                (case (r, normal) of
                  (SOME _, _) => r
                | (NONE, SOME (eqU, U')) =>
                    (case meets U' of
                      ~1 =>
                        (case AList.lookup (op aconv) table U' of
                          SOME (Cong_Entailment.Entails e) => SOME (Route_Path (eqU, eqNs, e))
                        | _ => NONE)
                    | j => SOME (Route_Normal (j, eqU, eqNs)))
                | (NONE, NONE) => NONE))
              pre normals
          end
      end);

(*the target of a closed relation U at rel by its route, with the conditions of a path proved*)
fun route_target run ctxt (rel: rel) U route : (target * term list) option =
  let
    fun into eqU eqNs reach =
      into_fn run ctxt U eqU (map (Thm.term_of o #rel) rel ~~ eqNs) reach
      |> Option.map (fn (j, f, dep) => (Into (nth rel j, SOME f), dep));
  in
    (case route of
      Route_Eq => SOME (To_Eq, [])
    | Route_Same j => SOME (Into (nth rel j, NONE), [])
    | Route_Normal (j, eqU, eqNs) => into eqU eqNs (reach_member j)
    | Route_Path (eqU, eqNs, e) => into eqU eqNs (reach_path run ctxt e))
  end;


(* selection (F5.1-5.3; way S: MQ 2.3-2.5) *)

(*the rule above maxidx, the two sides of its conclusion, and whether its left side can be
  matched first-order (no applied variable and no abstraction: Thm.first_order_match expands
  the pattern against an abstraction of the term, but not the term against one of the
  pattern); cached by id*)
fun rthm_of (run: run) ctxt (rule: ext_cong) =
  (case Inttab.lookup (#rthms (! (#cache run))) (#id rule) of
    SOME x => x
  | NONE =>
      let
        val inc = #maxidx run + 1;
        val rthm = Thm.incr_indexes inc (Thm.transfer' ctxt (#thm rule));
        val concl = Drule.strip_imp_concl (Thm.cprop_of rthm);
        val sides =
          if is_eq_relation (#concl rule) then Thm.dest_equals concl
          else
            let
              val i = Thm.maxidx_of rthm + 1;
              val kappa = Logic.incr_indexes ([], inc + i + 1) (#concl rule);
              val T = Term.domain_type (Term.fastype_of kappa);
              val pat =
                Thm.cterm_of ctxt
                  (Envir.beta_eta_contract (kappa $ Var (("l", i), T) $ Var (("r", i), T)));
              val (_, insts) = Thm.match (pat, concl);
              fun side x =
                the (Vars.get_first (fn ((xi, _), ct) => if xi = (x, i) then SOME ct else NONE)
                  insts);
            in (side "l", side "r") end;
        val l = Thm.term_of (#1 sides);
        val fo =
          Pattern.first_order l andalso
          not (Term.exists_subterm (fn Abs _ => true | _ => false) l);
        val x = (rthm, sides, fo);
        val _ = update_cache run (map_cache_rthms (Inttab.update (#id rule, x)));
      in x end);

type candidate =
 {rule: ext_cong,
  rthm: thm,
  sides: cterm * cterm,
  inst: ctyp TVars.table * cterm Vars.table,
  kappa: term,                                  (*its conclusion relation, instantiated*)
  pos: int,                                     (*a position-fixed rule: the member it matched*)
  route: route};

fun candidate_key (c: candidate) = (#id (#rule c), #pos c);

(*the match of a rule's left side, and its conclusion relation, matched against each member of
  the position's relation when the rule is position-fixed: one match per success (F5.1 step 2)*)
fun match_rule (run: run) ctxt (rel: rel) t0 (rule: ext_cong) =
  let
    val (rthm, sides, fo) = rthm_of run ctxt rule;
    val inst = if fo then Thm.first_order_match (#1 sides, t0) else Thm.match (#1 sides, t0);
    val kappa = inst_relation inst (Logic.incr_indexes ([], #maxidx run + 1) (#concl rule));
  in
    if not (#position_fixed rule) then [(rthm, sides, inst, kappa, 0)]
    else
      rel |> map_index (fn (j, n) =>
        let val N = Thm.term_of (#rel n) in
          (case try (Pattern.match (Proof_Context.theory_of ctxt) (kappa, N))
              (Vartab.empty, Vartab.empty) of
            SOME env =>
              if own_env (#maxidx run) env then SOME (rthm, sides, extend_inst ctxt env inst, N, j)
              else NONE
          | NONE => NONE)
        end)
      |> map_filter I
  end handle Pattern.MATCH => [];

(*the fixed order (F5.1 step 4): fewer conditions, then the conclusion relation and the rule,
  then the member a position-fixed rule matched*)
fun candidate_ord (c1: candidate, c2: candidate) =
  (case int_ord (length (#conds (#rule c1)), length (#conds (#rule c2))) of
    EQUAL =>
      (case
        prod_ord Term_Ord.term_ord Term_Ord.term_ord
          ((#kappa c1, Thm.prop_of (#thm (#rule c1))), (#kappa c2, Thm.prop_of (#thm (#rule c2))))
       of
        EQUAL => int_ord (#pos c1, #pos c2)
      | ord => ord)
  | ord => ord);

(*a premise in the frame (F5.3, MQ 2.3): new values, and the left-side variables of arguments
  the rule does not read, are one placeholder per argument; read variables and those fixed by
  the position have their values; \<And>-variables are Frees by position and type*)
type frame =
 {arg: int, types: typ list, rel: term, concl: term, hyps: term list,
  left: term};   (*the left related term, for way M; Term.dummy for way S*)

fun placeholder_name j = "extended_cong arg " ^ string_of_int j;

fun frame_premises with_left (run: run) (rule: ext_cong, rthm, inst) t : frame list =
  let
    val inc = #maxidx run + 1;
    val args = snd (strip_comb t);
    fun placeholder j = Free (placeholder_name j, Term.fastype_of (nth args j));
    val instT = TVars.map (K Thm.typ_of) (#1 inst);
    fun key (xi, T) = (xi, Term_Subst.instantiateT instT T);
    val lhs_args = snd (strip_comb (Logic.incr_indexes ([], inc) (#lhs rule)));
    val table =
      Vars.map (K Thm.term_of) (#2 inst)
      |> fold (fn p => Vars.update (key (incr_var inc (#new p)), placeholder (#arg p)))
          (#premises rule)
      |> fold (fn j =>
          if member (op =) (#reads rule) j then I
          else (case nth lhs_args j of Var v => Vars.update (key v, placeholder j) | _ => I))
          (0 upto length args - 1);
    fun frame (p: premise) =
      let
        val prem = nth (Thm.prems_of rthm) (#index p);
        val params = Logic.strip_params prem;
        val frees =
          map_index (fn (k, (_, T)) => Free ("extended_cong param " ^ string_of_int k, T)) params;
        fun fix t = Term_Subst.instantiate_beta (instT, table) (Term.subst_bounds (rev frees, t));
      in
        {arg = #arg p, types = map (Term_Subst.instantiateT instT o #2) params,
         rel =
          Envir.beta_eta_contract
            (Term_Subst.instantiate (instT, table) (Logic.incr_indexes ([], inc) (#rel p))),
         concl = fix (Logic.strip_assums_concl prem), hyps = map fix (Logic.strip_assums_hyp prem),
         left =
          if with_left then
            Term_Subst.instantiate_beta (instT, table)
              (Term.betapplys (nth lhs_args (#arg p), frees))
          else Term.dummy}
      end;
  in map frame (#premises rule) end;

(*q dominates p (MQ 2.4): the same argument, \<And>-types, related terms and relation term, and at
  least p's hypotheses*)
fun dominates (q: frame) (p: frame) =
  #arg q = #arg p andalso #types q = #types p andalso #rel q aconv #rel p andalso
  #concl q aconv #concl p andalso forall (member (op aconv) (#hyps q)) (#hyps p);

(*p implies q (F5.3, way M): the same argument, \<And>-types and left related term, at most q's
  hypotheses, and p's relation entails q's here; note gets the hypotheses that rests on*)
fun implies_here run ctxt note (p: frame) (q: frame) =
  #arg p = #arg q andalso #types p = #types q andalso #left p aconv #left q andalso
  forall (member (op aconv) (#hyps q)) (#hyps p) andalso
  (case entails_here run ctxt (#rel p) (#rel q) of
    SOME dep => (note dep; true)
  | NONE => false);

(*the frames of the rules T cover the premises ps: some premise of T implies each (F5.3; by
  dominance for way S, MQ 2.3)*)
fun covered_by implies (fss: frame list list) (ps: frame list) =
  forall (fn p => exists (exists (fn q => implies q p)) fss) ps;

(*the first failure ends the list*)
fun map_until _ [] = SOME []
  | map_until f (x :: xs) =
      (case f x of NONE => NONE | SOME y => Option.map (cons y) (map_until f xs));

(*a candidate examined (F5.3, the one pass): its entailment into the position, the members of
  its premise relations, its own conditions; NONE at the first failure*)
fun examine (run: run) ctxt (rel: rel) (c: candidate) =
  let
    val rule = #rule c;
    val inc = #maxidx run + 1;
    val inst_rel = inst_relation (#inst c);
    fun prem_rel (p: premise) =
      let val R = inst_rel (Logic.incr_indexes ([], inc) (#rel p)) in
        if is_eq_relation R then SOME ([], [])
        else
          (case find_first (fn n => R aconv Thm.term_of (#rel n)) rel of
            SOME n => SOME ([n], [])
          | NONE =>
              Option.map (fn m => ([m], #dep m)) (member_of run ctxt (Thm.cterm_of ctxt R)))
      end;
    fun cond j =
      prove_condition run ctxt
        (Thm.instantiate_beta_cterm (#inst c) (Thm.cprem_of (#rthm c) (j + 1)));
  in
    (case route_target run ctxt rel (#kappa c) (#route c) of
      NONE => NONE
    | SOME (target, dep1) =>
        (case map_until prem_rel (#premises rule) of
          NONE => NONE
        | SOME prels =>
            (case map_until cond (#conds rule) of
              NONE => NONE
            | SOME conds =>
                SOME {target = target, prels = map #1 prels, conds = conds,
                  dep =
                    dep1 @ maps #2 prels @ locally_assumed run ctxt (maps Thm.hyps_of conds)})))
  end;

(*the taken rules in the order of their applications (MQ 2.4, 2.5); cs: the taken candidates
  with their examinations and frames, in the visiting order*)
fun applications (cs: (candidate * {target: target, prels: rel list, conds: thm list,
    dep: term list} * frame list) list) =
  let
    val k = length cs;
    val n = (case cs of (c, _, _) :: _ => length (snd (strip_comb (#lhs (#rule c)))) | [] => 0);
    (*a single taken rule has no frames: it enters every argument it gives a premise*)
    fun premise_for (c: candidate, _, fs) i =
      get_first (fn (p: premise, f) => if #arg p = i then SOME (p, f) else NONE)
        (if k = 1 then
          map (rpair {arg = ~1, types = [], rel = Term.dummy, concl = Term.dummy, hyps = [],
              left = Term.dummy})
            (#premises (#rule c))
         else #premises (#rule c) ~~ fs);
    fun mentions (c: candidate, _, _) i =
      exists (fn p: premise => member (op =) (#hyp_vars p) i) (#premises (#rule c));
    (*per argument, the rules that enter it*)
    fun enterers i =
      let
        val ps = map_filter (fn (j, x) => Option.map (pair j) (premise_for x i)) (map_index I cs);
        fun strictly_dominated (j, (_, f)) =
          exists (fn (j', (_, f')) =>
            j' <> j andalso dominates f' f andalso not (dominates f f')) ps;
        val rest = filter_out strictly_dominated ps;
        fun chosen (j, (_, f)) =
          let
            val class = filter (fn (_, (_, f')) => dominates f' f andalso dominates f f') rest;
            val best =
              (case find_first (fn (j', _) => mentions (nth cs j') i) class of
                SOME (j', _) => j'
              | NONE => #1 (hd class));
          in j = best end;
      in map #1 (filter chosen rest) end;
    val enter_lists = map enterers (0 upto n - 1);
    fun uses j =
      let val (c, exam, _) = nth cs j in
        map (fn i =>
            (case premise_for (nth cs j) i of
              NONE => Frozen
            | SOME (p, _) =>
                let
                  val r =
                    nth (#prels exam)
                      (find_index (fn q => #index q = #index p) (#premises (#rule c)));
                in if member (op =) (nth enter_lists i) j then Enter (p, r) else Fill (p, r) end))
          (0 upto n - 1)
      end;
    val all_uses = map uses (0 upto k - 1);
    fun enters j =
      map_filter I (map_index (fn (i, Enter _) => SOME i | _ => NONE) (nth all_uses j));
    fun hyp_args j =
      fold (fn Enter (p, _) => union (op =) (#hyp_vars p) | _ => I) (nth all_uses j) [];
    fun reads j = #reads (#rule (#1 (nth cs j)));
    (*edges: j before j'*)
    fun reading j j' = j <> j' andalso exists (member (op =) (enters j')) (reads j);
    fun hyp_edge j j' = j <> j' andalso exists (member (op =) (enters j)) (hyp_args j');
    fun kahn [] acc = rev acc
      | kahn rest acc =
          let
            fun free edge j = not (exists (fn j' => edge j' j) rest);
            val next =
              (case find_first (free (fn a => fn b => reading a b orelse hyp_edge a b)) rest of
                SOME j => j
              | NONE => (case find_first (free reading) rest of SOME j => j | NONE => hd rest));
          in kahn (remove (op =) next rest) (next :: acc) end;
    val order = if k = 1 then [0] else kahn (0 upto k - 1) [];
  in
    order |> map (fn j =>
      let val (c, exam, _) = nth cs j in
       ({rule = #rule c, rthm = #rthm c, sides = #sides c, inst = #inst c, conds = #conds exam,
         args = nth all_uses j, hyp_args = hyp_args j, target = #target exam}: taken,
        #dep exam)
      end)
  end;

(*way M, several taken rules: in the visiting order, every argument with a premise entered*)
fun merge_members (cs: (candidate * {target: target, prels: rel list, conds: thm list,
    dep: term list}) list) =
  cs |> map (fn (c, exam) =>
    let
      val rule = #rule c;
      val n = length (snd (strip_comb (#lhs rule)));
      fun use i =
        (case find_index (fn p: premise => #arg p = i) (#premises rule) of
          ~1 => Frozen
        | k => Enter (nth (#premises rule) k, nth (#prels exam) k));
    in
      ({rule = rule, rthm = #rthm c, sides = #sides c, inst = #inst c, conds = #conds exam,
        args = map use (0 upto n - 1), hyp_args = [], target = #target exam}: taken, #dep exam)
    end);

(*the selection at t0 (F5.1-5.3): the taken rules in the order of their applications (way S)
  or in the visiting order (way M, several), or NONE when nothing is taken*)
fun select (run: run) (rel: rel) (entry: ext_entry) ctxt t0 : (taken list * report) option =
  let
    val _ = tick run Simp_Stats.Selections;
    val t = Thm.term_of t0;
    val et = Envir.eta_contract t;
    val eq_rules = Item_Net.retrieve_matching (#to_eq entry) et;
    val rel_rules = if null rel then [] else Item_Net.retrieve_matching (#to_rel entry) et;
    fun matched rules = maps (fn rule => map (pair rule) (match_rule run ctxt rel t0 rule)) rules;
    val matched_eq = if null eq_rules then [] else matched eq_rules;
    val matched_rel = if null rel_rules then [] else matched rel_rules;
    val eq_matched = not (null matched_eq);
    val ms = matched_eq @ matched_rel;
    val cands =
      map2 (fn (rule, (rthm, sides, inst, kappa, pos)) => fn route =>
          Option.map (fn r =>
            {rule = rule, rthm = rthm, sides = sides, inst = inst, kappa = kappa, pos = pos,
              route = r}: candidate) route)
        ms (if null ms then [] else routes run ctxt rel (map (#4 o #2) ms))
      |> map_filter I
      |> sort candidate_ord;
    val _ = Simp_Stats.add (#stats run) Simp_Stats.Candidates (length cands);
    fun result taken_deps rank_dep =
      if null taken_deps then NONE
      else
        let
          val taken = map #1 taken_deps;
          val _ = Simp_Stats.add (#stats run) Simp_Stats.Taken (length taken);
          val _ = if length taken > 1 then tick run Simp_Stats.Several_Taken else ();
        in
          SOME (taken,
            {eq_matched = eq_matched, dep = distinct (op aconv) (rank_dep @ maps #2 taken_deps)})
        end;
  in
    (case cands of
      [] => NONE
    | [c] =>
        (case examine run ctxt rel c of
          NONE => NONE
        | SOME exam => result (applications [(c, exam, [])]) [])
    | _ =>
        let
          (*strength: "entails here", closed transitively among the conclusion relations*)
          val kappas = distinct (op aconv) (map #kappa cands);
          val m = length kappas;
          val range = 0 upto m - 1;
          val rank_dep = Unsynchronized.ref ([]: term list);
          val ent = Array.array (m * m, false);
          fun get i j = Array.sub (ent, i * m + j);
          fun set i j = Array.update (ent, i * m + j, true);
          val _ =
            range |> List.app (fn i => range |> List.app (fn j =>
              if i = j then set i j
              else
                (case entails_here run ctxt (nth kappas i) (nth kappas j) of
                  SOME dep => (rank_dep := dep @ ! rank_dep; set i j)
                | NONE => ())));
          val _ =
            range |> List.app (fn l => range |> List.app (fn i => range |> List.app (fn j =>
              if get i l andalso get l j then set i j else ())));
          fun index_of (c: candidate) = find_index (fn k => k aconv #kappa c) kappas;
          fun below c d =
            let val i = index_of c and j = index_of d in get i j andalso not (get j i) end;
          val merge = #merge run;
          val frames =
            map (fn c => (candidate_key c,
              frame_premises merge run (#rule c, #rthm c, #inst c) t)) cands;
          fun frames_of (c: candidate) = the (AList.lookup (op =) frames (candidate_key c));
          (*covering (F5.3): way M by "implies", way S by dominance (MQ 2.3)*)
          val cover_dep = Unsynchronized.ref ([]: term list);
          val implies =
            if merge then
              fn q => fn p => implies_here run ctxt (fn dep => cover_dep := dep @ ! cover_dep) p q
            else dominates;
          fun covers_alone d c = covered_by implies [frames_of d] (frames_of c);
          val keyed =
            map_index (fn (k, c) =>
              ((length (filter (below c) cands),
                (length (filter (fn d => not (pointer_eq (c, d)) andalso covers_alone d c andalso
                  not (covers_alone c d)) cands), k)), c)) cands;
          val order =
            map #2 (sort (prod_ord int_ord (prod_ord int_ord int_ord) o apply2 #1) keyed);
          (*the one pass*)
          fun pass [] _ taken = rev taken
            | pass ((c: candidate) :: cs) failed taken =
                if exists (fn d => below c d andalso not (member (op =) failed (candidate_key d)))
                  cands
                then pass cs failed taken
                else if covered_by implies (map #3 taken) (frames_of c) then pass cs failed taken
                else
                  (case examine run ctxt rel c of
                    NONE => pass cs (candidate_key c :: failed) taken
                  | SOME exam => pass cs failed ((c, exam, frames_of c) :: taken));
          val taken = pass order [] [];
          val taken_deps =
            if null taken then []
            else if merge andalso length taken > 1 then
              merge_members (map (fn (c, exam, _) => (c, exam)) taken)
            else applications taken;
        in result taken_deps (! rank_dep @ ! cover_dep) end)
  end;


(* production: the mark of a term the traversal leaves *)

fun done run ctxt (rel: rel) descent eq_complete own_dep form =
  if null rel andalso descent andalso all_plain form then plain
  else if kept_arg form then Mark (skel0, Open form)  (*a level of the walk: no Done holds a Kept*)
  else
    Mark (skel0, Done {rels = if null rel then [] else [rel_term rel],
      eq_complete = null rel orelse eq_complete,
      descent = descent, dep = assumed_part run ctxt own_dep form, prems = prems_of ctxt,
      form = form});

(*MQ 2.8: a difference from the valid record old found no step: the record grows*)
fun grow (old: node) (Mark (s, Done new)) =
      Mark (s, Done {rels = merge (op aconv) (#rels new, #rels old),
        eq_complete = #eq_complete new orelse #eq_complete old,
        descent = #descent new orelse #descent old,
        dep = merge (op aconv) (#dep new, #dep old), prems = #prems new, form = #form new})
  | grow _ m = m;

(*F6.3 with check_4 and MQ 2.11: the mark that the taken rules leave at t, made at rel, also
  holds at \<equiv>*)
fun eq_complete_of run ctxt (rel: rel) (taken: taken list) (report: report) form t =
  null rel orelse
  forall (fn ({target = To_Eq, ...}: taken) => true | _ => false) taken orelse
  let
    val Simpset (_, {congs = (congs, _), procs = (_, congprocs), ...}) = simpset_of ctxt;
    val thy = Proof_Context.theory_of ctxt;
    val (h, args) = strip_comb t;
  in
    not (#eq_matched report) andalso
    (Net.is_empty congprocs orelse
      not (exists (fn Procedure {lhs, ...} => Pattern.matches thy (lhs, t))
        (Net.match_term congprocs (Envir.eta_contract t)))) andalso
    forall (fn i => exists (fn a: taken => (case nth (#args a) i of Frozen => false | _ => true))
      taken) (0 upto length args - 1) andalso
    (case Option.mapPartial (Congtab.lookup congs) (cong_name h) of
      NONE => true
    | SOME cong =>
        forall (fn p => null (Logic.strip_assums_hyp p) andalso is_some (full_cong_prem p))
          (Thm.prems_of cong)) andalso
    (case form_deps form of
      [] => true
    | deps => forall (member (op aconv) (assumed_props run ctxt)) deps) andalso
    holds_at_eq (Mark (skel0, Open form))
  end;

fun simplified run ctxt (rel: rel) pre =
  if is_plain pre then
    if null rel then plain else done run ctxt rel true true [] Parts_plain
  else
    (case pre of
      Mark (_, Open (App (_, Mark (_, Kept _)))) => pre   (*a partial application of the walk*)
    | Mark (_, Open form) => done run ctxt rel true true [] form
    | _ => pre);                                     (*a Done that extc made at rel*)

(*the mark of r, stamped "left at rel"*)
fun stamp run ctxt (rel: rel) r =
  let val m = mark_of r in
    if is_plain m andalso null rel then r
    else
      let val m' = simplified run ctxt rel m
      in if pointer_eq (m', m) then r else with_mark r m' end
  end;

(*check_3: the knowledge of a re-run after today's descent at t0*)
fun form_of ctxt t0 (m as Mark (_, e)) =
  if is_plain m then
    if weak_node ctxt (Thm.term_of t0) then app_fresh else app_plain
  else (case e of Open form => form | Done {form, ...} => form | _ => app_plain);


(* consumption *)

datatype view =
    Skip_plain                (*nothing to do; the mark is plain: today's NONE*)
  | Skip of mark              (*nothing to do; the subterm keeps this mark*)
  | As_is                     (*no claim at the root: work on the given knowledge*)
  | Visit of {know: mark, tried: term list option, prior: node option, descent_done: bool};
    (*the difference (tried = SOME rels), or a mark not valid here; prior: the valid record a
      difference starts from (MQ 2.8)*)

fun plain_at run ctxt (rel: rel) t =
  if null rel then Skip_plain
  else
    Visit {know = Mark (skel0, Open Parts_plain), tried = SOME [], prior = NONE,
      descent_done = not (eq_node run ctxt (Thm.term_of t))};

fun consult run ctxt (rel: rel) skel ext t =
  (case ext of
    Today => if is_Var skel then plain_at run ctxt rel t else As_is
  | Env _ => As_is
  | Open _ => As_is
  | Kept _ => Skip (Mark (skel, ext))
  | Done (node as {rels, eq_complete, descent, dep, prems, form}) =>
      if not (covers run prems (prems_of ctxt)) then
        Visit {know = under_hyps (Mark (skel0, Open form)), tried = NONE, prior = NONE,
          descent_done = false}
      else if not (dep_assumed run ctxt dep) then
        Visit {know = Mark (skel0, Open form), tried = SOME rels, prior = NONE,
          descent_done = false}
      else if (case rel of [] => eq_complete | _ => member (op aconv) rels (rel_term rel))
      then Skip (Mark (skel, ext))
      else
        Visit {know = Mark (skel0, Open form), tried = SOME rels, prior = SOME node,
          descent_done = descent});


(* re-selection after today's descent *)

fun head_and_arity t = let val (h, ts) = strip_comb t in (h, length ts) end;

fun args_changed reads t0 t1 =
  let
    val (_, ts0) = strip_comb (Thm.term_of t0);
    val (_, ts1) = strip_comb (Thm.term_of t1);
  in exists (fn i => not (nth ts0 i aconv nth ts1 i)) reads end;

fun reads_at (rel: rel) (e: ext_entry) = if null rel then #reads_eq e else #reads_all e;

fun has_rules_at (rel: rel) (e: ext_entry) =
  not (Item_Net.is_empty (#to_eq e)) orelse
  not (null rel) andalso not (Item_Net.is_empty (#to_rel e));

fun entry_with_rules_at (rel: rel) tab h =
  (case cong_name h of
    SOME a =>
      (case Congtab.lookup tab a of
        SOME e => if has_rules_at rel e then SOME e else NONE
      | NONE => NONE)
  | NONE => NONE);


(* through a rewrite step *)

(*the rule's right side, with its own variables*)
fun rhs_of_rrule ({thm, relation, ...}: rrule) =
  (case relation of
    SOME {rhs, ...} => rhs
  | NONE => #2 (Logic.dest_equals (Logic.strip_imp_concl (Thm.prop_of thm))));

(*a Var of today's skeleton or of an Env resolved; Kept leaves stay*)
fun norm_mark (m as Mark (s, e)) =
  (case e of
    Today => (case s of Var _ => plain | Bound 0 => fresh | _ => m)
  | Env tab =>
      if is_Var s then
        (case Vars.lookup tab (dest_Var s) of SOME m' => norm_mark m' | NONE => plain)
      else m
  | _ => m);

fun resolve m = (case norm_mark m of Mark (_, Kept m') => resolve m' | m' => m');

(*the walk of F6.2 (with check_6 (b)): the left side, the term and its mark in parallel; the mark
  at the first recorded place of each variable of the left side; whether the guard fired at a
  plain node*)
fun walk_rhs run ctxt (rrule: rrule) eta_t m today_skel plain_eq : mark =
  let
    fun record v m' (places, g) =
      (case Vars.lookup places v of
        NONE => (Vars.update (v, m') places, g)
      | SOME old =>
          if pointer_eq (old, fresh) andalso not (pointer_eq (m', fresh))
          then (Vars.update (v, m') places, g) else (places, g));
    fun all_fresh pat acc = Term.fold_aterms (fn Var v => record v fresh | _ => I) pat acc;
    (*the knowledge of the function part, argument and body of u*)
    fun parts u (m' as Mark (s, e)) (places, g) =
      if is_plain m' orelse
        (case e of Open Parts_plain => true | Done {form = Parts_plain, ...} => true | _ => false)
      then
        if weak_node ctxt u then ((fresh, fresh, fresh), (places, g))
        else if eq_node run ctxt u then ((fresh, fresh, fresh), (places, true))
        else ((plain, plain, plain), (places, g))
      else
        ((know_fun run ctxt u s e, know_arg run ctxt u s e, know_body run ctxt u s e),
          (places, g));
    fun walk pat u m' depth acc =
      let val m'' = resolve m' in
        (case pat of
          Var v => record v (unkept m'') acc
        | Abs (_, _, p) =>
            (case u of
              Abs (_, _, b) =>
                let val ((_, _, mb), acc') = parts u m'' acc in walk p b mb (depth + 1) acc' end
            | _ => all_fresh pat acc)
        | p1 $ p2 =>
            (case head_of pat of
              Var w =>
                if #fo rrule then app_walk p1 p2 u m'' depth acc
                else
                  (case pat of
                    _ $ Bound 0 => if depth > 0 andalso is_Var p1 then record w (body m'') acc
                      else all_fresh pat acc
                  | _ => all_fresh pat acc)
            | _ => app_walk p1 p2 u m'' depth acc)
        | _ => acc)
      end
    and app_walk p1 p2 u m' depth acc =
      (case u of
        u1 $ u2 =>
          let val ((mf, ma, _), acc') = parts u m' acc
          in walk p2 u2 ma depth (walk p1 u1 mf depth acc') end
      | _ => all_fresh (p1 $ p2) acc);
    val (places, guarded) = walk (Thm.term_of (#elhs rrule)) eta_t m 0 (Vars.empty, false);
  in
    if plain_eq andalso not guarded then Mark (today_skel, Today)
    else
      let
        val rhs = rhs_of_rrule rrule;
        val tab =
          Term.fold_aterms (fn Var v =>
              (case Vars.lookup places v of
                NONE => Vars.update (v, fresh)
              | SOME m' => if is_plain m' then I else Vars.update (v, m'))
            | _ => I) rhs Vars.empty;
      in if Vars.is_empty tab then Mark (rhs, Today) else Mark (rhs, Env tab) end
  end;

(*the knowledge of the right side of a step: today's skeleton in the fast case*)
fun produce run ctxt eq_heads (rrule: rrule) from_simproc t eta_t m today_skel : mark =
  if from_simproc then Mark (today_skel, Today)
  else
    let val plain_eq = is_none (#relation rrule) andalso is_plain m in
      if plain_eq andalso not (eq_head_below_root eq_heads (Thm.term_of (#elhs rrule)))
      then Mark (today_skel, Today)
      else if not (is_plain m) andalso not (pointer_eq (eta_t, Thm.term_of t)) then fresh
      else walk_rhs run ctxt rrule eta_t m today_skel plain_eq
    end;

(*
  Rewriting -- we try in order:
    (1) beta reduction
    (2) unconditional rewrite rules
    (3) conditional rewrite rules
    (4) simplification procedures

  IMPORTANT: rewrite rules must not introduce new Vars or TVars!
*)

(*extended_cong: at the relation rel of the position; m is the mark of t; tried = SOME rho in a
  difference against rho.  The result: the step and the knowledge of its right side*)
fun rewritec (run: run) (rel: rel) tried ctxt t m =
  let
    val Simpset ({rules, ...},
      {congs, ext_congs = (_, eq_heads), procs = (simprocs, congprocs), term_ord, ...}) =
        simpset_of ctxt;
    val prover = #prover run;
    val maxt = #maxidx run;
    val eta_thm = Thm.eta_conversion t;
    val eta_t' = Thm.rhs_of eta_thm;
    val eta_t = Thm.term_of eta_t';
    fun rew rrule =
      let
        val {thm = thm0, name, lhs, elhs = elhs0, extra, fo, perm, ...} = rrule;
        val thm = Thm.transfer' ctxt thm0;
        val elhs = Thm.transfer_cterm' ctxt elhs0;
        val prop = Thm.prop_of thm;
        val (rthm, elhs') =
          if maxt = ~1 orelse not extra then (thm, elhs)
          else (Thm.incr_indexes (maxt + 1) thm, Thm.incr_indexes_cterm (maxt + 1) elhs);

        val insts =
          if fo then Thm.first_order_match (elhs', eta_t')
          else Thm.match (elhs', eta_t');
        val thm' = Thm.instantiate insts (Thm.rename_boundvars lhs eta_t rthm);
        val prop' = Thm.prop_of thm';
        val unconditional = Logic.no_prems prop';
        val (lhs', rhs') = Logic.dest_equals (Logic.strip_imp_concl prop');
        val trace_args = {unconditional = unconditional, cterm = eta_t', thm = thm', rrule = rrule};
      in
        if perm andalso is_greater_equal (term_ord (rhs', lhs'))
        then
         (cond_tracing ctxt (fn () =>
            print_thm ctxt "Cannot apply permutative rewrite rule" (name, thm) ^ "\n" ^
            print_thm0 ctxt "Term does not become smaller:" thm');
          NONE)
        else
         (cond_tracing ctxt (fn () =>
            print_thm ctxt "Applying instance of rewrite rule" (name, thm));
          if unconditional
          then
           (cond_tracing ctxt (fn () => print_thm0 ctxt "Rewriting:" thm');
            trace_rrule trace_args ctxt (fn ctxt' =>
              let
                val lr = Logic.dest_equals prop;
                val SOME thm'' = check_conv ctxt' false eta_thm thm';
              in SOME (thm'', uncond_skel (congs, congprocs, lr)) end))
          else
           (cond_tracing ctxt (fn () => print_thm0 ctxt "Trying to rewrite:" thm');
            if simp_depth ctxt > Config.get ctxt simp_depth_limit
            then (cond_tracing ctxt (fn () => "simp_depth_limit exceeded - giving up"); NONE)
            else
              trace_rrule trace_args ctxt (fn ctxt' =>
                (case prover ctxt' thm' of
                  NONE => (cond_tracing ctxt' (fn () => print_thm0 ctxt' "FAILED" thm'); NONE)
                | SOME thm2 =>
                    (case check_conv ctxt' true eta_thm thm2 of
                      NONE => NONE
                    | SOME thm2' =>
                        let
                          val concl = Logic.strip_imp_concl prop;
                          val lr = Logic.dest_equals concl;
                        in SOME (thm2', cond_skel (congs, congprocs, lr)) end)))))
      end;

    fun rew_eq from_simproc rrule =
      (case rew rrule of
        NONE => NONE
      | SOME (thm, today_skel) =>
         (tick run Simp_Stats.Eq_Steps;
          SOME (Eq (thm, plain),
            produce run ctxt eq_heads rrule from_simproc t eta_t m today_skel)));

    (*a rule of a relation, at a relation (F7.1)*)
    fun rel_rew (rrule as {thm = thm0, name, lhs, elhs = elhs0, extra, fo, perm, relation, ...}
        : rrule) =
      let
        val {rel = U0, rhs = r0, position_fixed} = the relation;
        val thy = Proof_Context.theory_of ctxt;
        val thm = Thm.transfer' ctxt thm0;
        val elhs = Thm.transfer_cterm' ctxt elhs0;
        val inc = if maxt = ~1 orelse not extra then 0 else maxt + 1;
        val (rthm, elhs') =
          if inc = 0 then (thm, elhs)
          else (Thm.incr_indexes inc thm, Thm.incr_indexes_cterm inc elhs);
        val insts0 =
          if fo then Thm.first_order_match (elhs', eta_t') else Thm.match (elhs', eta_t');
        val _ = tick run Simp_Stats.Relation_Rule_Tries;
        val U1 = inst_relation insts0 (Logic.incr_indexes ([], inc) U0);
        (*the instance at the relation R: position-fixed variables matched against R*)
        fun at R =
          if not position_fixed then SOME (insts0, U1)
          else
            (case try (Pattern.match thy (U1, R)) (Vartab.empty, Vartab.empty) of
              SOME env => if own_env maxt env then SOME (extend_inst ctxt env insts0, R) else NONE
            | NONE => NONE);
        (*in a difference: the same instance was usable at a member of a recorded relation*)
        fun usable_before U =
          (case tried of
            SOME rhos =>
              exists (exists_member (fn rho =>
                (case at rho of
                  SOME (_, U') => U' aconv U andalso is_some (entails_here run ctxt U rho)
                | NONE => false))) rhos
          | NONE => false);
        fun step insts U target =
          let
            val thm' = Thm.instantiate insts (Thm.rename_boundvars lhs eta_t rthm);
            fun cert t = Thm.cterm_of ctxt (Logic.incr_indexes ([], inc) t);
            val L = Thm.instantiate_cterm insts (cert lhs);
            val R = Thm.instantiate_cterm insts (cert r0);
            val unconditional = Logic.no_prems (Thm.prop_of thm');
            val trace_args = {unconditional = unconditional, cterm = eta_t', thm = thm',
              rrule = rrule};
            val rhs_ref = Unsynchronized.ref R;
            (*the proved statement counts only as U L R2 (F7.1 step 6): the prover may have
              instantiated the right side, but no variable of the term*)
            fun checked ctxt' thm2 =
              if Thm.prop_of thm2 aconv Thm.concl_of thm' then SOME (thm2, Thm.term_of R)
              else
                let
                  val T = Thm.typ_of_cterm R;
                  val i = Int.max (Thm.maxidx_of thm2, Thm.maxidx_of thm') + 1;
                  val r = (("r", i), T);
                  val pat =
                    Thm.cterm_of ctxt (Envir.beta_eta_contract (U $ Thm.term_of L $ Var r));
                  fun only_r (instT2, insts2) =
                    TVars.forall (fn (v, cT) => Thm.typ_of cT = TVar v) instT2 andalso
                    Vars.forall (fn (v, ct) =>
                      v = r orelse Envir.eta_contract (Thm.term_of ct) = Var v) insts2;
                  fun wrong () =
                   (cond_tracing ctxt' (fn () =>
                      print_thm0 ctxt' "Proved wrong theorem (bad subgoaler?)" thm2);
                    NONE);
                in
                  (case try Thm.match (pat, Thm.cprop_of thm2) of
                    SOME (inst as (_, insts2)) =>
                      if only_r inst then
                        let val R2 = the (Vars.lookup insts2 r)
                        in rhs_ref := R2; SOME (thm2, Thm.term_of R2) end
                      else wrong ()
                  | NONE => wrong ())
                end;
          in
            if perm andalso is_greater_equal (term_ord (Thm.term_of R, Thm.term_of L)) then
             (cond_tracing ctxt (fn () =>
                print_thm ctxt "Cannot apply permutative rewrite rule" (name, thm) ^ "\n" ^
                print_thm0 ctxt "Term does not become smaller:" thm');
              NONE)
            else
             (cond_tracing ctxt (fn () =>
                print_thm ctxt "Applying instance of rewrite rule" (name, thm));
              (if unconditional then
                (cond_tracing ctxt (fn () => print_thm0 ctxt "Rewriting:" thm');
                 trace_rrule trace_args ctxt (fn _ => SOME (thm', Thm.term_of R)))
               else
                (cond_tracing ctxt (fn () => print_thm0 ctxt "Trying to rewrite:" thm');
                 if simp_depth ctxt > Config.get ctxt simp_depth_limit
                 then (cond_tracing ctxt (fn () => "simp_depth_limit exceeded - giving up"); NONE)
                 else
                   trace_rrule trace_args ctxt (fn ctxt' =>
                     (case prover ctxt' thm' of
                       NONE => (cond_tracing ctxt' (fn () => print_thm0 ctxt' "FAILED" thm'); NONE)
                     | SOME thm2 => checked ctxt' thm2))))
              |> Option.map (fn (th, _) =>
                  let
                    val r1 = target_result target (L, ! rhs_ref) th;
                    val r2 =
                      if Thm.term_of L aconv eta_t then r1
                      else
                        join_steps (Eq (Thm.transitive (Drule.beta_eta_conversion eta_t')
                          (Thm.symmetric (Drule.beta_eta_conversion L)), plain)) r1;
                    val r3 =
                      if pointer_eq (eta_t, Thm.term_of t) then r2
                      else join_steps (Eq (eta_thm, plain)) r2;
                  in
                    tick run Simp_Stats.Relation_Steps;
                    (r3, produce run ctxt eq_heads rrule false t eta_t m skel0)
                  end))
          end;
        (*one attempt per match (F7.1 step 2)*)
        fun attempt (insts, U) =
          if usable_before U then NONE
          else
            (case routes run ctxt rel [U] of
              [SOME route] =>
                (case route_target run ctxt rel U route of
                  SOME (target, _) => step insts U target
                | NONE => NONE)
            | _ => NONE);
      in
        if position_fixed then
          get_first (fn n => Option.mapPartial attempt (at (Thm.term_of (#rel n)))) rel
        else attempt (insts0, U1)
      end;

    (*a rule instance applied, given or made by a simproc, is one step of Simp_Steps*)
    fun rews _ [] = NONE
      | rews from_simproc (rrule :: rrules) =
          let
            val opt =
              (if is_none (#relation rrule) then rew_eq from_simproc rrule else rel_rew rrule)
                handle Pattern.MATCH => NONE;
          in
            (case opt of
              NONE => rews from_simproc rrules
            | some => (Simp_Steps.step ctxt; some))
          end;

    (*the rules usable here, unconditional before conditional, each in reversed Net order*)
    fun sort_rrules rrs =
      let
        fun usable_here ({relation, ...}: rrule) =
          if is_none relation then is_none tried else not (null rel);
        fun sort [] (re1, re2) = re1 @ re2
          | sort (rr :: rrs) (re1, re2) =
              if not (usable_here rr) then sort rrs (re1, re2)
              else if #uncond rr then sort rrs (rr :: re1, re2)
              else sort rrs (re1, rr :: re2);
      in sort rrs ([], []) end;

    fun proc_rews [] = NONE
      | proc_rews (Procedure {name, proc, lhs, ...} :: ps) =
          if Pattern.matches (Proof_Context.theory_of ctxt) (lhs, Thm.term_of t) then
            (cond_tracing' ctxt simp_debug (fn () =>
              print_term ctxt ("Trying procedure " ^ quote name ^ " on:") eta_t);
             (let
                val ctxt' = Config.put simp_trace (Config.get ctxt simp_debug) ctxt
                val res = trace_simproc {name = name, cterm = eta_t'} ctxt'
                  (fn ctxt'' => Morphism.form_context' ctxt'' proc eta_t')
              in case res of
                NONE => (cond_tracing' ctxt simp_debug (fn () => "FAILED"); proc_rews ps)
              | SOME raw_thm =>
                  (cond_tracing ctxt (fn () =>
                     print_thm0 ctxt ("Procedure " ^ quote name ^ " produced rewrite rule:") raw_thm);
                   (case rews true (mk_procrule ctxt raw_thm) of
                     NONE =>
                      (cond_tracing ctxt (fn () =>
                         print_term ctxt ("IGNORED result of simproc " ^ quote name ^
                             " -- does not match") (Thm.term_of t));
                       proc_rews ps)
                   | some => some))
              end))
          else proc_rews ps;
  in
    (*in a difference (tried = SOME rho) beta, the \<equiv> rules and the simprocs are not tried*)
    (case eta_t of
      Abs _ $ _ =>
        if is_none tried then
          SOME (Eq (Thm.transitive eta_thm (Thm.beta_conversion false eta_t'), plain), fresh)
        else NONE
    | _ =>
      (case rews false (sort_rrules (Net.match_term rules eta_t)) of
        NONE => if is_none tried then proc_rews (Net.match_term simprocs eta_t) else NONE
      | some => some))
  end;


(* apply congprocs *)

(* pattern order:
   p1 GREATER p2: p1 is more general than p2, p1 matches p2 but not vice versa
   p1 LESS    p2: p1 is more specific than p2, p2 matches p1 but not vice versa
   p1 EQUAL   p2: both match each other or neither match each other
*)

fun pattern_order thy =
  let
    fun matches arg = can (Pattern.match thy arg) (Vartab.empty, Vartab.empty);
  in
    fn (p1, p2) =>
      if matches (p1, p2) then
        if matches (p2, p1) then EQUAL
        else GREATER
      else
        if matches (p2, p1) then LESS
        else EQUAL
  end;

fun apply_congprocs ctxt congprocs ct =
  let
    val thy = Proof_Context.theory_of ctxt;

    val eta_ct = Thm.rhs_of (Thm.eta_conversion ct);

    fun proc_congs [] = NONE
      | proc_congs (Procedure {name, lhs, proc, ...} :: ps) =
          if Pattern.matches thy (lhs, Thm.term_of ct) then
            let
              val _ =
                cond_tracing' ctxt simp_debug (fn () =>
                  print_term ctxt ("Trying procedure " ^ quote name ^ " on:") (Thm.term_of eta_ct));

              val ctxt' = Config.put simp_trace (Config.get ctxt simp_debug) ctxt;
              val res =
                trace_simproc {name = name, cterm = eta_ct} ctxt'
                  (fn ctxt'' => Morphism.form_context' ctxt'' proc eta_ct);
            in
              (case res of
                NONE => (cond_tracing' ctxt simp_debug (fn () => "FAILED"); proc_congs ps)
              | SOME raw_thm =>
                  (cond_tracing ctxt (fn () =>
                     print_thm0 ctxt ("Procedure " ^ quote name ^ " produced congruence rule:")
                       raw_thm);
                   SOME (raw_thm, skel0)))
            end
          else proc_congs ps;
  in
    Net.match_term congprocs (Thm.term_of eta_ct)
    |> sort (pattern_order thy o apply2 procedure_lhs)
    |> proc_congs
  end;

(*the guard (extended_cong, check_5): no eta-conversion and no Net walk without congprocs*)
fun app_congprocs ctxt ct =
  let val Simpset (_, {procs = (_, congprocs), ...}) = simpset_of ctxt in
    if congproc_guard andalso Net.is_empty congprocs then NONE  (*optimization*)
    else apply_congprocs ctxt congprocs ct
  end;


(* conversion to apply a congruence rule to a term *)

fun congc prover ctxt maxt cong t =
  let
    val rthm = Thm.incr_indexes (maxt + 1) cong;
    val rlhs = fst (Thm.dest_equals (Drule.strip_imp_concl (Thm.cprop_of rthm)));
    val insts = Thm.match (rlhs, t)
    (* Thm.match can raise Pattern.MATCH;
       is handled when congc is called *)
    val thm' =
      Thm.instantiate insts (Thm.rename_boundvars (Thm.term_of rlhs) (Thm.term_of t) rthm);
    val _ = cond_tracing ctxt (fn () => print_thm0 ctxt "Applying congruence rule:" thm');
    fun err (msg, thm) = (cond_tracing ctxt (fn () => print_thm0 ctxt msg thm); NONE);
  in
    (case prover thm' of
      NONE => err ("Congruence proof failed.  Could not prove", thm')
    | SOME thm2 =>
        (case check_conv ctxt true (Drule.beta_eta_conversion t) thm2 of
          NONE => err ("Congruence proof failed.  Should not have proved", thm2)
        | SOME thm2' =>
            (*a change of the term is one step of Simp_Steps*)
            if op aconv (apply2 Thm.term_of (Thm.dest_equals (Thm.cprop_of thm2')))
            then NONE else (Simp_Steps.step ctxt; SOME thm2')))
  end;

val vA = (("A", 0), propT);
val vB = (("B", 0), propT);
val vC = (("C", 0), propT);

fun transitive1 NONE NONE = NONE
  | transitive1 (SOME thm1) NONE = SOME thm1
  | transitive1 NONE (SOME thm2) = SOME thm2
  | transitive1 (SOME thm1) (SOME thm2) = SOME (Thm.transitive thm1 thm2);

(*the knowledge of the n arguments of u*)
fun spine_knowledge run ctxt u skel ext n =
  let
    fun go 0 _ _ _ acc = acc
      | go k (v as f $ _) s e acc =
          let val Mark (fs, fe) = know_fun run ctxt v s e
          in go (k - 1) f fs fe (norm_mark (know_arg run ctxt v s e) :: acc) end
      | go _ _ _ _ _ = raise Fail "spine_knowledge";
  in go n u skel ext [] end;

(*the marks of the arguments after congc or a congproc's rule (F6.8): NONE under Today (every
  mark plain, no list built); else SOME (the marks of a1 ... an-1, the mark of an)*)
fun after_prover run ctxt skel ext cong t0 t : (mark list * mark) option =
  (case ext of
    Today => NONE
  | _ =>
      let
        val (h0, args0) = strip_comb (Thm.term_of t0);
        val (h1, args1) = strip_comb (Thm.term_of t);
        val n = length args0;
      in
        if not (h0 aconv h1) orelse length args1 <> n then SOME (replicate (n - 1) plain, plain)
        else
          let
            val ms = spine_knowledge run ctxt (Thm.term_of t0) skel ext n;
            (*an argument the rule freezes: the same variable on both sides*)
            val frozen =
              (case try (Logic.dest_equals o Thm.concl_of) cong of
                SOME (l, r) =>
                  let val ls = snd (strip_comb l) and rs = snd (strip_comb r)
                  in
                    fn i => i < length ls andalso i < length rs andalso nth ls i aconv nth rs i
                  end
              | NONE => K false);
            fun mark_at i =
              if not (nth args0 i aconv nth args1 i) then plain
              else if frozen i then nth ms i
              else (case nth ms i of m as Mark (_, Done _) => m | _ => plain);
            val marks = map mark_at (0 upto n - 1);
          in SOME (take (n - 1) marks, List.last marks) end
      end);

fun spine_of NONE = plain
  | spine_of (SOME (leaves, last)) = app (fold (fn m => fn f => app f m) leaves plain) last;

fun last_of NONE = plain
  | last_of (SOME (_, last)) = last;


(* a taken rule at a term: its instantiation, premises, fills (F5.4, MQ 2.6, F5.6) *)

(*the function part and the n arguments of ct*)
fun strip_args n ct =
  let
    fun strip 0 c acc = (c, acc)
      | strip k c acc = let val (f, x) = Thm.dest_comb c in strip (k - 1) f (x :: acc) end;
  in strip n ct [] end;

(*the selection's instantiation of a, the left-side variable of every argument the rule does
  not read at its value in cargs; the key of a variable of the incremented rule; the increment*)
fun unread_inst (run: run) (a: taken) cargs =
  let
    val rule = #rule a;
    val inc = #maxidx run + 1;
    val (instT, insts0) = #inst a;
    val instT' = TVars.map (K Thm.typ_of) instT;
    fun key (xi, T) = (xi, Term_Subst.instantiateT instT' T);
    val lhs_args = snd (strip_comb (Logic.incr_indexes ([], inc) (#lhs rule)));
    val insts1 =
      fold (fn i =>
          if member (op =) (#reads rule) i then I
          else (case nth lhs_args i of Var v => Vars.update (key v, nth cargs i) | _ => I))
        (0 upto length cargs - 1) insts0;
  in (instT, insts1, key, inc) end;

(*the premise's \<And>-variables fixed at the argument v: the premise's body, the argument's body,
  the variables (each with the name its binder gets back: the argument's own, else the
  premise's), the context, the knowledge of the body*)
fun fix_params _ 0 prem v m zs ctxt' = (prem, v, rev zs, ctxt', m)
  | fix_params run k prem v (Mark (s, e)) zs ctxt' =
      let
        val (a, (z, v'), ctxt'', m') =
          (case Thm.term_of v of
            Abs (a, _, _) =>
              let val (zv, c) = Variable.dest_abs_cterm v ctxt'
              in (a, zv, c, know_body run ctxt' (Thm.term_of v) s e) end
          | _ =>
              let
                val x = (case Thm.term_of prem of _ $ Abs (x, _, _) => x | _ => "z");
                val ([x'], c) = Variable.variant_fixes [x] ctxt';
                val T = Term.domain_type (Thm.typ_of_cterm v);
                val z = Thm.cterm_of c (Free (x', T));
              in (x, (z, Thm.apply v z), c, fresh) end);
        val prem' = Thm.rhs_of (Thm.beta_conversion false (Thm.apply (Thm.dest_arg prem) z));
      in fix_params run (k - 1) prem' v' m' ((a, z) :: zs) ctxt'' end;

fun strip_hyps 0 p = ([], p)
  | strip_hyps k p =
      let val (h, p') = Thm.dest_implies p; val (hs, c) = strip_hyps (k - 1) p'
      in (h :: hs, c) end;

fun close_premise hyps zs th =
  fold_rev (Thm.forall_intr o #2) zs (fold_rev Thm.implies_intr hyps th);

(*the body of prem, a premise of an instance, its \<And>-variables fixed as zs*)
fun premise_body zs prem =
  fold (fn (_, z) => fn p =>
    Thm.rhs_of (Thm.beta_conversion false (Thm.apply (Thm.dest_arg p) z))) zs prem;

(*th closed by the k hypotheses and the \<And>-variables of prem, a premise of an instance, its
  variables fixed as zs*)
fun close_at prem zs k th = close_premise (#1 (strip_hyps k (premise_body zs prem))) zs th;

(*a premise whose new value is its old one: refl, closed*)
fun fill run (p: premise) (r: rel) prem v ctxt =
  let
    val (body, lt, zs, _, _) = fix_params run (length (#params p)) prem v fresh [] ctxt;
    val (hyps, _) = strip_hyps (length (#hyps p)) body;
  in close_premise hyps zs (case r of [] => Thm.reflexive lt | m :: _ => #refl_at m lt) end;

fun wrap zs m = fold (K body) zs m;

(*an \<equiv> theorem of an argument's body as one of the argument v; v and the abstracted left
  side, which fix_params made from v, have the same eta-normal form*)
fun abstracted (th, zs) v =
  let
    val th1 = fold_rev (fn (a, z) => Thm.abstract_rule a z) zs th;
  in
    if Thm.term_of (Thm.lhs_of th1) aconv Thm.term_of v then th1
    else
      let
        val back = Thm.symmetric (Thm.eta_conversion (Thm.lhs_of th1));
        val from_v =
          if Thm.term_of (Thm.lhs_of back) aconv Thm.term_of v then back
          else Thm.transitive (Thm.eta_conversion v) back;  (*v eta-expanded in part*)
      in Thm.transitive from_v th1 end
  end;

(*the relation a taken rule gives argument i*)
fun arg_rel (a: taken) i =
  (case nth (#args a) i of Enter (_, r) => r | Fill (_, r) => r | Frozen => []);


(* way M: the plan of a merge (F5.5 with check_1 and check_8) *)

(*the standard list of members of the normal forms Rs (Cong_Entailment.join), cached*)
fun join_of (run: run) ctxt Rs =
  let
    val Rs' = sort_distinct Term_Ord.term_ord Rs;
    val key = Term.list_comb (Const ("extended_cong join", dummyT), Rs');
  in
    (case Termtab.lookup (#joins (! (#cache run))) key of
      SOME (members, _) => members
    | NONE =>
        let
          val _ = tick run Simp_Stats.Joins;
          val x = Cong_Entailment.join ctxt Rs';
          val _ = update_cache run (map_cache_joins (Termtab.update (key, x)));
        in #1 x end)
  end;

(*the size of t, counted no further than just above the bound*)
fun size_upto bound t =
  let
    fun count (Abs (_, _, b)) n = if n > bound then n else count b (n + 1)
      | count (f $ u) n = if n > bound then n else count u (count f (n + 1))
      | count _ n = n + 1;
  in count t 0 end;

(*of the arguments is (not empty) the one with the smallest term, then the smallest index; the
  sizes are counted only as far as the smallest one reaches*)
fun smallest_arg _ [i] = i
  | smallest_arg args is =
      let
        fun pick bound =
          (case filter (fn (_, k) => k <= bound)
              (map (fn i => (i, size_upto bound (nth args i))) is) of
            [] => pick (4 * bound)
          | sized => #1 (hd (sort (prod_ord int_ord int_ord o apply2 swap) sized)));
      in pick 16 end;

(*the passes in their order and the locally assumed hypotheses the plan used, taken in the
  visiting order; and whether the order rests on the sizes of the node's arguments*)
fun merge_plan (run: run) ctxt (taken: taken list) t0 : (pass list * term list) * bool =
  let
    val t = Thm.term_of t0;
    val args = snd (strip_comb t);
    val n = length args;
    val by_size = Unsynchronized.ref false;
    val dep = Unsynchronized.ref ([]: term list);
    fun note d = dep := d @ ! dep;
    fun reads k j = member (op =) (#reads (#rule (nth taken k))) j;
    fun mentions j hyps =
      exists (Term.exists_subterm (fn Free (x, _) => x = placeholder_name j | _ => false)) hyps;
    (*every premise of every taken rule, in the frame: (rule index, premise, frame)*)
    val prems =
      maps (fn (k, a: taken) =>
          map2 (fn p => fn f => (k, p, f)) (#premises (#rule a))
            (frame_premises true run (#rule a, #rthm a, #inst a) t))
        (map_index I taken);
    fun implies (_, _, p) (_, _, q) = implies_here run ctxt note p q;
    (*step 1: a premise that implies another is dropped.  Of two that imply each other the one
      stays whose rule has a hypothesis about the argument in another premise (MQ 2.4: one
      instance of that rule can then lift both arguments), else the earlier rule's*)
    fun wants k i =
      exists (fn p: premise => #arg p <> i andalso member (op =) (#hyp_vars p) i)
        (#premises (#rule (nth taken k)));
    fun preferred i k' k =
      let val w' = wants k' i and w = wants k i
      in if w' = w then k' < k else w' end;
    fun kept ps =
      filter (fn x as (k, p: premise, _) =>
        not (exists (fn y as (k', _, _) =>
          k' <> k andalso implies x y andalso
          (preferred (#arg p) k' k orelse not (implies y x))) ps)) ps;
    (*step 2: groups by \<And>-types, left related term and set of hypotheses; one group per
      premise when the hypotheses mention the argument's own placeholder*)
    fun same_group (_, _, p: frame) (_, _, q: frame) =
      #types p = #types q andalso #left p aconv #left q andalso
      eq_set (op aconv) (#hyps p, #hyps q);
    fun group [] = []
      | group (x :: xs) =
          let val (g, rest) = List.partition (same_group x) xs in (x :: g) :: group rest end;
    fun split i (g as (_, _, f: frame) :: _) = if mentions i (#hyps f) then map single g else [g]
      | split _ [] = [];
    (*step 3, 4: the group's relation and, per member, its lifting rule: of the premises of
      that relation the first in the visiting order whose rule does not read i, else the first*)
    fun lifting_of i xs =
      (case find_first (fn ((k, _, _), _) => not (reads k i)) xs of SOME x => x | NONE => hd xs);
    fun relation i (g as (k0, p0: premise, f0: frame) :: _) =
          if forall (fn (_, _, f: frame) => #rel f aconv #rel f0) g then
            let val ((k, p, _), _) = lifting_of i (map (rpair ()) g)
            in SOME (arg_rel (nth taken k0) (#arg p0), [{taken = k, premise = p, conv = NONE}]) end
          else
            let
              (*each premise with its relation's normal-form equation and normal form*)
              val gx =
                map (fn x as (_, _, f: frame) =>
                  let val eq = normal_form run ctxt (#rel f)
                  in (x, (eq, normal_term (#rel f) eq)) end) g;
              val members = join_of run ctxt (map (#2 o #2) gx);
              fun lift S =
                let
                  val ((k, p, f: frame), (eq, _)) =
                    lifting_of i (filter (fn (_, (_, nf)) => nf aconv S) gx);
                  val conv =
                    (case eq of
                      NONE => NONE
                    | SOME _ =>
                        (case into_fn run ctxt S NONE [(#rel f, eq)] (reach_member 0) of
                          SOME (_, conv, d) => (note d; SOME conv)
                        | NONE => raise Fail "merge_plan"));
                in {taken = k, premise = p, conv = conv} end;
            in
              (case map_until (member_of run ctxt o Thm.cterm_of ctxt) members of
                NONE => NONE
              | SOME ms => (List.app (note o #dep) ms; SOME (ms, map lift members)))
            end
      | relation _ [] = raise Fail "merge_plan";
    fun passes_of i =
      let
        val gs =
          maps (split i) (group (kept (filter (fn (_, p: premise, _) => #arg p = i) prems)));
        (*a group whose join gives a member that cannot be built is split (not in the design)*)
        fun pass (g: (int * premise * frame) list) =
          (case relation i g of
            SOME (rel, lifting) =>
              let val (k0, p0, f0) = hd g in
                [{arg = i, first = (k0, p0), rel = rel, lifting = lifting,
                  hyp_args = filter (fn j => j <> i andalso mentions j (#hyps f0)) (0 upto n - 1)}
                  : pass]
              end
          | NONE => maps (pass o single) g);
      in maps pass gs end;
    val per_arg = map (fn i => (i, passes_of i)) (0 upto n - 1) |> filter_out (null o #2);
    fun passes i = the (AList.lookup (op =) per_arg i);
    (*edges, i before j: hard when a lifting rule of i reads j; soft when a group of j has
      hypotheses about i.  On a cycle of soft edges the smallest argument goes first: its pass
      is the cheap one to run again when a later change makes it stale*)
    fun hard i j =
      exists (fn {lifting, ...}: pass =>
        exists (fn {taken = k, ...}: lifting => reads k j) lifting) (passes i);
    fun soft i j = exists (fn {hyp_args, ...}: pass => member (op =) hyp_args i) (passes j);
    fun kahn [] acc = rev acc
      | kahn rest acc =
          let
            fun free edge i = not (exists (fn j => j <> i andalso edge j i) rest);
            val next =
              (case find_first (free (fn j => fn i => hard j i orelse soft j i)) rest of
                SOME i => i
              | NONE =>
                  (case filter (free hard) rest of
                    [] => hd rest
                  | [i] => i
                  | is => (by_size := true; smallest_arg args is)));
          in kahn (remove (op =) next rest) (next :: acc) end;
    val order = kahn (map #1 per_arg) [];
    (*the passes of one argument together, by the visiting order of their first rule*)
    val plan =
      maps (fn i => sort (int_ord o apply2 (fn p: pass => #1 (#first p))) (passes i)) order;
  in ((plan, ! dep), ! by_size) end;

(*The plan depends on the node only through the frames of the taken rules (frame_premises):
  the rules, the members they reach, and the node's arguments except those that are a plain
  variable of the left side which the rule does not read (of these only the type).  That is
  the key.  The plan holds where the hypotheses are assumed on which it and the members of
  its passes rest: what it proved it proved from them, and where it could not prove that one
  premise implies another it keeps both, which is right everywhere.  A plan whose order
  rests on the sizes of the arguments is not kept.*)
fun merge_plan_memo (run: run) ctxt (rel: rel) (taken: taken list) t0 =
  let
    val (_, args) = strip_comb (Thm.term_of t0);
    fun part (a: taken) =
      let
        val rule = #rule a;
        val lhs_args = snd (strip_comb (#lhs rule));
        fun arg j u =
          if not (member (op =) (#reads rule) j) andalso is_Var (nth lhs_args j)
          then Free (placeholder_name j, Term.fastype_of u) else u;
        val reached =
          (case #target a of
            To_Eq => []
          | Into (n, _) => [Thm.term_of (#rel n)]);
      in
        (*the rule's id as the head of its part of the key*)
        Term.list_comb (Bound (#id rule), reached @ map_index (fn (j, u) => arg j u) args)
      end;
    val key =
      Term.list_comb (Const ("extended_cong plan", dummyT),
        map (Thm.term_of o #rel) rel @ map part taken);
  in
    (case lookup_record run ctxt (#2 (#memos (! (#cache run)))) key of
      SOME plan => plan
    | NONE =>
        let
          val (plan as (passes, plan_dep), by_size) = merge_plan run ctxt taken t0;
          val dep =
            fold (fn p: pass => fold (fn n: member => union (op aconv) (#dep n)) (#rel p))
              passes plan_dep;
          val _ =
            if by_size then ()
            else
              update_cache run
                (map_cache_memos (fn (a, plans, sets) =>
                  (a, add_record key (Theorem (plan, dep)) plans, sets)));
        in plan end)
  end;

(*the instantiation of the taken rule a at the arguments cargs: the new value of an argument
  from news, else the argument itself*)
fun new_inst (run: run) (a: taken) cargs news =
  let val (instT, insts1, key, inc) = unread_inst run a cargs in
    (instT,
      fold (fn p: premise =>
          Vars.update (key (incr_var inc (#new p)),
            (case AList.lookup (op =) news (#arg p) of
              SOME v => v
            | NONE => nth cargs (#arg p))))
        (#premises (#rule a)) insts1)
  end;

(*a result at L as one at ct, which is L up to beta-eta*)
fun from_term ct L r =
  if Thm.term_of L aconv Thm.term_of ct then r
  else
    compose (Eq (Thm.transitive (Drule.beta_eta_conversion ct)
      (Thm.symmetric (Drule.beta_eta_conversion L)), plain)) r;

(*the instance inst of the taken rule a at the term ct, each premise proved by proof (from the
  premise and its instance), the conditions as proved at selection: the result at the position*)
fun rule_instance (run: run) ctxt (a: taken) ct inst proof =
  let
    val rule = #rule a;
    val (clhs, crhs) = #sides a;
    val th0 =
      Thm.instantiate_beta inst
        (Thm.rename_boundvars (Thm.term_of clhs) (Thm.term_of ct) (#rthm a));
    val _ = cond_tracing ctxt (fn () => print_thm0 ctxt "Applying congruence rule:" th0);
    fun proof_at j =
      (case find_index (fn c => c = j) (#conds rule) of
        ~1 =>
          proof (the (find_first (fn p: premise => #index p = j) (#premises rule)))
            (Thm.cprem_of th0 (j + 1))
      | k => nth (#conds a) k);
    val th = implies_elim_list_fit th0 (map proof_at (0 upto Thm.nprems_of th0 - 1));
    val L = Thm.instantiate_beta_cterm inst clhs;
    val R = Thm.instantiate_beta_cterm inst crhs;
  in
    tick run Simp_Stats.Instances;
    from_term ct L (target_result (#target a) (L, R) th)
  end;

(*way M, a change of one argument that waits for its lift: the lifting rule's premise for the
  argument, the run's theorem in that premise's relation, the new value, the \<And>-variables
  and the hypotheses its pass entered the argument under; alone: how the pass lifts it by
  itself, from the node's term and arguments (set where the pass has several runs for the
  rule)*)
type change =
 {arg: int, premise: premise, thm: thm, new: cterm, zs: (string * cterm) list,
  hyps: cterm list, alone: (cterm -> cterm list -> result) option};

(*one instance of the taken rule a at the arguments cargs can lift the changes together: each
  hypothesis an argument was entered under is a hypothesis of its premise in that instance*)
fun lifts_together (run: run) (a: taken) cargs (changes: change list) =
  forall (null o #hyps) changes orelse
  let
    val inst = new_inst run a cargs (map (fn c: change => (#arg c, #new c)) changes);
    fun holds ({premise = p, zs, hyps, ...}: change) =
      null hyps orelse
      let
        val prem = Thm.instantiate_beta_cterm inst (Thm.cprem_of (#rthm a) (#index p + 1));
        val hs = map Thm.term_of (#1 (strip_hyps (length (#hyps p)) (premise_body zs prem)));
      in forall (member (op aconv) hs o Thm.term_of) hyps end;
  in forall holds changes end;

(*the changes, of different arguments, lifted by one instance of the taken rule a at the term
  ct with the arguments cargs (F5.6 step 3.2 for several arguments): every other premise
  filled*)
fun lift_together (run: run) ctxt (a: taken) ct cargs (changes: change list) =
  rule_instance run ctxt a ct
    (new_inst run a cargs (map (fn c: change => (#arg c, #new c)) changes))
    (fn p => fn prem =>
      (case find_first (fn c: change => #arg c = #arg p) changes of
        SOME c => close_at prem (#zs c) (length (#hyps p)) (#thm c)
      | NONE => fill run p (arg_rel a (#arg p)) prem (nth cargs (#arg p)) ctxt));

(*the lifter of taken rule a for argument i at the arguments cargs of ct (F5.6 step 3.2):
  (\<And>z. H \<Longrightarrow> S (?s z) (?t z)) \<Longrightarrow> kappa L R, every other premise filled, the
  conditions discharged (the premise of i moved last, not assumed: it has schematic
  variables); ?s is not open when the rule reads i.  With the open variables and the sides*)
fun make_lifter (run: run) ctxt (a: taken) i ct cargs =
  let
    val rule = #rule a;
    val reads_i = member (op =) (#reads rule) i;
    val idx = Thm.maxidx_of (#rthm a) + 1;
    val T = Thm.typ_of_cterm (nth cargs i);
    val vs = (("s", idx), T) and vt = (("t", idx), T);
    val cargs' = if reads_i then cargs else nth_map i (K (Thm.cterm_of ctxt (Var vs))) cargs;
    val (instT, insts) = new_inst run a cargs' [(i, Thm.cterm_of ctxt (Var vt))];
    val (clhs, crhs) = #sides a;
    val th0 =
      Thm.instantiate_beta (instT, insts)
        (Thm.rename_boundvars (Thm.term_of clhs) (Thm.term_of ct) (#rthm a));
    val k_i = #index (the (find_first (fn p: premise => #arg p = i) (#premises rule)));
    fun proof j =
      (case find_index (fn c => c = j) (#conds rule) of
        ~1 =>
          let val p = the (find_first (fn p: premise => #index p = j) (#premises rule)) in
            fill run p (arg_rel a (#arg p)) (Thm.cprem_of th0 (j + 1)) (nth cargs (#arg p)) ctxt
          end
      | k => nth (#conds a) k);
    val th1 =
      implies_elim_list_fit (Thm.permute_prems k_i 1 th0)
        (map proof (filter_out (fn j => j = k_i) (0 upto Thm.nprems_of th0 - 1)));
    val L = Thm.instantiate_beta_cterm (instT, insts) clhs;
    val R = Thm.instantiate_beta_cterm (instT, insts) crhs;
  in (th1, if reads_i then NONE else SOME vs, vt, L, R) end;

fun bottomc ((simprem, useprem, mutsimp), prover, maxidx, stats, merge) =
  let
    (*one traversal per call; eq_conv is a traversal of this call, sharing its cache*)
    fun traversal cache =
      let
        val run: run =
          {prover = prover, maxidx = maxidx, cache = cache,
            eq_conv = fn ctxt => traversal cache ctxt, stats = stats, merge = merge};

        (*a Var of a right side is resolved before any decision; consult of Today inlined*)
        fun botc rel skel ext ctxt t =
          (case ext of
            Today =>
              if not (is_Var skel) then visit rel skel ext NONE NONE false ctxt t
              else if null rel then (tick run Simp_Stats.Skips; same_plain)
              else decide rel skel ext ctxt t
          | Env tab =>
              if is_Var skel then
                (case Vars.lookup tab (dest_Var skel) of
                  NONE => botc rel dVar Today ctxt t
                | SOME (Mark (s, e)) => botc rel s e ctxt t)
              else visit rel skel ext NONE NONE false ctxt t
          | _ => decide rel skel ext ctxt t)

        and decide rel skel ext ctxt t =
          (case consult run ctxt rel skel ext t of
            Skip_plain => (tick run Simp_Stats.Skips; same_plain)
          | Skip m =>
             (tick run Simp_Stats.Skips;
              (case ext of Done _ => tick run Simp_Stats.Recorded_Skips | _ => ());
              Same m)
          | As_is => visit rel skel ext NONE NONE false ctxt t
          | Visit {know = Mark (s, e), tried, prior, descent_done} =>
             (if is_some tried then tick run Simp_Stats.Differences else ();
              visit rel s e tried prior descent_done ctxt t))

        (*prior: the valid record a difference starts from; it grows when nothing changes*)
        and visit rel skel ext tried prior dd ctxt t =
          let
            val _ = tick run Simp_Stats.Visits;
            val r1 = subc rel skel ext dd ctxt t;
            val t1 = rhs_of t r1;
          in
            (case rewritec run rel (if is_same r1 then tried else NONE) ctxt t1 (mark_of r1) of
              NONE =>
                let val r = stamp run ctxt rel r1 in
                  (case prior of
                    SOME old => if is_same r1 then with_mark r (grow old (mark_of r)) else r
                  | NONE => r)
                end
            | SOME (r2, Mark (skel2, ext2)) =>
                compose (compose r1 r2) (botc rel skel2 ext2 ctxt (rhs_of t1 r2)))
          end

        and try_botc ctxt t =
          (case botc [] skel0 Today ctxt t of
            Eq (trec1, _) => trec1
          | Same _ => Thm.reflexive t
          | Steps _ => raise Fail "try_botc")

        and subc rel skel ext dd ctxt t0 =
          let val Simpset (_, {congs, ext_congs, ...}) = simpset_of ctxt in
            (case Thm.term_of t0 of
              Abs (a, _, _) =>
                let
                  val ((v, t'), ctxt') = Variable.dest_abs_cterm t0 ctxt;
                  val r =
                    (case ext of
                      Today => botc [] (skel_body skel) Today ctxt' t'
                    | _ =>
                        let val Mark (s, e) = know_body run ctxt (Thm.term_of t0) skel ext
                        in botc [] s e ctxt' t' end);
                in
                  (case r of
                    Same m => same (body m)
                  | Eq (thm, m) => Eq (Thm.abstract_rule a v thm, body m)
                  | Steps _ => raise Fail "subc")
                end
            | t $ _ =>
              (case t of
                Const ("Pure.imp", _) $ _  => impc skel ext ctxt t0
              | Abs _ =>
                  let
                    val thm = Thm.beta_conversion false t0;
                    val Mark (s, e) = know_beta skel ext;
                  in eq_then thm (subc rel s e false ctxt (Thm.rhs_of thm)) end
              | _ => app_node rel skel ext dd congs ext_congs t ctxt t0)
            | _ => same_plain)
          end

        (*an application with a constant or free head: the extended rules first, else today's
          descent at every relation*)
        and app_node rel skel ext dd congs (ext_tab, _) t ctxt t0 =
          let val (h, ts) = strip_comb t in
            if Congtab.is_empty ext_tab then
              if dd then Same (Mark (skel, ext)) else descent skel ext congs h ts ctxt t0
            else
              let
                val entry =
                  (case cong_name h of SOME a => Congtab.lookup ext_tab a | NONE => NONE);
                (*no selection where the head has no rule for this position (F5.1 item 1)*)
                val selected =
                  (case entry of
                    SOME e => if has_rules_at rel e then select run rel e ctxt t0 else NONE
                  | NONE => NONE);
              in
                (case selected of
                  SOME (taken, report) => extc rel skel ext taken report (the entry) h ctxt t0
                | NONE =>
                    if dd then Same (Mark (skel, ext))
                    else
                      after_descent rel ext_tab entry h (length ts + 1) ctxt t0
                        (descent skel ext congs h ts ctxt t0))
              end
          end

        (*the taken rules: way S (MQ 2.7), rounds of applications; way M with several (F5.6),
          the sweep of a merge; then re-selection, the walk, the mark*)
        and extc rel skel ext (taken: taken list) (report: report) entry h ctxt t0 =
          if #merge run andalso length taken > 1 then
            merge_extc rel skel ext taken report entry h ctxt t0
          else
            let
              val n = length (#args (hd taken));
              val reads = reads_at rel entry;
              (*MQ 2.7: an argument changed after an application of the round depended on it*)
              fun stale log =
                let
                  fun within (a: taken, ch) = exists (member (op =) (#hyp_reads (#rule a))) ch;
                  fun across [] = false
                    | across ((a, _) :: later) =
                        exists (fn (_, ch) => exists (member (op =) (entered a @ #hyp_args a)) ch)
                          later orelse across later;
                in exists within log orelse across log end;
              fun round r spine =
                let
                  val _ = tick run Simp_Stats.Rounds;
                  fun go [] r spine log = (r, spine, rev log, false)
                    | go (a :: rest) r spine log =
                        let
                          val (r1, spine1, changed) = apply_one a spine ctxt (rhs_of t0 r);
                          val r' = compose r r1;
                          val log' = (a, changed) :: log;
                        in
                          if exists (member (op =) reads) changed then (r', spine1, rev log', true)
                          else go rest r' spine1 log'
                        end;
                  val (r', spine', log, trigger1) = go taken r spine [];
                in
                  if trigger1 then (r', spine', true)
                  else if stale log then round r' spine'
                  else (r', spine', false)
                end;
            in
              extc_tail rel taken report h ctxt t0 n
                (round same_plain (spine_knowledge run ctxt (Thm.term_of t0) skel ext n))
            end

        (*after the taken rules: re-selection (triggers 1-3), else the walk, trigger 4 and the
          node's mark (F5.7, F6.1)*)
        and extc_tail rel taken report h ctxt t0 n (r, spine, reselect) =
          let
            val t1 = rhs_of t0 r;
            val form = App (fold (fn m => fn f => app f m) (take (n - 1) spine) plain,
              List.last spine);
          in
            if reselect then
             (tick run Simp_Stats.Reselections;
              compose r (subc rel skel0 (Open form) false ctxt t1))
            else
              let val (cl, cr) = Thm.dest_comb t1 in
                (case post_process h (n - 1) (SOME (take (n - 1) spine)) ctxt cl of
                  NONE =>
                    with_mark r
                      (done run ctxt rel false
                        (eq_complete_of run ctxt rel taken report form (Thm.term_of t1))
                        (#dep report) form)
                | SOME (thm', m') =>
                    let val r' = compose r (Eq (Thm.combination thm' (Thm.reflexive cr), plain))
                    in
                      tick run Simp_Stats.Reselections;
                      compose r'
                        (subc rel skel0 (Open (App (unkept m', List.last spine))) false ctxt
                          (rhs_of t0 r'))
                    end)
              end
          end

        (*way M, several taken rules (F5.5-5.7 with check_1): the plan, one sweep of its passes,
          then re-selection when a read argument changed (trigger 1), a hypothesis read an old
          value (trigger 2), a pass is stale (trigger 3), or the sweep ended early*)
        and merge_extc rel skel ext (taken: taken list) (report: report) entry h ctxt t0 =
          let
            val n = length (#args (hd taken));
            val (passes, plan_dep) = merge_plan_memo run ctxt rel taken t0;
            val (r, spine, log, early) =
              merge_round taken passes (spine_knowledge run ctxt (Thm.term_of t0) skel ext n)
                ctxt t0;
            val t1 = rhs_of t0 r;
            val _ = if is_same r then () else Simp_Steps.step ctxt;
            val (_, args0) = strip_comb (Thm.term_of t0);
            val (_, args1) = strip_comb (Thm.term_of t1);
            val changed = filter (fn i => not (nth args0 i aconv nth args1 i)) (0 upto n - 1);
            fun stale [] = false
              | stale ((p: pass, _) :: later) =
                  exists (fn (q: pass, ch) =>
                    ch andalso (#arg q = #arg p orelse member (op =) (#hyp_args p) (#arg q))) later
                  orelse stale later;
            val reselect =
              early orelse exists (member (op =) (reads_at rel entry)) changed orelse
              exists (fn a: taken => exists (member (op =) (#hyp_reads (#rule a))) changed) taken
              orelse stale log;
          in
            extc_tail rel taken {eq_matched = #eq_matched report, dep = plan_dep @ #dep report}
              h ctxt t0 n (r, spine, reselect)
          end

        (*one sweep of a merge (F5.6 with check_1): each pass enters its argument at its group's
          relation under the hypotheses of the group's first premise read at the current
          arguments; each run of its result waits for its lift through its member's lifting
          rule.  Changes of different arguments that wait for one rule are lifted by one
          instance of it, where that instance gives each the hypotheses it was entered under;
          else the waiting ones are lifted first.  A pass is entered, and a run taken up, only
          while the arguments its lifting rules read keep their values at selection, else the
          sweep ends early.  The result, the arguments' marks, the passes run (whether each
          changed its argument), whether the sweep ended early*)
        and merge_round (taken: taken list) passes spine0 ctxt t0 =
          let
            val _ = tick run Simp_Stats.Rounds;
            val n = length spine0;
            val (_, cargs0) = strip_args n t0;
            fun keeps cargs (a: taken) except =
              forall (fn j =>
                  j = except orelse Thm.term_of (nth cargs j) aconv Thm.term_of (nth cargs0 j))
                (#reads (#rule a));
            (*the state: the result r of what is lifted, its right side with its arguments;
              the rule and the changes that wait; the arguments with the waiting new values*)
            fun at r =
              let val cur = rhs_of t0 r; val (_, start) = strip_args n cur
              in (r, cur, start, NONE, start) end;
            fun lifted (st as (_, _, _, NONE, _)) = st
              | lifted (r, cur, start, SOME (k, changes), _) =
                  at (compose r
                    (case changes of
                      [{alone = SOME lift, ...}: change] => lift cur start
                    | _ => lift_together run ctxt (nth taken k) cur start changes));
            fun waits st k (c: change) =
              let
                val joined =
                  (case st of
                    (_, _, start, SOME (k', changes), _) =>
                      if k' = k andalso
                        not (exists (fn c': change => #arg c' = #arg c) changes) andalso
                        lifts_together run (nth taken k) start (c :: changes)
                      then SOME (c :: changes) else NONE
                  | _ => NONE);
                val (r, cur, start, _, cargs) = if is_some joined then st else lifted st;
              in
                (r, cur, start, SOME (k, the_default [c] joined),
                  nth_map (#arg c) (K (#new c)) cargs)
              end;
            fun go [] st spine log = (#1 (lifted st), spine, rev log, false)
              | go ((pass as {arg = i, first = (k0, p0), rel = grel, lifting, ...}: pass) :: rest)
                  (st as (_, cur, _, _, cargs)) spine log =
                  if not (forall (fn {taken = k, ...}: lifting => keeps cargs (nth taken k) i)
                    lifting)
                  then (#1 (lifted st), spine, rev log, true)  (*not entered: a read argument
                                                                 changed*)
                  else
                    let
                      val _ = tick run Simp_Stats.Passes;
                      (*the group's first premise at the current arguments*)
                      val a0 = nth taken k0;
                      val (instT, insts1, key, inc) = unread_inst run a0 cargs;
                      val insts =
                        fold (fn p: premise =>
                            if #arg p = i then I
                            else Vars.update (key (incr_var inc (#new p)), nth cargs (#arg p)))
                          (#premises (#rule a0)) insts1;
                      fun prem () =
                        Thm.instantiate_beta_cterm (instT, insts)
                          (Thm.cprem_of (#rthm a0) (#index p0 + 1));
                      val (res, lt, hyps, zs) =
                        enter_premise p0 grel prem (nth cargs i) (nth spine i) ctxt;
                      fun next st' m changed =
                        go rest st' (nth_map i (K m) spine) ((pass, changed) :: log);
                      fun no_hyp th =
                        not (exists (fn h =>
                          member (op aconv) (Thm.hyps_of th) (Thm.term_of h)) hyps);
                      (*a run lifted by itself through the lifter of its rule, which is built
                        at the rule's first such run*)
                      val lifters = Unsynchronized.ref ([]: (int * (thm * (indexname * typ)
                        option * (indexname * typ) * cterm * cterm)) list);
                      fun lifter_of k =
                        (case AList.lookup (op =) (! lifters) k of
                          SOME x => x
                        | NONE =>
                            let val x = make_lifter run ctxt (nth taken k) i cur cargs
                            in lifters := (k, x) :: ! lifters; x end);
                      fun alone k (pk: premise) th d cur' cargs' =
                        let
                          val (lifter, vs, vt, L, R) = lifter_of k;
                          val inst =
                            (TVars.empty,
                              (case vs of
                                SOME s => Vars.make2 (s, nth cargs' i) (vt, d)
                              | NONE => Vars.make1 (vt, d)));
                          val lifter' = Thm.instantiate_beta inst lifter;
                          val _ =
                            cond_tracing ctxt (fn () =>
                              print_thm0 ctxt "Applying congruence rule:" lifter');
                          val closed =
                            close_at (Thm.cprem_of lifter' 1) zs (length (#hyps pk)) th;
                          val L' = Thm.instantiate_beta_cterm inst L;
                          val R' = Thm.instantiate_beta_cterm inst R;
                        in
                          tick run Simp_Stats.Instances;
                          from_term cur' L'
                            (target_result (#target (nth taken k)) (L', R')
                              (implies_elim_fit lifter' closed))
                        end;
                      (*the runs (its member's index, its step) taken up in turn; whether
                        the sweep ends early*)
                      fun take_up _ [] st' = (st', false)
                        | take_up several ((j, th, a_lhs, a_rhs) :: runs)
                            (st' as (_, _, _, _, cargs')) =
                            let val {taken = k, premise = pk, conv} = nth lifting j in
                              if not (keeps cargs' (nth taken k) ~1) then (st', true)
                              else
                                let
                                  val th1 =
                                    (case conv of
                                      NONE => th
                                    | SOME f => implies_elim_fit (f (a_lhs, a_rhs)) th);
                                  val d = fold_rev Thm.lambda_name zs a_rhs;
                                in
                                  take_up several runs
                                    (waits st' k
                                      {arg = i, premise = pk, thm = th1, new = d, zs = zs,
                                        hyps = hyps,
                                        alone =
                                          if several k then SOME (alone k pk th1 d) else NONE})
                                end
                            end;
                      fun index_of (s: step) =
                        (case find_index (fn mb => same_member (mb, #member s)) grel of
                          ~1 => raise Fail "merge_round"
                        | j => j);
                      fun changed_by runs m =
                        let
                          (*the rules that lift several runs of this pass*)
                          val counts =
                            (case runs of
                              [_] => []
                            | _ =>
                                fold (fn (j, _, _, _) =>
                                    AList.map_default (op =) (#taken (nth lifting j), 0)
                                      (fn c => c + 1))
                                  runs []);
                          fun several k = the_default 0 (AList.lookup (op =) counts k) > 1;
                        in
                          (case take_up several runs st of
                            (st', false) => next st' (wrap zs m) true
                          | (st', true) =>
                              (*the sweep ends; an argument lifted only in part: fresh*)
                              let val part = not (pointer_eq (st', st)) in
                                (#1 (lifted st'), if part then nth_map i (K fresh) spine else spine,
                                  rev ((pass, part) :: log), true)
                              end)
                        end;
                    in
                      (case res of
                        Same m => next st (wrap zs m) false
                      | Eq (th, m) =>
                          if Thm.term_of (Thm.rhs_of th) aconv Thm.term_of lt then
                            next st (wrap zs m) false
                          else if no_hyp th then
                            let
                              val (r1, cur1, start1, _, _) = lifted st;
                              val (cf, _) = strip_args n cur1;
                              val e = abstracted (th, zs) (nth start1 i);
                              val eqT =
                                fold (fn e' => fn acc => Thm.combination acc e')
                                  (map_index (fn (j, v) => if j = i then e else Thm.reflexive v)
                                    start1)
                                  (Thm.reflexive cf);
                            in
                              tick run Simp_Stats.Combinations;
                              next (at (compose r1 (Eq (eqT, plain)))) (wrap zs m) true
                            end
                          else
                            (case grel of
                              [] => changed_by [(0, th, Thm.lhs_of th, Thm.rhs_of th)] m
                            | mb :: _ =>
                                let val s = eq_step mb th
                                in changed_by [(0, #thm s, #lhs s, #rhs s)] m end)
                      | Steps (ss, m) =>
                          changed_by
                            (map (fn s => (index_of s, #thm s, #lhs s, #rhs s)) (steps_list ss)) m)
                    end;
          in go passes (same_plain, t0, cargs0, NONE, cargs0) spine0 [] end

        (*the argument v entered at the premise of p (prem makes its instance, needed only for
          \<And>-variables and hypotheses) at the relation r, under its hypotheses: the result,
          the left related term, the hypotheses, the \<And>-variables*)
        and enter_premise (p: premise) r prem v (m as Mark (s0, e0)) ctxt =
          if null (#params p) andalso null (#hyps p) then (botc r s0 e0 ctxt v, v, [], [])
          else
          let
            val (body, lt, zs, ctxt1, m1) =
              fix_params run (length (#params p)) (prem ()) v m [] ctxt;
            val (hyps, _) = strip_hyps (length (#hyps p)) body;
            val ((rrss, asms), ctxt2) = fold_map rules_of_prem hyps ctxt1 |>> split_list;
            val ctxt3 = if null hyps then ctxt1 else add_rrules (rrss, asms) ctxt2;
            val Mark (s, e) = if null hyps then m1 else under_hyps m1;
          in (botc r s e ctxt3 lt, lt, hyps, zs) end

        (*one application of a taken rule to the node's current term ct (F5.4, MQ 2.6): the
          result, the new knowledge of the arguments, the arguments it changed*)
        and apply_one (a: taken) spine ctxt ct =
          let
            val _ = tick run Simp_Stats.Applications;
            val rule = #rule a;
            val n = length (#args a);
            val (cf, cargs) = strip_args n ct;
            (*the arguments the rule does not read: their left-side variable at the current value*)
            val (instT, insts1, key, inc) = unread_inst run a cargs;
            (*the premises in the theorem's order: the new values and what each argument gives*)
            fun process [] insts outs = (insts, outs)
              | process ((p: premise) :: ps) insts outs =
                  let
                    val i = #arg p;
                    val v = nth cargs i;
                    val newkey = key (incr_var inc (#new p));
                    fun unchanged m =
                      process ps (Vars.update (newkey, v) insts) ((i, (m, NONE)) :: outs);
                  in
                    (case nth (#args a) i of
                      Enter (_, r) =>
                        let
                          fun prem () =
                            Thm.instantiate_beta_cterm (instT, insts)
                              (Thm.cprem_of (#rthm a) (#index p + 1));
                          val (res, lt, hyps, zs) = enter_premise p r prem v (nth spine i) ctxt;
                          fun changed value proof eq m =
                            process ps (Vars.update (newkey, value) insts)
                              ((i, (wrap zs m, SOME (proof, eq))) :: outs);
                          fun no_hyp th =
                            not (exists (fn h =>
                              member (op aconv) (Thm.hyps_of th) (Thm.term_of h)) hyps);
                        in
                          (case res of
                            Same m => unchanged (wrap zs m)
                          | Eq (th, m) =>
                              let val rhs = Thm.rhs_of th in
                                if Thm.term_of rhs aconv Thm.term_of lt then unchanged (wrap zs m)
                                else
                                  changed (fold_rev Thm.lambda_name zs rhs)
                                    (close_premise hyps zs
                                      (case r of
                                        [] => th
                                      | mb :: _ => Thm.implies_elim (#of_eq mb (lt, rhs)) th))
                                    (if no_hyp th then SOME (th, zs) else NONE) m
                              end
                          | Steps (Single st, m) =>
                              changed (fold_rev Thm.lambda_name zs (#rhs st))
                                (close_premise hyps zs (#thm st)) NONE m
                          | Steps _ => raise Fail "apply_one")
                        end
                    | _ => unchanged (nth spine i))
                  end;
            val prems = sort (int_ord o apply2 #index) (#premises rule);
            val (insts, outs) = process prems insts1 [];
            val spine' = map_index (fn (i, m) =>
              (case AList.lookup (op =) outs i of SOME (m', _) => m' | NONE => m)) spine;
            val changed =
              sort int_ord (map_filter (fn (i, (_, SOME _)) => SOME i | _ => NONE) outs);
            fun out i = AList.lookup (op =) outs i;
          in
            if null changed then (same_plain, spine', [])
            else
              let
                val combination =
                  forall (fn i => (case out i of SOME (_, SOME (_, SOME _)) => true | _ => false))
                    changed;
                val result =
                  if combination then
                    let
                      val eqs =
                        map_index (fn (i, v) =>
                          (case out i of
                            SOME (_, SOME (_, SOME e)) => abstracted e v
                          | _ => Thm.reflexive v)) cargs;
                    in
                      tick run Simp_Stats.Combinations;
                      Eq (fold (fn e => fn acc => Thm.combination acc e) eqs (Thm.reflexive cf),
                        plain)
                    end
                  else
                    rule_instance run ctxt a ct (instT, insts) (fn p => fn prem =>
                      (case out (#arg p) of
                        SOME (_, SOME (pr, _)) => pr
                      | _ => fill run p (arg_rel a (#arg p)) prem (nth cargs (#arg p)) ctxt));
              in (Simp_Steps.step ctxt; (result, spine', changed)) end
          end

        (*re-selection after today's descent (checks 3 and 6)*)
        and after_descent rel ext_tab entry h n ctxt t0 r =
          if is_same r then r
          else
            let
              val t1 = rhs_of t0 r;
              val m = mark_of r;
              val (h1, n1) = head_and_arity (Thm.term_of t1);
              fun reselect e =
                (case select run rel e ctxt t1 of
                  NONE => r
                | SOME (taken, report) =>
                   (tick run Simp_Stats.Reselections;
                    compose r
                      (extc rel skel0 (Open (form_of ctxt t0 m)) taken report e h1 ctxt t1)));
            in
              if h1 aconv h andalso n1 = n then
                (case entry of
                  SOME e => if args_changed (reads_at rel e) t0 t1 then reselect e else r
                | NONE => r)
              else if not (holds_at_eq m) then
               (tick run Simp_Stats.Reselections;
                compose r (subc rel skel0 (Open (form_of ctxt t0 m)) false ctxt t1))
              else
                (case entry_with_rules_at rel ext_tab h1 of
                  SOME e => reselect e
                | NONE => r)
            end

        and botc_fun skel ext ctxt t0 ct =
          (case ext of
            Today => botc [] (skel_fun skel) Today ctxt ct
          | _ =>
              let val Mark (s, e) = know_fun run ctxt (Thm.term_of t0) skel ext
              in botc [] s e ctxt ct end)

        and botc_arg skel ext ctxt t0 cu =
          (case ext of
            Today => botc [] (skel_arg skel) Today ctxt cu
          | _ =>
              let val Mark (s, e) = know_arg run ctxt (Thm.term_of t0) skel ext
              in botc [] s e ctxt cu end)

        (*today's descent: its arguments at \<equiv>, its result an \<equiv> theorem*)
        and descent skel ext congs h ts ctxt t0 =
          let
            fun appc () =
              let val (ct, cu) = Thm.dest_comb t0 in
                (case botc_fun skel ext ctxt t0 ct of
                  Eq (thm1, m1) =>
                    (case botc_arg skel ext ctxt t0 cu of
                      Eq (thm2, m2) => Eq (Thm.combination thm1 thm2, app m1 m2)
                    | Same m2 => Eq (Thm.combination thm1 (Thm.reflexive cu), app m1 m2)
                    | Steps _ => raise Fail "appc")
                | Same m1 =>
                    (case botc_arg skel ext ctxt t0 cu of
                      Eq (thm1, m2) => Eq (Thm.combination (Thm.reflexive ct) thm1, app m1 m2)
                    | Same m2 => same (app m1 m2)
                    | Steps _ => raise Fail "appc")
                | Steps _ => raise Fail "appc")
              end;

     (*Prefer congprocs over plain cong rules. In congprocs prefer most specific rules.
       If there is a matching congproc, then look into the result:
         1. plain equality: consider normalisation complete (just as with a plain congruence rule),
         2. conditional rule: treat like congruence rules like SOME cong case below.*)

            fun app_cong () =
              (case app_congprocs ctxt t0 of
                SOME (thm, _) => SOME thm
              | NONE => Option.mapPartial (Congtab.lookup (fst congs)) (cong_name h));
          in
            (case app_cong () of
              NONE => appc ()
            | SOME cong =>
     (*post processing: some partial applications h t1 ... tj, j <= length ts,
       may be a redex. Example: map (\<lambda>x. x) = (\<lambda>xs. xs) wrt map_cong*)
               (let
                  val thm = congc (prover ctxt) ctxt maxidx cong t0;
                  val t = the_default t0 (Option.map Thm.rhs_of thm);
                  val (cl, cr) = Thm.dest_comb t
                    handle CTERM _ => Thm.dest_comb t0;  (*e.g. congproc has
                      normalized such that head is removed from t*)
                  val known = after_prover run ctxt skel ext cong t0 t;
                  val r = of_option thm (spine_of known);
                in
                  (case post_process h (length ts) (Option.map #1 known) ctxt cl of
                    NONE => r
                  | SOME (thm', m') =>
                      compose r (Eq (Thm.combination thm' (Thm.reflexive cr),
                        app (unkept m') (last_of known))))
                end handle Pattern.MATCH => appc ()))
          end

        (*the post-processing walk: never enters an argument; every leaf Kept when one is
          recorded*)
        and post_process h k leaves ctxt cl =
          let
            val r =
              (case leaves of
                SOME ms =>
                  if exists (not o is_plain) ms then
                    botc [] (list_comb (h, map_index (fn (i, _) => Var (("", i + 1), dummyT)) ms))
                      (Env (fold_index (fn (i, m) =>
                        Vars.update ((("", i + 1), dummyT), Mark (skel0, Kept m))) ms Vars.empty))
                      ctxt cl
                  else botc [] (list_comb (h, replicate k dVar)) Today ctxt cl
              | NONE => botc [] (list_comb (h, replicate k dVar)) Today ctxt cl);
          in
            (case r of
              Same _ => NONE
            | Eq (thm', m') => SOME (thm', m')
            | Steps _ => raise Fail "post_process")
          end

        and impc skel ext ctxt ct =
          if mutsimp then mut_impc0 [] [] ct skel ext [] [] ctxt
          else nonmut_impc skel ext ct ctxt

        and rules_of_prem prem ctxt =
          if maxidx_of_term (Thm.term_of prem) <> ~1
          then
           (cond_tracing ctxt (fn () =>
              print_term ctxt
                "Cannot add premise as rewrite rule because it contains (type) unknowns:"
                (Thm.term_of prem));
            (([], NONE), ctxt))
          else
            let
              val (asm, ctxt') = Thm.assume_hyps prem ctxt;
              val (rews, ctxt'') = extract_safe_rrules asm ctxt';
            in ((rews, SOME asm), ctxt'') end

        and add_rrules (rrss, asms) ctxt =
          (fold o fold) insert_rrule rrss ctxt |> add_prems (map_filter I asms)

        and disch r prem eq =
          let
            val (lhs, rhs) = Thm.dest_equals (Thm.cprop_of eq);
            val eq' =
              Thm.implies_elim
                (Thm.instantiate (TVars.empty, Vars.make3 (vA, prem) (vB, lhs) (vC, rhs))
                  Drule.imp_cong)
                (Thm.implies_intr prem eq);
          in
            if not r then eq'
            else
              let
                val (prem', concl) = Thm.dest_implies lhs;
                val (prem'', _) = Thm.dest_implies rhs;
              in
                Thm.transitive
                  (Thm.transitive
                    (Thm.instantiate (TVars.empty, Vars.make3 (vA, prem') (vB, prem) (vC, concl))
                      Drule.swap_prems_eq)
                    eq')
                  (Thm.instantiate (TVars.empty, Vars.make3 (vA, prem) (vB, prem'') (vC, concl))
                    Drule.swap_prems_eq)
              end
          end

        (*ms: the marks of prems; r: the result of the conclusion*)
        and rebuild [] _ _ r _ _ _ = r
          | rebuild (prem :: prems) (m :: ms) concl r (_ :: rrss) (_ :: asms) ctxt =
              let
                val ctxt' = add_rrules (rev rrss, rev asms) ctxt;
                val concl' = Drule.mk_implies (prem, rhs_of concl r);
                val mc = imp_mark m (mark_of r);
              in
                (case rewritec run [] NONE ctxt' concl' mc of
                  NONE =>
                    rebuild prems ms concl'
                      (case r of
                        Same _ => same mc
                      | Eq (eq, _) => Eq (disch false prem eq, mc)
                      | Steps _ => raise Fail "rebuild")
                      rrss asms ctxt
                | SOME (Eq (eq', _), Mark (s, e)) =>
                    eq_then
                      (fold (disch false) prems
                        (case r of
                          Eq (eq, _) => Thm.transitive (disch false prem eq) eq'
                        | _ => eq'))
                      (mut_impc0 (rev prems) (rev ms) (Thm.rhs_of eq') s e (rev rrss) (rev asms)
                        ctxt)
                | SOME _ => raise Fail "rebuild")
              end

        (*skel, ext: the knowledge of concl*)
        and mut_impc0 prems ms concl skel ext rrss asms ctxt =
          let
            val prems' = strip_imp_prems concl;
            val ((rrss', asms'), ctxt') = fold_map rules_of_prem prems' ctxt |>> split_list;
            val (ms', cm) =
              (case ext of
                Today => (replicate (length prems') fresh, fresh)
              | _ => imp_parts run ctxt (Thm.term_of concl) (length prems') skel ext);
          in
            mut_impc (prems @ prems') (strip_imp_concl concl) cm (rrss @ rrss')
              (asms @ asms') (ms @ ms') [] [] [] [] [] ctxt' ~1 ~1
          end

        (*cm: the knowledge of concl; ms, ms': the premises' marks, kept across rounds*)
        and mut_impc [] concl cm [] [] [] prems' rrss' asms' ms' eqns ctxt changed k =
            eq_opt_then (fold (fn (eq1, prem) => fn eq2 => transitive1 eq1
                (Option.map (disch false prem) eq2)) (eqns ~~ prems') NONE)
              (if changed > 0 then
                 mut_impc (rev prems') concl cm (rev rrss') (rev asms') (rev ms')
                   [] [] [] [] [] ctxt ~1 changed
               else
                 let val Mark (s, e) = under_hyps cm in
                   rebuild prems' ms' concl
                     (botc [] s e (add_rrules (rev rrss', rev asms') ctxt) concl)
                     rrss' asms' ctxt
                 end)

          | mut_impc (prem :: prems) concl cm (rrs :: rrss) (asm :: asms) (m :: ms)
              prems' rrss' asms' ms' eqns ctxt changed k =
            let
              fun unchanged m' =
                mut_impc prems concl cm rrss asms ms (prem :: prems')
                  (rrs :: rrss') (asm :: asms') (m' :: ms') (NONE :: eqns) ctxt changed
                  (if k = 0 then 0 else k - 1);
            in
              if k = 0 then unchanged m
              else
                let val Mark (s, e) = under_hyps m in
                  (case botc [] s e (add_rrules (rev rrss' @ rrss, rev asms' @ asms) ctxt) prem of
                    Same m' => unchanged m'
                  | Eq (eqn, m') =>
                      let
                        val prem' = Thm.rhs_of eqn;
                        val tprems = map Thm.term_of prems;
                        val i = 1 + fold Integer.max (map (fn p =>
                          find_index (fn q => q aconv p) tprems) (Thm.hyps_of eqn)) ~1;
                        val ((rrs', asm'), ctxt') = rules_of_prem prem' ctxt;
                      in
                        mut_impc prems concl cm rrss asms ms (prem' :: prems')
                          (rrs' :: rrss') (asm' :: asms') (m' :: ms')
                          (SOME (fold_rev (disch true)
                            (take i prems)
                            (Drule.imp_cong_rule eqn (Thm.reflexive (Drule.list_implies
                              (drop i prems, concl))))) :: eqns)
                          ctxt' (length prems') ~1
                      end
                  | Steps _ => raise Fail "mut_impc")
                end
            end

        (*legacy code -- only for backwards compatibility*)
        and nonmut_impc skel ext ct ctxt =
          let
            val (prem, conc) = Thm.dest_implies ct;
            val parts =
              (case ext of
                Today => NONE
              | _ => SOME (imp_parts run ctxt (Thm.term_of ct) 1 skel ext));
            val pm = (case parts of SOME ([pm], _) => pm | _ => fresh);
            val cm = (case parts of SOME (_, cm) => cm | NONE => fresh);
            val r1 =
              if simprem then let val Mark (s, e) = under_hyps pm in botc [] s e ctxt prem end
              else (case ext of Today => same_plain | _ => Same fresh);
            val prem1 = rhs_of prem r1;
            val ctxt1 =
              if not useprem then ctxt
              else
                let val ((rrs, asm), ctxt') = rules_of_prem prem1 ctxt
                in add_rrules ([rrs], [asm]) ctxt' end;
            val Mark (cs, ce) = under_hyps cm;
          in
            (case botc [] cs ce ctxt1 conc of
              Same mB =>
                (case r1 of
                  Same mA => same (imp_mark mA mB)
                | Eq (thm1', mA) =>
                    Eq (Drule.imp_cong_rule thm1' (Thm.reflexive conc), imp_mark mA mB)
                | Steps _ => raise Fail "nonmut_impc")
            | Eq (thm2, mB) =>
                let val thm2' = disch false prem1 thm2 in
                  (case r1 of
                    Same mA => Eq (thm2', imp_mark mA mB)
                  | Eq (thm1', mA) =>
                      Eq (Thm.transitive (Drule.imp_cong_rule thm1' (Thm.reflexive conc)) thm2',
                        imp_mark mA mB)
                  | Steps _ => raise Fail "nonmut_impc")
                end
            | Steps _ => raise Fail "nonmut_impc")
          end;

      in try_botc end;
  in traversal (Unsynchronized.ref empty_cache) end;


(* Meta-rewriting: rewrites t to u and returns the theorem t \<equiv> u *)

(*
  Parameters:
    mode = (simplify A,
            use A in simplifying B,
            use prems of B (if B is again a meta-impl.) to simplify A)
           when simplifying A \<Longrightarrow> B
    prover: how to solve premises in conditional rewrites and congruences
*)

fun rewrite_cterm mode prover raw_ctxt raw_ct =
  let
    val ct = raw_ct
      |> Thm.transfer_cterm' raw_ctxt
      |> Thm.adjust_maxidx_cterm ~1;
    val maxidx = Thm.maxidx_of_cterm ct;

    val ctxt =
      raw_ctxt
      |> Variable.set_body true
      |> Context_Position.set_visible false
      |> inc_simp_depth
      |> (fn ctxt => trace_invoke {depth = simp_depth ctxt, cterm = ct} ctxt);

    val _ =
      cond_tracing ctxt (fn () =>
        print_term ctxt "SIMPLIFIER INVOKED ON THE FOLLOWING TERM:" (Thm.term_of ct));
    val stats = Simp_Stats.get ctxt;
    val _ = Simp_Stats.tick stats Simp_Stats.Simp_Calls;
  in
    ct
    |> bottomc (mode, Option.map (Drule.flexflex_unique (SOME ctxt)) oo prover, maxidx, stats,
        Config.get ctxt simp_extended_cong_merge) ctxt
    |> Thm.solve_constraints
  end;

(*extended_cong: a run of its own for the conditions (the relation solvers, F8.2)*)
fun prove_conditions prover ctxt th =
  let
    val run: run =
     {prover = fn ctxt' => Option.map (Drule.flexflex_unique (SOME ctxt')) o prover ctxt',
      maxidx = Thm.maxidx_of th, cache = Unsynchronized.ref empty_cache,
      eq_conv = rewrite_cterm (false, false, false) prover, stats = Simp_Stats.get ctxt,
      merge = Config.get ctxt simp_extended_cong_merge};
  in discharge run ctxt (Thm.nprems_of th) th end;

val simple_prover =
  SINGLE o (fn ctxt => ALLGOALS (resolve_tac ctxt (prems_of ctxt)));

fun rewrite0 ctxt full = rewrite_cterm (full, false, false) simple_prover ctxt;

fun rewrite_wrt _ _ [] = Thm.reflexive
  | rewrite_wrt ctxt full thms = rewrite0 (init_simpset thms ctxt) full;

val rewrite = rewrite_wrt;

fun rewrite0_rule ctxt = Conv.fconv_rule (rewrite0 ctxt true);
fun rewrite_rule ctxt = Conv.fconv_rule o rewrite_wrt ctxt true;

(*simple term rewriting -- no proof*)
fun rewrite_term thy rules procs =
  Pattern.rewrite_term thy (map decomp_simp' rules) procs;

fun rewrite_thm mode prover ctxt = Conv.fconv_rule (rewrite_cterm mode prover ctxt);

(*Rewrite the subgoals of a proof state (represented by a theorem)*)
fun rewrite_goals_rule ctxt thms th =
  Conv.fconv_rule (Conv.prems_conv ~1 (rewrite_cterm (true, true, true) simple_prover
    (init_simpset thms ctxt))) th;


(** meta-rewriting tactics **)

(*Rewrite all subgoals*)
fun rewrite_goals_tac ctxt defs = PRIMITIVE (rewrite_goals_rule ctxt defs);

(*Rewrite one subgoal*)
fun generic_rewrite_goal_tac mode prover_tac ctxt i thm =
  if 0 < i andalso i <= Thm.nprems_of thm then
    Seq.single (Conv.gconv_rule (rewrite_cterm mode (SINGLE o prover_tac) ctxt) i thm)
  else Seq.empty;

fun rewrite_goal_tac ctxt thms =
  generic_rewrite_goal_tac (true, false, false) (K no_tac) (init_simpset thms ctxt);


(* for folding definitions, handling critical pairs *)

(*The depth of nesting in a term*)
fun term_depth (Abs (_, _, t)) = 1 + term_depth t
  | term_depth (f $ t) = 1 + Int.max (term_depth f, term_depth t)
  | term_depth _ = 0;

val lhs_of_thm = #1 o Logic.dest_equals o Thm.prop_of;

(*folding should handle critical pairs!  E.g. K \<equiv> Inl 0,  S \<equiv> Inr (Inl 0)
  Returns longest lhs first to avoid folding its subexpressions.*)
fun sort_lhs_depths defs =
  let val keylist = AList.make (term_depth o lhs_of_thm) defs
      val keys = sort_distinct (rev_order o int_ord) (map #2 keylist)
  in map (AList.find (op =) keylist) keys end;

val rev_defs = sort_lhs_depths o map Thm.symmetric;

fun fold_rule ctxt defs = fold (rewrite_rule ctxt) (rev_defs defs);
fun fold_goals_tac ctxt defs = EVERY (map (rewrite_goals_tac ctxt) (rev_defs defs));


(* HHF normal form: \<And> before \<Longrightarrow>, outermost \<And> generalized *)

local

fun gen_norm_hhf protect ss ctxt0 th0 =
  let
    val (ctxt, th) = Thm.join_transfer_context (ctxt0, th0);
    val th' =
      if Drule.is_norm_hhf protect (Thm.prop_of th) then th
      else
        Conv.fconv_rule (rewrite_cterm (true, false, false) (K (K NONE)) (put_simpset ss ctxt)) th;
  in th' |> Thm.adjust_maxidx_thm ~1 |> Variable.gen_all ctxt end;

val hhf_ss =
  Context.the_local_context ()
  |> init_simpset Drule.norm_hhf_eqs
  |> simpset_of;

val hhf_protect_ss =
  Context.the_local_context ()
  |> init_simpset Drule.norm_hhf_eqs
  |> add_eqcong Drule.protect_cong
  |> simpset_of;

in

val norm_hhf = gen_norm_hhf {protect = false} hhf_ss;
val norm_hhf_protect = gen_norm_hhf {protect = true} hhf_protect_ss;

end;

end;

structure Basic_Raw_Simplifier: BASIC_RAW_SIMPLIFIER = Raw_Simplifier;
open Basic_Raw_Simplifier;
