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

(*extended_cong, phase 1: a branch that needs the entailment engine.  It appends its name to
  ~/extended_cong_runs/phase2_reached before it raises, so that a caught Fail is seen too*)
fun phase2 name =
  let
    val msg = "extended_cong: phase 2: " ^ name;
    val _ =
      File.append (Path.explode "~/extended_cong_runs/phase2_reached") (msg ^ "\n")
        handle IO.Io _ => () | ERROR _ => ();
  in raise Fail msg end;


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
  hyps: term list,                (*its hypotheses, over the rule's variables*)
  rel: term,                      (*its relation pattern; Pure.eq for \<equiv>*)
  new: indexname * typ};          (*the variable of the new value*)

type ext_cong =
 {thm: thm,                       (*as declared, zero_var_indexes, trimmed*)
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


(* extended_cong: registered relations *)

(*phase 1: stands for Cong_Entailment.has_relations, at its cost (one read of context data);
  nothing sets it*)
structure Has_Relations = Generic_Data
(
  type T = bool;
  val empty = false;
  fun merge (a, b) = a orelse b;
);

fun has_relations ctxt = Has_Relations.get (Context.Proof ctxt);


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

fun decomp_simp thm =
  let
    val prop = Thm.prop_of thm;
    val prems = Logic.strip_imp_prems prop;
    val concl = Drule.strip_imp_concl (Thm.cprop_of thm);
    val (lhs, rhs) = Thm.dest_equals concl handle TERM _ =>
      raise SIMPLIFIER ("Rewrite rule not a meta-equality", [thm]);
    val elhs = Thm.dest_arg (Thm.cprop_of (Thm.eta_conversion lhs));
    val erhs = Envir.eta_contract (Thm.term_of rhs);
    val perm =
      var_perm (Thm.term_of elhs, erhs) andalso
      not (Thm.term_of elhs aconv erhs) andalso
      not (is_Var (Thm.term_of elhs));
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
  a premise (orient_rrule).  Without a registered relation reading it, today's error*)
fun rel_rrules {orient = _: bool} ctxt (thm, _: Thm_Name.T) =
  if not (has_relations ctxt) then raise SIMPLIFIER ("Rewrite rule not a meta-equality", [thm])
  else phase2 "rel_rrules";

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

(*the proposition states a registered relation other than \<equiv>
  (phase 2: Cong_Entailment.read_statement)*)
fun states_relation (_: Proof.context) (_: term) : bool = phase2 "states_relation";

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
    if not (has_relations ctxt) then res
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

local

fun is_full_cong_prems [] [] = true
  | is_full_cong_prems [] _ = false
  | is_full_cong_prems (p :: prems) varpairs =
      (case Logic.strip_assums_concl p of
        Const ("Pure.eq", _) $ lhs $ rhs =>
          let val (x, xs) = strip_comb lhs and (y, ys) = strip_comb rhs in
            is_Var x andalso forall is_Bound xs andalso
            not (has_duplicates (op =) xs) andalso xs = ys andalso
            member (op =) varpairs (x, y) andalso
            is_full_cong_prems prems (remove (op =) (x, y) varpairs)
          end
      | _ => false);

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
  #1 (mksimps_context thm ctxt) |> has_relations ctxt ? filter concl_is_eq;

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
  dep: term list};               (*the locally assumed hypotheses refl and trans rest on*)

(*[]: \<equiv>.  One member: that instance.  Several: their join*)
type rel = member list;

fun rel_key (rel: rel) = map (Thm.term_of o #rel) rel;

fun same_rel ([]: rel, []) = true
  | same_rel ((m: member) :: ms, t :: ts) = Thm.term_of (#rel m) aconv t andalso same_rel (ms, ts)
  | same_rel _ = false;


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
 {rel: term list,             (*rel_key of the position where the term was left; [] is \<equiv>*)
  eq_complete: bool,          (*simplifying the term at \<equiv> also makes no step*)
  descent: bool,              (*today's descent handled the node*)
  dep: term list,             (*assumed propositions the decisions below rest on*)
  prems: thm list,            (*prems_of where the mark was made*)
  form: form};

val dVar = Var (("", 0), dummyT);
val fresh = Mark (skel0, Today);  (*nothing known: today's skel0*)
val plain = Mark (dVar, Today);   (*simplified at \<equiv>, nothing recorded: today's Var*)

fun is_plain m = pointer_eq (m, plain);

fun app m1 m2 =
  if is_plain m1 andalso is_plain m2 then plain else Mark (skel0, Open (App (m1, m2)));
fun body m = if is_plain m then plain else Mark (skel0, Open (Body m));
fun imp_mark mA mB = app (app plain mA) mB;

val app_plain = App (plain, plain);
val app_fresh = App (fresh, fresh);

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
    Mark (_, Done {rel, eq_complete, ...}) => null rel orelse eq_complete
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

type step = {member: member, thm: thm, rhs: cterm};   (*thm: S lhs rhs, S = #rel member*)

datatype result =
    Same of mark                (*the term is unchanged; its mark*)
  | Eq of thm * mark            (*t \<equiv> t'; the mark of t'*)
  | Steps of step list * mark;  (*t S1 t1 ... Sk t', k >= 1, each in one member; the mark of t'*)

val same_plain = Same plain;    (*today's NONE*)

fun same m = if is_plain m then same_plain else Same m;

fun mark_of (Same m) = m
  | mark_of (Eq (_, m)) = m
  | mark_of (Steps (_, m)) = m;

fun is_same (Same _) = true
  | is_same _ = false;

fun rhs_of t (Same _) = t
  | rhs_of _ (Eq (th, _)) = Thm.rhs_of th
  | rhs_of _ (Steps (steps, _)) = #rhs (List.last steps);

fun with_mark (r as Same m0) m = if pointer_eq (m0, m) then r else same m
  | with_mark (r as Eq (th, m0)) m = if pointer_eq (m0, m) then r else Eq (th, m)
  | with_mark (r as Steps (steps, m0)) m = if pointer_eq (m0, m) then r else Steps (steps, m);

fun of_option NONE m = same m
  | of_option (SOME th) m = Eq (th, m);

(*an \<equiv> piece next to a step, or two steps: joined by the member's of_eq and trans*)
fun join_steps (_: result) (_: result) : result = phase2 "join_steps";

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

datatype 'a record =
    Theorem of 'a * term list        (*valid where these assumed propositions are assumed*)
  | Answer of 'a * term list * int   (*valid under exactly this set of assumed propositions
                                       and depth*)

type cache =
 {conditions: thm option record list Termtab.table,    (*key: the condition, beta-eta contracted*)
  normal_forms: thm option record list Termtab.table,  (*key: the relation*)
  members: member option record list Termtab.table,    (*key: the relation term*)
  joins: (term list * entailment list) Termtab.table,  (*key: the input list as a term*)
  rthms: thm Inttab.table,                             (*incremented extended rules, by id*)
  assumed: (thm list * term list) option,
    (*memo: the last prems_of list and its assumed propositions, sorted by fast_term_ord*)
  covers: (thm list * thm list * term list) option};
    (*memo: a pair of premise lists (a mark's, here) and the propositions of the second that
      the first does not hold*)

val empty_cache: cache =
 {conditions = Termtab.empty, normal_forms = Termtab.empty, members = Termtab.empty,
  joins = Termtab.empty, rthms = Inttab.empty, assumed = NONE, covers = NONE};

fun put_cache_assumed assumed
    ({conditions, normal_forms, members, joins, rthms, covers, ...}: cache) : cache =
  {conditions = conditions, normal_forms = normal_forms, members = members, joins = joins,
    rthms = rthms, assumed = assumed, covers = covers};

fun put_cache_covers covers
    ({conditions, normal_forms, members, joins, rthms, assumed, ...}: cache) : cache =
  {conditions = conditions, normal_forms = normal_forms, members = members, joins = joins,
    rthms = rthms, assumed = assumed, covers = covers};

type run =
 {prover: Proof.context -> thm -> thm option,   (*rewrite_cterm's prover*)
  maxidx: int,                                  (*of the term being simplified*)
  cache: cache Unsynchronized.ref,              (*one per call, never in a context*)
  eq_conv: Proof.context -> conv};              (*this call's own traversal at \<equiv>*)

fun update_cache (run: run) f = #cache run := f (! (#cache run));


(* what a selection gives *)

datatype target =
    To_Eq                                       (*the conclusion relation is \<equiv>*)
  | Into of member * (cterm * cterm -> thm) option
      (*the member it reaches; NONE: the conclusion is that member; SOME f: f (t, u) gives
        kappa t u \<Longrightarrow> N_j t u with every condition discharged*)

type arg_pos = {premise: premise, rel: rel};    (*the position an argument is handed*)

type taken =
 {rule: ext_cong,
  rthm: thm,                                    (*incremented above maxidx, cached by id*)
  inst: ctyp TVars.table * cterm Vars.table,    (*from Thm.match and the position match*)
  conds: thm list,                              (*proved, in the order of #conds*)
  args: arg_pos option list,                    (*per argument; NONE: frozen*)
  target: target};

type pass =
 {arg: int,
  rel: rel,                                     (*the group's relation*)
  hyps_from: int,                               (*the taken rule whose premise gives its hyps*)
  lifting: int list,                            (*for each member of rel, its lifting rule*)
  reads_others: int list};                      (*arguments its hypotheses mention*)

datatype plan =
    Single of taken
  | Merge of {members: taken list, passes: pass list, pinned: int list};

type report =
 {eq_matched: bool,      (*a rule of to_eq had its left side match the node*)
  dep: term list};       (*the locally assumed hypotheses of every theorem the selection used*)

(*NONE: nothing taken*)
fun select (_: run) (_: rel) (_: ext_entry) (_: Proof.context) (_: cterm)
    : (plan * report) option = phase2 "select";

(*the only constructor of a member; NONE when a condition fails*)
fun member_of (_: run) (_: Proof.context) (_: cterm) : member option = phase2 "member_of";

(*conditions of extended cong rules, reflexivity, transitivity, engine paths*)
fun prove_condition (_: run) (_: Proof.context) (_: cterm) : thm option =
  phase2 "prove_condition";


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
            let
              val thy = Proof_Context.theory_of ctxt;
              val inc = #maxidx run + 1;
            in
              exists (fn rule: ext_cong =>
                  Pattern.matches thy (Logic.incr_indexes ([], inc) (#lhs rule), u))
                (Item_Net.retrieve_matching to_eq (Envir.eta_contract u))
            end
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

fun know_part part skel_part run ctxt u skel ext =
  (case ext of
    Today => Mark (skel_part skel, ext)
  | Env _ => Mark (skel_part skel, ext)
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

(*the assumed propositions of the premises of ctxt, sorted, memoised by the premise list*)
fun assumed_props (run: run) ctxt =
  let
    val prems = prems_of ctxt;
    fun compute () =
      let val props = sort_distinct Term_Ord.fast_term_ord (assumed_props_of prems)
      in update_cache run (put_cache_assumed (SOME (prems, props))); props end;
  in
    (case #assumed (! (#cache run)) of
      SOME (prems', props) => if pointer_eq (prems', prems) then props else compute ()
    | NONE => compute ())
  end;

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


(* production: the mark of a term the traversal leaves *)

fun done run ctxt (rel: rel) descent eq_complete own_dep form =
  if null rel andalso descent andalso all_plain form then plain
  else if kept_arg form then Mark (skel0, Open form)  (*a level of the walk: no Done holds a Kept*)
  else
    Mark (skel0, Done {rel = rel_key rel, eq_complete = null rel orelse eq_complete,
      descent = descent, dep = assumed_part run ctxt own_dep form, prems = prems_of ctxt,
      form = form});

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
  | Visit of {know: mark, tried: term list option, descent_done: bool};
                              (*the difference (tried = SOME rho), or a mark not valid here*)

fun plain_at run ctxt (rel: rel) t =
  if null rel then Skip_plain
  else
    Visit {know = Mark (skel0, Open Parts_plain), tried = SOME [],
      descent_done = not (eq_node run ctxt (Thm.term_of t))};

fun consult run ctxt (rel: rel) skel ext t =
  (case ext of
    Today => if is_Var skel then plain_at run ctxt rel t else As_is
  | Env _ => As_is
  | Open _ => As_is
  | Kept _ => Skip (Mark (skel, ext))
  | Done {rel = rho, eq_complete, descent, dep, prems, form} =>
      if not (covers run prems (prems_of ctxt)) then
        Visit {know = under_hyps (Mark (skel0, Open form)), tried = NONE, descent_done = false}
      else if not (dep_assumed run ctxt dep) then
        Visit {know = Mark (skel0, Open form), tried = SOME rho, descent_done = false}
      else if same_rel (rel, rho) orelse (null rel andalso eq_complete) then
        Skip (Mark (skel, ext))
      else Visit {know = Mark (skel0, Open form), tried = SOME rho, descent_done = descent});


(* re-selection after today's descent *)

fun head_and_arity t = let val (h, ts) = strip_comb t in (h, length ts) end;

fun args_changed reads t0 t1 =
  let
    val (_, ts0) = strip_comb (Thm.term_of t0);
    val (_, ts1) = strip_comb (Thm.term_of t1);
  in exists (fn i => not (nth ts0 i aconv nth ts1 i)) reads end;

fun reads_at (rel: rel) (e: ext_entry) = if null rel then #reads_eq e else #reads_all e;

fun entry_with_rules_at (rel: rel) tab h =
  (case cong_name h of
    SOME a =>
      (case Congtab.lookup tab a of
        SOME (e: ext_entry) =>
          if not (Item_Net.is_empty (#to_eq e)) orelse
            not (null rel) andalso not (Item_Net.is_empty (#to_rel e))
          then SOME e else NONE
      | NONE => NONE)
  | NONE => NONE);


(* through a rewrite step *)

(*the walk of the left side for the knowledge of the right side*)
fun walk_rhs (_: run) (_: Proof.context) (_: rrule) (_: term) (_: mark) (_: term) (_: bool)
    : mark = phase2 "walk_rhs";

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
          SOME (Eq (thm, plain),
            produce run ctxt eq_heads rrule from_simproc t eta_t m today_skel));

    (*a rule of a relation, at a relation*)
    fun rel_rew (_: rrule) : (result * mark) option = phase2 "rel_rew";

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

(*the marks of the arguments after congc or a congproc's rule: NONE under Today (every mark
  plain, no list built); else SOME (the marks of a1 ... an-1, the mark of an)*)
fun after_prover (_: Proof.context) (_: term) ext (_: thm) (_: cterm) (_: cterm)
    : (mark list * mark) option =
  (case ext of Today => NONE | _ => phase2 "after_prover");

fun spine_of NONE = plain
  | spine_of (SOME (leaves, last)) = app (fold (fn m => fn f => app f m) leaves plain) last;

fun last_of NONE = plain
  | last_of (SOME (_, last)) = last;

fun bottomc ((simprem, useprem, mutsimp), prover, maxidx) =
  let
    (*one traversal per call; eq_conv is a traversal of this call, sharing its cache*)
    fun traversal cache =
      let
        val run: run =
          {prover = prover, maxidx = maxidx, cache = cache,
            eq_conv = fn ctxt => traversal cache ctxt};

        (*a Var of a right side is resolved before any decision; consult of Today inlined*)
        fun botc rel skel ext ctxt t =
          (case ext of
            Today =>
              if not (is_Var skel) then visit rel skel ext NONE false ctxt t
              else if null rel then same_plain
              else decide rel skel ext ctxt t
          | Env tab =>
              if is_Var skel then
                (case Vars.lookup tab (dest_Var skel) of
                  NONE => botc rel dVar Today ctxt t
                | SOME (Mark (s, e)) => botc rel s e ctxt t)
              else visit rel skel ext NONE false ctxt t
          | _ => decide rel skel ext ctxt t)

        and decide rel skel ext ctxt t =
          (case consult run ctxt rel skel ext t of
            Skip_plain => same_plain
          | Skip m => Same m
          | As_is => visit rel skel ext NONE false ctxt t
          | Visit {know = Mark (s, e), tried, descent_done} =>
              visit rel s e tried descent_done ctxt t)

        and visit rel skel ext tried dd ctxt t =
          let
            val r1 = subc rel skel ext dd ctxt t;
            val t1 = rhs_of t r1;
          in
            (case rewritec run rel (if is_same r1 then tried else NONE) ctxt t1 (mark_of r1) of
              NONE => stamp run ctxt rel r1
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
              in
                (case (case entry of NONE => NONE | SOME e => select run rel e ctxt t0) of
                  SOME (plan, report) => extc rel skel ext plan report (the entry) h ctxt t0
                | NONE =>
                    if dd then Same (Mark (skel, ext))
                    else
                      after_descent rel ext_tab entry h (length ts + 1) ctxt t0
                        (descent skel ext congs h ts ctxt t0))
              end
          end

        (*one or several taken rules: arguments, assembly, re-selection, the walk, the mark*)
        and extc (_: rel) (_: term) (_: ext) (_: plan) (_: report) (_: ext_entry) (_: term)
            (_: Proof.context) (_: cterm) : result = phase2 "extc"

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
                | SOME (plan, report) =>
                    compose r
                      (extc rel skel0 (Open (form_of ctxt t0 m)) plan report e h1 ctxt t1));
            in
              if h1 aconv h andalso n1 = n then
                (case entry of
                  SOME e => if args_changed (reads_at rel e) t0 t1 then reselect e else r
                | NONE => r)
              else if not (holds_at_eq m) then
                compose r (subc rel skel0 (Open (form_of ctxt t0 m)) false ctxt t1)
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
                  val known = after_prover ctxt skel ext cong t0 t;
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
  in
    ct
    |> bottomc (mode, Option.map (Drule.flexflex_unique (SOME ctxt)) oo prover, maxidx) ctxt
    |> Thm.solve_constraints
  end;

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
