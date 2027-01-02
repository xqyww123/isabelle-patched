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
      so a handler must give the same rules for the same theorem; del_simps_matching does not
      call them.  A simpset leaves out a rule that one of its own conditions gives already
      (A \<Longrightarrow> A \<equiv> True): for each condition A of a rule it calls the handlers on A \<Longrightarrow> A, and
      drops their context changes and exceptions.  mksimps_context returns all rules, mksimps
      only those of \<equiv>.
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
  (*extended_cong: the inverse of mk_eq_True, from P \<equiv> True to P*)
  val set_dest_eq_True: (Proof.context -> thm -> thm option) -> Proof.context -> Proof.context
  val set_term_ord: term ord -> Proof.context -> Proof.context
  val set_reorient: (Proof.context -> term list -> term -> term -> bool) ->
    Proof.context -> Proof.context
  val add_simps: thm list -> Proof.context -> Proof.context
  val add_simp: thm -> Proof.context -> Proof.context
  val del_simps: thm list -> Proof.context -> Proof.context
  val del_simp: thm -> Proof.context -> Proof.context
  (*Rules of the simpset by a pattern.  What is compared of a rule depends on the pattern:
      l, or l \<equiv> ?r with ?r not in l:  the left-hand side;
      l \<equiv> r:  the rule without its conditions;
      A1 \<Longrightarrow> ... \<Longrightarrow> An \<Longrightarrow> l \<equiv> r:  the whole rule.
    extended_cong: a rule a R b of a relation R is selected by a pattern for a, and by one for a R b, as
      a R b \<equiv> True is; also after conditions, where c \<equiv> ?r is read as c.  A pattern l \<equiv> r
      without conditions selects rules of \<equiv> only.
    The handlers and the mksimps function are not called.  A rule from a theorem without a name
    has the name Thm_Name.empty.
    simps_matching: the rules that are an instance of the pattern.
    simps_unifying: these, and the others that unify with it.  Unification guesses no function, so
      a rule may be missing where a schematic variable is applied to something other than distinct
      bound variables and neither side is an instance of the other.
    del_simps_matching: delete the rules of simps_matching; a warning if there are none.*)
  val simps_matching: Proof.context -> term -> (Thm_Name.T * thm) list
  val simps_unifying: Proof.context -> term ->
    (Thm_Name.T * thm) list * (Thm_Name.T * thm) list
  val del_simps_matching: term -> Proof.context -> Proof.context
  val flip_simps: thm list -> Proof.context -> Proof.context
  val flip_simp: thm -> Proof.context -> Proof.context
  (*extended_cong: flip_simps on a statement of a relation that has no symmetry rule: the
    relation, the statement*)
  exception NO_SYMMETRY of term * thm
  (*extended_cong: at the registration of a relation whose statements match the pattern t, the
    rules that the statements declared before it give now*)
  val add_statement_rules: term -> Proof.context -> Proof.context
  val mk_cong: Proof.context -> thm -> thm
  val set_mkcong: (Proof.context -> thm -> thm) -> Proof.context -> Proof.context
  val add_eqcong: thm -> Proof.context -> Proof.context
  val del_eqcong: thm -> Proof.context -> Proof.context
  val add_cong: thm -> Proof.context -> Proof.context
  val del_cong: thm -> Proof.context -> Proof.context
  (*extended_cong: the extended congruence rules, read by Simplifier.read_cong*)
  type premise =
   {arg: int, index: int, params: (string * typ) list, hyps: term list, rel: term,
    new: indexname * typ}
  type ext_cong =
   {thm: thm, id: serial, lhs: term, concl: term, conds: int list, premises: premise list,
    frozen: int list, reads: int list, hyp_reads: int list, restart_reads: int list,
    position_fixed: bool}
  (*a declaration: the rule becomes the last declared of its head, also when it is present*)
  val add_ext_cong: ext_cong -> Proof.context -> Proof.context
  (*ext_covers ctxt G C: the general rule G does at C's left side what C does, so that a copy
    C need not be imported*)
  val ext_covers: Proof.context -> ext_cong -> ext_cong -> bool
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
  val put_solvers: solver list * solver list -> Proof.context -> Proof.context
  val prems_of: Proof.context -> thm list
  val add_prems: thm list -> Proof.context -> Proof.context
  (*prem_batches ctxt: prems_of ctxt by batches, the latest first.  A batch is the premises that
    one call put, in the order given, with whether that call inserted their rewrite rules (the
    simplifier assuming premises) or only put them (add_prems)*)
  val prem_batches: Proof.context -> (thm list * bool) list
  type trace_ops
  val set_trace_ops: trace_ops -> theory -> theory
  val set_judgment: (Proof.context -> string option) -> theory -> theory
  (*extended_cong: the symmetry rule of a relation instance V where it is used,
    V x y \<Longrightarrow> conds \<Longrightarrow> V y x with its own variables above the given index*)
  val set_symmetry: (Proof.context -> int -> cterm -> thm option) -> theory -> theory
  val symmetry: Proof.context -> int -> cterm -> thm option
  (*extended_cong: the transitivity rule of a relation instance V where it is used,
    conds \<Longrightarrow> V x y \<Longrightarrow> V y z \<Longrightarrow> V x z with its own variables above the given index*)
  val set_transitivity: (Proof.context -> int -> cterm -> thm option) -> theory -> theory
  val transitivity: Proof.context -> int -> cterm -> thm option
  val rewrite_cterm: bool * bool * bool ->
    (Proof.context -> thm -> thm option) -> Proof.context -> conv
  (*extended_cong: the premises of an implication rewritten by rewrite_cterm (true, true, true)
    before its conclusion; the context in which the conclusion would be rewritten*)
  val rewrite_premises: (Proof.context -> thm -> thm option) -> Proof.context -> cterm list ->
    thm * Proof.context option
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
  (*extended_cong, for tests only: every choice of an extended congruence rule is also made
    with every answer asked, and every kept choice is made anew; a difference is an error.
    compared_choices: the number of choices so compared.  At every finish where the weakened
    mark is not due, the choice at the final term is checked to give the rule applied last;
    checked_finishes: their number*)
  val extended_cong_compare_choices: bool Config.T
  val compared_choices: unit -> int
  val checked_finishes: unit -> int
  val simp_trace_depth_limit: int Config.T
  val simp_loop_detection: string Config.T
  exception LOOP
  val catch_loop: (unit -> 'a) -> (unit -> 'a) -> unit -> 'a
  val simp_conditions_once: bool Config.T
  (*condition ctxt ct prove: the theorem ct, a condition without schematic variables, proved by
    prove on ctxt.  If ctxt comes from a call of rewrite_cterm with simp_conditions_once, ct counts
    as being proved on the context that prove gets, and prove is called only where no condition
    being proved, failure or theorem of that call answers (see "conditions proved once").  It does
    not look at the option: where that is off, call prove itself.*)
  val condition: Proof.context -> cterm -> (Proof.context -> thm option) -> thm option
  (*exceeds_simp_depth_limit ctxt: a rule with conditions is refused on ctxt.  A failure of the
    condition being proved then counts only at its depth or deeper.*)
  val exceeds_simp_depth_limit: Proof.context -> bool
  (*reset_simp_depth ctxt: ctxt with its simpset at simp depth 0, as outside any simplification,
    and a new exceeded flag.  A simplification started with it inside another one counts its
    depth from 0 again, so simp_depth_limit treats it as one started outside, and its tracing
    leaves the flag of the one around alone.  It shares no conditions with the one around either
    (simp_conditions_once).  So neither simp_depth_limit nor simp_conditions_once cuts a recursion
    through it: a simproc, solver or handler that starts it again must end by itself.*)
  val reset_simp_depth: Proof.context -> Proof.context
  val simp_debug: bool Config.T
  val simp_trace: bool Config.T
end;

structure Raw_Simplifier: RAW_SIMPLIFIER =
struct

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
  relation: {rel: cterm, lhs: cterm, rhs: cterm, position_fixed: bool} option};
    (*extended_cong: SOME for a rule  conds \<Longrightarrow> U lhs rhs  of a registered
      relation U; lhs, rhs: the two related terms as the theorem states them;
      position_fixed: U has a variable or type variable that lhs lacks.
      NONE: a rule of \<equiv>*)

fun trim_context_relation {rel, lhs, rhs, position_fixed} =
  {rel = Thm.trim_context_cterm rel, lhs = Thm.trim_context_cterm lhs,
    rhs = Thm.trim_context_cterm rhs, position_fixed = position_fixed};

fun trim_context_rrule ({thm, name, lhs, elhs, extra, fo, perm, uncond, relation}: rrule) =
  {thm = Thm.trim_context thm, name = name, lhs = lhs, elhs = Thm.trim_context_cterm elhs,
    extra = extra, fo = fo, perm = perm, uncond = uncond,
    relation = Option.map trim_context_relation relation};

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
  (*an extra variable is one of erhs: none for a ground erhs (P \<equiv> True from a premise), no tables*)
  Term.is_schematic erhs andalso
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
  new: indexname * typ};          (*the variable of the new value*)

type ext_cong =
 {thm: thm,                       (*as declared, its statements of \<equiv> converted, trimmed*)
  id: serial,                     (*key of the run's caches of rules*)
  lhs: term,                      (*f t1 ... tn*)
  concl: term,                    (*the conclusion relation pattern; Pure.eq for \<equiv>*)
  conds: int list,                (*the places of its conditions among the premises*)
  premises: premise list,         (*in the walk order; index is the place in the theorem*)
  frozen: int list,               (*arguments without a premise*)
  reads: int list,                (*its read arguments*)
  hyp_reads: int list,            (*arguments whose left-side variable occurs in a hypothesis*)
  restart_reads: int list,        (*arguments with a premise whose old value a hypothesis or a
                                    premise relation names, but no hypothesis of their premise
                                    or of a premise before it in the walk order*)
  position_fixed: bool};          (*its conclusion relation has a variable that lhs lacks*)

fun is_eq_relation (Const ("Pure.eq", _)) = true
  | is_eq_relation _ = false;

fun concludes_eq ({concl, ...}: ext_cong) = is_eq_relation concl;

(*the extended cong rules of one head in one net, whose order is the order of declaration, the
  last declared first*)
type ext_entry =
 {rules: ext_cong Item_Net.T,     (*indexed by lhs, one per proposition*)
  to_eq: bool,                    (*a rule concludes \<equiv>*)
  reads_eq: int list,             (*union of #reads over the rules concluding \<equiv>*)
  reads_all: int list};           (*union of #reads over all rules*)

val ext_net: ext_cong Item_Net.T =
  Item_Net.init (fn (r1: ext_cong, r2: ext_cong) => Thm.eq_thm_prop (#thm r1, #thm r2))
    (single o #lhs);

fun make_ext_entry rules : ext_entry =
  let
    val all = Item_Net.content rules;
    val eqs = filter concludes_eq all;
    fun reads rs = fold (fn rule: ext_cong => union (op =) (#reads rule)) rs [];
  in {rules = rules, to_eq = not (null eqs), reads_eq = reads eqs, reads_all = reads all} end;

(*the rules of e2 that e1 lacks count as declared after all of e1's (Item_Net.merge)*)
fun merge_ext_entry (e1: ext_entry, e2: ext_entry) =
  if pointer_eq (e1, e2) then e1 else make_ext_entry (Item_Net.merge (#rules e1, #rules e2));

(*the table of entries by head, and the heads with a rule concluding \<equiv>; a theory merge
  folds over the parents in import order*)
fun merge_ext_congs (ext1 as (tab1, heads1), ext2 as (tab2, heads2)) =
  if Congtab.is_empty tab2 then ext1
  else if Congtab.is_empty tab1 then ext2
  else (Congtab.join (K merge_ext_entry) (tab1, tab2), merge (op =) (heads1, heads2));

fun ext_head (rule: ext_cong) = the (cong_name (head_of (#lhs rule)));

(*a declaration, by any route: the rule with the same proposition is removed if present, and
  the rule is inserted as the last declared*)
fun insert_ext_cong rule (tab, heads) =
  let
    val a = ext_head rule;
    val rules = (case Congtab.lookup tab a of SOME (e: ext_entry) => #rules e | NONE => ext_net);
  in
    (Congtab.update (a, make_ext_entry (Item_Net.update rule rules)) tab,
      if concludes_eq rule then insert (op =) a heads else heads)
  end;

(*the rule with the same proposition; an entry left empty is dropped*)
fun remove_ext_cong rule (ext as (tab, heads)) =
  let val a = ext_head rule in
    (case Congtab.lookup tab a of
      NONE => ext
    | SOME ({rules, ...}: ext_entry) =>
        let val rules' = Item_Net.remove rule rules in
          if Item_Net.is_empty rules' then (Congtab.delete_safe a tab, remove (op =) a heads)
          else
            let val e = make_ext_entry rules' in
              (Congtab.update (a, e) tab, if #to_eq e then heads else remove (op =) a heads)
            end
        end)
  end;


(* the slot for conditions of extended cong rules, reflexivity, transitivity (extended_cong) *)

type condition_solver =
 {priority: int,
  accepts: Proof.context -> term -> bool,                (*by shape*)
  (*NONE: the prover.  The premises of its result are conditions, proved in turn*)
  solve: (Proof.context -> cterm -> thm option) option};

(*decreasing priority, then name*)
fun condition_solver_ord ((name1, s1: condition_solver), (name2, s2: condition_solver)) =
  (case int_ord (#priority s2, #priority s1) of
    EQUAL => string_ord (name1, name2)
  | ord => ord);

fun merge_condition_solvers (solvers1, []) = solvers1
  | merge_condition_solvers ([], solvers2) = solvers2
  | merge_condition_solvers (solvers1, solvers2) =
      sort condition_solver_ord (AList.merge (op =) (K true) (solvers1, solvers2));


(* terms keyed by a hash *)

(*a hash of t that the terms equal to t up to the names of bound variables share.  With SOME n
  it reads t from the left and, unless that read all of it, from the right, no more than n nodes
  each way: its cost does not grow with large arguments, and keys that differ near either end get
  different hashes.  With NONE it reads all of t*)
fun key_hash limit t =
  let
    fun name s =
      let val n = size s in
        if n = 0 then 0w0
        else
          Word.fromInt
            (n + 64 * (Char.ord (String.sub (s, n - 1)) + 256 * Char.ord (String.sub (s, n div 2))))
      end;
    fun step h x = h * 0w1000003 + x;
    fun walk left t (h, k) =
      if k = 0 then (h, k)
      else
        (case t of
          f $ u =>
            if left then walk left u (walk left f (step h 0w6, k - 1))
            else walk left f (walk left u (step h 0w6, k - 1))
        | Abs (_, _, b) => walk left b (step h 0w5, k - 1)
        | Const (c, _) => (step h (0w1 + name c), k - 1)
        | Free (x, _) => (step h (0w2 + name x), k - 1)
        | Var ((x, i), _) => (step h (0w3 + name x + Word.fromInt i), k - 1)
        | Bound i => (step h (0w4 + Word.fromInt i), k - 1));
    val n = the_default ~1 limit;  (*~1: k never reaches 0*)
    val (h1, k) = walk true t (0w0, n);
    val h2 = if k <> 0 then h1 else #1 (walk false t (h1, n));  (*k <> 0: all of t was read*)
  in Word.toInt (Word.andb (h2, 0wx3FFFFFFF)) end;

(*terms with a hash: two terms are compared only on equal hashes*)
structure Hashed_Termtab =
  Table(type key = int * term val ord = prod_ord int_ord Term_Ord.fast_term_ord);

(*t with the hash of all of it*)
fun hashed t = (key_hash NONE t, t);


(* numbers for terms and for sets of numbers *)

(*A value of this structure has a number for each term that it has met, the same for aconv ones,
  and one for each set of numbers, the same whatever the route on which the set was made; 0 is the
  empty set.  The members of a set are numbers of terms or of sets; which of the two, the set does
  not tell.  What finds its numbers gives the value back as it was.

  For theorems that are kept with the numbers of the hypotheses that they need: a list of values
  with numbers, the newest first and no more than 64, and the search for the first whose numbers
  are all members of a set*)
structure Prop_Numbers:
sig
  type T
  val empty: T
  val lookup: T -> term -> int option
  val number: term -> T -> int * T
  val extend: int list -> int (*set*) -> T -> int (*set*) * T
  val members: T -> int (*set*) -> Inttab.set
  val subset: T -> int (*set*) * int (*set*) -> bool
  val all_members: T -> int (*set*) -> int list -> bool
  val add_theorem: 'a * int list -> ('a * int list) list -> ('a * int list) list
  val find_theorem: T -> int (*set*) -> ('a * int list) list -> 'a option
end =
struct

datatype T =
  Numbers of
   {terms: int Hashed_Termtab.table,
    next_term: int,
    sets: (Inttab.set * (int * int)) Inttab.table,
      (*the members of each set, with how many they are and their hash*)
    set_numbers: int list Inttab.table,      (*key: the hash of the members*)
    next_set: int};

fun make_numbers (terms, next_term, sets, set_numbers, next_set) =
  Numbers {terms = terms, next_term = next_term, sets = sets, set_numbers = set_numbers,
    next_set = next_set};

val empty =
  make_numbers (Hashed_Termtab.empty, 1, Inttab.make [(0, (Inttab.empty, (0, 0)))],
    Inttab.make [(0, [0])], 1);


(* terms *)

fun lookup (Numbers {terms, ...}) t = Hashed_Termtab.lookup terms (hashed t);

fun number t (numbers as Numbers {terms, next_term, sets, set_numbers, next_set}) =
  let val key = hashed t in
    (case Hashed_Termtab.lookup terms key of
      SOME i => (i, numbers)
    | NONE =>
        (next_term, make_numbers (Hashed_Termtab.update (key, next_term) terms, next_term + 1,
          sets, set_numbers, next_set)))
  end;


(* sets *)

fun set_entry (Numbers {sets, ...}) s = the (Inttab.lookup sets s);

fun members numbers s = #1 (set_entry numbers s);

fun subset numbers (s1, s2) =
  s1 = s2 orelse
    let
      val (ms1, (n1, _)) = set_entry numbers s1 and (ms2, (n2, _)) = set_entry numbers s2;
      fun in2 (i, _) = Inttab.defined ms2 i;
    in
      (*the greatest member first: the newest, which most other sets lack*)
      n1 < n2 andalso forall in2 (the_list (Inttab.max ms1)) andalso Inttab.forall in2 ms1
    end;

(*the hash: the exclusive or of one value per member*)
fun add_member i (entry as (ms, (n, h))) =
  if Inttab.defined ms i then entry
  else
    let val w = Word.fromInt i * 0wx5BD1E995 in
      (Inttab.insert_set i ms,
        (n + 1, Word.toInt (Word.xorb (Word.fromInt h, Word.xorb (w, Word.>> (w, 0w15))))))
    end;

(*the set s with the further members given; members are compared only on equal hashes*)
fun extend is s (numbers as Numbers {terms, next_term, sets, set_numbers, next_set}) =
  let
    val entry0 as (ms0, _) = set_entry numbers s;
    val entry as (ms, (_, h)) = fold add_member is entry0;
    fun same s' = Inttab.keys (members numbers s') = Inttab.keys ms;
  in
    if pointer_eq (ms0, ms) then (s, numbers)
    else
      (case find_first same (Inttab.lookup_list set_numbers h) of
        SOME s' => (s', numbers)
      | NONE =>
          (next_set, make_numbers (terms, next_term, Inttab.update (next_set, entry) sets,
            Inttab.cons_list (h, next_set) set_numbers, next_set + 1)))
  end;


(* theorems *)

fun all_members _ _ [] = true
  | all_members numbers s is = forall (Inttab.defined (members numbers s)) is;

fun add_theorem theorem theorems = theorem :: take 63 theorems;

fun find_theorem numbers s theorems =
  get_first (fn (x, is) => if all_members numbers s is then SOME x else NONE) theorems;

end;


(* what a call keeps of its conditions *)

(*For simp_conditions_once; explained at "conditions proved once" below.  Conditions,
  theorems and sets of hypotheses are known by keys, lists of numbers: no term stands in a key.
  The key of a condition: its set of groups of hypotheses, its proposition, the solver lists, the
  simpset*)

structure Intlisttab = Table(type key = int list val ord = list_ord int_ord);

(*what was left out in an attempt at a condition: the keys of the conditions being proved on
  whose account, and whether something was refused for simp_depth_limit*)
type marks = {left: int list Ord_List.T, limit: bool};

type kept_conditions =
 {numbers: Prop_Numbers.T,
  solvers: ((solver list * solver list) * int) list,   (*the solver lists met, with a number*)
  groups: int Intlisttab.table,                        (*memo of number_groups*)
  failures: (marks * int) Intlisttab.table,            (*the simp depth, for those with #limit*)
  failed_under: int list Intlisttab.table,
    (*key: that of a condition without its set of groups; the sets under which it has failed, the
      newest first and no more than 64*)
  theorems: (thm * int list) list Intlisttab.table};   (*with the hypotheses assumed since*)

type condition_records =
 {kept: kept_conditions Synchronized.var,     (*one for the outermost call*)
  being_proved: (int list * marks Synchronized.var) list,   (*the innermost first*)
  number: int,                                (*of the simpset; 0 where the call begins*)
  origin: Proof.context,                      (*where the number was taken*)
  context: Proof.context,                     (*with the simpset and the options of the number*)
  hyps: term list * int Synchronized.cache};   (*assumed since; the number of their set*)


(* simplification sets *)

(*A simpset contains data required during conversion:
    rules: discrimination net of rewrite rules;
    prems: current premises;
    batches: prems by the calls that put them, the latest first: how many premises each call
      put, and whether it inserted their rewrite rules;
    depth: simp_depth, exceeded flag, and the records of simp_conditions_once;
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
      dest_eq_True: turn P \<equiv> True into P (extended_cong);
    term_ord: for ordered rewriting;
    condition_solvers: the slot for conditions of extended cong rules (extended_cong);*)

datatype simpset =
  Simpset of
   {rules: rrule Net.net,
    prems: thm list,
    batches: (int * bool) list,
    depth: int * bool Unsynchronized.ref * condition_records option} *
   {congs: thm Congtab.table * cong_name list,
    ext_congs: ext_entry Congtab.table * cong_name list,
    procs: term procedure Net.net * term procedure Net.net,
    mk_rews:
     {mk: thm -> Proof.context -> thm list * Proof.context,
      mk_handlers: mksimps_entry Net.net,
      mk_cong: Proof.context -> thm -> thm,
      mk_sym: Proof.context -> thm -> thm option,
      mk_eq_True: Proof.context -> thm -> thm option,
      dest_eq_True: Proof.context -> thm -> thm option,
      reorient: Proof.context -> term list -> term -> term -> bool},
    term_ord: term ord,
    subgoal_tac: Proof.context -> int -> tactic,
    loop_tacs: (string * (Proof.context -> int -> tactic)) list,
    solvers: solver list * solver list,
    condition_solvers: (string * condition_solver) list};

fun internal_ss (Simpset (_, ss2)) = ss2;

fun make_ss1 (rules, prems, batches, depth) =
  {rules = rules, prems = prems, batches = batches, depth = depth};

(*batches passes through unchanged*)
fun map_ss1 f {rules, prems, batches, depth} =
  let val (rules', prems', depth') = f (rules, prems, depth)
  in make_ss1 (rules', prems', batches, depth') end;

(*the entry of a batch of n premises in front of batches; none for no premise*)
fun cons_batch (n, with_rules) batches = if n = 0 then batches else (n, with_rules) :: batches;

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

fun map_mk_handlers f {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, dest_eq_True, reorient} =
  {mk = mk, mk_handlers = f mk_handlers, mk_cong = mk_cong, mk_sym = mk_sym,
    mk_eq_True = mk_eq_True, dest_eq_True = dest_eq_True, reorient = reorient};

(*the rules of \<equiv> (extended_cong: not the rules of relations)*)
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

(*what the extended congruence rules add to a simpset; dest_ss keeps its type.  Each head's
  rules in the order of the choice: the last declared first*)
fun dest_extended (Simpset ({rules, ...}, {ext_congs, condition_solvers, ...})) =
 {extended_congs =
    Congtab.dest (#1 ext_congs) |> map (fn (a, e: ext_entry) =>
      (a, map #thm (Item_Net.content (#rules e)))),
  relation_simps =
    Net.entries rules
    |> filter (fn {relation, ...} => is_some relation)
    |> map (fn {name, thm, ...} => (name, thm)),
  condition_solvers =
    condition_solvers |> map (fn (name, {priority, solve, ...}: condition_solver) =>
      (name, {priority = priority, has_solver = is_some solve}))};


(* empty *)

fun init_ss depth mk_rews term_ord subgoal_tac solvers ext_congs condition_solvers =
  make_simpset ((Net.empty, [], [], depth),
    ((Congtab.empty, []), ext_congs, (Net.empty, Net.empty), mk_rews, term_ord, subgoal_tac, [],
      solvers, condition_solvers));

fun default_mk_sym _ th = SOME (th RS Drule.symmetric_thm);

val empty_ss =
  init_ss (0, Unsynchronized.ref false, NONE)
    {mk = fn th => pair (if can Logic.dest_equals (Thm.concl_of th) then [th] else []),
      mk_handlers = Net.empty,
      mk_cong = K I,
      mk_sym = default_mk_sym,
      mk_eq_True = K (K NONE),
      dest_eq_True = K (K NONE),
      reorient = default_reorient}
    Term_Ord.term_ord (K (K no_tac)) ([], []) (Congtab.empty, []) [];


(* merge *)  (*NOTE: ignores some fields of 2nd simpset*)

fun merge_ss (ss1, ss2) =
  if pointer_eq (ss1, ss2) then ss1
  else
    let
      val Simpset ({rules = rules1, prems = prems1, batches = batches1, depth = depth1},
       {congs = (congs1, weak1), ext_congs = ext_congs1, procs = (simprocs1, congprocs1),
        mk_rews = mk_rews1, term_ord, subgoal_tac, loop_tacs = loop_tacs1,
        solvers = (unsafe_solvers1, solvers1), condition_solvers = condition_solvers1}) = ss1;
      val Simpset ({rules = rules2, prems = prems2, batches = batches2, depth = depth2},
       {congs = (congs2, weak2), ext_congs = ext_congs2, procs = (simprocs2, congprocs2),
        mk_rews = mk_rews2, loop_tacs = loop_tacs2, solvers = (unsafe_solvers2, solvers2),
        condition_solvers = condition_solvers2, ...}) = ss2;

      val rules' = Net.merge eq_rrule (rules1, rules2);
      val prems' = Thm.merge_thms (prems1, prems2);
      (*as Thm.merge_thms: prems2 where prems1 is empty, else prems1 with the premises of prems2
        that it lacks in front, entered as one batch put without rules.  That flag does not
        matter to the key of the concept cache, which compares the simpset a call came in with
        by identity*)
      val batches' =
        if null prems1 then batches2
        else cons_batch (length prems' - length prems1, false) batches1;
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
      make_simpset ((rules', prems', batches', depth'), ((congs', weak'), ext_congs',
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

(*extended_cong, for tests only (choose, select)*)
val extended_cong_compare_choices =
  Config.declare_bool ("extended_cong_compare_choices", \<^here>) (K false);

val compared = Synchronized.var "extended_cong compared choices" 0;
fun compared_choices () = Synchronized.value compared;
fun count_compared () = Synchronized.change compared (fn n => n + 1);

val checked = Synchronized.var "extended_cong checked finishes" 0;
fun checked_finishes () = Synchronized.value checked;

val simp_trace_depth_limit = Config.declare_int ("simp_trace_depth_limit", \<^here>) (K 1);

fun inc_simp_depth ctxt =
  ctxt |> map_ss1' (fn (rules, prems, (depth, exceeded, records)) =>
    (rules, prems,
      (depth + 1,
        if depth = Config.get ctxt simp_trace_depth_limit
        then Unsynchronized.ref false else exceeded, records)));

fun simp_depth ctxt =
  let val Simpset ({depth = (depth, _, _), ...}, _) = simpset_of ctxt
  in depth end;

fun reset_simp_depth ctxt =
  ctxt |> map_ss1' (fn (rules, prems, _) => (rules, prems, (0, Unsynchronized.ref false, NONE)));


(* diagnostics *)

exception SIMPLIFIER of string * thm list;
exception NO_SYMMETRY of term * thm;

val simp_debug = Config.declare_bool ("simp_debug", \<^here>) (K false);
val simp_trace = Config.declare_bool ("simp_trace", \<^here>) (K false);

fun cond_warning ctxt msg =
  if Context_Position.is_really_visible ctxt then warning (msg ()) else ();

fun cond_tracing' ctxt flag msg =
  if Config.get ctxt flag then
    let
      val Simpset ({depth = (depth, exceeded, _), ...}, _) = simpset_of ctxt;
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

(*ths in front of prems as one batch; with_rules: whether the call inserted their rewrite rules*)
fun put_prems with_rules ths =
  map_ss' (fn Simpset ({rules, prems, batches, depth}, ss2) =>
    Simpset (make_ss1 (rules, ths @ prems, cons_batch (length ths, with_rules) batches, depth),
      ss2));

val add_prems = put_prems false;

fun prem_batches ctxt =
  let val Simpset ({prems, batches, ...}, _) = simpset_of ctxt
  in #1 (fold_map (fn (n, with_rules) => chop n #>> rpair with_rules) batches prems) end;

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

(*extended_cong: the conclusion is \<equiv>; otherwise it may state a relation*)
fun concl_is_eq thm =
  (case Thm.concl_of thm of
    Const ("Pure.eq", _) $ _ $ _ => true
  | _ => false);

(*extended_cong: the symmetry and the transitivity rule of a relation, looked up where they are
  used; the rules declared [sym], [trans] come later (Calculation), so simplifier.ML installs
  the functions, as for the judgment*)
structure Symmetry = Theory_Data
(
  type T = Proof.context -> int -> cterm -> thm option;
  val empty: T = fn _ => fn _ => K NONE;
  fun merge (symmetry, _) = symmetry;
);

val set_symmetry = Symmetry.put;
fun symmetry ctxt = Symmetry.get (Proof_Context.theory_of ctxt) ctxt;

structure Transitivity = Theory_Data
(
  type T = Proof.context -> int -> cterm -> thm option;
  val empty: T = fn _ => fn _ => K NONE;
  fun merge (transitivity, _) = transitivity;
);

val set_transitivity = Transitivity.put;
fun transitivity ctxt = Transitivity.get (Proof_Context.theory_of ctxt) ctxt;

(*extended_cong: conds \<Longrightarrow> U l r  turned round by the symmetry rule of U:
  conds \<Longrightarrow> C \<Longrightarrow> U r l,  C the conditions of that rule; NONE: U has no symmetry rule, or its
  first premise does not match the conclusion in beta-eta normal form.  The rule is instantiated
  by that match: nothing is unified*)
fun turn_round ctxt cU thm =
  symmetry ctxt (Thm.maxidx_of thm) cU
  |> Option.mapPartial (fn sym =>
      try Thm.match
        (Thm.cprem_of sym 1, Thm.rhs_of (Drule.beta_eta_conversion (Thm.cconcl_of thm)))
      |> Option.map (fn insts =>
          Thm.instantiate_beta insts sym
          |> Thm.bicompose (SOME ctxt) {flatten = false, match = false, incremented = true}
              (false, thm, Thm.nprems_of thm) 1
          |> Seq.hd));

(*extended_cong: the rules of a relation U from  conds \<Longrightarrow> U l r.  Without a registered
  relation reading it, today's error.  No rule when r has variables that l, conds and U lack,
  when l is a variable, or when l and r are equal.  orient: for a premise, as orient_rrule;
  where reorient would turn it round, the symmetry rule of U turns it, and without one there is
  no rule.  The companion (l U r) \<equiv> True of the mksimps function always remains*)
fun rel_rrules {orient} ctxt (thm, name) =
  let
    fun rule th =
      (case
        if Cong_Entailment.has_relations ctxt
        then Cong_Entailment.read_statement ctxt (Thm.concl_of th) else NONE
       of
        NONE => raise SIMPLIFIER ("Rewrite rule not a meta-equality", [th])
      | SOME (U, (l, r)) =>
          let
            val prems = Logic.strip_imp_prems (Thm.prop_of th);
            val cert = Thm.cterm_of ctxt;
            val cU = cert U and cl = cert l;
            val elhs = Thm.rhs_of (Thm.eta_conversion cl);
            val perm = is_perm (Thm.term_of elhs) (Envir.eta_contract r);
            val position_fixed = rewrite_rule_extra_vars [] l U;
            val rrule =
              {thm = th, name = name, lhs = l, elhs = elhs, perm = perm,
                relation =
                  SOME {rel = cU, lhs = cl, rhs = cert r, position_fixed = position_fixed}};
            val rrules =
              if perm then [rrule]
              else if
                rewrite_rule_extra_vars (U :: prems) l r orelse is_Var (Thm.term_of elhs) orelse
                Thm.term_of elhs aconv Envir.eta_contract r
              then []
              else [rrule];
          in {rel = cU, lhs = l, rhs = r, prems = prems, perm = perm, rrules = rrules} end);
    val {rel = cU, lhs = l, rhs = r, prems, perm, rrules} = rule thm;
  in
    if perm orelse not orient then rrules
    else
      let val reorient = #reorient (get_mk_rews ctxt) ctxt in
        if not (reorient prems l r) then rrules
        else
          (case turn_round ctxt cU thm of
            NONE => []
          | SOME thm' =>
              (*the turned theorem is tested with its own premises*)
              let val {lhs = l', rhs = r', prems = prems', rrules = rrules', ...} = rule thm'
              in if reorient prems' l' r' then [] else rrules' end)
      end
  end;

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
        else if Thm.term_of elhs aconv Envir.eta_contract rhs then []  (*t \<equiv> t*)
        else rrule_eq_True ctxt thm name lhs elhs rhs thm
    end) |> map (fn {thm, name, lhs, elhs, perm, relation} =>
    {thm = Thm.trim_context thm, name = name, lhs = lhs,
      elhs = Thm.trim_context_cterm elhs, perm = perm,
      relation = Option.map trim_context_relation relation});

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
  extended_cong: a statement of a registered relation is also a rule of that relation*)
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

(*extended_cong: the rules of a theorem turned round.  Each statement of a relation among
  them gives, in place of its own rules, the rules of the statement turned round by the
  symmetry rule of its relation; the other rules are turned as in stock*)
fun flipped_rews ctxt rews =
  let
    fun statement th =
      if concl_is_eq th then NONE
      else
        Cong_Entailment.read_statement ctxt (Thm.concl_of th)
        |> Option.map (fn (U, _) => (U, th));
    fun rules th = #1 (mksimps_context th ctxt);
    fun turned (U, th) =
      (case turn_round ctxt (Thm.cterm_of ctxt U) th of
        SOME th' => rules th'
      | NONE => raise NO_SYMMETRY (U, th));
  in
    (case map_filter statement rews of
      [] => rews RL [Drule.symmetric_thm]
    | stmts =>
        (subtract Thm.eq_thm_prop (maps (rules o #2) stmts) rews RL [Drule.symmetric_thm]) @
        maps turned stmts)
  end;

(*leave out each rule that adds nothing to one of its conditions A: mksimps makes of A \<Longrightarrow> A the
  same rule, up to the names of schematic variables and further conditions of the rule.  To prove
  A, the simplifier would meet the rule again (without simp_conditions_once down to
  simp_depth_limit)*)
fun leave_out_given ctxt rews =
  let
    val thy = Proof_Context.theory_of ctxt;
    (*A \<Longrightarrow> \<And>x. B x as A \<Longrightarrow> B ?x, like a stored theorem; norm_hhf below needs the simplifier*)
    val norm =
      perhaps (perhaps_loop (try
        (Conv.fconv_rule (Conv.rewr_conv Drule.norm_hhf_eq) #> Variable.gen_all ctxt)));
    (*a mksimps function may raise an exception where it makes no rule, e.g. FOL's on PROP P*)
    fun rules_of A = these (try (#1 o mksimps_context (norm (Thm.trivial A))) ctxt);
    (*the rules of a theorem mostly share their conditions*)
    val given =
      maps Thm.cprems_of rews
      |> distinct (Pattern.equiv thy o apply2 Thm.term_of)
      |> maps rules_of;
    fun same_rule th th' =
      let
        val (conds, concl) = Logic.strip_horn (Thm.prop_of th);
        val (conds', concl') = Logic.strip_horn (Thm.prop_of th');
        (*each condition takes the first one that it matches, searching from after the one taken
          last and then from the start; going back to try another could take exponential time*)
        fun among_conds [] _ _ = true
          | among_conds (t :: ts) conds env =
              (case get_index (fn cond => try (Pattern.match thy (t, cond)) env) conds of
                SOME (i, env') =>
                  let val (before, after) = chop (i + 1) conds
                  in among_conds ts (after @ before) env' end
              | NONE => false);
      in
        Pattern.equiv thy (concl', concl) andalso
        among_conds conds' conds (Pattern.match thy (concl', concl) (Vartab.empty, Vartab.empty))
      end;
  in filter_out (fn th => exists (same_rule th) given) rews end;

fun extract_rews {sym} thm ctxt =
  let
    val (rews, ctxt') = mksimps_context thm ctxt;
    val rews' = (if sym then flipped_rews ctxt rews else rews) |> leave_out_given ctxt;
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

(*each rule P \<equiv> True whose P matches t, turned back into the statement P by dest_eq_True,
  gives the rules of its relation, as a declaration of P now would; duplicates quietly.  The
  variables indexed from 0, as in a declared fact, so that simp del finds the rules*)
fun add_statement_rules t ctxt =
  let
    val Simpset ({rules, ...}, {mk_rews = {dest_eq_True, ...}, ...}) = simpset_of ctxt;
    fun statement ({thm, name, relation = NONE, ...}: rrule) =
          dest_eq_True ctxt (Thm.transfer' ctxt thm)
          |> Option.map Drule.zero_var_indexes
          |> Option.mapPartial (fn th =>
              if states_relation ctxt (Thm.concl_of th) then SOME (th, name) else NONE)
      | statement _ = NONE;
  in
    ctxt
    |> Context_Position.set_visible false
    |> fold (fn st => fn ctxt' => fold insert_rrule (mk_rrule ctxt' st) ctxt')
        (map_filter statement (Net.unify_term rules t))
    |> Context_Position.restore_visible ctxt
  end;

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


(* the object logic's judgment (extended_cong) *)

(*its name as Object_Logic declares it, NONE without one; Object_Logic comes later, so
  simplifier.ML installs the function, as Simplifier_Trace installs the trace operations*)
structure Judgment = Theory_Data
(
  type T = Proof.context -> string option;
  val empty: T = K NONE;
  fun merge (judgment, _) = judgment;
);

val set_judgment = Judgment.put;
fun judgment ctxt = Judgment.get (Proof_Context.theory_of ctxt) ctxt;


(* rules by a pattern *)

(*("??.unknown", 0): Thm.get_name_hint of a theorem without a name*)
fun is_unnamed name = Thm_Name.is_empty name orelse name = ("??.unknown", 0);

local

(*the matching rules, and the others, each with what is compared: a pattern and a part of the rule*)
fun partition_rrules ctxt raw_pat =
  let
    val thy = Proof_Context.theory_of ctxt;
    val Simpset ({rules, ...}, _) = simpset_of ctxt;
    val pat = Envir.beta_eta_contract raw_pat;

    fun lhs_of ({elhs, ...}: rrule) = Thm.term_of elhs;
    fun prop_of ({thm, ...}: rrule) = Envir.eta_contract (Thm.prop_of thm);
    val concl_of = Logic.strip_imp_concl o prop_of;
    fun is_lhs (l, r) = is_Var r andalso not (Logic.occs (r, l));
    fun statement t =
      (case judgment ctxt of
        SOME c => if fastype_of t = propT then t else Const (c, fastype_of t --> propT) $ t
      | NONE => t);

    (*the left-hand side and the comparison for the rules of \<equiv>; the comparisons for the others*)
    val (lhs, equation, relation_rule) =
      (case Logic.strip_horn pat of
        ([], Const ("Pure.eq", _) $ l $ r) =>
          (l, if is_lhs (l, r) then (l, lhs_of) else (pat, concl_of), [])
      | (conds, Const ("Pure.eq", _) $ l $ r) =>
          (l, (pat, prop_of),
            if is_lhs (l, r) then [(Logic.list_implies (conds, statement l), prop_of)] else [])
      | _ => (pat, (pat, lhs_of), [(pat, lhs_of), (statement pat, concl_of)]));

    fun is_relation_rule ({relation, ...}: rrule) = is_some relation;
    fun compare comparisons rrule = (rrule, map (fn (p, part) => (p, part rrule)) comparisons);
  in
    map (compare [equation]) (filter_out is_relation_rule (Net.unify_term rules lhs)) @
    (if null relation_rule then []
     else map (compare relation_rule) (filter is_relation_rule (Net.entries rules)))
    |> List.partition (fn (_, compared) => exists (Pattern.matches thy) compared)
  end;

fun unifies ctxt =
  let
    val thy = Proof_Context.theory_of ctxt;
    val context =
      Context.Proof (ctxt
        |> Config.put Unify.search_bound 0  (*guess no function*)
        |> Context_Position.set_visible false);
    fun unifiers (pat, t) =
      Envir.empty (Int.max (maxidx_of_term pat, maxidx_of_term t))
      |> Pattern.unify_types context (fastype_of pat, fastype_of t)
      |> (fn env => Unify.unifiers (context, env, [(pat, t)]));
  in
    fn (pat, t) =>
      Pattern.matches thy (t, pat) orelse
      (is_some (Seq.pull (unifiers (pat, Logic.incr_indexes ([], maxidx_of_term pat + 1) t)))
        handle Pattern.Unif => false)
  end;

fun dest_rrule ({name, thm, ...}: rrule, _) =
  (if is_unnamed name then Thm_Name.empty else name, thm);

in

fun simps_matching ctxt pat = map dest_rrule (#1 (partition_rrules ctxt pat));

fun simps_unifying ctxt pat =
  let val (matching, others) = partition_rrules ctxt pat
  in apply2 (map dest_rrule) (matching, filter (exists (unifies ctxt) o #2) others) end;

fun del_simps_matching pat ctxt =
  (case #1 (partition_rrules ctxt pat) of
    [] =>
     (cond_warning ctxt (fn () =>
        print_term ctxt "No rewrite rule in simpset matches the pattern:"
          (Term.show_dummy_patterns pat));
      ctxt)
  | matching => fold (del_rrule false o #1) matching ctxt);

end;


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

fun ext_table (Simpset (_, {ext_congs = (tab, _), ...})) = tab;

fun add_condition_solver (name, solver) =
  map_ext (apsnd (sort condition_solver_ord o AList.update (op =) (name, solver)));

fun del_condition_solver name = map_ext (apsnd (AList.delete (op =) name));

val condition_solvers_of = #condition_solvers o internal_ss o simpset_of;

fun condition_accepted ctxt t =
  exists (fn (_, {accepts, ...}: condition_solver) => accepts ctxt t) (condition_solvers_of ctxt);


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
  map_mk_rews' (fn {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, dest_eq_True, reorient} =>
    let
      val (mk', mk_cong', mk_sym', mk_eq_True', reorient') =
        f (mk, mk_cong, mk_sym, mk_eq_True, reorient);
    in
      {mk = mk', mk_handlers = mk_handlers, mk_cong = mk_cong', mk_sym = mk_sym',
        mk_eq_True = mk_eq_True', dest_eq_True = dest_eq_True, reorient = reorient'}
    end);

fun remove_mk_handlers_named name =
  remove_mksimps_entries (fn {name = name', ...} => name = name');

in

val get_mksimps_context = #mk o get_mk_rews;

(*the rules of \<equiv> only (extended_cong)*)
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

fun set_dest_eq_True dest_eq_True =
  map_mk_rews' (fn {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, reorient, ...} =>
    {mk = mk, mk_handlers = mk_handlers, mk_cong = mk_cong, mk_sym = mk_sym,
      mk_eq_True = mk_eq_True, dest_eq_True = dest_eq_True, reorient = reorient});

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

(*the unsafe solvers and the solvers, as solvers gives them*)
fun put_solvers solvers = map_ss2' (fn (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, _) => (congs, procs, mk_rews, term_ord,
  subgoal_tac, loop_tacs, solvers));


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


(* marks (extended_cong) *)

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
 {rels: cterm list,           (*the relations at which this very term is known to make no step
                                here; [] when it was left at \<equiv>*)
  eq_complete: bool,          (*simplifying the term at \<equiv> also makes no step*)
  descent: bool,              (*today's descent handled the node*)
  dep: int list,              (*the locally assumed propositions, by number, that the decisions
                                below rest on*)
  made: int,                  (*the set of assumed propositions where the mark was made*)
  form: form};

(*the same knowledge*)
fun eq_mark (m1 as Mark (s1, e1), m2 as Mark (s2, e2)) =
  pointer_eq (m1, m2) orelse s1 = s2 andalso eq_ext (e1, e2)
and eq_ext (Today, Today) = true
  | eq_ext (Env tab1, Env tab2) =
      eq_list (eq_pair (op =) eq_mark) (Vars.dest tab1, Vars.dest tab2)
  | eq_ext (Open f1, Open f2) = eq_form (f1, f2)
  | eq_ext (Done n1, Done n2) =
      eq_list (op aconvc) (#rels n1, #rels n2) andalso #eq_complete n1 = #eq_complete n2 andalso
      #descent n1 = #descent n2 andalso #dep n1 = #dep n2 andalso #made n1 = #made n2 andalso
      eq_form (#form n1, #form n2)
  | eq_ext (Kept m1, Kept m2) = eq_mark (m1, m2)
  | eq_ext _ = false
and eq_form (Parts_plain, Parts_plain) = true
  | eq_form (App (f1, a1), App (f2, a2)) = eq_mark (f1, f2) andalso eq_mark (a1, a2)
  | eq_form (Body m1, Body m2) = eq_mark (m1, m2)
  | eq_form _ = false;


(* loop detection *)

(*A rewrite step at the root of a term u (a rule or simproc instance applied by rewritec) is in
  progress while the simplifier simplifies its result.  A step made at u while a step at u is in
  progress starts a computation that contains itself, which does not end, if

  - u is the same term, names of bound variables included, at the same relation, under the same
    simpset value and the same fixed variables;
  - since the simplifier began to look for the rule of the earlier step, no simproc and no
    congproc has given a rule, in this call or, on a context derived from that of this call, in
    one started inside it.  Such a procedure may have a state and give no rule the next time; and
  - extended_cong: the two steps give the same term with the same marks, and the call's cache
    has not changed since the earlier one.  A mark made under a premise can hold where the
    premise is not assumed, so that a later round skips what an earlier one rewrote.  With more
    in the cache, a later round can get an answer that rests on other assumed propositions, or
    make a choice again from answers that were not there, and mark its terms otherwise.  So a
    loop that adds to the cache is found one round later, and one that changes it in every
    round (two choices that replace each other, see select) is not found.

  This assumes, within one call: a function that the simplifier was given (a simproc, congproc,
  solver, condition solver, subgoaler, looper, mksimps function or handler, the term order),
  called twice on the same arguments, answers the second time as the first, and no simproc or
  congproc gives a rule inside, if none has given one, in the sense of the second point, since
  the first call began.

  The steps from the earlier one on wait for each other.  With simp_loop_detection = "skip": if
  they are all at one position, a cycle from u back to u, their least term in the simpset's term
  order is left as it is and the simplification goes on; otherwise u recurs inside its own
  result, which has no normal form: an error, after the open counters of Simp_Steps or
  Simp_Visits are filled as an endless run fills them, by convention those of the kind whose
  bounds leave less room.  With "error": the exception LOOP in both cases.

  Beta is no step, but a beta at the root continues the position.*)

val simp_loop_detection = Config.declare_string ("simp_loop_detection", \<^here>) (K "none");

exception LOOP;

(*f (), or g () if f () raises LOOP; for libraries that cannot name the exception*)
fun catch_loop f g () = f () handle LOOP => g ();

fun detects_loops ctxt =
  (case Config.get ctxt simp_loop_detection of
    "none" => false
  | "" => false
  | "skip" => true
  | "error" => true
  | bad =>
      error ("Bad value " ^ quote bad ^ " of " ^ Config.name_of simp_loop_detection ^
        ": expected \"none\", \"skip\" or \"error\""));

(*made by the outermost call that detects loops and carried by the contexts derived from its own;
  renewed whenever a simproc or congproc gives a rule on one of them; NONE: the context comes from
  no such call*)
structure Procedure_Stamp = Proof_Data
(
  type T = stamp Unsynchronized.ref option;
  fun init _ = NONE;
);

fun procedure_gave_rule ctxt =
  Option.app (fn r => r := stamp ()) (Procedure_Stamp.get ctxt);

val procedure_stamp = Option.map ! o Procedure_Stamp.get;

datatype step_source = By_Beta | By_Rule of Thm_Name.T;

(*a rewrite step in progress*)
type loop_step =
 {id: int,                (*the number of steps in progress below it*)
  first: int,             (*the id of the first step in progress at its position*)
  rel: term option,       (*the relation of the position; NONE: \<equiv>*)
  term: term,             (*what rewritec was given, eta-contracted*)
  result: term,           (*what the step made of it*)
  know: mark,             (*the marks of the result*)
  unchanged: unit -> bool,
    (*extended_cong: the call's cache holds what it held when the step was made*)
  name: Thm_Name.T,       (*of its rule*)
  prop: unit -> term};    (*its statement, for the texts*)

(*a call of rewrite_cterm: whether its warning is shown (its caller's context is visible) and
  whether it was given; its steps in progress, newest first, which hold while the simpset, the
  names of the fixed variables and the Procedure_Stamp are those under which they were made;
  current: what a visit is given that continues the position of the newest step*)
structure Loop_Steps = Proof_Data
(
  type T =
   {visible: bool, warned: bool Unsynchronized.ref,
    simpset: simpset, names: Name.context, stamp: stamp option,
    steps: loop_step list, index: loop_step list Hashed_Termtab.table,
    current: cterm option} option;
  fun init _ = NONE;
);

(*ctxt at the beginning of a call; visible: its caller's context is*)
fun start_loop_detection visible ctxt =
  if detects_loops ctxt then
    let
      val ctxt' = ctxt
        |> is_none (Procedure_Stamp.get ctxt) ?
          Procedure_Stamp.put (SOME (Unsynchronized.ref (stamp ())));
    in
      ctxt' |> Loop_Steps.put (SOME
       {visible = visible, warned = Unsynchronized.ref false,
        simpset = simpset_of ctxt, names = Variable.names_of ctxt, stamp = procedure_stamp ctxt',
        steps = [], index = Hashed_Termtab.empty, current = NONE})
    end
  else ctxt |> is_some (Loop_Steps.get ctxt) ? Loop_Steps.put NONE;

exception LEAVE of int;  (*the id of the step whose term is left*)

fun term_text ctxt t =
  let val s = Syntax.string_of_term ctxt t
  in (case t of _ $ _ => quote s | Abs _ => quote s | _ => s) end;

fun step_line ctxt ({prop, name, ...}: loop_step) =
  "  " ^ Syntax.string_of_term ctxt (prop ()) ^
    (if is_unnamed name then ""
     else "  (rule " ^ quote (Global_Theory.print_thm_name ctxt name) ^ ")");

fun steps_text ctxt head steps =
  cat_lines (head (length steps = 1) :: map (step_line ctxt) steps);

(*the steps of a cycle (in the order of entry) left at the term of the step least: a text that
  lists them from it, round to it*)
fun leave_text ctxt (least: loop_step) steps =
  let val (before, after) = chop_prefix (fn (s: loop_step) => #id s <> #id least) steps in
    steps_text ctxt (fn one =>
      "The simplifier leaves " ^ term_text ctxt (#term least) ^ " as it is, since " ^
        (if one then "this rewrite step leads" else "these rewrite steps lead") ^ " back to it:")
      (after @ before)
  end;

fun recur_text ctxt u steps =
  steps_text ctxt (fn one =>
    "The simplifier cannot simplify " ^ term_text ctxt u ^ ", since " ^
      (if one then "this rewrite step needs " else "these rewrite steps need ") ^
      term_text ctxt u ^ " simplified again:") steps;

(*a rewrite step of rewritec from t1 to t2 at the relation rel, in a visit given t; know: the
  marks of t2; watch (): a test whether the call's cache still holds what it holds now; began:
  the procedure_stamp before rewritec, so that a step in whose search a procedure gave a rule
  holds for no later one.  continue with a context that has it in progress, which then
  simplifies t2 (the same cterm); leave (): what the visit gives if its step is not made*)
fun rewrite_step ctxt rel t t1 t2 know watch began source prop continue leave =
  (case Loop_Steps.get ctxt of
    NONE => continue ctxt
  | SOME {visible, warned, simpset, names, stamp, steps, index, current} =>
      let
        val ss = simpset_of ctxt;
        val names' = Variable.names_of ctxt;
        val (steps, index, current) =
          if pointer_eq (simpset, ss) andalso pointer_eq (names, names') andalso
            stamp = procedure_stamp ctxt
          then (steps, index, current)
          else ([], Hashed_Termtab.empty, NONE);
        val continuing = (case current of SOME c => pointer_eq (c, t) | NONE => false);
        fun put steps' index' current' =
          Loop_Steps.put (SOME
           {visible = visible, warned = warned, simpset = ss, names = names', stamp = began,
            steps = steps', index = index', current = SOME current'}) ctxt;
      in
        (case source of
          By_Beta => if continuing then continue (put steps index t2) else continue ctxt
        | By_Rule name =>
            let
              val u = Envir.eta_contract (Thm.term_of t1);  (*the step's term*)
              val key = hashed u;
              (*the index ignores names of bound variables*)
              val found =
                find_first (fn s =>
                    #term s = u andalso #rel s = rel andalso
                    #result s = Thm.term_of t2 andalso eq_mark (#know s, know) andalso
                    #unchanged s ())
                  (Hashed_Termtab.lookup_list index key);
            in
              (case found of
                NONE =>
                  let
                    val id = (case steps of [] => 0 | s :: _ => #id s + 1);
                    val first = if continuing then #first (hd steps) else id;
                    val step =
                      {id = id, first = first, rel = rel, term = u, result = Thm.term_of t2,
                        know = know, unchanged = watch (), name = name, prop = prop};
                  in
                    continue (put (step :: steps) (Hashed_Termtab.cons_list (key, step) index) t2)
                      handle LEAVE i => if i = id then leave () else raise LEAVE i
                  end
              | SOME {id = id0, ...} =>
                  let
                    val waiting = rev (take_prefix (fn (s: loop_step) => #id s >= id0) steps);
                    val Simpset (_, {term_ord, ...}) = ss;
                    fun ord (s1: loop_step, s2: loop_step) =
                      (case term_ord (#term s1, #term s2) of
                        EQUAL => Term_Ord.fast_term_ord (#term s1, #term s2)
                      | order => order);
                  in
                    if Config.get ctxt simp_loop_detection = "error" then
                      (cond_tracing ctxt (fn () => recur_text ctxt u waiting); raise LOOP)
                    else if continuing andalso id0 >= #first (hd steps) then
                      let
                        val least =
                          foldl1 (fn (s1, s2) => if is_less (ord (s2, s1)) then s2 else s1) waiting;
                        fun msg () = leave_text ctxt least waiting;
                      in
                        cond_tracing ctxt msg;
                        if visible andalso not (! warned) then (warned := true; warning (msg ()))
                        else ();
                        raise LEAVE (#id least)
                      end
                    else
                      let fun msg () = recur_text ctxt u waiting in
                        cond_tracing ctxt msg;
                        (case (Simp_Steps.room ctxt, Simp_Visits.room ctxt) of
                          (SOME m, SOME n) =>
                            if n <= m then Simp_Visits.charge (n + 1) ctxt
                            else Simp_Steps.charge (m + 1) ctxt
                        | (SOME m, NONE) => Simp_Steps.charge (m + 1) ctxt
                        | (NONE, SOME n) => Simp_Visits.charge (n + 1) ctxt
                        | (NONE, NONE) => ());
                        error (msg ())
                      end
                  end)
            end)
      end);


(* events for the bounds of Simp_Steps and Simp_Visits *)

(*events of Simp_Visits beside the visits and the simprocs called: the nodes of the term that a
  call begins with, those of a condition that is answered (see condition), and those that a change
  from ct to ct' adds; parts that are not visited cost time too;
  extended_cong: also the nodes of a condition (prove_condition) and of a relation (member_of,
  normal_form, premise_relations)*)
fun count_nodes ctxt nodes =
  if is_some (Simp_Visits.count ctxt) then Simp_Visits.charge (nodes ()) ctxt else ();

fun count_term ctxt ct = count_nodes ctxt (fn () => size_of_term (Thm.term_of ct));

fun count_growth ctxt ct ct' = count_nodes ctxt (fn () =>
  Int.max (size_of_term (Thm.term_of ct') - size_of_term (Thm.term_of ct), 0));

(*a change by a rule is one step too*)
fun count_step ctxt ct ct' = (Simp_Steps.step ctxt; count_growth ctxt ct ct');


(* conditions proved once *)

(*Within one outermost call, a condition without schematic variables is not proved again where
  the same condition is being proved, has failed or was proved.  A further hypothesis is assumed
  never to make a condition unprovable.  A failure, and a condition being proved, answer only a
  request that agrees with them in three points:

  - The same simpset: the same number, and the same solver lists, which solve_all_tac puts at each
    condition (a conversion in the reverse order of a tactic).  A simpset gets its number at the
    outermost call, and where a call inside begins with options, or with a part of the simpset
    other than the solver lists, that are not those of the call around it.  Premises that the
    simplifier assumes afterwards, with the rules made from them, keep the number: the hypotheses
    assumed since.
  - The same condition, in beta-eta normal form, up to a renaming that keeps their order of the
    variables made for binders since.
  - The same or fewer hypotheses assumed since, as a set of groups (number_groups): neither their
    order counts, nor a second group of the same shape.

  A condition being proved fails at once.  A failure is kept with what it rests on: the conditions
  being proved on whose account something was left out in it and, if something was refused for
  simp_depth_limit in it, its simp depth.  It answers at that depth or deeper, where each of these
  conditions is being proved or has a failure that answers there.

  A theorem answers under the simpset that proved it, wherever its hypotheses are in force
  (find_theorem) and it brings no sort hypothesis that would stay in the proof (sorts_hold).

  This assumes, within one outermost call: a function that the simplifier was given (a simproc,
  congproc, solver, subgoaler, looper, mksimps function or handler, the term order), called twice
  on the same arguments, answers the second time as the first.  Two contexts count as the same
  arguments also if they differ in the simp depth, in the records, in the counters of Simp_Steps
  and Simp_Visits, in simp_trace, in context data other than the simpset and the options, and in
  the names of variables made for binders.  A simproc with a state breaks this: code that adds one
  turns the option off, and so does the interactive trace (Tools/simplifier_trace.ML).

  The result can differ from that without the option

  - where simp_depth_limit refuses a rule;
  - where a further hypothesis does harm, since it rewrites a term before the rule that proves the
    condition is tried: a theorem answers under more hypotheses than it was proved under, and a
    condition is not tried again under fewer than it was tried under;
  - where a condition is not tried again although its hypotheses were assumed in another order or
    a second group of the same shape has come: there the simplifier may prove it.*)

val simp_conditions_once = Config.declare_bool ("simp_conditions_once", \<^here>) (K true);


(* the records *)

val key_ord = list_ord int_ord;

fun records_of ctxt =
  let val Simpset ({depth = (_, _, records), ...}, _) = simpset_of ctxt in records end;

fun make_records (kept, being_proved, number, origin, context, hyps) : condition_records =
  {kept = kept, being_proved = being_proved, number = number, origin = origin, context = context,
    hyps = hyps};

fun map_records f =
  map_ss1' (fn (rules, prems, (depth, exceeded, records)) =>
    (rules, prems, (depth, exceeded, records |> Option.map
      (fn {kept, being_proved, number, origin, context, hyps} =>
        make_records (f (kept, being_proved, number, origin, context, hyps))))));

fun make_kept (numbers, solvers, groups, failures, failed_under, theorems) : kept_conditions =
  {numbers = numbers, solvers = solvers, groups = groups, failures = failures,
    failed_under = failed_under, theorems = theorems};

(*all parts but the solver lists and the depth component*)
fun same_simpset
   (Simpset ({rules = rules1, prems = prems1, ...}, {congs = congs1, ext_congs = ext_congs1,
      procs = procs1, mk_rews = mk_rews1, term_ord = term_ord1, subgoal_tac = subgoal_tac1,
      loop_tacs = loop_tacs1, condition_solvers = condition_solvers1, ...}),
    Simpset ({rules = rules2, prems = prems2, ...}, {congs = congs2, ext_congs = ext_congs2,
      procs = procs2, mk_rews = mk_rews2, term_ord = term_ord2, subgoal_tac = subgoal_tac2,
      loop_tacs = loop_tacs2, condition_solvers = condition_solvers2, ...})) =
  pointer_eq (rules1, rules2) andalso pointer_eq (prems1, prems2) andalso
  pointer_eq (congs1, congs2) andalso pointer_eq (ext_congs1, ext_congs2) andalso
  pointer_eq (condition_solvers1, condition_solvers2) andalso pointer_eq (procs1, procs2) andalso
  pointer_eq (mk_rews1, mk_rews2) andalso pointer_eq (term_ord1, term_ord2) andalso
  pointer_eq (subgoal_tac1, subgoal_tac2) andalso pointer_eq (loop_tacs1, loop_tacs2);

(*fixed values for the options that the simplifier puts itself*)
val fix_options =
  Variable.set_body true #> Context_Position.set_visible false #> Config.put simp_trace false;

(*ctxt at the beginning of a call*)
fun start_records ctxt =
  let
    fun take_number number kept being_proved =
      let
        val records =
          make_records (kept, being_proved, number, ctxt, ctxt, ([], Synchronized.cache (K 0)));
      in
        ctxt |> map_ss1' (fn (rules, prems, (depth, exceeded, _)) =>
          (rules, prems, (depth, exceeded, SOME records)))
      end;
  in
    (case records_of ctxt of
      NONE =>
        if Config.get ctxt simp_conditions_once then
          take_number 0 (Synchronized.var "simp_conditions" (make_kept (Prop_Numbers.empty, [],
            Intlisttab.empty, Intlisttab.empty, Intlisttab.empty, Intlisttab.empty))) []
        else ctxt
    | SOME {kept, being_proved, context, ...} =>
        if not (same_simpset (apply2 simpset_of (context, ctxt)) andalso
          Cong_Entailment.same_rules (context, ctxt)) then
          take_number (serial ()) kept being_proved
        else if Config.eq_options (context, ctxt) then ctxt
        else if Config.eq_options (apply2 fix_options (context, ctxt)) then
          (*the next comparison finds this table*)
          ctxt |> map_records (fn (kept, being_proved, number, origin, _, hyps) =>
            (kept, being_proved, number, origin, ctxt, hyps))
        else take_number (serial ()) kept being_proved)
  end;

(*not a lazy value: to force one takes the global lock of the futures, on which threads that
  simplify at the same time would wait*)
val number_of_set = Synchronized.cache_eval {persistent = true};

(*ctxt after the simplifier has assumed the propositions props, with the rules made from them; a
  mksimps handler may have changed options and other parts of the simpset*)
fun assume_records props ctxt =
  ctxt |> map_records
    (fn (kept, being_proved, number, origin, _, (hyps, hyps_set)) =>
      let
        fun extend () =
          let val s = number_of_set hyps_set in
            Synchronized.change_result kept
              (fn {numbers, solvers, groups, failures, failed_under, theorems} =>
                let
                  val (s', numbers') =
                    numbers |> fold_map Prop_Numbers.number props
                    |-> (fn is => Prop_Numbers.extend is s);
                in
                  (s', make_kept (numbers', solvers, groups, failures, failed_under, theorems))
                end)
          end;
        val hyps_set' = if null props then hyps_set else Synchronized.cache extend;
      in
        (kept, being_proved, number, origin, ctxt, (props @ hyps, hyps_set'))
      end);


(* what was left out *)

(*left out on ctxt: a mark of the attempt at the condition being proved*)
fun leave_out ctxt ({left, limit}: marks) =
  (case records_of ctxt of
    SOME {being_proved = (_, marks) :: _, ...} =>
      Synchronized.change marks (fn {left = left', limit = limit'} =>
        {left = Ord_List.union key_ord left left', limit = limit orelse limit'})
  | _ => ());

fun exceeds_simp_depth_limit ctxt =
  simp_depth ctxt > Config.get ctxt simp_depth_limit andalso
    (leave_out ctxt {left = [], limit = true}; true);

(*code inside has gone on after an open counter has reached its bound*)
fun out_of_room ctxt =
  exists (fn SOME n => n < 0 | NONE => false) [Simp_Steps.room ctxt, Simp_Visits.room ctxt];


(* the numbers of a condition and of its hypotheses *)

val bound_ord = string_ord o apply2 (#1: string * typ -> string);

(*the variables of t made for binders since, in the order in which they were made*)
fun bounds_since is_new t =
  Term.fold_aterms
    (fn Free (x, T) =>
        if Name.is_bound x andalso is_new x
        then Ord_List.insert bound_ord (x, T) else I
      | _ => I) t [];

(*propositions here have no schematic variables, so these are new*)
fun number_vars xs = map_index (fn (i, x as (_, T)) => (x, Var (("x", i), T))) xs;

fun rename_bounds tab = Term_Subst.instantiate_frees (TFrees.empty, tab);

(*the hypotheses hyps, for a condition with the variables xs, as a set of groups.  The hypotheses
  that share a variable made since other than xs, directly or through others, are one group; a
  hypothesis without such a variable is a group by itself.  A group is the set of its hypotheses,
  its variables renamed by their places among them and xs; so neither the order of the groups
  counts, nor a second group of the same shape*)
fun number_groups is_new xs hyps =
  let
    val hyps' = map (`(Ord_List.subtract bound_ord xs o bounds_since is_new)) hyps;
    val hyps_about =
      Symtab.build (hyps' |> fold (fn hyp as (ys, _) =>
        fold (fn (y, _) => Symtab.cons_list (y, hyp)) ys));

    (*moves a variable, and what is connected with it, from the table to the group; a hypothesis
      goes with the first of its variables*)
    fun collect (y, T) ((ys, hs), tab) =
      (case Symtab.lookup tab y of
        NONE => ((ys, hs), tab)
      | SOME found =>
          let val hs' = fold (fn (zs, h) => #1 (hd zs) = y ? cons h) found hs
          in fold (fold collect o #1) found (((y, T) :: ys, hs'), Symtab.delete y tab) end);
    fun group (ys, h) tab = fold collect ys (([], if null ys then [h] else []), tab);
    val groups = filter_out (null o #2) (#1 (fold_map group hyps' hyps_about));

    (*the place of y among xs and the variables of its group, of which i come before it*)
    fun rename_own (i, y as (_, T)) =
      let val n = length (take_prefix (fn x => is_less (bound_ord (x, y))) xs)
      in Frees.add (y, Var (("y", i + n), T)) end;
    val fixed = Frees.make (number_vars xs);
    fun number_group (ys, hs) =
      let val tab = fold_index rename_own (Ord_List.make bound_ord ys) fixed in
        fold_map (Prop_Numbers.number o rename_bounds tab) hs
        #-> (fn is => Prop_Numbers.extend is 0)
      end;
  in fold_map number_group groups #-> (fn gs => Prop_Numbers.extend gs 0) end;


(* requests *)

(*the outermost of the keys that covers key: the same condition under the same or more hypotheses.
  Its attempt ends last, so a failure that rests on it answers longest*)
fun find_covering numbers keys key =
  rev keys |> find_first (fn key' =>
    tl key' = tl key andalso Prop_Numbers.subset numbers (hd key, hd key'));

(*whether a kept failure answers a request for key, and what the attempt that asked takes over: the
  names of the failures are followed; a condition met before counts as being proved.  Each condition
  takes one failure, of those that cover it and whose depth allows it: its own, or else the newest.
  To go back to the others could take exponential time*)
fun find_failure ({numbers, failures, failed_under, ...}: kept_conditions) being_proved depth key =
  let
    fun failure_of k =
      hd k :: Intlisttab.lookup_list failed_under (tl k)
      |> get_first (fn gs =>
          if Prop_Numbers.subset numbers (hd k, gs) then
            (case Intlisttab.lookup failures (gs :: tl k) of
              SOME (marks: marks, d) =>
                if not (#limit marks) orelse depth >= d then SOME marks else NONE
            | NONE => NONE)
          else NONE);
    fun follow [] _ marks = SOME marks
      | follow (k :: ks) met (marks as {left, limit}) =
          if Intlisttab.defined met k then follow ks met marks
          else
            (case find_covering numbers being_proved k of
              SOME k' => follow ks met {left = Ord_List.insert key_ord k' left, limit = limit}
            | NONE =>
                (case failure_of k of
                  SOME {left = names, limit = limit'} =>
                    follow (names @ ks) (Intlisttab.insert_set k met)
                      {left = left, limit = limit orelse limit'}
                | NONE => NONE));
  in follow [key] Intlisttab.empty {left = [], limit = false} end;

(*the kept theorem that answers a request for the proposition with the number i, where the
  hypotheses assumed since are the set s: all that it needs are among them, whatever else is*)
fun find_theorem numbers theorems simpset_key s i =
  Intlisttab.lookup_list theorems (i :: simpset_key)
  |> Prop_Numbers.find_theorem numbers s;

(*whether th brings no sort hypothesis that would stay in the proof: each is among the sorts of ct,
  which are those of the rule instance that asks, or follows from one of them, or has an instance*)
fun sorts_hold ctxt ct th =
  let val sorts = Thm.shyps_of (Thm.trivial ct) in
    Sorts.subtract sorts (Thm.shyps_of th)
    |> Sign.witness_sorts (Proof_Context.theory_of ctxt) (map (pair propT) sorts)
    |> #2 |> null
  end;

datatype answer =
    Proved of thm
  | Being_Proved of int list          (*the key of the one being proved that covers it*)
  | Failed of marks                   (*what the attempt that asked takes over*)
  | Not_Kept of int list * int list;  (*its key, the key of the simpset*)

(*prop: the condition ct in beta-eta normal form.  The groups are described once for each set of
  hypotheses and each set of variables that conditions under it mention*)
fun request ctxt records ct prop =
  let
    val {kept, being_proved, number, origin, hyps = (hyps, hyps_set), ...} =
      records: condition_records;
    val s = number_of_set hyps_set;   (*before the access to kept, which it needs itself*)
    val is_new = Variable.is_newly_fixed ctxt origin;   (*opening a binder fixes its variable*)
    val xs = bounds_since is_new prop;
    val eq_solvers = eq_list eq_solver;
  in
    Synchronized.change_result kept
      (fn kept_conditions as
          {numbers, solvers = known_solvers, groups, failures, failed_under, theorems} =>
        let
          val solvers_here = solvers ctxt;
          val (solvers_number, known_solvers') =
            (case AList.lookup (eq_pair eq_solvers eq_solvers) known_solvers solvers_here of
              SOME i => (i, known_solvers)
            | NONE =>
                let val i = length known_solvers
                in (i, (solvers_here, i) :: known_solvers) end);
          val simpset_key = [solvers_number, number];

          val opt_number = Prop_Numbers.lookup numbers prop;
          val opt_thm =
            Option.mapPartial (find_theorem numbers theorems simpset_key s) opt_number
            |> Option.mapPartial (Option.filter (sorts_hold ctxt ct));
        in
          (case opt_thm of
            SOME th => (Proved th, kept_conditions)
          | NONE =>
              let
                val (xs_number, numbers1) =
                  numbers |> fold_map (Prop_Numbers.number o Free) xs
                  |-> (fn is => Prop_Numbers.extend is 0);
                val groups_key = [xs_number, s, number];
                val (groups_number, numbers2) =
                  (case Intlisttab.lookup groups groups_key of
                    SOME g => (g, numbers1)
                  | NONE => number_groups is_new xs hyps numbers1);
                val (prop_number, numbers3) =
                  (case (xs, opt_number) of
                    ([], SOME i) => (i, numbers2)
                  | _ =>
                      Prop_Numbers.number
                        (rename_bounds (Frees.make (number_vars xs)) prop) numbers2);

                val kept_conditions' =
                  make_kept (numbers3, known_solvers',
                    Intlisttab.update (groups_key, groups_number) groups,
                    failures, failed_under, theorems);

                val key = groups_number :: prop_number :: simpset_key;
                val keys = map #1 being_proved;
                val answer =
                  (case find_covering numbers3 keys key of
                    SOME key' => Being_Proved key'
                  | NONE =>
                      (case find_failure kept_conditions' keys (simp_depth ctxt) key of
                        SOME marks => Failed marks
                      | NONE => Not_Kept (key, simpset_key)));
              in (answer, kept_conditions') end)
        end)
  end;


(* what is kept *)

fun keep_failure ({kept, ...}: condition_records) key failure =
  Synchronized.change kept (fn {numbers, solvers, groups, failures, failed_under, theorems} =>
    let
      val failures' = Intlisttab.update (key, failure) failures;
      val failed_under' =
        if hd key = 0 then failed_under   (*the empty set covers no other*)
        else failed_under |> Intlisttab.map_default (tl key, []) (take 64 o update (op =) (hd key));
    in make_kept (numbers, solvers, groups, failures', failed_under', theorems) end);

(*th is not kept if it rests on a hypothesis that is neither assumed since nor declared where the
  number was taken: nothing would discharge it where th answers.  One assumed since is recorded
  also if it is declared there: a call can begin while a premise is rewritten, which the context
  declares and which is not in force there*)
fun keep_theorem ({kept, origin, hyps = (hyps, _), ...}: condition_records) simpset_key prop th =
  let
    val undeclared = Thm.undeclared_hyps (Context.Proof origin) th;
    val assumed = inter (op aconv) hyps (Thm.hyps_of th);
  in
    if subset (op aconv) (undeclared, assumed) then
      Synchronized.change kept (fn {numbers, solvers, groups, failures, failed_under, theorems} =>
        let
          val ((i, needed), numbers') =
            numbers |> Prop_Numbers.number prop ||>> fold_map Prop_Numbers.number assumed;
          val theorems' =
            theorems |> Intlisttab.map_default (i :: simpset_key, [])
              (Prop_Numbers.add_theorem (th, needed));
        in make_kept (numbers', solvers, groups, failures, failed_under, theorems') end)
    else ()
  end;


(* condition *)

(*th as a theorem of exactly ct: the same proposition, or the same after beta-eta*)
fun conform ct th =
  let val t = Thm.term_of ct and p = Thm.prop_of th in
    if p aconv t then SOME th
    else if Envir.beta_eta_contract p aconv Envir.beta_eta_contract t then
      SOME (Thm.equal_elim (Thm.symmetric (Drule.beta_eta_conversion ct))
        (Thm.equal_elim (Drule.beta_eta_conversion (Thm.cprop_of th)) th))
    else NONE
  end;

fun check_proposition ctxt ct th =
  (case conform ct th of
    NONE =>
     (cond_tracing ctxt (fn () =>
        print_thm0 ctxt "Proved wrong theorem (bad subgoaler?)" th ^ "\n" ^
        print_term ctxt "Should have proved:" (Thm.term_of ct));
      NONE)
  | some => some);

fun attempt_condition ctxt records (key, simpset_key) ct prop prove =
  let
    val marks = Synchronized.var "simp_condition" {left = [], limit = false};
    val ctxt' =
      ctxt |> map_records (fn (kept, being_proved, number, origin, context, hyps) =>
        (kept, (key, marks) :: being_proved, number, origin, context, hyps));
    (*its own recurrences do not count*)
    fun left_out () =
      let val {left, limit} = Synchronized.value marks
      in {left = Ord_List.remove key_ord key left, limit = limit} end;
    val result =
      Option.mapPartial (check_proposition ctxt ct) (prove ctxt')
        handle exn => (leave_out ctxt (left_out ()); Exn.reraise exn);
    val _ =
      (case result of
        SOME th => keep_theorem records simpset_key prop th
      | NONE =>
          let val marks' = left_out () in
            leave_out ctxt marks';
            if out_of_room ctxt then () else keep_failure records key (marks', simp_depth ctxt)
          end);
  in result end;

(*an answer counts the nodes of the condition, as the attempt in its place would*)
fun condition ctxt ct prove =
  (case records_of ctxt of
    NONE => prove ctxt
  | SOME records =>
      let
        val prop = Envir.beta_eta_contract (Thm.term_of ct);
        fun answered msg =
         (count_term ctxt ct;
          cond_tracing ctxt (fn () => print_term ctxt msg (Thm.term_of ct)));
      in
        (case request ctxt records ct prop of
          Proved th => (answered "The condition was proved before:"; conform ct th)
        | Being_Proved key =>
           (leave_out ctxt {left = [key], limit = false};
            answered "The condition is being proved - not tried again:";
            NONE)
        | Failed marks =>
           (leave_out ctxt marks;
            answered "The condition has failed before - not tried again:";
            NONE)
        | Not_Kept keys => attempt_condition ctxt records keys ct prop prove)
      end);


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
  of_eq: cterm * cterm -> thm,   (*(t, u) gives  t \<equiv> u \<Longrightarrow> rel t u*)
  refl_at: cterm -> thm,         (*t gives  rel t t*)
  trans_at: cterm * cterm * cterm -> thm,
                                 (*(a, b, c) gives  rel a b \<Longrightarrow> rel b c \<Longrightarrow> rel a c*)
  dep: int list};                (*the locally assumed propositions refl and trans rest on*)

(*NONE: \<equiv>; SOME n: the instance of n.  A position carries one relation*)
type rel = member option;

fun rel_term (n: member) = Thm.term_of (#rel n);

(* marks *)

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

(*the marks of the arguments along the spine hold at \<equiv>*)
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

datatype result =
    Same of mark                (*the term is unchanged; its mark*)
  | Eq of thm * mark            (*t \<equiv> t'; the mark of t'*)
  | Steps of step * mark;       (*t S t', S the relation of the position; the mark of t'*)

val same_plain = shared (Same plain);    (*today's NONE*)

fun same m = if is_plain m then same_plain else Same m;

fun mark_of (Same m) = m
  | mark_of (Eq (_, m)) = m
  | mark_of (Steps (_, m)) = m;

fun is_same (Same _) = true
  | is_same _ = false;

fun rhs_of t (Same _) = t
  | rhs_of _ (Eq (th, _)) = Thm.rhs_of th
  | rhs_of _ (Steps (s, _)) = #rhs s;

fun with_mark (r as Same m0) m = if pointer_eq (m0, m) then r else same m
  | with_mark (r as Eq (th, m0)) m = if pointer_eq (m0, m) then r else Eq (th, m)
  | with_mark (r as Steps (s, m0)) m = if pointer_eq (m0, m) then r else Steps (s, m);

fun of_option NONE m = same m
  | of_option (SOME th) m = Eq (th, m);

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

(*an \<equiv> piece next to a step, or two neighbouring steps: joined by the member's of_eq and
  trans (the steps at one position are of its one relation)*)
fun join_steps (Eq (th, _)) (Steps (s, m)) = Steps (trans_step (eq_step (#member s) th) s, m)
  | join_steps (Steps (s, _)) (Eq (th, m)) = Steps (trans_step s (eq_step (#member s) th), m)
  | join_steps (Steps (s1, _)) (Steps (s2, m)) = Steps (trans_step s1 s2, m)
  | join_steps _ _ = raise Fail "join_steps";

(*at \<equiv> only the first three clauses are reachable: today's transitive1/2*)
fun compose (Same _) r = r
  | compose (r1 as Eq (th1, m1)) (Same m) = if pointer_eq (m1, m) then r1 else Eq (th1, m)
  | compose (Eq (th1, _)) (Eq (th2, m)) = Eq (Thm.transitive th1 th2, m)
  | compose (r1 as Steps (s, m1)) (Same m) = if pointer_eq (m1, m) then r1 else Steps (s, m)
  | compose r1 r2 = join_steps r1 r2;

fun eq_then th (Same m) = Eq (th, m)
  | eq_then th (Eq (th2, m)) = Eq (Thm.transitive th th2, m)
  | eq_then th r = join_steps (Eq (th, plain)) r;

fun eq_opt_then NONE r = r
  | eq_opt_then (SOME th) r = eq_then th r;

(*a result at L as one at ct, which is L up to beta-eta*)
fun from_term ct L r =
  if Thm.term_of L aconv Thm.term_of ct then r
  else
    compose (Eq (Thm.transitive (Drule.beta_eta_conversion ct)
      (Thm.symmetric (Drule.beta_eta_conversion L)), plain)) r;


(* what a choice gives *)

datatype target =
    To_Eq                                       (*the conclusion relation is \<equiv>*)
  | Into of member * (cterm * cterm -> thm) option
      (*the position's member; NONE: the conclusion is that member; SOME f: f (t, u) gives
        kappa t u \<Longrightarrow> N t u with every condition discharged*)

(*th: kappa L R, the conclusion of a rule instance, as the result at the position*)
fun target_result To_Eq _ th = Eq (th, plain)
  | target_result (Into (n, opt_f)) (cL, cR) th =
      Steps ({member = n, lhs = cL, rhs = cR,
        thm = (case opt_f of NONE => th | SOME f => implies_elim_fit (f (cL, cR)) th)}, plain);

(*a rule at the types of a match; cached by id and instT*)
type typed_rule =
 {instT: typ TVars.table,
  rthm: thm,                                    (*incremented above maxidx, at instT*)
  sides: cterm * cterm,                         (*the two sides of rthm's conclusion*)
  premises: premise list,                       (*the rule's, each with its #new as in rthm*)
  unread: (int * (indexname * typ)) list};      (*the arguments the rule does not read, each
                                                  with its left-side variable in rthm*)

(*the chosen rule at a node*)
type taken =
 {rule: ext_cong,
  typed: typed_rule,
  insts: cterm Vars.table,                      (*from Thm.match and the position match*)
  conds: thm list,                              (*proved, in the order of #conds*)
  prels: rel list,                              (*of its premises, in the order of #premises*)
  target: target};

type report =
 {eq_matched: bool,      (*a rule concluding \<equiv> had its left side match the node*)
  rel_out: bool,         (*every candidate concluding a relation was found in this choice not to
                           reach the position's relation, or not usable*)
  dep: int list};        (*the locally assumed propositions of the answers the choice read*)

val no_report: report = {eq_matched = false, rel_out = true, dep = []};

(* what a call of rewrite_cterm carries, and its cache *)

structure Intpairtab = Table(type key = int * int val ord = prod_ord int_ord int_ord);

(*answers: valid under exactly one set of assumed propositions (its number) at one depth*)
structure Answertab =
  Table(type key = (int * int) * term
    val ord = prod_ord (prod_ord int_ord int_ord) Term_Ord.fast_term_ord);

(*the records of one kind: theorems by key, valid where their locally
  assumed propositions are assumed, the newest first; answers by set, depth and key*)
type 'a store = {theorems: ('a * int list) list Termtab.table, answers: 'a Answertab.table};

val empty_store = {theorems = Termtab.empty, answers = Answertab.empty};

(*the sets of assumed propositions of a call.  Those assumed where the call began hold
  throughout it: they are the root, the empty set 0.  Each proposition assumed inside the call,
  and each set of them, has its number in #numbers*)
type sets =
 {root: unit Termtab.table lazy Unsynchronized.ref,
  numbers: Prop_Numbers.T Unsynchronized.ref,
  steps: int Intlisttab.table Unsynchronized.ref,       (*key: a set, then new propositions*)
  subsets: bool Intpairtab.table Unsynchronized.ref,    (*memo: s1 is a subset of s2*)
  last: (thm list * int) option Unsynchronized.ref};    (*memo: a premise list described*)

(*the kept choices: key the set, the depth, a hash and the node without what no rule
  reads; the read arguments, the number of candidates, the choice*)
structure Kept_Tab =
  Table(type key = (int * int) * (int * term)
    val ord = prod_ord (prod_ord int_ord int_ord) (prod_ord int_ord Term_Ord.fast_term_ord));

type kept = {args: term list, candidates: int, choice: taken option * report};

(*how a relation A entails a relation B at a place*)
datatype entailment =
    Entailed of cterm * cterm -> thm   (*(t, u) gives  A t u \<Longrightarrow> B t u, no condition left*)
  | Unproved                           (*the engine has paths; the conditions of none are proved*)
  | No_Path;                           (*the engine has none; nothing but \<equiv> entails \<equiv>;
                                         \<equiv> entails only a relation with a member*)

(*what the engine answers from its rules alone, whatever is assumed: no path (key: the two
  relations), and the relations that entail one by one rule.  For the rules that rules_of has: a
  mksimps handler can declare one within the call*)
type engine_answers =
 {rules_of: Proof.context option,
  no_paths: unit Termtab.table,
  premise_relations: cterm list Termtab.table};

fun no_engine_answers rules_of : engine_answers =
  {rules_of = rules_of, no_paths = Termtab.empty, premise_relations = Termtab.empty};

(*one per call, never in a context: a theorem or cterm kept here can carry sorts of any term or
  rule of the call, beyond those it contains.  Its failures need no marks as those of the records
  have (simp_conditions_once): the conditions being proved are the same for the whole call, and
  the marks of the innermost only grow until its attempt ends*)
type cache =
 {conditions: thm option store Unsynchronized.ref,     (*key: the condition, beta-eta contracted*)
  normal_forms: thm option store Unsynchronized.ref,   (*key: the relation; answers only*)
  members: member option store Unsynchronized.ref,     (*key: the relation term*)
  entails: (entailment * int list) store Unsynchronized.ref,   (*key: the two relations*)
  same: (bool * int list) store Unsynchronized.ref,      (*same_relation; key: the relations*)
  engine: engine_answers Unsynchronized.ref,
  rthms: (thm * (cterm * cterm) * (cterm * cterm list) * bool) Inttab.table Unsynchronized.ref,
    (*rthm_of; by id*)
  typed_rules: typed_rule list Inttab.table Unsynchronized.ref,   (*by id*)
  specific: bool Intpairtab.table Unsynchronized.ref,    (*by the ids of two rules*)
  kept: kept Kept_Tab.table Unsynchronized.ref,
  sets: sets};

fun new_cache () : cache =
  {conditions = Unsynchronized.ref empty_store, normal_forms = Unsynchronized.ref empty_store,
   members = Unsynchronized.ref empty_store, entails = Unsynchronized.ref empty_store,
   same = Unsynchronized.ref empty_store,
   engine = Unsynchronized.ref (no_engine_answers NONE), rthms = Unsynchronized.ref Inttab.empty,
   typed_rules = Unsynchronized.ref Inttab.empty,
   specific = Unsynchronized.ref Intpairtab.empty, kept = Unsynchronized.ref Kept_Tab.empty,
   sets =
    {root = Unsynchronized.ref (Lazy.value Termtab.empty),
     numbers = Unsynchronized.ref Prop_Numbers.empty,
     steps = Unsynchronized.ref Intlisttab.empty,
     subsets = Unsynchronized.ref Intpairtab.empty, last = Unsynchronized.ref NONE}};

(*the cache as it is now, and a function that puts it back (the debug comparison of choose)*)
fun snapshot (cache: cache) =
  let
    val {conditions, normal_forms, members, entails, same, engine, rthms,
      typed_rules, specific, kept, sets = {root, numbers, steps, subsets, last}} = cache;
    fun keep r = let val x = ! r in fn () => r := x end;
    val restores =
      [keep conditions, keep normal_forms, keep members, keep entails, keep same,
       keep engine, keep rthms, keep typed_rules, keep specific,
       keep kept, keep root, keep numbers, keep steps, keep subsets, keep last];
  in fn () => List.app (fn restore => restore ()) restores end;

(*what a call has when its simpset has extended rules; eq_conv and root_step take the counters
  of the context they are given*)
type ext_run =
 {id: serial,                                   (*the call, as the slot of contexts names it*)
  compare: bool,                                (*extended_cong_compare_choices*)
  cache: cache,
  eq_conv: Proof.context -> conv,               (*this call's own traversal at \<equiv>*)
  root_step: Proof.context -> term -> cterm -> thm option};
    (*closure_step of this run: a condition (its key, itself) by one rewrite at its root*)

type run =
 {mode: bool * bool * bool,                     (*rewrite_cterm's mode*)
  prover: Proof.context -> thm -> thm option,   (*rewrite_cterm's prover*)
  maxidx: int,                                  (*of the term being simplified*)
  ext: ext_run option,                          (*exactly when the simpset has extended rules*)
  stats: Simp_Stats.T option,                   (*the counters; NONE: not counting*)
  stamp_ref: stamp Unsynchronized.ref option,   (*the Procedure_Stamp of the call*)
  observe: cterm list * cterm -> Proof.context -> unit};
    (*told each step of mut_impc that rewrites the conclusion after the premises: the premises,
      the last first, the conclusion, the context; nothing in a call of rewrite_cterm*)

fun tick (run: run) counter = Simp_Stats.tick (#stats run) counter;

fun ext_of (run: run) =
  (case #ext run of
    SOME ext => ext
  | NONE => raise Fail "extended_cong: the simpset of this call has no extended rules");

(*run with the prover given and the counters of ctxt*)
fun run_with (run: run) prover ctxt : run =
  {mode = #mode run, prover = prover, maxidx = #maxidx run, ext = #ext run,
    stats = Simp_Stats.get ctxt, stamp_ref = #stamp_ref run, observe = #observe run};

fun cache_of run = #cache (ext_of run);

(*a test whether the call's cache still holds the answers and choices that it holds now (the
  loop detection); what its other tables hold does not depend on when it is asked*)
fun cache_unchanged (run: run) =
  (case #ext run of
    NONE => K true
  | SOME {cache = {conditions, normal_forms, members, entails, same, kept, ...}, ...} =>
      let
        fun test r = let val x = ! r in fn () => pointer_eq (x, ! r) end;
        val tests =
          [test conditions, test normal_forms, test members, test entails, test same, test kept];
      in fn () => forall (fn f => f ()) tests end);

(*ctxt in which a term left by the loop detection gives no warning*)
fun without_loop_warning ctxt =
  (case Loop_Steps.get ctxt of
    SOME {warned, simpset, names, stamp, steps, index, current, ...} =>
      Loop_Steps.put
        (SOME {visible = false, warned = warned, simpset = simpset, names = names, stamp = stamp,
          steps = steps, index = index, current = current}) ctxt
  | NONE => ctxt);

(*f with counters of its own, its steps and visits counted alone within the room that the bounds of
  ctxt leave; NONE when either room runs out or LOOP is raised; the cache put back after it; no
  loop warning from it (the debug comparisons)*)
fun apart (run: run) ctxt f =
  let
    val restore = snapshot (cache_of run);
    fun counted ctxt0 =
      #1 (Simp_Stats.counting (fn ctxt' => f (run_with run (#prover run) ctxt') ctxt') ctxt0);
    (*without a bound in ctxt, a large one; the loop detection can use up either*)
    fun within room = Int.max (the_default 1000000000 (room ctxt), 0);
    val x =
      (Simp_Steps.limited_alone (within Simp_Steps.room)
        (Simp_Visits.limited_alone (within Simp_Visits.room) counted) (without_loop_warning ctxt)
        |> Option.join)
        handle LOOP => NONE
          | exn => (restore (); Exn.reraise exn);
  in restore (); x end;

(*the slot of a context in a call: the call, the premise list it describes (compared by
  pointer), the number of its set of assumed propositions in the call, and the table of the
  propositions that the premises assume, valid in any call*)
structure Assumed_Set = Proof_Data
(
  type T = {run: serial, prems: thm list, set: int, assumed: unit Termtab.table lazy} option;
  fun init _ = NONE;
);


(* reading a plain mark *)

fun weak_node ctxt u =
  let val Simpset (_, {congs = (_, weak), procs = (_, congprocs), ...}) = simpset_of ctxt in
    (case cong_name (head_of u) of SOME a => member (op =) weak a | NONE => false) orelse
    (not (Net.is_empty congprocs) andalso
      exists (is_weak_congproc o procedure_kind) (Net.match_term congprocs u))
  end;

(*a rule of the head concluding \<equiv> matches u: a simplification may have chosen it here*)
fun eq_node ctxt u =
  let val Simpset (_, {ext_congs = (tab, heads), ...}) = simpset_of ctxt in
    not (null heads) andalso
    (case cong_name (head_of u) of
      SOME a =>
        (case Congtab.lookup tab a of
          SOME ({rules, to_eq, ...}: ext_entry) =>
            to_eq andalso
            (*under a binder of a rule's left side u has loose bound variables, which a
              match cannot take: then any retrieved rule counts*)
            (case filter concludes_eq (Item_Net.retrieve_matching rules (Envir.eta_contract u)) of
              [] => false
            | eq_rules =>
                Term.is_open u orelse
                exists (fn rule: ext_cong =>
                  Pattern.matches (Proof_Context.theory_of ctxt) (#lhs rule, u)) eq_rules)
        | NONE => false)
    | NONE => false)
  end;

(*the same for every part of u*)
fun plain_parts ctxt u =
  if weak_node ctxt u orelse eq_node ctxt u then fresh else plain;

(*a head of the list below the root of a rule's left side*)
fun eq_head_below_root [] _ = false
  | eq_head_below_root heads lhs =
      exists (exists_subterm
        (fn Const (a, _) => member (op =) heads (true, a)
          | Free (a, _) => member (op =) heads (false, a)
          | _ => false)) (snd (strip_comb lhs));


(* hypotheses: entering, and the validity of a recorded mark *)

(*what records no set of assumed propositions is forgotten*)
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

(*the numbers of sets and propositions*)

fun set_members (sets: sets) = Prop_Numbers.members (! (#numbers sets));

fun change_numbers (sets: sets) f =
  let val (x, numbers) = f (! (#numbers sets)) in #numbers sets := numbers; x end;

(*the set s with the propositions ps, by number*)
fun extend_set sets ps s = change_numbers sets (Prop_Numbers.extend ps s);

(*the numbers of the propositions that premises assume, except those of the root*)
fun local_numbers (sets: sets) props =
  let val root = Lazy.force (! (#root sets)) in
    props |> filter_out (Termtab.defined root) |> map (change_numbers sets o Prop_Numbers.number)
    |> sort_distinct int_ord
  end;

(*a context the slot does not describe, described from scratch (sound, only slower)*)
fun describe (sets: sets) prems =
  let
    fun compute () =
      let
        val ps = local_numbers sets (assumed_props_of prems);
        val s = extend_set sets ps 0;
      in #last sets := SOME (prems, s); s end;
  in
    (case ! (#last sets) of
      SOME (prems', s) => if pointer_eq (prems', prems) then s else compute ()
    | NONE => compute ())
  end;

(*the slot of ctxt, if it describes the premises of ctxt*)
fun slot_of ctxt =
  (case Assumed_Set.get ctxt of
    slot as SOME {prems, ...} => if pointer_eq (prems, prems_of ctxt) then slot else NONE
  | NONE => NONE);

(*the table of the propositions that the premises of ctxt assume*)
fun assumed_of ctxt =
  (case slot_of ctxt of
    SOME {assumed, ...} => assumed
  | NONE => Lazy.lazy (fn () => Termtab.make_set (assumed_props_of (prems_of ctxt))));

(*the context ctxt at the beginning of the call: its propositions are the root*)
fun install_root (cache: cache) id ctxt =
  let
    val {root, ...} = #sets cache;
    val assumed = assumed_of ctxt;
  in
    root := assumed;
    Assumed_Set.put (SOME {run = id, prems = prems_of ctxt, set = 0, assumed = assumed}) ctxt
  end;

(*the number of the set of propositions assumed here*)
fun set_here (run: run) ctxt =
  (case slot_of ctxt of
    SOME {run = id, set, ...} =>
      if id = #id (ext_of run) then set else describe (#sets (cache_of run)) (prems_of ctxt)
  | NONE => describe (#sets (cache_of run)) (prems_of ctxt));

(*ctxt, made from ctxt0 by adding the premises asms, which assume their propositions: its slot
  describes its set, the set of ctxt0 with these propositions, made from the parent's members
  without copying them, and its table, that of ctxt0 with these propositions*)
fun assume_set (run: run) ctxt0 asms ctxt =
  let
    val sets = #sets (cache_of run);
    val parent = set_here run ctxt0;
    val props = map Thm.prop_of asms;
    val news = local_numbers sets props;
    val set =
      if null news then parent
      else
        let val key = parent :: news in
          (case Intlisttab.lookup (! (#steps sets)) key of
            SOME s => s
          | NONE =>
              let val s = extend_set sets news parent
              in #steps sets := Intlisttab.update (key, s) (! (#steps sets)); s end)
        end;
    val assumed = Lazy.map (fold Termtab.insert_set props) (assumed_of ctxt0);
  in
    Assumed_Set.put
      (SOME {run = #id (ext_of run), prems = prems_of ctxt, set = set, assumed = assumed}) ctxt
  end;

(*the set s1 is a subset of s2*)
fun subset_of (run: run) s1 s2 =
  s1 = s2 orelse s1 = 0 orelse
    let val sets = #sets (cache_of run) in
      (case Intpairtab.lookup (! (#subsets sets)) (s1, s2) of
        SOME b => b
      | NONE =>
          let val b = Prop_Numbers.subset (! (#numbers sets)) (s1, s2)
          in #subsets sets := Intpairtab.update ((s1, s2), b) (! (#subsets sets)); b end)
    end;

(*the propositions here, by number*)
fun assumed_numbers (run: run) ctxt =
  Inttab.keys (set_members (#sets (cache_of run)) (set_here run ctxt));

fun dep_assumed run ctxt dep =
  null dep orelse
    Prop_Numbers.all_members (! (#numbers (#sets (cache_of run)))) (set_here run ctxt) dep;

(*the node's own dep and its parts' deps, as far as assumed at the node*)
fun assumed_part run ctxt own_dep form =
  (case own_dep @ form_deps form of
    [] => []
  | deps =>
      let val members = set_members (#sets (cache_of run)) (set_here run ctxt)
      in sort_distinct int_ord (filter (Inttab.defined members) deps) end);

(*the hypotheses that are among the propositions assumed here inside the call, by number*)
fun locally_assumed run ctxt hyps =
  if null hyps then []
  else
    let
      val sets = #sets (cache_of run);
      val members = set_members sets (set_here run ctxt);
      val numbers = ! (#numbers sets);
    in
      distinct (op =) (hyps |> map_filter (fn h =>
        Prop_Numbers.lookup numbers h
        |> Option.mapPartial (Option.filter (Inttab.defined members))))
    end;


(*a recorded mark holds where no more is assumed than where it was made*)
fun holds_here run ctxt ({made, ...}: node) = subset_of run (set_here run ctxt) made;

(*the parts of a recorded mark as they are known in ctxt: where the mark does not hold, as
  under_hyps leaves them.  Whatever reads the parts of a recorded mark reads them here*)
fun parts_here run ctxt (node as {form, ...}: node) =
  if holds_here run ctxt node then form
  else
    (case under_hyps (Mark (skel0, Open form)) of
      Mark (_, Open form') => form'
    | _ => app_fresh);

(*a recorded mark as it is known in ctxt: where it does not hold, no claim at the root and the
  parts as under_hyps leaves them*)
fun mark_here run ctxt (m as Mark (_, Done (node as {form, ...}))) =
      if holds_here run ctxt node then m else under_hyps (Mark (skel0, Open form))
  | mark_here _ _ m = m;


(* the knowledge of the parts of a node u, given its knowledge *)

fun form_fun _ _ (App (f, _)) = f
  | form_fun ctxt u Parts_plain = plain_parts ctxt u
  | form_fun _ _ (Body _) = fresh;

fun form_arg _ _ (App (_, a)) = a
  | form_arg ctxt u Parts_plain = plain_parts ctxt u
  | form_arg _ _ (Body _) = fresh;

fun form_body _ _ (Body m) = m
  | form_body ctxt u Parts_plain = plain_parts ctxt u
  | form_body _ _ (App _) = fresh;

(*a Var of today's skeleton is a plain mark, whose parts plain_parts gives; a Var of an Env is
  read in its table*)
fun know_part part skel_part run ctxt u skel ext =
  (case ext of
    Today =>
      if is_Var skel then part ctxt u Parts_plain else Mark (skel_part skel, ext)
  | Env tab =>
      if is_Var skel then
        (case Vars.lookup tab (dest_Var skel) of
          SOME (Mark (s, e)) => know_part part skel_part run ctxt u s e
        | NONE => part ctxt u Parts_plain)
      else Mark (skel_part skel, ext)
  | Open form => part ctxt u form
  | Done node => part ctxt u (parts_here run ctxt node)
  | Kept _ => fresh);

val know_fun = know_part form_fun skel_fun;
val know_arg = know_part form_arg skel_arg;
val know_body = know_part form_body skel_body;

(*the beta-redex that a variable applied to a bound variable leaves keeps the mark of the
  body; applied to any other term, the body with that term put in is a term not seen before*)
fun know_beta run ctxt (Var v $ Bound _) (Env tab) =
      (case Vars.lookup tab v of
        SOME (Mark (_, Open (Body m))) => m
      | SOME (Mark (_, Done node)) => (case parts_here run ctxt node of Body m => m | _ => fresh)
      | _ => fresh)
  | know_beta _ _ _ _ = fresh;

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


(* records *)

fun answer_key run ctxt key = ((set_here run ctxt, simp_depth ctxt), key);

(*the record valid here: the answer of this set and depth, else a theorem whose locally
  assumed propositions are assumed here*)
fun lookup_record run ctxt ({theorems, answers}: 'a store) key =
  (case Answertab.lookup answers (answer_key run ctxt key) of
    SOME x => SOME x
  | NONE =>
      (case Termtab.lookup theorems key of
        NONE => NONE
      | SOME records =>
          Prop_Numbers.find_theorem (! (#numbers (#sets (cache_of run)))) (set_here run ctxt)
            records));

(*a theorem, valid where dep is assumed*)
fun add_theorem key (x, dep) ({theorems, answers}: 'a store) : 'a store =
  {theorems = Termtab.map_default (key, []) (Prop_Numbers.add_theorem (x, dep)) theorems,
   answers = answers};

(*an answer of the set and depth here*)
fun add_answer run ctxt key x ({theorems, answers}: 'a store) : 'a store =
  {theorems = theorems, answers = Answertab.update (answer_key run ctxt key, x) answers};

(*R \<equiv> R', or NONE when R is in normal form: Cong_Entailment.normal_form with this call's
  traversal at \<equiv>, kept for the set of assumed propositions here and this depth*)
fun normal_form (run: run) ctxt cR =
  let val R = Thm.term_of cR and normal_forms = #normal_forms (cache_of run) in
    (case lookup_record run ctxt (! normal_forms) R of
      SOME eq => eq
    | NONE =>
        let
          (*events of Simp_Visits: it can lead to further normal forms without rewrite_cterm*)
          val _ = count_nodes ctxt (fn () => size_of_term R);
          val _ = tick run Simp_Stats.Normal_Forms;
          val eq = Cong_Entailment.normal_form ctxt (#eq_conv (ext_of run)) cR;
          val _ = normal_forms := add_answer run ctxt R eq (! normal_forms);
        in eq end)
  end;

fun normal_relation cR NONE = cR
  | normal_relation _ (SOME eq) = Thm.rhs_of eq;

(*A \<Longrightarrow> B from A \<equiv> A', B \<equiv> B' and p: A' \<Longrightarrow> B' (up to beta-eta); nothing is assumed, so A
  and B may hold schematic variables, which Thm.assume refuses*)
fun convert_implication eA eB p =
  Thm.equal_elim (Drule.imp_cong_rule (Thm.symmetric eA) (Thm.symmetric eB))
    (fit (Drule.mk_implies (Thm.rhs_of eA, Thm.rhs_of eB)) p);

(*two new free variables of the type the relations relate*)
fun related_frees ctxt cRs =
  let
    val cT = Thm.dest_ctyp0 (Thm.ctyp_of_cterm (hd cRs));
    val names = fold (Term.declare_free_names o Thm.term_of) cRs (Variable.names_of ctxt);
    val [x, y] = Name.invent names "x" 2;
  in (Thm.free (x, cT), Thm.free (y, cT)) end;

(*(f, dep) with f (t, u):  kappa t u \<Longrightarrow> N t u,  from the normal-form equation of
  kappa, a way from kappa' x y to N' x y, and the normal-form equation eqN of N (made once
  about two variables, instantiated at each use); dep: the locally assumed
  propositions used.  NONE: the way fails*)
fun into_fn run ctxt kappa eqK (N, eqN) reach =
  let
    val (cx, cy) = related_frees ctxt [kappa, N];
    val eK =
      (case eqK of
        SOME eq => Cong_Entailment.apply_eq eq (cx, cy)
      | NONE => Thm.reflexive (Cong_Entailment.statement_of kappa (cx, cy)));
  in
    reach (cx, cy) (Thm.rhs_of eK) |> Option.map (fn p =>
      let
        val eN =
          (case eqN of
            SOME eq => Cong_Entailment.apply_eq eq (cx, cy)
          | NONE => Thm.reflexive (Thm.dest_arg (Thm.cprop_of p)));
        val th = convert_implication eK eN p;
        val idx = Thm.maxidx_of th + 1;
        val (x, T) = dest_Free (Thm.term_of cx) and (y, _) = dest_Free (Thm.term_of cy);
        val th' = Thm.generalize (Names.empty, Names.make2_set x y) idx th;
      in
        (fn (ct, cu) =>
          Thm.instantiate (TVars.empty, Vars.make2 (((x, idx), T), ct) (((y, idx), T), cu)) th',
         locally_assumed run ctxt (Thm.hyps_of th))
      end)
  end;

(*the way of into_fn where kappa' and N' are the same relation*)
fun reach_same _ ck = SOME (Thm.trivial ck);

(*the key of a question about two relations*)
fun pair_key name A B =
  Term.list_comb (Const (name, dummyT), [Thm.term_of A, Thm.term_of B]);

(*the locally assumed propositions of normal-form equations*)
fun eqs_dep run ctxt eqs = locally_assumed run ctxt (maps Thm.hyps_of (map_filter I eqs));

(*a question about two relations in two stages: the first proves nothing; Pending holds
  the second, which proves the conditions of the engine's path*)
datatype 'a staged = Answered of 'a | Pending of unit -> 'a;

fun force (Answered x) = x
  | force (Pending f) = f ();

fun map_staged f (Answered x) = Answered (f x)
  | map_staged f (Pending g) = Pending (f o g);

(*two ways to one answer about two relations: the second is begun only where the first does not
  entail; a failure rests on what both answers rest on, and is No_Path only where both are*)
fun or_else way1 way2 =
  let
    fun both _ (y as (Entailed _, _)) = y
      | both (No_Path, d) (No_Path, d') = (No_Path, union (op =) d d')
      | both (_, d) (_, d') = (Unproved, union (op =) d d');
    fun next (x as (Entailed _, _)) = Answered x
      | next x = map_staged (both x) (way2 ());
  in (case way1 of Answered x => next x | Pending f => Pending (force o next o f)) end;

(*a condition  \<And>x y. A x y \<Longrightarrow> B x y  or  \<And>x y. A y x \<Longrightarrow> B y x,  A and B registered
  relations or \<equiv> not mentioning x, y: its premise, x and y, the two in the order in which
  A and B relate them, A and B*)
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
                    SOME (R, ab) => if Term.exists_subterm related R then NONE else SOME ab
                  | NONE => NONE);
                fun certified (a, b) =
                  if a aconv x andalso b aconv y then SOME (cx, cy)
                  else if a aconv y andalso b aconv x then SOME (cy, cx)
                  else NONE;
              in
                (case (read prem, read concl) of
                  (SOME ab, SOME ab') =>
                    if eq_pair (op aconv) (op aconv) (ab, ab') then
                      certified ab |> Option.map (fn cab =>
                        let
                          val (cprem, cconcl) = Thm.dest_implies body;
                          val relation = Cong_Entailment.relation_of cab;
                        in (cprem, (cx, cy), cab, relation cprem, relation cconcl) end)
                    else NONE
                | _ => NONE)
              end
          | _ => NONE)
        end
  | _ => NONE);

(*the kept answers of the engine that hold in ctxt*)
fun engine_answers (run: run) ctxt =
  let val answers = ! (#engine (cache_of run)) in
    (case #rules_of answers of
      SOME ctxt' =>
        if Cong_Entailment.same_rules (ctxt', ctxt) then answers
        else no_engine_answers (SOME ctxt)
    | NONE => no_engine_answers (SOME ctxt))
  end;

(*The engine's paths from A into B, taken as they are.  Only that there is none is kept here; a
  path whose conditions fail is kept per set of assumed propositions, by entailment_staged*)
fun engine_paths (run: run) ctxt A B =
  let
    val key = pair_key "extended_cong no path" A B;
    val {rules_of, no_paths, premise_relations} = engine_answers run ctxt;
  in
    if Termtab.defined no_paths key then NONE
    else
     (tick run Simp_Stats.Engine_Questions;
      (case Cong_Entailment.entailed ctxt A B of
        Cong_Entailment.Entails e => SOME e
      | Cong_Entailment.No_Rule =>
         (#engine (cache_of run) :=
            {rules_of = rules_of, no_paths = Termtab.update (key, ()) no_paths,
              premise_relations = premise_relations};
          NONE)))
  end;

(*the relations that entail N by one rule, from the engine*)
fun premise_relations (run: run) ctxt N =
  let val {rules_of, no_paths, premise_relations = known} = engine_answers run ctxt in
    (case Termtab.lookup known (Thm.term_of N) of
      SOME Rs => Rs
    | NONE =>
        let
          val Rs = Cong_Entailment.premise_relations ctxt N;
          (*events of Simp_Visits: they can be larger than N, at each level*)
          val _ = count_nodes ctxt (fn () => fold (Integer.add o size_of_term o Thm.term_of) Rs 0);
          val _ =
            #engine (cache_of run) :=
              {rules_of = rules_of, no_paths = no_paths,
                premise_relations = Termtab.update (Thm.term_of N, Rs) known};
        in Rs end)
  end;

(*the first n premises of th, each proved by prove*)
fun discharge_by prove n th =
  if n = 0 then SOME th
  else
    (case prove (Thm.cprem_of th 1) of
      SOME c => discharge_by prove (n - 1) (Thm.implies_elim th c)
    | NONE => NONE);

(*the first n premises of th, each proved as a condition*)
fun discharge run ctxt n th = discharge_by (prove_condition run ctxt) n th

(*the only constructor of a member; NONE when a condition fails, the relation is no instance
  of a registered pattern, or no transitivity rule fits it*)
and member_of (run: run) ctxt cR =
  let
    val R = Thm.term_of cR;
    val members = #members (cache_of run);
  in
    (case lookup_record run ctxt (! members) R of
      SOME m => m
    | NONE =>
        let
          val maxidx = Int.max (#maxidx run, Thm.maxidx_of_cterm cR);
          fun build () =
            (case (Cong_Entailment.reflexivity ctxt maxidx cR, transitivity ctxt maxidx cR) of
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
                          SOME {rel = cR,
                            of_eq = Cong_Entailment.entailment_of_reflexivity cR refl,
                            refl_at = fn ct =>
                              Thm.instantiate (TVars.empty, Vars.make1 (a, ct)) refl,
                            trans_at = fn (ca, cb, cc) =>
                              Thm.instantiate (TVars.empty, Vars.make3 (x, ca) (y, cb) (z, cc))
                                trans,
                            dep = locally_assumed run ctxt (Thm.hyps_of refl @ Thm.hyps_of trans)}
                        end))
            | _ => NONE);
          (*events of Simp_Visits: under nested extended rules R can grow at each level*)
          val _ = count_nodes ctxt (fn () => size_of_term R);
          val _ = tick run Simp_Stats.Refl_Trans_Proofs;
          val result: member option =
            Simp_Stats.timed (#stats run) Simp_Stats.Refl_Trans_Time build;
          val _ =
            members :=
              (case result of
                SOME m => add_theorem R (result, #dep m)
              | NONE => (tick run Simp_Stats.Refl_Trans_Failures; add_answer run ctxt R NONE))
              (! members);
        in result end)
  end

(*an engine path with its conditions proved (first, then each of the ties), at (cx, cy)*)
and proved_path run ctxt {first, ties} (cx, cy) =
  let
    fun path ({conditions, thm, ...}: Cong_Entailment.entailment) =
      discharge run ctxt (length conditions) (thm (cx, cy));
  in (case path first of SOME x => SOME x | NONE => get_first path (ties ())) end

(*how A entails B here, with the locally assumed propositions that the answer rests on.  From
  \<equiv>: by the member of B, in the second stage.  Else by one of two ways: a path of the engine
  from A to B as they are written, and equal normal forms or a path between these.  The way as
  written comes first, unless its path has conditions to prove and the normal forms can be
  equal, which needs no proof.  A path with conditions is proved in the second stage, where the
  other way can follow.  Kept: a theorem when entailed, else an answer; nothing when pending*)
and entailment_staged (run: run) ctxt A B : (entailment * int list) staged =
  if is_eq_relation (Thm.term_of A) then
    Pending (fn () =>
      (case member_of run ctxt B of
        SOME (m: member) => (Entailed (#of_eq m), #dep m)
      | NONE => (No_Path, [])))
  else if is_eq_relation (Thm.term_of B) then Answered (No_Path, [])
  else
    let
      val entails = #entails (cache_of run);
      val key = pair_key "extended_cong entails" A B;
      fun record (answer as (e, dep)) =
       (entails :=
          (case e of
            Entailed _ => add_theorem key (answer, dep)
          | _ => add_answer run ctxt key answer) (! entails);
        answer);
      fun into (eqA, eqB) way =
        let val dep = eqs_dep run ctxt [eqA, eqB] in
          (case into_fn run ctxt A eqA (B, eqB) way of
            SOME (f, d) => (Entailed f, distinct (op =) (dep @ d))
          | NONE => (Unproved, dep))
        end;
      fun by_paths (eqA, eqB) NONE = Answered (No_Path, eqs_dep run ctxt [eqA, eqB])
        | by_paths eqs
            (SOME (paths as {first = {conditions, ...}: Cong_Entailment.entailment, ...})) =
            let fun prove () = into eqs (fn xy => fn _ => proved_path run ctxt paths xy)
            in if null conditions then Answered (prove ()) else Pending prove end;
      fun in_normal_form () =
        let
          val eqs as (eqA, eqB) = (normal_form run ctxt A, normal_form run ctxt B);
          val A' = normal_relation A eqA and B' = normal_relation B eqB;
        in
          if A' aconvc B' then Answered (into eqs reach_same)
          else
            by_paths eqs
              (if is_none eqA andalso is_none eqB then NONE else engine_paths run ctxt A' B')
        end;
    in
      (case lookup_record run ctxt (! entails) key of
        SOME answer => Answered answer
      | NONE =>
          map_staged record
            (if not (Cong_Entailment.may_entail ctxt (Thm.term_of A) (Thm.term_of B))
             then Answered (No_Path, [])
             else
              let
                val written = by_paths (NONE, NONE) (engine_paths run ctxt A B);
                val normal_forms_first =
                  (case written of
                    Pending _ => Cong_Entailment.same_shape (Thm.term_of A) (Thm.term_of B)
                  | Answered _ => false);
              in
                if normal_forms_first then or_else (in_normal_form ()) (K written)
                else or_else written in_normal_form
              end))
    end

(*conditions of extended cong rules, reflexivity and transitivity instances, engine paths and
  the closure step, and the premises that a slot item leaves: the depth limit, the cache, an
  entailment between two relations, the slot, the closure step, the prover; the theorem counts
  only if it states the condition asked*)
and prove_condition (run: run) ctxt ct =
  if exceeds_simp_depth_limit ctxt then NONE
  else
    let
      val key = Envir.beta_eta_contract (Thm.term_of ct);
      val conditions = #conditions (cache_of run);
      fun answers (SOME th) = sorts_hold ctxt ct th
        | answers NONE = true;
    in
      (case Option.mapPartial (Option.filter answers) (lookup_record run ctxt (! conditions) key) of
        SOME answer =>
          (*the answer states the first request, equal to ct up to beta-eta*)
          (tick run Simp_Stats.Condition_Cache_Hits; Option.mapPartial (conform ct) answer)
      | NONE =>
          let
            (*events of Simp_Visits: it can lead to further conditions without rewrite_cterm*)
            val _ = count_term ctxt ct;
            val _ = tick run Simp_Stats.Condition_Proofs;
            fun by_prover () =
              (*a condition with premises is protected, as Goal.init does it: in Thm.trivial
                its premises would be subgoals beside it*)
              if Logic.no_prems key then #prover run ctxt (Thm.trivial ct)
              else
                let
                  val goal = Thm.instantiate (TVars.empty, Vars.make1 ((("A", 0), propT), ct));
                in
                  Option.map (Thm.implies_elim (goal Drule.protectD))
                    (#prover run ctxt (goal Drule.protectI))
                end;
            (*no item accepts it: first the closure step*)
            fun slot_or_prover () =
              (case find_first (fn (_, {accepts, ...}: condition_solver) => accepts ctxt key)
                  (condition_solvers_of ctxt) of
                SOME (_, {solve = SOME solve, ...}) =>
                  Option.mapPartial (fn th => discharge run ctxt (Thm.nprems_of th) th)
                    (solve ctxt ct)
              | SOME (_, {solve = NONE, ...}) => by_prover ()
              | NONE =>
                  (case #root_step (ext_of run) ctxt key ct of
                    SOME th => SOME th
                  | NONE => by_prover ()));
            (*an entailment between two relations is asked at depth + 1: the route starts no
              simplification.  After paths whose conditions are not proved the prover is not
              tried: its simplification asks for the same paths again*)
            fun by_entailment (cprem, (cx, cy), related, A, B) =
              let val close = Thm.forall_intr cx o Thm.forall_intr cy in
                if A aconvc B then SOME (close (Thm.trivial cprem))
                else
                  (case force (entailment_staged run (inc_simp_depth ctxt) A B) of
                    (Entailed f, _) => SOME (close (f related))
                  | (Unproved, _) => NONE
                  | (No_Path, _) => slot_or_prover ())
              end;
            fun prove () =
              (case entailment_condition ctxt ct of
                SOME e => by_entailment e
              | NONE => slot_or_prover ())
              |> Option.mapPartial (check_proposition ctxt ct);
            val result = Simp_Stats.timed (#stats run) Simp_Stats.Condition_Time prove;
            val _ =
              conditions :=
                (case result of
                  SOME th => add_theorem key (result, locally_assumed run ctxt (Thm.hyps_of th))
                | NONE =>
                    (tick run Simp_Stats.Condition_Failures; add_answer run ctxt key NONE))
                (! conditions);
          in result end)
    end;


(* relations compared at a place *)

fun incr_var inc ((x, i), T) = ((x, i + inc), Logic.incr_tvar inc T);

(*an instantiation from matching a rule's relation against a position's: it may set the rule's
  own variables, which lie above maxidx; the term's variables are constants to every match.
  The match sets a variable of the term that stands under a binder to its own eta-expansion:
  that is the variable itself*)
fun own_insts maxidx (instT, insts) =
  TVars.forall (fn (v as ((_, i), _), cT) => i > maxidx orelse Thm.typ_of cT = TVar v) instT andalso
  Vars.forall (fn (v as ((_, i), _), ct) =>
    i > maxidx orelse Envir.eta_contract (Thm.term_of ct) aconv Var v) insts;

(*an instantiation extended by a match of its remaining variables (a position-fixed relation):
  the left side has determined the types of its variables, so nothing in it changes*)
fun extend_insts (instT', insts') (instT, insts) =
  (TVars.fold TVars.add instT' instT, Vars.fold Vars.add insts' insts);

(*A and B are the same relation here: as terms, else by their normal forms.  The answer comes
  with the locally assumed propositions of the two normal-form equations, whatever it is;
  kept as a theorem when they are the same, else as an answer*)
fun same_relation run ctxt A B : bool * int list =
  if A aconvc B then (true, [])
  else if is_eq_relation (Thm.term_of A) orelse is_eq_relation (Thm.term_of B) then (false, [])
  else
    let
      val same = #same (cache_of run);
      val key = pair_key "extended_cong same" A B;
    in
      (case lookup_record run ctxt (! same) key of
        SOME answer => answer
      | NONE =>
          let
            val eqA = normal_form run ctxt A and eqB = normal_form run ctxt B;
            val answer as (b, dep) =
              (normal_relation A eqA aconvc normal_relation B eqB, eqs_dep run ctxt [eqA, eqB]);
            val _ =
              same := (if b then add_theorem key (answer, dep) else add_answer run ctxt key answer)
                (! same);
          in answer end)
    end;

(*A entails B here, in the stages and with the locally assumed propositions of
  entailment_staged*)
fun entails_staged run ctxt A B : (bool * int list) staged =
  if A aconvc B then Answered (true, [])
  else
    entailment_staged run ctxt A B
    |> map_staged (apfst (fn Entailed _ => true | _ => false));

fun entails_here run ctxt A B = force (entails_staged run ctxt A B);

(*how U reaches the position's relation, the member n, here: the target, in the stages and
  with the locally assumed propositions of entailment_staged*)
fun reach_staged (run: run) ctxt U (n: member) : (target option * int list) staged =
  if is_eq_relation (Thm.term_of U) then Answered (SOME To_Eq, [])
  else if U aconvc #rel n then Answered (SOME (Into (n, NONE)), [])
  else
    entailment_staged run ctxt U (#rel n)
    |> map_staged (apfst (fn Entailed f => SOME (Into (n, SOME f)) | _ => NONE));

fun reach run ctxt U n = force (reach_staged run ctxt U n);


(*the instances of a rule at the relation N, each with its conclusion relation, the first to try
  first.  U: the rule's relation under inst, the match of its left side.  The variables that a
  position-fixed rule leaves in U are determined by N, else by each relation that entails N by
  one rule; all as they are written*)
fun instances_at (run: run) ctxt position_fixed (inst, U) N =
  if not position_fixed then [(inst, U)]
  else
    let
      fun at R =
        (case try Thm.match (U, R) of
          SOME insts =>
            if own_insts (#maxidx run) insts then SOME (extend_insts insts inst, R) else NONE
        | NONE => NONE);
    in
      (case at N of
        SOME x => [x]
      | NONE => map_filter at (premise_relations run ctxt N))
    end;


(* the import test *)

(*placeholders for a node's arguments (select, ext_covers) and for their new values
  (ext_covers)*)
fun placeholder_name j = "extended_cong arg " ^ string_of_int j;
fun new_placeholder_name j = "extended_cong new " ^ string_of_int j;

(*the hypotheses (with old and new placeholders) at the node's arguments args, the arguments
  in read taken at their values*)
fun hyps_at_node read args =
  map (Term.subst_free (map_index (fn (j, u) =>
    let val T = Term.fastype_of u in
      if member (op =) read j then (Free (placeholder_name j, T), u)
      else (Free (new_placeholder_name j, T), Free (placeholder_name j, T))
    end) args));

fun covers_hyps hs hs' = forall (member (op aconv) hs) hs';

fun premise_at (rule: ext_cong) i = find_first (fn p: premise => #arg p = i) (#premises rule);
fun premise_prop (rule: ext_cong) (p: premise) = nth (Thm.prems_of (#thm rule)) (#index p);

(*rules compared outside a node (import): the hypotheses of rule's premise p, its indexes
  raised by offset, under env at the term node, with placeholders for the node's arguments and
  their new values; and its \<And>-types*)
fun env_frame_hyps env node (rule: ext_cong, offset) (p: premise) =
  let
    val incr = Logic.incr_indexes ([], offset);
    val args = snd (strip_comb (Envir.norm_term env node));
    fun placeholder name j = Free (name j, Term.fastype_of (nth args j));
    val lhs_args = snd (strip_comb (incr (#lhs rule)));
    val table =
      Vars.empty
      |> fold (fn q: premise =>
          Vars.update (incr_var offset (#new q), placeholder new_placeholder_name (#arg q)))
        (#premises rule)
      |> fold (fn j =>
          (case nth lhs_args j of
            Var v => Vars.update (v, placeholder placeholder_name j)
          | _ => I)) (0 upto length args - 1);
    val prem = incr (premise_prop rule p);
    val params = Logic.strip_params prem;
    val normT = Envir.norm_type (Envir.type_env env);
    val frees =
      map_index (fn (k, (_, T)) => Free ("extended_cong param " ^ string_of_int k, normT T))
        params;
    fun fix h =
      Envir.norm_term env
        (Term_Subst.instantiate (TVars.empty, table) (Term.subst_bounds (rev frees, h)));
  in (map fix (Logic.strip_assums_hyp prem), map (normT o #2) params) end;


(*the import test: C's left side and conclusion relation are an instance
  of G's, and under that match G enters every argument C enters, with a premise that dominates
  C's at C's left side; conditions are not compared*)
fun ext_covers ctxt (G: ext_cong) (C: ext_cong) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val maxC = Thm.maxidx_of (#thm C);
    val inc = maxC + 1;
    val incG = Logic.incr_indexes ([], inc);
    val maxidx = Int.max (maxC, Thm.maxidx_of (#thm G) + inc);
    val lhsC = #lhs C;
    val at_node = hyps_at_node (union (op =) (#reads G) (#reads C)) (snd (strip_comb lhsC));
    fun dominated insts (pC: premise) =
      (case premise_at G (#arg pC) of
        NONE => false
      | SOME pG =>
          (case try (Pattern.match thy (incG (#rel pG), #rel pC)) insts of
            NONE => false
          | SOME (tyenv, tenv) =>
              let
                val env = Envir.Envir {maxidx = maxidx, tenv = tenv, tyenv = tyenv};
                val (hsG, tG) = env_frame_hyps env lhsC (G, inc) pG;
                val (hsC, tC) = env_frame_hyps env lhsC (C, 0) pC;
              in tG = tC andalso covers_hyps (at_node hsG) (at_node hsC) end));
  in
    ext_head G = ext_head C andalso concludes_eq G = concludes_eq C andalso
    (case
      try (Pattern.match thy (incG (#concl G), #concl C) #>
        Pattern.match thy (incG (#lhs G), lhsC)) (Vartab.empty, Vartab.empty) of
      NONE => false
    | SOME insts => forall (dominated insts) (#premises C))
  end;


(* the candidates of the choice *)

(*the rule above maxidx, the two sides of its conclusion, its conclusion relation and those of
  its premises (in the order of #premises), and whether its left side can be
  matched first-order (no applied variable and no abstraction: Thm.first_order_match expands
  the pattern against an abstraction of the term, but not the term against one of the
  pattern); cached by id*)
fun rthm_of (run: run) ctxt (rule: ext_cong) =
  (case Inttab.lookup (! (#rthms (cache_of run))) (#id rule) of
    SOME x => x
  | NONE =>
      let
        val inc = #maxidx run + 1;
        val rthm = Thm.incr_indexes inc (Thm.transfer' ctxt (#thm rule));
        val concl = Drule.strip_imp_concl (Thm.cprop_of rthm);
        fun relation R = Thm.cterm_of ctxt (Logic.incr_indexes ([], inc) R);
        val rels as (kappa, _) =
          (relation (#concl rule), map (relation o #rel) (#premises rule));
        val sides =
          if is_eq_relation (#concl rule) then Thm.dest_equals concl
          else Cong_Entailment.dest_statement kappa concl;
        val l = Thm.term_of (#1 sides);
        val fo =
          Pattern.first_order l andalso
          not (Term.exists_subterm (fn Abs _ => true | _ => false) l);
        val x = (rthm, sides, rels, fo);
        val _ = #rthms (cache_of run) := Inttab.update (#id rule, x) (! (#rthms (cache_of run)));
      in x end);

type candidate =
 {rule: ext_cong,
  rthm: thm,                                    (*these two from rthm_of*)
  sides: cterm * cterm,
  inst: ctyp TVars.table * cterm Vars.table,    (*from Thm.match and the position match*)
  kappa: cterm,                                 (*its conclusion relation, instantiated*)
  rels: cterm list};                            (*those of its premises, from rthm_of*)

(*the candidates that a rule gives at t0: one for each of its instances at the position; none
  where its left side does not match.  At \<equiv> only rules concluding \<equiv> are asked, which are
  never position-fixed*)
fun match_rule (run: run) ctxt (rel: rel) t0 (rule: ext_cong) : candidate list =
  let
    val (rthm, sides, (concl, rels), fo) = rthm_of run ctxt rule;
    val inst = if fo then Thm.first_order_match (#1 sides, t0) else Thm.match (#1 sides, t0);
    val kappa = Cong_Entailment.inst_relation inst concl;
  in
    (case rel of
      SOME n => instances_at run ctxt (#position_fixed rule) (inst, kappa) (#rel n)
    | NONE => [(inst, kappa)])
    |> map (fn (inst', kappa') =>
        {rule = rule, rthm = rthm, sides = sides, inst = inst', kappa = kappa', rels = rels})
  end handle Pattern.MATCH => [];

(*the rule of c at the types of its match*)
fun typed_rule_of (run: run)
    ({rule, rthm, sides = (l, r), inst = (cinstT, _), ...}: candidate) =
  let
    val typed_rules = #typed_rules (cache_of run);
    val instT = TVars.map (K Thm.typ_of) cinstT;
    fun at_instT (x: typed_rule) = TVars.dest (#instT x) = TVars.dest instT;
  in
    (case find_first at_instT (Inttab.lookup_list (! typed_rules) (#id rule)) of
      SOME x => x
    | NONE =>
        let
          val inc = #maxidx run + 1;
          fun var v = apsnd (Term_Subst.instantiateT instT) (incr_var inc v);
          val inst = (cinstT, Vars.empty);
          val inst_cterm = Thm.instantiate_cterm inst;
          val x =
            {instT = instT, rthm = Thm.instantiate inst rthm,
              sides = (inst_cterm l, inst_cterm r),
              premises =
                map (fn {arg, index, params, hyps, rel, new} =>
                  {arg = arg, index = index, params = params, hyps = hyps, rel = rel,
                    new = var new}) (#premises rule),
              unread =
                map_index I (snd (strip_comb (#lhs rule))) |> map_filter
                  (fn (i, Var v) =>
                      if member (op =) (#reads rule) i then NONE else SOME (i, var v)
                    | _ => NONE)};
        in typed_rules := Inttab.cons_list (#id rule, x) (! typed_rules); x end)
  end;

(*the first failure ends the list*)
fun map_until _ [] = SOME []
  | map_until f (x :: xs) =
      (case f x of NONE => NONE | SOME y => Option.map (cons y) (map_until f xs));

(*a candidate examined: the members of its premise relations, its own
  conditions; NONE at the first failure*)
fun examine (run: run) ctxt (rel: rel) (c: candidate) =
  let
    val rule = #rule c;
    fun member_rel R = Option.map (fn m => (SOME m, #dep m)) (member_of run ctxt R);
    (*a premise's relation: none for \<equiv>; the position's own member, with the propositions
      that member rests on, for the position's relation; else its member here*)
    fun prem_rel R0 =
      if is_eq_relation (Thm.term_of R0) then SOME (NONE, [])
      else
        let val R = Cong_Entailment.inst_relation (#inst c) R0 in
          (case rel of
            SOME n => if R aconvc #rel n then SOME (rel, #dep n) else member_rel R
          | NONE => member_rel R)
        end;
    fun cond j =
      prove_condition run ctxt
        (Thm.instantiate_beta_cterm (#inst c) (Thm.cprem_of (#rthm c) (j + 1)));
  in
    (case map_until prem_rel (#rels c) of
      NONE => NONE
    | SOME prels =>
        (case map_until cond (#conds rule) of
          NONE => NONE
        | SOME conds =>
            SOME {prels = map #1 prels, conds = conds,
              dep = maps #2 prels @ locally_assumed run ctxt (maps Thm.hyps_of conds)}))
  end;

(* specificity *)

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

(*the left side of c is more specific than d's, the second raised above the first's indexes;
  memoised by the rules' ids*)
fun more_specific (run: run) thy (c: candidate) (d: candidate) =
  let
    val specific = #specific (cache_of run);
    val key = (#id (#rule c), #id (#rule d));
  in
    (case Intpairtab.lookup (! specific) key of
      SOME b => b
    | NONE =>
        let
          val l1 = #lhs (#rule c);
          val l2 = Logic.incr_indexes ([], maxidx_of_term l1 + 1) (#lhs (#rule d));
          val b = pattern_order thy (l1, l2) = LESS;
        in specific := Intpairtab.update (key, b) (! specific); b end)
  end;


(* the choice *)

(*an answer of the choice: yes, no, or open (not known)*)
datatype tv = Yes | No | Open_Answer;

fun tv_and No _ = No
  | tv_and _ No = No
  | tv_and Yes Yes = Yes
  | tv_and _ _ = Open_Answer;

fun tv_or Yes _ = Yes
  | tv_or _ Yes = Yes
  | tv_or No No = No
  | tv_or _ _ = Open_Answer;

fun tv_not Yes = No
  | tv_not No = Yes
  | tv_not Open_Answer = Open_Answer;

fun tv_of b = if b then Yes else No;

(*the choice, written once over three values.  k candidates, the newest first; m relations, 0
  the position's; rel_of c: the relation c concludes; reach i, exam c, ent (i, j): the answers;
  specific (c, d): c's left side is more specific than d's.  The answers are not transitive
  (a path's conditions are proved here or not), so strength is compared on their closure:
  column 0 is Yes, as whoever reads row i conjoins reach i; a relation lies inside a path only
  with its reach, as answers about one that does not reach are not asked.  SOME (SOME c): c is
  chosen; SOME NONE: none is; NONE: the answers do not show the result*)
fun winner {k, m, rel_of, reach, exam, ent, specific} =
  let
    val clo = Array.array (m * m, Yes);
    fun get i j = Array.sub (clo, i * m + j);
    val rs = 0 upto m - 1;
    val _ =
      rs |> List.app (fn i => rs |> List.app (fn j =>
        if i = j orelse j = 0 then () else Array.update (clo, i * m + j, ent (i, j))));
    val _ =
      rs |> List.app (fn l => rs |> List.app (fn i => rs |> List.app (fn j =>
        if i = l orelse j = l orelse i = j then ()
        else
          Array.update (clo, i * m + j,
            tv_or (get i j)
              (tv_and (get i l) (tv_and (reach l) (get l j)))))));
    val cs = 0 upto k - 1;
    fun any p f = fold (fn d => fn v => if p d then tv_or v (f d) else v) cs No;
    val usable = Vector.tabulate (k, fn c => tv_and (reach (rel_of c)) (exam c));
    (*strictly covered by a usable candidate*)
    fun covered c =
      any (fn d => rel_of d <> rel_of c) (fn d =>
        tv_and (Vector.sub (usable, d))
          (tv_and (get (rel_of c) (rel_of d)) (tv_not (get (rel_of d) (rel_of c)))));
    val s1 = Vector.tabulate (k, fn c => tv_and (Vector.sub (usable, c)) (tv_not (covered c)));
    val s2 =
      Vector.tabulate (k, fn c =>
        tv_and (Vector.sub (s1, c))
          (tv_not (any (fn d => specific (d, c)) (fn d => Vector.sub (s1, d)))));
    val chosen =
      map (fn c => tv_and (Vector.sub (s2, c)) (tv_not (any (fn d => d < c) (fn d =>
        Vector.sub (s2, d))))) cs;
  in
    (case find_index (fn v => v = Yes) chosen of
      ~1 => if forall (fn v => v = No) chosen then SOME NONE else NONE
    | c => SOME (SOME c))
  end;

(*a question of the choice: an examination, or the first or the second stage of a question about
  the relations (i, j), (i, 0) being the reach of i*)
datatype question = Exam of int | First of int * int | Second of int * int;

(*the choice at t0: the number of candidates, and the chosen rule, or
  NONE, with the report.  The answers are asked one at a time until the three-valued winner
  shows the result; every answer depends on the context only through note*)
fun choose (run: run) (rel: rel) (entry: ext_entry) ctxt t0 : int * (taken option * report) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val retrieved =
      Item_Net.retrieve_matching (#rules entry) (Envir.eta_contract (Thm.term_of t0));
    val cands =
      (if is_none rel then filter concludes_eq retrieved else retrieved)
      |> maps (match_rule run ctxt rel t0)
      |> Vector.fromList;
    val k = Vector.length cands;
    fun cand c = Vector.sub (cands, c);
    val cs = 0 upto k - 1;
    fun is_position kappa = (case rel of SOME n => kappa aconvc #rel n | NONE => true);
    (*the relations: 0 the position's, then the other conclusion relations in the order of the
      candidates, each once*)
    val others =
      fold (fn c => fn ks =>
          let val kappa = #kappa (cand c)
          in if is_position kappa orelse member (op aconvc) ks kappa then ks else ks @ [kappa] end)
        cs [];
    val m = 1 + length others;
    fun relation i = if i = 0 then #rel (the rel) else nth others (i - 1);
    val rel_index =
      Vector.tabulate (k, fn c =>
        let val kappa = #kappa (cand c)
        in if is_position kappa then 0 else 1 + find_index (fn k' => k' aconvc kappa) others end);
    fun rel_of c = Vector.sub (rel_index, c);
    fun eq_rel i = i > 0 andalso is_eq_relation (Thm.term_of (relation i));
    fun specific (c, d) = c <> d andalso more_specific run thy (cand c) (cand d);
    val pairs =
      maps (fn i => map_filter (fn j => if i = j then NONE else SOME (i, j)) (0 upto m - 1))
        (0 upto m - 1);

    (*the answers, asked through run' in ctxt'; every answer read passes note*)
    fun evaluate (run': run) ctxt' note lazy =
      let
        val reach = Array.array (m, Open_Answer);
        val target = Array.array (m, NONE: target option);
        val reach_tried = Array.array (m, false);
        val reach_pending = Array.array (m, NONE: (unit -> target option * int list) option);
        val exam = Array.array (k, Open_Answer);
        val exam_result =
          Array.array (k, NONE: {prels: rel list, conds: thm list, dep: int list} option);
        val ent = Array.array (m * m, Open_Answer);
        val ent_tried = Array.array (m * m, false);
        val ent_pending = Array.array (m * m, NONE: (unit -> bool * int list) option);
        (*the free answers: the position's relation and \<equiv> are reached; nothing entails
          \<equiv>*)
        val _ =
         (Array.update (reach, 0, Yes);
          Array.update (target, 0, SOME (case rel of SOME n => Into (n, NONE) | NONE => To_Eq)));
        val _ =
          (1 upto m - 1) |> List.app (fn i =>
            if eq_rel i then (Array.update (reach, i, Yes); Array.update (target, i, SOME To_Eq))
            else ());
        val _ =
          pairs |> List.app (fn (i, j) =>
            if j > 0 andalso eq_rel j then Array.update (ent, i * m + j, No) else ());

        fun ask_exam c =
          let
            val _ = tick run' Simp_Stats.Attempts;
            val result = examine run' ctxt' rel (cand c);
          in
            Array.update (exam_result, c, result);
            Array.update (exam, c, tv_of (is_some result));
            (case result of SOME {dep, ...} => note dep | NONE => ())
          end;
        fun reach_answer i (tg, d) =
         (note d; Array.update (target, i, tg); Array.update (reach, i, tv_of (is_some tg)));
        fun ent_answer ij (b, d) = (note d; Array.update (ent, ij, tv_of b));
        fun first (i, 0) =
             (Array.update (reach_tried, i, true);
              (case reach_staged run' ctxt' (relation i) (the rel) of
                Answered x => reach_answer i x
              | Pending f => Array.update (reach_pending, i, SOME f)))
          | first (i, j) =
             (Array.update (ent_tried, i * m + j, true);
              (case entails_staged run' ctxt' (relation i) (relation j) of
                Answered x => ent_answer (i * m + j) x
              | Pending f => Array.update (ent_pending, i * m + j, SOME f)));
        fun second (i, 0) =
             (if Array.sub (reach_tried, i) then () else first (i, 0);
              (case (Array.sub (reach, i), Array.sub (reach_pending, i)) of
                (Open_Answer, SOME f) => reach_answer i (f ())
              | _ => ()))
          | second (i, j) =
             (if Array.sub (ent_tried, i * m + j) then () else first (i, j);
              (case (Array.sub (ent, i * m + j), Array.sub (ent_pending, i * m + j)) of
                (Open_Answer, SOME f) => ent_answer (i * m + j) (f ())
              | _ => ()));
        fun ask (Exam c) = ask_exam c
          | ask (First q) = first q
          | ask (Second q) = second q;

        fun open_q (i, 0) = Array.sub (reach, i) = Open_Answer
          | open_q (i, j) = Array.sub (ent, i * m + j) = Open_Answer;
        fun tried (i, 0) = Array.sub (reach_tried, i)
          | tried (i, j) = Array.sub (ent_tried, i * m + j);
        fun exam_open c = Array.sub (exam, c) = Open_Answer;
        (*what winner can read: not the examination of a candidate known not
          to reach, not an entailment into or out of a relation known not to reach, no
          entailment while the candidates not known not to reach conclude one relation*)
        fun live i = i = 0 orelse Array.sub (reach, i) <> No;
        fun several_live () =
          (case distinct (op =) (filter live (map rel_of cs)) of
            _ :: _ :: _ => true
          | _ => false);
        fun readable (_, 0) = true
          | readable (i, j) = live i andalso live j andalso several_live ();

        fun result_of v ex en =
          winner {k = k, m = m, rel_of = rel_of, reach = v, exam = ex, ent = en,
            specific = specific};
        fun known () =
          result_of (fn i => Array.sub (reach, i)) (fn c => Array.sub (exam, c))
            (fn (i, j) => Array.sub (ent, i * m + j));
        (*the optimistic completion: open reaches and examinations yes, open entailments no*)
        fun optimistic () =
          result_of (fn i => (case Array.sub (reach, i) of Open_Answer => Yes | v => v))
            (fn c => (case Array.sub (exam, c) of Open_Answer => Yes | v => v))
            (fn (i, j) => (case Array.sub (ent, i * m + j) of Open_Answer => No | v => v));
        (*the next question: the first open answer in the list that winner can read*)
        fun next () =
          let
            val bet = (case optimistic () of SOME x => x | NONE => raise Fail "choose");
            fun item1 () =
              (case bet of
                SOME c => if rel_of c = 0 andalso exam_open c then SOME (Exam c) else NONE
              | NONE => NONE);
            fun item2 () =
              Option.map First
                (find_first (fn q as (i, _) =>
                  open_q q andalso not (eq_rel i) andalso not (tried q) andalso readable q) pairs);
            fun item3 () =
              (case bet of
                SOME c =>
                  if open_q (rel_of c, 0) then SOME (Second (rel_of c, 0))
                  else if exam_open c then SOME (Exam c) else NONE
              | NONE => NONE);
            fun item4 () =
              Option.map Second (find_first (fn q => open_q q andalso readable q) pairs);
            fun item5 () =
              Option.map Exam (find_first (fn c => exam_open c andalso live (rel_of c)) cs);
          in get_first (fn item => item ()) [item1, item2, item3, item4, item5] end;
        fun lazy_loop () =
          (case known () of
            SOME result => result
          | NONE =>
              (case next () of
                SOME q => (ask q; lazy_loop ())
              | NONE => raise Fail "extended_cong: the choice is not determined"));
        fun every_answer () =
         (List.app (fn q => if open_q q then second q else ()) pairs;
          List.app (fn c => if exam_open c then ask_exam c else ()) cs;
          (case known () of
            SOME result => result
          | NONE => raise Fail "extended_cong: the choice is not determined"));
      in (if lazy then lazy_loop () else every_answer (), exam_result, target, reach, exam) end;

    val dep = Unsynchronized.ref ([]: int list);
    fun note d = if null d then () else dep := d @ ! dep;

    (*the debug comparison: the choice with every answer asked, under counters of its own, the
      cache put back after it*)
    fun compare result =
      (case apart run ctxt (fn run' => fn ctxt' => #1 (evaluate run' ctxt' (K ()) false)) of
        NONE => ()
      | SOME full =>
          if full = result then count_compared ()
          else
            raise Fail ("extended_cong: the choice differs when every answer is asked, at " ^
              Syntax.string_of_term ctxt (Thm.term_of t0)));

    fun taken_of exam_result target c : taken =
      let
        val x = cand c;
        val rule = #rule x;
        val {prels, conds, ...} = the (Array.sub (exam_result, c));
      in
        {rule = rule, typed = typed_rule_of run x, insts = #2 (#inst x),
          conds = conds, prels = prels, target = the (Array.sub (target, rel_of c))}
      end;
  in
    if k = 0 then (0, (NONE, no_report))
    else
      let
        val (result, exam_result, target, reach, exam) = evaluate run ctxt note true;
        val _ = if #compare (ext_of run) then compare result else ();
        val report =
          {eq_matched = exists (concludes_eq o #rule o cand) cs,
           rel_out =
            forall (fn c =>
              concludes_eq (#rule (cand c)) orelse
              Array.sub (reach, rel_of c) = No orelse Array.sub (exam, c) = No) cs,
           dep = distinct (op =) (! dep)};
      in (k, (Option.map (taken_of exam_result target) result, report)) end
  end;

(* production: the mark of a term the traversal leaves *)

fun done run ctxt (rel: rel) descent eq_complete own_dep form =
  if is_none rel andalso descent andalso all_plain form then plain
  else if kept_arg form then Mark (skel0, Open form)  (*a level of the walk: no Done holds a Kept*)
  else
    Mark (skel0, Done {rels = the_list (Option.map #rel rel),
      eq_complete = is_none rel orelse eq_complete,
      descent = descent, dep = assumed_part run ctxt own_dep form, made = set_here run ctxt,
      form = form});

(*the weakened mark: valid only under exactly the propositions assumed here; made at a
  relation position, it does not hold at \<equiv>*)
fun weakened run ctxt (rel: rel) descent form =
  if kept_arg form then Mark (skel0, Open form)
  else
    Mark (skel0, Done {rels = the_list (Option.map #rel rel), eq_complete = is_none rel,
      descent = descent, dep = assumed_numbers run ctxt, made = set_here run ctxt, form = form});

(*a difference from the valid record old found no step: the record grows*)
fun grow (old: node) (Mark (s, Done new)) =
      Mark (s, Done {rels = merge (op aconvc) (#rels new, #rels old),
        eq_complete = #eq_complete new orelse #eq_complete old,
        descent = #descent new orelse #descent old,
        dep = merge (op =) (#dep new, #dep old), made = #made new, form = #form new})
  | grow _ m = m;

(*today's descent can make no step at t, whose parts are known as form: no rule concluding
  \<equiv> matched and no congproc matches, the head's ordinary cong rule has only full premises
  without hypotheses, the form rests on what is assumed here and holds at \<equiv>*)
fun descent_idle run ctxt (report: report) form t =
  let
    val Simpset (_, {congs = (congs, _), procs = (_, congprocs), ...}) = simpset_of ctxt;
    val thy = Proof_Context.theory_of ctxt;
  in
    not (#eq_matched report) andalso
    (Net.is_empty congprocs orelse
      not (exists (fn Procedure {lhs, ...} => Pattern.matches thy (lhs, t))
        (Net.match_term congprocs (Envir.eta_contract t)))) andalso
    (case Option.mapPartial (Congtab.lookup congs) (cong_name (head_of t)) of
      NONE => true
    | SOME cong =>
        forall (fn p => null (Logic.strip_assums_hyp p) andalso is_some (full_cong_prem p))
          (Thm.prems_of cong)) andalso
    dep_assumed run ctxt (form_deps form) andalso
    holds_at_eq (Mark (skel0, Open form))
  end;

(*the mark that the chosen rule a leaves at t, made at rel, also holds at \<equiv>: a
  rule concluding a relation freezes no argument and today's descent could make no step; a
  rule concluding \<equiv> was chosen where no candidate concluding a relation was left*)
fun eq_complete_of run ctxt (rel: rel) (a: taken) (report: report) form t =
  is_none rel orelse
  (case #target a of
    To_Eq => #rel_out report
  | Into _ => null (#frozen (#rule a)) andalso descent_idle run ctxt report form t);

(*the mark pre of a node that today's descent handled, recorded at rel with own_dep*)
fun simplified run ctxt (rel: rel) own_dep pre =
  if is_plain pre then
    if is_none rel then plain else done run ctxt rel true true own_dep Parts_plain
  else
    (case pre of
      Mark (_, Open (App (_, Mark (_, Kept _)))) => pre   (*a partial application of the walk*)
    | Mark (_, Open form) => done run ctxt rel true true own_dep form
    | Mark (s, Done {rels, eq_complete, descent, dep, made, form}) =>
        (*made by the node application*)
        if null own_dep then pre
        else
          Mark (s, Done {rels = rels, eq_complete = eq_complete, descent = descent,
            dep = sort_distinct int_ord (own_dep @ dep), made = made, form = form})
    | _ => pre);

(*the mark of r, stamped "left at rel", which rests on own_dep too*)
fun stamp run ctxt (rel: rel) own_dep r =
  let val m = mark_of r in
    if is_plain m andalso is_none rel then r
    else
      let val m' = simplified run ctxt rel own_dep m
      in if pointer_eq (m', m) then r else with_mark r m' end
  end;

(*the knowledge of a re-run after today's descent at t0*)
fun form_of ctxt t0 (m as Mark (_, e)) =
  if is_plain m then
    if weak_node ctxt (Thm.term_of t0) then app_fresh else app_plain
  else (case e of Open form => form | Done {form, ...} => form | _ => app_plain);


(* consumption *)

datatype view =
    Skip_plain                (*nothing to do; the mark is plain: today's NONE*)
  | Skip of mark              (*nothing to do; the subterm keeps this mark*)
  | As_is                     (*no claim at the root: work on the given knowledge*)
  | Visit of {know: mark, tried: cterm list option, prior: node option, descent_done: bool};
    (*the difference (tried = SOME rels), or a mark not valid here; prior: the valid record a
      difference starts from*)

fun plain_at ctxt (rel: rel) t =
  if is_none rel then Skip_plain
  else
    Visit {know = Mark (skel0, Open Parts_plain), tried = SOME [], prior = NONE,
      descent_done = not (eq_node ctxt (Thm.term_of t))};

(*a Done mark is skipped where (i) the position's relation is among its relations, (ii) the
  set assumed here is a subset of the set where it was made, (iii) its dep is assumed here*)
fun consult run ctxt (rel: rel) skel ext t =
  (case ext of
    Today => if is_Var skel then plain_at ctxt rel t else As_is
  | Env _ => As_is
  | Open _ => As_is
  | Kept _ => Skip (Mark (skel, ext))
  | Done (node as {rels, eq_complete, descent, dep, form, ...}) =>
      if not (holds_here run ctxt node) then
        Visit {know = under_hyps (Mark (skel0, Open form)), tried = NONE, prior = NONE,
          descent_done = false}
      else if not (dep_assumed run ctxt dep) then
        (*rules of relations that did not reach rels there may reach them here: all are tried*)
        Visit {know = Mark (skel0, Open form), tried = SOME [], prior = NONE,
          descent_done = false}
      else if (case rel of NONE => eq_complete | SOME n => member (op aconvc) rels (#rel n))
      then Skip (Mark (skel, ext))
      else
        Visit {know = Mark (skel0, Open form), tried = SOME rels, prior = SOME node,
          descent_done = descent});


(* a new choice after a change of what the choice reads *)

fun head_and_arity t = let val (h, ts) = strip_comb t in (h, length ts) end;

(*reads counts arguments at the rules' arity; a partial application has fewer*)
fun args_changed reads t0 t1 =
  let
    val (_, ts0) = strip_comb (Thm.term_of t0);
    val (_, ts1) = strip_comb (Thm.term_of t1);
  in exists (fn i => i < length ts0 andalso not (nth ts0 i aconv nth ts1 i)) reads end;

fun reads_at (rel: rel) (e: ext_entry) = if is_none rel then #reads_eq e else #reads_all e;

fun has_rules_at (rel: rel) (e: ext_entry) = #to_eq e orelse is_some rel;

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
    SOME {rhs, ...} => Thm.term_of rhs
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

(*the walk through a rewrite step: the left side, the term and its mark in parallel; the mark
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
        (case e of
          Open Parts_plain => true
        | Done (node as {form = Parts_plain, ...}) => holds_here run ctxt node
        | _ => false)
      then
        if weak_node ctxt u then ((fresh, fresh, fresh), (places, g))
        else if eq_node ctxt u then ((fresh, fresh, fresh), (places, true))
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
  difference against rho.  The result: the step, the knowledge of its right side, its source;
  and the locally assumed propositions on which it rests that rules of relations do not reach
  rel*)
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
    val dep = Unsynchronized.ref ([]: int list);
    (*extended_cong: the instance thm' of rrule (thm transferred) at the term, whose sides are
      lhs and rhs, fired as a rule of \<equiv> is: the permutative test, the tracing, the depth
      limit and the prover; result unconditional ctxt' th gives the result from the instance
      or from the proved theorem*)
    fun fire (rrule: rrule) thm thm' (lhs', rhs') result =
      let
        val unconditional = Logic.no_prems (Thm.prop_of thm');
        val trace_args = {unconditional = unconditional, cterm = eta_t', thm = thm', rrule = rrule};
      in
        if #perm rrule andalso is_greater_equal (term_ord (rhs', lhs'))
        then
         (cond_tracing ctxt (fn () =>
            print_thm ctxt "Cannot apply permutative rewrite rule" (#name rrule, thm) ^ "\n" ^
            print_thm0 ctxt "Term does not become smaller:" thm');
          NONE)
        else
         (cond_tracing ctxt (fn () =>
            print_thm ctxt "Applying instance of rewrite rule" (#name rrule, thm));
          if unconditional
          then
           (cond_tracing ctxt (fn () => print_thm0 ctxt "Rewriting:" thm');
            trace_rrule trace_args ctxt (fn ctxt' => result true ctxt' thm'))
          else
           (cond_tracing ctxt (fn () => print_thm0 ctxt "Trying to rewrite:" thm');
            if exceeds_simp_depth_limit ctxt
            then (cond_tracing ctxt (fn () => "simp_depth_limit exceeded - giving up"); NONE)
            else
              trace_rrule trace_args ctxt (fn ctxt' =>
                (case prover ctxt' thm' of
                  NONE => (cond_tracing ctxt' (fn () => print_thm0 ctxt' "FAILED" thm'); NONE)
                | SOME thm2 => result false ctxt' thm2))))
      end;

    fun rew rrule =
      let
        val {thm = thm0, lhs, elhs = elhs0, extra, fo, ...} = rrule;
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
        val (lhs', rhs') = Logic.dest_equals (Logic.strip_imp_concl (Thm.prop_of thm'));
      in
        fire rrule thm thm' (lhs', rhs') (fn unconditional => fn ctxt' => fn th =>
          if unconditional then
            let
              val lr = Logic.dest_equals prop;
              val SOME thm'' = check_conv ctxt' false eta_thm th;
            in SOME (thm'', uncond_skel (congs, congprocs, lr)) end
          else
            (case check_conv ctxt' true eta_thm th of
              NONE => NONE
            | SOME thm2' =>
                let
                  val concl = Logic.strip_imp_concl prop;
                  val lr = Logic.dest_equals concl;
                in SOME (thm2', cond_skel (congs, congprocs, lr)) end))
      end;

    fun rew_eq from_simproc rrule =
      (case rew rrule of
        NONE => NONE
      | SOME (thm, today_skel) =>
         (tick run Simp_Stats.Eq_Steps;
          SOME (Eq (thm, plain),
            produce run ctxt eq_heads rrule from_simproc t eta_t m today_skel,
            By_Rule (#name rrule))));

    (*a rule of a relation, at the position's relation n: the first of its instances there that
      reaches n and rewrites*)
    fun rel_rew_at n (rrule as {thm = thm0, lhs, elhs = elhs0, extra, fo, relation, ...}: rrule) =
      let
        val {rel = U0, lhs = l0, rhs = r0, position_fixed} = the relation;
        val thm = Thm.transfer' ctxt thm0;
        val inc = if maxt = ~1 orelse not extra then 0 else maxt + 1;
        val rthm = Thm.incr_indexes inc thm;
        fun raised ct = Thm.incr_indexes_cterm inc (Thm.transfer_cterm' ctxt ct);
        val elhs' = raised elhs0;
        val insts0 =
          if fo then Thm.first_order_match (elhs', eta_t') else Thm.match (elhs', eta_t');
        val _ = tick run Simp_Stats.Relation_Rule_Tries;
        val U1 = Cong_Entailment.inst_relation insts0 (raised U0);
        val instances = instances_at run ctxt position_fixed (insts0, U1);
        fun same_conditions insts insts' =
          eq_list (op aconv)
            (apply2 (fn i => Thm.prems_of (Thm.instantiate i rthm)) (insts, insts'));
        (*in a difference: the same instance, or one with the same conditions, was usable at a
          recorded relation, so these conditions failed there*)
        fun failed_before (insts, U) =
          these tried |> exists (fn rho =>
            instances rho |> exists (fn (insts', U') =>
              (U' aconvc U orelse same_conditions insts insts') andalso
                #1 (entails_here run ctxt U' rho)));
        fun step insts U target =
          let
            val thm' = Thm.instantiate insts (Thm.rename_boundvars lhs eta_t rthm);
            val L = Thm.instantiate_cterm insts (raised l0);
            val R = Thm.instantiate_cterm insts (raised r0);
            val rhs_ref = Unsynchronized.ref R;
            (*the proved statement counts only as U L R2: the prover may have
              instantiated the right side, but no variable of the term*)
            fun checked ctxt' thm2 =
              if Thm.prop_of thm2 aconv Thm.concl_of thm' then SOME (thm2, Thm.term_of R)
              else
                let
                  val i = Int.max (Thm.maxidx_of thm2, Thm.maxidx_of thm') + 1;
                  val cr = Thm.var (("r", i), Thm.ctyp_of_cterm R);
                  val r = dest_Var (Thm.term_of cr);
                  val pat = Cong_Entailment.statement_of U (L, cr);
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
            fire rrule thm thm' (Thm.term_of L, Thm.term_of R)
              (fn true => (fn _ => fn th => SOME (th, Thm.term_of R)) | false => checked)
            |> Option.map (fn (th, _) =>
                let
                  val r2 = from_term eta_t' L (target_result target (L, ! rhs_ref) th);
                  val r3 = if pointer_eq (eta_t, Thm.term_of t) then r2 else eq_then eta_thm r2;
                in
                  tick run Simp_Stats.Relation_Steps;
                  (r3, produce run ctxt eq_heads rrule false t eta_t m skel0,
                    By_Rule (#name rrule))
                end)
          end;
        (*where step gives NONE, the later instances with the same conditions are left out:
          proving these again would double the work at each nesting*)
        fun try_instances [] = NONE
          | try_instances ((insts, U) :: rest) =
              if failed_before (insts, U) then try_instances rest
              else
                (case reach run ctxt U n of
                  (NONE, d) => (dep := d @ ! dep; try_instances rest)
                | (SOME target, _) =>
                    (case step insts U target of
                      NONE => try_instances (filter_out (same_conditions insts o #1) rest)
                    | some => some));
      in try_instances (instances (#rel n)) end;

    fun rel_rew rrule = (case rel of SOME n => rel_rew_at n rrule | NONE => NONE);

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
            | some as SOME (r, _, _) => (count_step ctxt t (rhs_of t r); some))
          end;

    (*the rules usable here, unconditional before conditional, each in reversed Net order*)
    fun sort_rrules rrs =
      let
        fun usable_here ({relation, ...}: rrule) =
          if is_none relation then is_none tried else is_some rel;
        fun sort [] (re1, re2) = re1 @ re2
          | sort (rr :: rrs) (re1, re2) =
              if not (usable_here rr) then sort rrs (re1, re2)
              else if #uncond rr then sort rrs (rr :: re1, re2)
              else sort rrs (re1, rr :: re2);
      in sort rrs ([], []) end;

    fun proc_rews [] = NONE
      | proc_rews (Procedure {name, proc, lhs, ...} :: ps) =
          if Pattern.matches (Proof_Context.theory_of ctxt) (lhs, Thm.term_of t) then
            (Simp_Visits.charge 2 ctxt;  (*a simproc called; the number: see simp_steps.ML*)
             cond_tracing' ctxt simp_debug (fn () =>
              print_term ctxt ("Trying procedure " ^ quote name ^ " on:") eta_t);
             (let
                val ctxt' = Config.put simp_trace (Config.get ctxt simp_debug) ctxt
                val res = trace_simproc {name = name, cterm = eta_t'} ctxt'
                  (fn ctxt'' => Morphism.form_context' ctxt'' proc eta_t')
              in case res of
                NONE => (cond_tracing' ctxt simp_debug (fn () => "FAILED"); proc_rews ps)
              | SOME raw_thm =>
                  (procedure_gave_rule ctxt;
                   cond_tracing ctxt (fn () =>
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
    (*in a difference (tried = SOME rho) beta, the \<equiv> rules and the simprocs are not tried*)
    val result =
      (case eta_t of
        Abs _ $ _ =>
          if is_none tried then
            let
              val thm = Thm.transitive eta_thm (Thm.beta_conversion false eta_t');
              val _ = count_growth ctxt t (Thm.rhs_of thm);
            in SOME (Eq (thm, plain), fresh, By_Beta) end
          else NONE
      | _ =>
        (case rews false (sort_rrules (Net.match_term rules eta_t)) of
          NONE => if is_none tried then proc_rews (Net.match_term simprocs eta_t) else NONE
        | some => some));
  in (result, ! dep) end;

(*a condition ct (key: its beta-eta contraction) that no slot item accepts, by one rewrite at
  the root of its statement as rewritec does it at \<equiv> (beta, the rules, the simprocs), then
  the safe solvers.
  The rewrite's conditions go to prove_condition when each is smaller than key: so the
  recursion ends whatever the rules*)
fun closure_step (run: run) ctxt key ct =
  let
    (*the statement: the argument of the object logic's judgment, else the proposition*)
    val (cstmt, lift) =
      (case Thm.term_of ct of
        Const (c, _) $ _ =>
          if judgment ctxt = SOME c
          then (Thm.dest_arg ct, Thm.combination (Thm.reflexive (Thm.dest_fun ct)))
          else (ct, I)
      | _ => (ct, I));
    val size = size_of_term key;
    fun prover ctxt' th =
      if forall (fn c => size_of_term (Envir.beta_eta_contract c) < size) (Thm.prems_of th)
      then discharge run ctxt' (Thm.nprems_of th) th
      else NONE;
    val run' = run_with run prover ctxt;
    val (_, safe) = solvers ctxt;
    fun close cprop =
      (case SINGLE (FIRST' (map (solver ctxt) (rev safe)) 1) (Thm.trivial cprop) of
        SOME th => if Thm.no_prems th then SOME th else NONE
      | NONE => NONE);
  in
    (case #1 (rewritec run' NONE NONE ctxt cstmt plain) of
      SOME (Eq (eq, _), _, _) =>
        let val eq' = lift eq in
          Option.map (Thm.equal_elim (Thm.symmetric eq')) (close (Thm.rhs_of eq'))
        end
    | _ => NONE)
  end;


(* apply congprocs *)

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
                  (procedure_gave_rule ctxt;
                   cond_tracing ctxt (fn () =>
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

(*the guard (extended_cong): no eta-conversion and no Net walk without congprocs*)
fun app_congprocs ctxt ct =
  let val Simpset (_, {procs = (_, congprocs), ...}) = simpset_of ctxt in
    if Net.is_empty congprocs then NONE  (*optimization*)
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
            then NONE else (count_step ctxt t (Thm.rhs_of thm2'); SOME thm2')))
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

(*the marks of the arguments after congc or a congproc's rule: NONE under Today (every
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
            (*no visit consults the mark of an unchanged argument: it is taken as it holds here*)
            fun mark_at i =
              if not (nth args0 i aconv nth args1 i) then plain
              else
                (case mark_here run ctxt (nth ms i) of
                  m as Mark (_, Done _) => m
                | m => if frozen i then m else plain);
            val marks = map mark_at (0 upto n - 1);
          in SOME (take (n - 1) marks, List.last marks) end
      end);

fun spine_of NONE = plain
  | spine_of (SOME (leaves, last)) = app (fold (fn m => fn f => app f m) leaves plain) last;

fun last_of NONE = plain
  | last_of (SOME (_, last)) = last;


(* a taken rule at a term: its instantiation, premises, fills *)

(*the function part and the n arguments of ct*)
fun strip_args n ct =
  let
    fun strip 0 c acc = (c, acc)
      | strip k c acc = let val (f, x) = Thm.dest_comb c in strip (k - 1) f (x :: acc) end;
  in strip n ct [] end;

(*the selection's instantiation of a, the left-side variable of every argument the rule does
  not read set to its value in cargs: whatever the selection put there (a placeholder) is
  always replaced here*)
fun unread_insts (a: taken) cargs =
  fold (fn (i, v) => Vars.update (v, nth cargs i)) (#unread (#typed a)) (#insts a);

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

(*a premise whose new value is its old one: refl, closed*)
fun fill run (p: premise) (r: rel) prem v ctxt =
  let
    val (body, lt, zs, _, _) = fix_params run (length (#params p)) prem v fresh [] ctxt;
    val (hyps, _) = strip_hyps (length (#hyps p)) body;
  in close_premise hyps zs (case r of NONE => Thm.reflexive lt | SOME m => #refl_at m lt) end;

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


(*the premises of the taken rule a with their relations*)
fun premise_rels (a: taken) = #premises (#typed a) ~~ #prels a;

(*the instance insts of the taken rule a at the term ct, each premise proved by proof (from the
  premise, its relation and its instance), the conditions as proved at selection: the result at
  the position*)
fun rule_instance (run: run) ctxt (a: taken) ct insts proof =
  let
    val {rthm, sides = (clhs, crhs), ...} = #typed a;
    val inst = (TVars.empty, insts);
    val th0 =
      Thm.instantiate_beta inst
        (Thm.rename_boundvars (Thm.term_of clhs) (Thm.term_of ct) rthm);
    val _ = cond_tracing ctxt (fn () => print_thm0 ctxt "Applying congruence rule:" th0);
    fun proof_at j =
      (case find_index (fn c => c = j) (#conds (#rule a)) of
        ~1 =>
          let
            val (p, r) =
              the (find_first (fn (p: premise, _) => #index p = j) (premise_rels a));
          in proof p r (Thm.cprem_of th0 (j + 1)) end
      | k => nth (#conds a) k);
    val th = implies_elim_list_fit th0 (map proof_at (0 upto Thm.nprems_of th0 - 1));
    val L = Thm.instantiate_beta_cterm inst clhs;
    val R = Thm.instantiate_beta_cterm inst crhs;
  in
    tick run Simp_Stats.Instances;
    from_term ct L (target_result (#target a) (L, R) th)
  end;

(* the choice kept in the call's cache *)

(*the choice c, made at the current term after a change of a read argument, decides as the
  taken rule a: the same rule, with the same target and the same premise relations,
  relations compared as same_relation does; with the locally assumed propositions read*)
fun same_choice run ctxt (a: taken) (c: taken) =
  let
    val dep = Unsynchronized.ref ([]: int list);
    fun same_rel (NONE: rel, NONE: rel) = true
      | same_rel (SOME n1, SOME n2) =
          pointer_eq (n1, n2) orelse
          let val (b, d) = same_relation run ctxt (#rel n1) (#rel n2)
          in dep := d @ ! dep; b end
      | same_rel _ = false;
    fun same_target (To_Eq, To_Eq) = true
      | same_target (Into (n1, _), Into (n2, _)) = same_rel (SOME n1, SOME n2)
      | same_target _ = false;
    val same =
      #id (#rule a) = #id (#rule c) andalso same_target (#target a, #target c) andalso
      ListPair.all same_rel (#prels a, #prels c);
  in (same, ! dep) end;

(*for the debug comparisons: the same rule with the same premise relation terms*)
fun same_taken (a: taken, c: taken) =
  #id (#rule a) = #id (#rule c) andalso
  eq_list (eq_option (op aconv o apply2 rel_term)) (#prels a, #prels c);

(*the choice at t0, kept in the call's cache.  It does not read an argument that no rule of
  the position reads: there every left side has a variable that occurs once and in no
  relation and no condition (simplifier.ML).  The key: the set of assumed propositions here,
  the depth, the position's relation, and t0 with Term.dummy at the arguments no rule reads;
  found by its hash first.  A kept choice holds under exactly that set at that depth, where the
  read arguments are equal with their bound names.  Else the choice is made at t0 with
  a placeholder at each argument no rule reads*)
fun select (run: run) (rel: rel) (entry: ext_entry) ctxt t0 : taken option * report =
  let
    val _ = tick run Simp_Stats.Selections;
    val (h, args) = strip_comb (Thm.term_of t0);
    val reads = reads_at rel entry;
    val read_args =
      map_index (fn (j, u) => if member (op =) reads j then u else Term.dummy) args;
    val position =
      Term.list_comb (Const ("extended_cong position", dummyT),
        the_list (Option.map rel_term rel));
    val key_term =
      Const ("extended_cong selection", dummyT) $ position $ Term.list_comb (h, read_args);
    val key = ((set_here run ctxt, simp_depth ctxt), (key_hash (SOME 64) key_term, key_term));
    val kept = #kept (cache_of run);
    fun choose_here () : kept =
      let
        val (cf, cargs) = strip_args (length args) t0;
        val t0' =
          if forall (member (op =) reads) (0 upto length args - 1) then t0
          else
            fold (fn (j, ca) => fn cu =>
                Thm.apply cu
                  (if member (op =) reads j then ca
                   else Thm.free (placeholder_name j, Thm.ctyp_of_cterm ca)))
              (map_index I cargs) cf;
        val (candidates, choice) = choose run rel entry ctxt t0';
      in
        {args = read_args, candidates = candidates, choice = choice}
      end;
    (*the debug comparison: a choice made with placeholders or kept, against the choice made
      at the node itself, which records nothing and is counted apart*)
    fun compare ({candidates, choice, ...}: kept) =
      if not (#compare (ext_of run)) then ()
      else
        (case apart run ctxt (fn run' => fn ctxt' => choose run' rel entry ctxt' t0) of
          NONE => ()
        | SOME (candidates', (opt', _)) =>
            if candidates = candidates' andalso eq_option same_taken (#1 choice, opt')
            then count_compared ()
            else
              raise Fail ("extended_cong: the choice kept or made with placeholders differs \
                \from the choice made at the node, at " ^
                Syntax.string_of_term ctxt (Thm.term_of t0)));
    fun make () =
      let val x = choose_here ()
      in kept := Kept_Tab.update (key, x) (! kept); compare x; x end;
    val {candidates, choice, ...}: kept =
      (case Kept_Tab.lookup (! kept) key of
        SOME (x as {args = args', ...}) =>
          if eq_list (fn (u, u') => pointer_eq (u, u') orelse u = u') (read_args, args') then
            (tick run Simp_Stats.Selection_Hits; compare x; x)
          else make ()
      | NONE => make ());
  in
    Simp_Stats.add (#stats run) Simp_Stats.Candidates candidates;
    if is_some (#1 choice) then tick run Simp_Stats.Taken else ();
    choice
  end;

(*under the debug flag, at a finish where the weakened mark is not due: the choice
  at the final term t1 is the rule a applied last, with the same premise relation terms, and
  its application, started at cur, changed no argument in its hyp_reads*)
fun check_finish (run: run) rel entry ctxt (a: taken) cur t1 =
  if not (#compare (ext_of run)) then ()
  else
    let
      val same =
        apart run ctxt (fn run' => fn ctxt' =>
          eq_option same_taken (SOME a, #1 (select run' rel entry ctxt' t1)));
    in
      (case same of
        NONE => ()
      | SOME same' =>
          if same' andalso not (args_changed (#hyp_reads (#rule a)) cur t1) then
            Synchronized.change checked (fn n => n + 1)
          else
            raise Fail ("extended_cong: at a finish without the weakened mark, the choice at \
              \the final term is not the rule applied last, at " ^
              Syntax.string_of_term ctxt (Thm.term_of t1)))
    end;

(*what an application of the chosen rule ended with*)
datatype application =
    Finished of result * mark list * bool * report
      (*it entered its last premise: the result, the arguments' marks, whether the weakened
        mark is due, the report of the last choice*)
  | Stopped of result * mark list * (taken option * report);
      (*a change ends it: the result, the arguments' marks, what starts next (another
        choice, none, or the same rule anew from the last choice)*)

(* the traversal: its functions take the run of the call *)

(*a Var of a right side is resolved before any decision; consult of Today inlined*)
fun botc (run: run) rel skel ext ctxt t =
  (case ext of
    Today =>
      if not (is_Var skel) then visit run rel skel ext NONE NONE false ctxt t
      else if is_none rel then (tick run Simp_Stats.Skips; same_plain)
      else decide run rel skel ext ctxt t
  | Env tab =>
      if is_Var skel then
        (case Vars.lookup tab (dest_Var skel) of
          NONE => botc run rel dVar Today ctxt t
        | SOME (Mark (s, e)) => botc run rel s e ctxt t)
      else visit run rel skel ext NONE NONE false ctxt t
  | _ => decide run rel skel ext ctxt t)

and decide run rel skel ext ctxt t =
  (case consult run ctxt rel skel ext t of
    Skip_plain => (tick run Simp_Stats.Skips; same_plain)
  | Skip m =>
     (tick run Simp_Stats.Skips;
      (case ext of Done _ => tick run Simp_Stats.Recorded_Skips | _ => ());
      Same m)
  | As_is => visit run rel skel ext NONE NONE false ctxt t
  | Visit {know = Mark (s, e), tried, prior, descent_done} =>
     (if is_some tried then tick run Simp_Stats.Differences else ();
      visit run rel s e tried prior descent_done ctxt t))

(*prior: the valid record a difference starts from; it grows when nothing changes*)
and visit run rel skel ext tried prior dd ctxt t =
  let
    val _ = tick run Simp_Stats.Visits;
    val r1 = subc run rel skel ext dd ctxt t;
    val t1 = rhs_of t r1;
    val began = Option.map ! (#stamp_ref run);
  in
    (case rewritec run rel (if is_same r1 then tried else NONE) ctxt t1 (mark_of r1) of
      (NONE, dep) =>
        let val r = stamp run ctxt rel dep r1 in
          (case prior of
            SOME old => if is_same r1 then with_mark r (grow old (mark_of r)) else r
          | NONE => r)
        end
    | (SOME (r2, know as Mark (skel2, ext2), source), _) =>
        let
          val t2 = rhs_of t1 r2;
          fun prop () =
            (case r2 of
              Eq (th, _) => Thm.prop_of th
            | Steps ({thm, ...}, _) => Thm.prop_of thm
            | Same _ => raise Fail "visit");
          (*the term left was not settled at the root: its mark makes no claim there*)
          fun leave () =
           (tick run Simp_Stats.Left_Terms;
            if is_none (#ext run) then r1
            else with_mark r1 (Mark (skel0, Open (form_of ctxt t1 (mark_of r1)))));
        in
          rewrite_step ctxt (Option.map rel_term rel) t t1 t2 know
            (fn () => cache_unchanged run) began source prop
            (fn ctxt' => compose (compose r1 r2) (botc run rel skel2 ext2 ctxt' t2)) leave
        end)
  end

and try_botc run ctxt t =
  (case botc run NONE skel0 Today ctxt t of
    Eq (trec1, _) => trec1
  | Same _ => Thm.reflexive t
  | Steps _ => raise Fail "try_botc")

and subc run rel skel ext dd ctxt t0 =
  let
    val _ = Simp_Visits.step ctxt;  (*a visit*)
    val Simpset (_, {congs, ext_congs, ...}) = simpset_of ctxt;
  in
    (case Thm.term_of t0 of
      Abs (a, _, _) =>
        let
          val ((v, t'), ctxt') = Variable.dest_abs_cterm t0 ctxt;
          val r =
            (case ext of
              Today => botc run NONE (skel_body skel) Today ctxt' t'
            | _ =>
                let val Mark (s, e) = know_body run ctxt (Thm.term_of t0) skel ext
                in botc run NONE s e ctxt' t' end);
        in
          (case r of
            Same m => same (body m)
          | Eq (thm, m) => Eq (Thm.abstract_rule a v thm, body m)
          | Steps _ => raise Fail "subc")
        end
    | t $ _ =>
      (case t of
        Const ("Pure.imp", _) $ _  => impc run skel ext ctxt t0
      | Abs _ =>
          let
            val thm = Thm.beta_conversion false t0;
            val _ = count_growth ctxt t0 (Thm.rhs_of thm);
            val Mark (s, e) = know_beta run ctxt skel ext;
          in eq_then thm (subc run rel s e false ctxt (Thm.rhs_of thm)) end
      | _ => app_node run rel skel ext dd congs ext_congs t ctxt t0)
    | _ => same_plain)
  end

(*the existing descent's result r at a node where nothing was chosen: its mark rests on
  the answers of the choice too*)
and with_dep run rel ctxt dep r =
  if null dep orelse is_none rel then r else stamp run ctxt rel dep r

(*an application with a constant or free head: the chosen extended rule, else today's
  descent*)
and app_node run rel skel ext dd congs (ext_tab, _) t ctxt t0 =
  let val (h, ts) = strip_comb t in
    if Congtab.is_empty ext_tab then
      if dd then Same (Mark (skel, ext)) else descent run skel ext congs h ts ctxt t0
    else
      let
        val entry =
          (case cong_name h of SOME a => Congtab.lookup ext_tab a | NONE => NONE);
        (*no choice where the head has no rule for this position*)
        val choice =
          (case entry of
            SOME e =>
              if has_rules_at rel e then select run rel e ctxt t0 else (NONE, no_report)
          | NONE => (NONE, no_report));
      in
        (case choice of
          (NONE, report) =>
            if dd then with_dep run rel ctxt (#dep report) (Same (Mark (skel, ext)))
            else node run rel skel ext entry h ctxt t0 choice
        | _ => node run rel skel ext entry h ctxt t0 choice)
      end
  end

(*the node application: the chosen rule applied in its walk order; after a
  premise whose walk changed an argument the choice reads, a new choice at once; after
  a change of an argument in restart_reads, the same rule anew from the last choice; the
  existing descent where nothing is chosen, and a new choice after it changed what the
  choice reads; at most one start from each term*)
and node run rel skel ext entry h ctxt t0 choice =
  let
    val Simpset (_, {congs, ext_congs = (ext_tab, _), ...}) = simpset_of ctxt;
    val started = Unsynchronized.ref [Thm.term_of t0];
    (*the node went on past its first application or descent: only then can its result
      come back to t0*)
    val went_on = Unsynchronized.ref false;
    (*a start at cur, refused at a term already started from; up to eta: the next
      application starts at the right side of its result, which can differ from the term
      chosen at by eta*)
    fun start cur =
      let val u = Thm.term_of cur; val u' = Envir.eta_contract u in
        went_on := true;
        if exists (fn v => v aconv u orelse Envir.eta_contract v aconv u') (! started)
        then (tick run Simp_Stats.Refused_Starts; false)
        else (started := u :: ! started; true)
      end;
    fun arity cur = length (snd (strip_comb (Thm.term_of cur)));
    fun form_of_spine spine =
      App (fold (fn m => fn f => app f m) (take (length spine - 1) spine) plain,
        List.last spine);
    (*the rule a applied at cur, r the result from t0 to cur*)
    fun apply e h (a, report) r spine cur =
      (case apply_one run rel e (a, report) spine ctxt cur start of
        Finished (r1, spine1, due, report1) =>
          finish e h a report1 (compose r r1) spine1 due cur
      | Stopped (r1, spine1, (opt, report1)) =>
          let val r' = compose r r1; val cur' = rhs_of t0 r' in
            (case opt of
              SOME a' => apply e h (a', report1) r' spine1 cur'
            | NONE =>
                let
                  val (f, ts) = strip_comb (Thm.term_of (Thm.dest_fun cur'));
                  val rD =
                    descent run skel0 (Open (form_of_spine spine1)) congs f ts ctxt cur';
                in after_descent (SOME e) h (#dep report1) r' cur' rD end)
          end)
    (*the walk and the node's mark, decided by the last application: the weakened
      mark when it became due there, else the ordinary mark*)
    and finish e h (a: taken) report r spine due cur =
      let
        val t1 = rhs_of t0 r;
        val n = length spine;
        val form = form_of_spine spine;
        val (cl, cr) = Thm.dest_comb t1;
      in
        (case post_process run h (n - 1) (SOME (take (n - 1) spine)) ctxt cl of
          NONE =>
            with_mark r
              (if due then
                (tick run Simp_Stats.Weakened_Marks; weakened run ctxt rel false form)
               else
                (check_finish run rel e ctxt a cur t1;
                 done run ctxt rel false
                  (eq_complete_of run ctxt rel a report form (Thm.term_of t1))
                  (#dep report) form))
        | SOME (thm', m') =>
            let val r' = compose r (Eq (Thm.combination thm' (Thm.reflexive cr), plain))
            in
              went_on := true;
              tick run Simp_Stats.Reselections;
              compose r'
                (subc run rel skel0 (Open (App (unkept m', List.last spine))) false ctxt
                  (rhs_of t0 r'))
            end)
      end
    (*after the existing descent at cur, rD its result, dep the answers of the choice
      that chose nothing there: a new choice where it changed what the choice reads*)
    and after_descent entry h dep r cur rD =
      let
        val r' = compose r rD;
        val t1 = rhs_of cur rD;
        val m = mark_of rD;
        val (h1, n1) = head_and_arity (Thm.term_of t1);
        fun weakened_result () =
          (tick run Simp_Stats.Weakened_Marks;
           with_mark r' (weakened run ctxt rel true (form_of ctxt cur m)));
        fun again e h' =
          if not (start t1) then weakened_result ()
          else
           (tick run Simp_Stats.Reselections;
            (case select run rel e ctxt t1 of
              (SOME a, report) =>
                apply e h' (a, report) r'
                  (spine_knowledge run ctxt (Thm.term_of t1) skel0
                    (Open (form_of ctxt cur m)) n1) t1
            | (NONE, report) => with_dep run rel ctxt (#dep report) r'));
      in
        if is_same rD then with_dep run rel ctxt dep r'
        else if h1 aconv h andalso n1 = arity cur then
          (case entry of
            SOME e =>
              if args_changed (reads_at rel e) cur t1 then again e h
              else with_dep run rel ctxt dep r'
          | NONE => r')
        else if not (holds_at_eq m) then
          (went_on := true;
           tick run Simp_Stats.Reselections;
           compose r' (subc run rel skel0 (Open (form_of ctxt cur m)) false ctxt t1))
        else
          (case entry_with_rules_at rel ext_tab h1 of
            SOME e => again e h1
          | NONE => with_dep run rel ctxt dep r')
      end;
    val r =
      (case choice of
        (SOME a, report) =>
          apply (the entry) h (a, report) same_plain
            (spine_knowledge run ctxt (Thm.term_of t0) skel ext (arity t0)) t0
      | (NONE, report) =>
          let val (f, ts) = strip_comb (Thm.term_of (Thm.dest_fun t0)) in
            after_descent entry h (#dep report) same_plain t0
              (descent run skel ext congs f ts ctxt t0)
          end);
  in
    (*an application that came back to t0 changed nothing*)
    if ! went_on andalso not (is_same r) andalso
      Thm.term_of (rhs_of t0 r) aconv Thm.term_of t0
    then same (mark_of r) else r
  end

(*the argument v entered at the premise of p (prem makes its instance, needed only for
  \<And>-variables and hypotheses) at the relation r, under its hypotheses: the result,
  the left related term, the hypotheses, the \<And>-variables*)
and enter_premise run (p: premise) r prem v (m as Mark (s0, e0)) ctxt =
  if null (#params p) andalso null (#hyps p) then (botc run r s0 e0 ctxt v, v, [], [])
  else
  let
    val (body, lt, zs, ctxt1, m1) =
      fix_params run (length (#params p)) (prem ()) v m [] ctxt;
    val (hyps, _) = strip_hyps (length (#hyps p)) body;
    val ((rrss, asms), ctxt2) = fold_map rules_of_prem hyps ctxt1 |>> split_list;
    val ctxt3 = if null hyps then ctxt1 else add_rrules run (rrss, asms) ctxt2;
    val Mark (s, e) = if null hyps then m1 else under_hyps m1;
  in (botc run r s e ctxt3 lt, lt, hyps, zs) end

(*one application of the taken rule a at the node's current term ct: the
  premises in the walk order; after one whose walk changed argument i, a new choice when
  the choice reads i, which ends the application when it gives another rule or none;
  then, when i is in restart_reads and the weakened mark is not due, the same rule anew
  from the last choice; else the weakened mark becomes due when i is in hyp_reads.
  start: a new start at a term; where it refuses, the application goes on and the weakened mark
  becomes due*)
and apply_one run rel entry (a: taken, report: report) spine ctxt ct start =
  let
    val _ = tick run Simp_Stats.Applications;
    val rule = #rule a;
    val (cf, cargs) = strip_args (length spine) ct;
    (*the arguments the rule does not read: their left-side variable at the current value*)
    val insts1 = unread_insts a cargs;
    val reads = reads_at rel entry;
    fun changed_args outs = map_filter (fn (i, (_, SOME _)) => SOME i | _ => NONE) outs;
    (*the term with the new values of the arguments walked so far*)
    fun current outs =
      fold (fn (i, ca) => fn cu =>
          Thm.apply cu
            (case AList.lookup (op =) outs i of
              SOME (_, SOME (_, _, value)) => value
            | _ => ca))
        (map_index I cargs) cf;
    (*the choice at the current term after a change of a read argument: the same rule,
      its instance with the merged report, which becomes the last choice; or the choice*)
    fun again outs =
      let
        val _ = tick run Simp_Stats.Reselections;
        val choice as (opt, rep') = select run rel entry ctxt (current outs);
        val same =
          (case opt of
            SOME c =>
              let val (b, dep) = same_choice run ctxt a c in
                if b then
                  SOME (c, {eq_matched = #eq_matched rep', rel_out = #rel_out rep',
                    dep = distinct (op =) (#dep rep' @ dep)})
                else NONE
              end
          | NONE => NONE);
      in (same, choice) end;
    (*the premises not entered: their new values are their old ones*)
    fun rest ps insts outs =
      fold (fn p: premise => fn (insts', outs') =>
          (Vars.update (#new p, nth cargs (#arg p)) insts',
            (#arg p, (nth spine (#arg p), NONE)) :: outs'))
        ps (insts, outs);
    (*the premises in the walk order: the new values, what each argument gives, the last
      choice lc (its instance and report), whether the weakened mark is due, and what
      starts next when the application ends before its last premise*)
    fun process [] insts outs lc due = (insts, outs, lc, due, NONE)
      | process ((p: premise, r) :: prs) insts outs lc due =
          let
            val i = #arg p;
            val v = nth cargs i;
            fun unchanged m =
              process prs (Vars.update (#new p, v) insts) ((i, (m, NONE)) :: outs) lc due;
            fun prem () =
              Thm.instantiate_beta_cterm (TVars.empty, insts)
                (Thm.cprem_of (#rthm (#typed a)) (#index p + 1));
            val (res, lt, hyps, zs) = enter_premise run p r prem v (nth spine i) ctxt;
            fun changed value proof eq m =
              let
                val insts' = Vars.update (#new p, value) insts;
                val outs' = (i, (wrap zs m, SOME (proof, eq, value))) :: outs;
                (*the application ends after this premise, then next starts*)
                fun stop next =
                  let val (insts'', outs'') = rest (map #1 prs) insts' outs'
                  in (insts'', outs'', lc, due, SOME next) end;
                (*the same rule, last chosen as lc': anew from lc', or the application
                  goes on; a refused start makes the weakened mark due*)
                fun same_rule lc' =
                  if member (op =) (#restart_reads rule) i andalso not due then
                    if start (current outs') then
                      (tick run Simp_Stats.Restarts; stop (SOME (#1 lc'), #2 lc'))
                    else process prs insts' outs' lc' true
                  else
                    process prs insts' outs' lc' (due orelse member (op =) (#hyp_reads rule) i);
              in
                if not (member (op =) reads i) then same_rule lc
                else
                  (case again outs' of
                    (SOME lc', _) => same_rule lc'
                  | (NONE, choice) =>
                      if start (current outs') then stop choice
                      else process prs insts' outs' lc true)
              end;
            fun no_hyp th =
              not (exists (fn h => member (op aconv) (Thm.hyps_of th) (Thm.term_of h)) hyps);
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
                          NONE => th
                        | SOME mb => Thm.implies_elim (#of_eq mb (lt, rhs)) th))
                      (if no_hyp th then SOME (th, zs) else NONE) m
                end
            | Steps (st, m) =>
                changed (fold_rev Thm.lambda_name zs (#rhs st))
                  (close_premise hyps zs (#thm st)) NONE m)
          end;
    val (insts, outs, (_, rep), due, next) =
      process (premise_rels a) insts1 [] (a, report) false;
    val spine' = map_index (fn (i, m) =>
      (case AList.lookup (op =) outs i of SOME (m', _) => m' | NONE => m)) spine;
    val changed = sort int_ord (changed_args outs);
    fun out i = AList.lookup (op =) outs i;
    val result =
      if null changed then same_plain
      else if
        forall (fn i =>
          (case out i of SOME (_, SOME (_, SOME _, _)) => true | _ => false)) changed
      then
        let
          val eqs =
            map_index (fn (i, v) =>
              (case out i of
                SOME (_, SOME (_, SOME e, _)) => abstracted e v
              | _ => Thm.reflexive v)) cargs;
        in
          tick run Simp_Stats.Combinations;
          Eq (fold (fn e => fn acc => Thm.combination acc e) eqs (Thm.reflexive cf),
            plain)
        end
      else
        rule_instance run ctxt a ct insts (fn p => fn r => fn prem =>
          (case out (#arg p) of
            SOME (_, SOME (pr, _, _)) => pr
          | _ => fill run p r prem (nth cargs (#arg p)) ctxt));
    (*one step of Simp_Steps per application that changed the term; not count_step: what the
      arguments gained was counted when they were rewritten*)
    val _ = if null changed then () else Simp_Steps.step ctxt;
  in
    (case next of
      NONE => Finished (result, spine', due, rep)
    | SOME choice => Stopped (result, spine', choice))
  end

and botc_fun run skel ext ctxt t0 ct =
  (case ext of
    Today => botc run NONE (skel_fun skel) Today ctxt ct
  | _ =>
      let val Mark (s, e) = know_fun run ctxt (Thm.term_of t0) skel ext
      in botc run NONE s e ctxt ct end)

and botc_arg run skel ext ctxt t0 cu =
  (case ext of
    Today => botc run NONE (skel_arg skel) Today ctxt cu
  | _ =>
      let val Mark (s, e) = know_arg run ctxt (Thm.term_of t0) skel ext
      in botc run NONE s e ctxt cu end)

(*today's descent: its arguments at \<equiv>, its result an \<equiv> theorem*)
and descent run skel ext congs h ts ctxt t0 =
  let
    fun appc () =
      let val (ct, cu) = Thm.dest_comb t0 in
        (case botc_fun run skel ext ctxt t0 ct of
          Eq (thm1, m1) =>
            (case botc_arg run skel ext ctxt t0 cu of
              Eq (thm2, m2) => Eq (Thm.combination thm1 thm2, app m1 m2)
            | Same m2 => Eq (Thm.combination thm1 (Thm.reflexive cu), app m1 m2)
            | Steps _ => raise Fail "appc")
        | Same m1 =>
            (case botc_arg run skel ext ctxt t0 cu of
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
          val thm = congc (#prover run ctxt) ctxt (#maxidx run) cong t0;
          val t = the_default t0 (Option.map Thm.rhs_of thm);
          val (cl, cr) = Thm.dest_comb t
            handle CTERM _ => Thm.dest_comb t0;  (*e.g. congproc has
              normalized such that head is removed from t*)
          val known = after_prover run ctxt skel ext cong t0 t;
          val r = of_option thm (spine_of known);
        in
          (case post_process run h (length ts) (Option.map #1 known) ctxt cl of
            NONE => r
          | SOME (thm', m') =>
              compose r (Eq (Thm.combination thm' (Thm.reflexive cr),
                app (unkept m') (last_of known))))
        end handle Pattern.MATCH => appc ()))
  end

(*the post-processing walk: never enters an argument; every leaf Kept when one is
  recorded*)
and post_process run h k leaves ctxt cl =
  let
    val r =
      (case leaves of
        SOME ms =>
          if exists (not o is_plain) ms then
            botc run NONE (list_comb (h, map_index (fn (i, _) => Var (("", i + 1), dummyT)) ms))
              (Env (fold_index (fn (i, m) =>
                Vars.update ((("", i + 1), dummyT), Mark (skel0, Kept m))) ms Vars.empty))
              ctxt cl
          else botc run NONE (list_comb (h, replicate k dVar)) Today ctxt cl
      | NONE => botc run NONE (list_comb (h, replicate k dVar)) Today ctxt cl);
  in
    (case r of
      Same _ => NONE
    | Eq (thm', m') => SOME (thm', m')
    | Steps _ => raise Fail "post_process")
  end

and impc run skel ext ctxt ct =
  let val (_, _, mutsimp) = #mode run in
    if mutsimp then mut_impc0 run [] [] ct skel ext [] [] ctxt
    else nonmut_impc run skel ext ct ctxt
  end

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


(*the one place where the traversal adds premises: the slot of the context describes
  its set of assumed propositions*)
and add_rrules run (rrss, asms) ctxt =
  let
    val asms' = map_filter I asms;
    val ctxt' = (fold o fold) insert_rrule rrss ctxt
      |> put_prems true asms' |> assume_records (map Thm.prop_of asms');
  in if is_some (#ext run) then assume_set run ctxt asms' ctxt' else ctxt' end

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
and rebuild run [] _ _ r _ _ _ = r
  | rebuild run (prem :: prems) (m :: ms) concl r (_ :: rrss) (_ :: asms) ctxt =
      let
        val ctxt' = add_rrules run (rev rrss, rev asms) ctxt;
        val concl' = Drule.mk_implies (prem, rhs_of concl r);
        val mc = imp_mark m (mark_of r);
      in
        (case #1 (rewritec run NONE NONE ctxt' concl' mc) of
          NONE =>
            rebuild run prems ms concl'
              (case r of
                Same _ => same mc
              | Eq (eq, _) => Eq (disch false prem eq, mc)
              | Steps _ => raise Fail "rebuild")
              rrss asms ctxt
        | SOME (Eq (eq', _), Mark (s, e), _) =>
            eq_then
              (fold (disch false) prems
                (case r of
                  Eq (eq, _) => Thm.transitive (disch false prem eq) eq'
                | _ => eq'))
              (mut_impc0 run (rev prems) (rev ms) (Thm.rhs_of eq') s e (rev rrss) (rev asms)
                ctxt)
        | SOME _ => raise Fail "rebuild")
      end

(*skel, ext: the knowledge of concl*)
and mut_impc0 run prems ms concl skel ext rrss asms ctxt =
  let
    val prems' = strip_imp_prems concl;
    val ((rrss', asms'), ctxt') = fold_map rules_of_prem prems' ctxt |>> split_list;
    val (ms', cm) =
      (case ext of
        Today => (replicate (length prems') fresh, fresh)
      | _ => imp_parts run ctxt (Thm.term_of concl) (length prems') skel ext);
  in
    mut_impc run (prems @ prems') (strip_imp_concl concl) cm (rrss @ rrss')
      (asms @ asms') (ms @ ms') [] [] [] [] [] ctxt' ~1 ~1
  end

(*cm: the knowledge of concl; ms, ms': the premises' marks, kept across rounds*)
and mut_impc run [] concl cm [] [] [] prems' rrss' asms' ms' eqns ctxt changed k =
    eq_opt_then (fold (fn (eq1, prem) => fn eq2 => transitive1 eq1
        (Option.map (disch false prem) eq2)) (eqns ~~ prems') NONE)
      (if changed > 0 then
         mut_impc run (rev prems') concl cm (rev rrss') (rev asms') (rev ms')
           [] [] [] [] [] ctxt ~1 changed
       else
         let
           val Mark (s, e) = under_hyps cm;
           val ctxt' = add_rrules run (rev rrss', rev asms') ctxt;
           val _ = #observe run (prems', concl) ctxt';
         in rebuild run prems' ms' concl (botc run NONE s e ctxt' concl) rrss' asms' ctxt end)

  | mut_impc run (prem :: prems) concl cm (rrs :: rrss) (asm :: asms) (m :: ms)
      prems' rrss' asms' ms' eqns ctxt changed k =
    let
      fun unchanged m' =
        mut_impc run prems concl cm rrss asms ms (prem :: prems')
          (rrs :: rrss') (asm :: asms') (m' :: ms') (NONE :: eqns) ctxt changed
          (if k = 0 then 0 else k - 1);
    in
      if k = 0 then unchanged m
      else
        let val Mark (s, e) = under_hyps m in
          (case botc run NONE s e (add_rrules run (rev rrss' @ rrss, rev asms' @ asms) ctxt) prem of
            Same m' => unchanged m'
          | Eq (eqn, m') =>
              let
                val prem' = Thm.rhs_of eqn;
                val tprems = map Thm.term_of prems;
                val i = 1 + fold Integer.max (map (fn p =>
                  find_index (fn q => q aconv p) tprems) (Thm.hyps_of eqn)) ~1;
                val ((rrs', asm'), ctxt') = rules_of_prem prem' ctxt;
              in
                mut_impc run prems concl cm rrss asms ms (prem' :: prems')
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
and nonmut_impc run skel ext ct ctxt =
  let
    val (simprem, useprem, _) = #mode run;
    val (prem, conc) = Thm.dest_implies ct;
    val parts =
      (case ext of
        Today => NONE
      | _ => SOME (imp_parts run ctxt (Thm.term_of ct) 1 skel ext));
    val pm = (case parts of SOME ([pm], _) => pm | _ => fresh);
    val cm = (case parts of SOME (_, cm) => cm | NONE => fresh);
    val r1 =
      if simprem then let val Mark (s, e) = under_hyps pm in botc run NONE s e ctxt prem end
      else (case ext of Today => same_plain | _ => Same fresh);
    val prem1 = rhs_of prem r1;
    val ctxt1 =
      if not useprem then ctxt
      else
        let val ((rrs, asm), ctxt') = rules_of_prem prem1 ctxt
        in add_rrules run ([rrs], [asm]) ctxt' end;
    val Mark (cs, ce) = under_hyps cm;
  in
    (case botc run NONE cs ce ctxt1 conc of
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

(*one call: its run; with extended rules, eq_conv starts another traversal of this call, sharing
  its cache*)
fun bottomc (mode, prover, maxidx, observe) ctxt0 ct =
  let
    val stats = Simp_Stats.get ctxt0;
    val stamp_ref = Procedure_Stamp.get ctxt0;
    (*rewrite_cterm_observed is the only caller*)
    val _ = Simp_Stats.tick stats Simp_Stats.Simp_Calls;
  in
    if Congtab.is_empty (ext_table (simpset_of ctxt0)) then
      try_botc
        {mode = mode, prover = prover, maxidx = maxidx, ext = NONE, stats = stats,
          stamp_ref = stamp_ref, observe = observe} ctxt0 ct
    else
      let
        val id = serial ();
        val cache = new_cache ();
        val compare = Config.get ctxt0 extended_cong_compare_choices;
        fun run_of stats : run =
          {mode = mode, prover = prover, maxidx = maxidx, stats = stats, stamp_ref = stamp_ref,
            observe = observe,
            ext = SOME {id = id, compare = compare, cache = cache,
              eq_conv = fn ctxt => try_botc (run_of (Simp_Stats.get ctxt)) ctxt,
              root_step = fn ctxt => closure_step (run_of (Simp_Stats.get ctxt)) ctxt}};
      in try_botc (run_of stats) (install_root cache id ctxt0) ct end
  end;


(* Meta-rewriting: rewrites t to u and returns the theorem t \<equiv> u *)

(*
  Parameters:
    mode = (simplify A,
            use A in simplifying B,
            use prems of B (if B is again a meta-impl.) to simplify A)
           when simplifying A \<Longrightarrow> B
    prover: how to solve premises in conditional rewrites and congruences
*)

fun rewrite_cterm_observed observe mode prover raw_ctxt raw_ct =
  let
    val _ = count_term raw_ctxt raw_ct;

    val ct = raw_ct
      |> Thm.transfer_cterm' raw_ctxt
      |> Thm.adjust_maxidx_cterm ~1;
    val maxidx = Thm.maxidx_of_cterm ct;

    val ctxt =
      raw_ctxt
      |> Variable.set_body true
      |> Context_Position.set_visible false
      |> start_records
      |> inc_simp_depth
      |> start_loop_detection (Context_Position.is_really_visible raw_ctxt)
      |> (fn ctxt => trace_invoke {depth = simp_depth ctxt, cterm = ct} ctxt);

    val _ =
      cond_tracing ctxt (fn () =>
        print_term ctxt "SIMPLIFIER INVOKED ON THE FOLLOWING TERM:" (Thm.term_of ct));
  in
    ct
    |> bottomc
      (mode, Option.map (Drule.flexflex_unique (SOME ctxt)) oo prover, maxidx, observe) ctxt
    |> Thm.solve_constraints
  end;

fun rewrite_cterm mode = rewrite_cterm_observed (K (K ())) mode;

(*The premises prems of an implication rewritten as rewrite_cterm (true, true, true) prover ctxt
  rewrites them before its conclusion, and the context in which it would rewrite the conclusion.

  Returned: the equation (prems ==> PROP ?X) == R of that call on prems ==> PROP ?X, ?X a
  variable above those of prems, with the call's steps and counters.  Its left side is exactly
  prems ==> PROP ?X, and it has no hypotheses from prems; a client may instantiate ?X.  With it,
  SOME ctxt' or NONE.

  SOME ctxt' where R is prems' ==> PROP ?X and the last step of mut_impc that rewrote ?X did so
  under prems'.  ctxt' is ctxt with prems' assumed as the simplifier assumes them in that step
  (add_rrules and the handlers): their rules, the premises in prems_of, and with extended rules
  the slot of the assumed propositions.  Premises with schematic variables stay in prems' but
  are not assumed.  ctxt' has the simp depth, the body mode and the visibility of ctxt; in the
  new trace (Simplifier_Trace) it keeps the call as parent, so later calls show under it.

  NONE: prems = []; or the conclusion of R is not ?X; or the premises of R are not those of the
  last step that rewrote ?X.

  Use: a conclusion C is rewritten in ctxt' only by a new call of rewrite_cterm, or a tactic that
  makes one, on ctxt' or on a context made from it by changes that leave the simpset alone but
  its solvers, subgoaler and loopers, and leave the slot alone; counters and other context data
  may change.  A counter opened later counts there only where it is inherited.  One
  simplification at a time, in one thread.

  Then: such a call with the prover given here, mode (true, true, true), and the subgoaler, the
  loopers and the options that the simplifier and that prover read from the context as ctxt has
  them (simp_depth_limit is one) rewrites C at the depth at which the call on prems ==> C
  rewrites it, and as under prems' there, up to variable indices, with two differences.  After a
  rewrite of an implication restarted the premises, that call has also rewritten C under the
  earlier premises.  Rules and procedures on an implication see prems' ==> PROP ?X, not
  prems' ==> C: in HOL a premise False does not close C here, and a C that becomes True is not
  collapsed with the premises.  With other changes that Use allows, the call is still sound but
  need not rewrite C as that call does.  C must not be an implication: its premises belong in
  prems.  Theorems made there may have premises of prems' among their hypotheses*)
fun rewrite_premises prover ctxt prems =
  let
    val maxidx = fold (Integer.max o Thm.maxidx_of_cterm) prems ~1;
    val x = Thm.cterm_of ctxt (Var (("X", maxidx + 1), propT));
    val last = Unsynchronized.ref NONE;
    fun observe (prems', concl) ctxt' =
      if Thm.term_of concl aconv Thm.term_of x then last := SOME (prems', ctxt') else ();
    val eq =
      rewrite_cterm_observed observe (true, true, true) prover ctxt (Drule.list_implies (prems, x));
    val Simpset ({depth, ...}, _) = simpset_of ctxt;
    fun as_in_ctxt ctxt' =
      ctxt'
      |> map_ss1' (fn (rules, ths, _) => (rules, ths, depth))
      |> Variable.restore_body ctxt
      |> Context_Position.restore_visible ctxt;
    fun of_step (prems', ctxt') =
      if Thm.term_of (Thm.rhs_of eq) aconv
        Logic.list_implies (rev (map Thm.term_of prems'), Thm.term_of x)
      then SOME (as_in_ctxt ctxt') else NONE;
  in (eq, Option.mapPartial of_step (! last)) end;

(*extended_cong: a run of its own for the conditions (the relation solvers)*)
fun prove_conditions prover raw_ctxt th =
  let
    val ctxt = start_records raw_ctxt;
    val cache = new_cache ();
    val id = serial ();
    fun run_of stats : run =
     {mode = (false, false, false),
      prover = fn ctxt' => Option.map (Drule.flexflex_unique (SOME ctxt')) o prover ctxt',
      maxidx = Thm.maxidx_of th,
      ext =
        SOME {id = id, compare = Config.get ctxt extended_cong_compare_choices, cache = cache,
          eq_conv = rewrite_cterm (false, false, false) prover,
          root_step = fn ctxt' => closure_step (run_of (Simp_Stats.get ctxt')) ctxt'},
      stats = stats, stamp_ref = Procedure_Stamp.get ctxt, observe = K (K ())};
  in
    discharge (run_of (Simp_Stats.get ctxt)) (install_root cache id ctxt) (Thm.nprems_of th) th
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
