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
      so a handler must give the same rules for the same theorem; del_simps_matching does not
      call them.  A simpset leaves out a rule that one of its own conditions gives already
      (A \<Longrightarrow> A \<equiv> True): for each condition A of a rule it calls the handlers on A \<Longrightarrow> A, and
      drops their context changes and exceptions.  mksimps and mksimps_context return all rules.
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
  (*Rules of the simpset by a pattern.  What is compared of a rule depends on the pattern:
      l, or l \<equiv> ?r with ?r not in l:  the left-hand side;
      l \<equiv> r:  the rule without its conditions;
      A1 \<Longrightarrow> ... \<Longrightarrow> An \<Longrightarrow> l \<equiv> r:  the whole rule.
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
  perm: bool};      (*the rewrite rule is permutative*)

fun trim_context_rrule ({thm, name, lhs, elhs, extra, fo, perm}: rrule) =
  {thm = Thm.trim_context thm, name = name, lhs = lhs, elhs = Thm.trim_context_cterm elhs,
    extra = extra, fo = fo, perm = perm};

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

fun mk_rrule2 {thm, name, lhs, elhs, perm} =
  let
    val t = Thm.term_of elhs;
    val fo = Pattern.first_order t orelse not (Pattern.pattern t);
    val extra = rrule_extra_vars elhs thm;
  in {thm = thm, name = name, lhs = lhs, elhs = elhs, extra = extra, fo = fo, perm = perm} end;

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
    depth: simp_depth, exceeded flag, and the records of simp_conditions_once;
    congs: association list of congruence rules and
           a list of `weak' congruence constants.
           A congruence is `weak' if it avoids normalization of some argument.
    procs: simplification procedures indexed via discrimination net
      simprocs: functions that prove rewrite rules on the fly;
      congprocs: functions that prove congruence rules on the fly;
    mk_rews:
      mk: turn simplification thms into rewrite rules (and update context);
      mk_handlers: mksimps handlers indexed via discrimination net, tried before mk;
      mk_cong: prepare congruence rules;
      mk_sym: turn \<equiv> around;
      mk_eq_True: turn P into P \<equiv> True;
    term_ord: for ordered rewriting;*)

datatype simpset =
  Simpset of
   {rules: rrule Net.net,
    prems: thm list,
    depth: int * bool Unsynchronized.ref * condition_records option} *
   {congs: thm Congtab.table * cong_name list,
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
    solvers: solver list * solver list};

fun internal_ss (Simpset (_, ss2)) = ss2;

fun make_ss1 (rules, prems, depth) = {rules = rules, prems = prems, depth = depth};

fun map_ss1 f {rules, prems, depth} = make_ss1 (f (rules, prems, depth));

fun make_ss2 (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers) =
  {congs = congs, procs = procs, mk_rews = mk_rews, term_ord = term_ord,
    subgoal_tac = subgoal_tac, loop_tacs = loop_tacs, solvers = solvers};

fun map_ss2 f {congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers} =
  make_ss2 (f (congs, procs, mk_rews, term_ord, subgoal_tac, loop_tacs, solvers));

fun make_simpset (args1, args2) = Simpset (make_ss1 args1, make_ss2 args2);

fun map_mk_handlers f {mk, mk_handlers, mk_cong, mk_sym, mk_eq_True, reorient} =
  {mk = mk, mk_handlers = f mk_handlers, mk_cong = mk_cong, mk_sym = mk_sym,
    mk_eq_True = mk_eq_True, reorient = reorient};

fun dest_simps (Simpset ({rules, ...}, _)) =
  Net.entries rules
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

fun init_ss depth mk_rews term_ord subgoal_tac solvers =
  make_simpset ((Net.empty, [], depth),
    ((Congtab.empty, []), (Net.empty, Net.empty), mk_rews, term_ord, subgoal_tac, [], solvers));

fun default_mk_sym _ th = SOME (th RS Drule.symmetric_thm);

val empty_ss =
  init_ss (0, Unsynchronized.ref false, NONE)
    {mk = fn th => pair (if can Logic.dest_equals (Thm.concl_of th) then [th] else []),
      mk_handlers = Net.empty,
      mk_cong = K I,
      mk_sym = default_mk_sym,
      mk_eq_True = K (K NONE),
      reorient = default_reorient}
    Term_Ord.term_ord (K (K no_tac)) ([], []);


(* merge *)  (*NOTE: ignores some fields of 2nd simpset*)

fun merge_ss (ss1, ss2) =
  if pointer_eq (ss1, ss2) then ss1
  else
    let
      val Simpset ({rules = rules1, prems = prems1, depth = depth1},
       {congs = (congs1, weak1), procs = (simprocs1, congprocs1), mk_rews = mk_rews1, term_ord,
        subgoal_tac, loop_tacs = loop_tacs1, solvers = (unsafe_solvers1, solvers1)}) = ss1;
      val Simpset ({rules = rules2, prems = prems2, depth = depth2},
       {congs = (congs2, weak2), procs = (simprocs2, congprocs2), mk_rews = mk_rews2,
        loop_tacs = loop_tacs2, solvers = (unsafe_solvers2, solvers2), ...}) = ss2;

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
    in
      make_simpset ((rules', prems', depth'), ((congs', weak'), (simprocs', congprocs'),
        mk_rews', term_ord, subgoal_tac, loop_tacs', (unsafe_solvers', solvers')))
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

val clear_simpset =
  map_ss' (fn Simpset ({depth, ...}, {mk_rews, term_ord, subgoal_tac, solvers, ...}) =>
    let
      val mk_rews' =
        mk_rews |> map_mk_handlers
          (remove_mksimps_entries (fn {kept_by_clear_simpset, ...} => not kept_by_clear_simpset));
    in init_ss depth mk_rews' term_ord subgoal_tac solvers end);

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

fun add_prems ths =
  map_ss1' (fn (rules, prems, depth) => (rules, ths @ prems, depth));

(*premises that assume their own proposition, unlike proved facts put by add_prems*)
fun assumed_prems ctxt =
  prems_of ctxt |> filter (fn prem =>
    member (op aconv) (Thm.hyps_of prem) (Thm.prop_of prem));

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
      in [{thm = eq_True, name = name, lhs = lhs, elhs = elhs, perm = false}] end);

(*create the rewrite rule and possibly also the eq_True variant,
  in case there are extra vars on the rhs*)
fun rrule_eq_True ctxt thm name lhs elhs rhs thm2 =
  let val rrule = {thm = thm, name = name, lhs = lhs, elhs = elhs, perm = false} in
    if rewrite_rule_extra_vars [] lhs rhs then
      mk_eq_True ctxt (thm2, name) @ [rrule]
    else [rrule]
  end;

fun mk_rrule ctxt (thm, name) =
  let val (prems, lhs, elhs, rhs, perm) = decomp_simp thm in
    if perm then [{thm = thm, name = name, lhs = lhs, elhs = elhs, perm = true}]
    else
      (*weak test for loops*)
      if rewrite_rule_extra_vars prems lhs rhs orelse is_Var (Thm.term_of elhs)
      then mk_eq_True ctxt (thm, name)
      else if Thm.term_of elhs aconv Envir.eta_contract rhs then []  (*t \<equiv> t*)
      else rrule_eq_True ctxt thm name lhs elhs rhs thm
  end |> map (fn {thm, name, lhs, elhs, perm} =>
    {thm = Thm.trim_context thm, name = name, lhs = lhs,
      elhs = Thm.trim_context_cterm elhs, perm = perm});

fun orient_rrule ctxt (thm, name) =
  let
    val (prems, lhs, elhs, rhs, perm) = decomp_simp thm;
    val {reorient, mk_sym, ...} = get_mk_rews ctxt;
  in
    if perm then [{thm = thm, name = name, lhs = lhs, elhs = elhs, perm = true}]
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

(*the first matching handler returning SOME gives the rules, otherwise the mksimps function*)
fun mksimps_context thm ctxt =
  let val {mk, mk_handlers, ...} = get_mk_rews ctxt in
    if Net.is_empty mk_handlers then mk thm ctxt
    else
      let
        val thy = Proof_Context.theory_of ctxt;
        val thm' = Variable.gen_all ctxt thm;
        val concl = Envir.eta_contract (Thm.concl_of thm');
        fun call [] = NONE
          | call entries =
              let val thm'' = Thm.adjust_maxidx_thm ~1 thm'
              in get_first (fn {handler, ...}: mksimps_entry => handler ctxt thm'') entries end;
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
    val rews' = (if sym then rews RL [Drule.symmetric_thm] else rews) |> leave_out_given ctxt;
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


(* rules by a pattern *)

(*("??.unknown", 0): Thm.get_name_hint of a theorem without a name*)
fun is_unnamed name = Thm_Name.is_empty name orelse name = ("??.unknown", 0);

local

(*the term that rules are compared with, the matching rules, and the others that may unify, each rule
  with the part of it that is compared*)
fun partition_rrules ctxt raw_pat =
  let
    val thy = Proof_Context.theory_of ctxt;
    val Simpset ({rules, ...}, _) = simpset_of ctxt;
    val raw_pat' = Envir.beta_eta_contract raw_pat;
    fun compare_lhs lhs = (lhs, lhs, fn {elhs, ...}: rrule => Thm.term_of elhs);
    fun compare_prop lhs part =
      (raw_pat', lhs, fn {thm, ...}: rrule => Envir.eta_contract (part (Thm.prop_of thm)));
    val (pat, lhs, part) =
      (case Logic.strip_horn raw_pat' of
        ([], Const ("Pure.eq", _) $ l $ r) =>
          if is_Var r andalso not (Logic.occs (r, l)) then compare_lhs l
          else compare_prop l Logic.strip_imp_concl
      | (_, Const ("Pure.eq", _) $ l $ _) => compare_prop l I
      | _ => compare_lhs raw_pat');
    val (matching, others) =
      map (fn rrule => (rrule, part rrule)) (Net.unify_term rules lhs)
      |> List.partition (fn (_, t) => Pattern.matches thy (pat, t));
  in (pat, matching, others) end;

fun unifies ctxt pat =
  let
    val thy = Proof_Context.theory_of ctxt;
    val context =
      Context.Proof (ctxt
        |> Config.put Unify.search_bound 0  (*guess no function*)
        |> Context_Position.set_visible false);
    val inc = maxidx_of_term pat + 1;
    fun unifiers t =
      Envir.empty (Int.max (inc, maxidx_of_term t))
      |> Pattern.unify_types context (fastype_of pat, fastype_of t)
      |> (fn env => Unify.unifiers (context, env, [(pat, t)]));
  in
    fn t =>
      Pattern.matches thy (t, pat) orelse
      (is_some (Seq.pull (unifiers (Logic.incr_indexes ([], inc) t))) handle Pattern.Unif => false)
  end;

fun dest_rrule ({name, thm, ...}: rrule, _: term) =
  (if is_unnamed name then Thm_Name.empty else name, thm);

in

fun simps_matching ctxt pat = map dest_rrule (#2 (partition_rrules ctxt pat));

fun simps_unifying ctxt raw_pat =
  let val (pat, matching, others) = partition_rrules ctxt raw_pat
  in apply2 (map dest_rrule) (matching, filter (unifies ctxt pat o #2) others) end;

fun del_simps_matching pat ctxt =
  (case #2 (partition_rrules ctxt pat) of
    [] =>
     (cond_warning ctxt (fn () =>
        print_term ctxt "No rewrite rule in simpset matches the pattern:"
          (Term.show_dummy_patterns pat));
      ctxt)
  | matching => fold (del_rrule false o #1) matching ctxt);

end;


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
fun mksimps ctxt thm = #1 (mksimps_context thm ctxt);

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
    else [mk_rrule2 {thm = thm', name = Thm_Name.empty, lhs = lhs, elhs = elhs, perm = false}]
  end;


(* loop detection *)

(*A rewrite step at the root of a term u (a rule or simproc instance applied by rewritec) is in
  progress while the simplifier simplifies its result.  A step made at u while a step at u is in
  progress starts a computation that contains itself, which does not end, if

  - u is the same term, names of bound variables included, at the same relation, under the same
    simpset value and the same fixed variables; and
  - since the simplifier began to look for the rule of the earlier step, no simproc and no
    congproc has given a rule, in this call or, on a context derived from that of this call, in
    one started inside it.  Such a procedure may have a state and give no rule the next time.

  This assumes, within one call: a function that the simplifier was given (a simproc, congproc,
  solver, subgoaler, looper, mksimps function or handler, the term order), called twice on the
  same arguments, answers the second time as the first, and no simproc or congproc gives a rule
  inside, if none has given one, in the sense of the second point, since the first call began.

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

(*a rewrite step of rewritec from t1 to t2 at the relation rel, in a visit given t; began: the
  procedure_stamp before rewritec, so that a step in whose search a procedure gave a rule holds
  for no later one.  continue with a context that has it in progress, which then simplifies t2
  (the same cterm); leave (): what the visit gives if its step is not made*)
fun rewrite_step ctxt rel t t1 t2 began source prop continue leave =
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
                find_first (fn s => #term s = u andalso #rel s = rel)
                  (Hashed_Termtab.lookup_list index key);
            in
              (case found of
                NONE =>
                  let
                    val id = (case steps of [] => 0 | s :: _ => #id s + 1);
                    val first = if continuing then #first (hd steps) else id;
                    val step =
                      {id = id, first = first, rel = rel, term = u, name = name, prop = prop};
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
  from ct to ct' adds; parts that are not visited cost time too*)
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
   (Simpset ({rules = rules1, prems = prems1, ...}, {congs = congs1, procs = procs1,
      mk_rews = mk_rews1, term_ord = term_ord1, subgoal_tac = subgoal_tac1,
      loop_tacs = loop_tacs1, ...}),
    Simpset ({rules = rules2, prems = prems2, ...}, {congs = congs2, procs = procs2,
      mk_rews = mk_rews2, term_ord = term_ord2, subgoal_tac = subgoal_tac2,
      loop_tacs = loop_tacs2, ...})) =
  pointer_eq (rules1, rules2) andalso pointer_eq (prems1, prems2) andalso
  pointer_eq (congs1, congs2) andalso pointer_eq (procs1, procs2) andalso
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
        if not (same_simpset (apply2 simpset_of (context, ctxt))) then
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

(*
  Rewriting -- we try in order:
    (1) beta reduction
    (2) unconditional rewrite rules
    (3) conditional rewrite rules
    (4) simplification procedures

  IMPORTANT: rewrite rules must not introduce new Vars or TVars!
*)

fun rewritec (prover, maxt) ctxt t =
  let
    val Simpset ({rules, ...}, {congs, procs = (simprocs, congprocs), term_ord, ...}) =
      simpset_of ctxt;
    val eta_thm = Thm.eta_conversion t;
    val eta_t' = Thm.rhs_of eta_thm;
    val eta_t = Thm.term_of eta_t';
    fun rew rrule =
      let
        val {thm = thm0, name, lhs, elhs = elhs0, extra, fo, perm} = rrule;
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
            if exceeds_simp_depth_limit ctxt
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

    (*a rule instance applied, given or made by a simproc, is one step of Simp_Steps*)
    fun rews [] = NONE
      | rews ((rrule as {name, ...}: rrule) :: rrules) =
          let val opt = rew rrule handle Pattern.MATCH => NONE in
            (case opt of
              NONE => rews rrules
            | SOME (thm, skel) =>
                (count_step ctxt t (Thm.rhs_of thm); SOME (thm, skel, By_Rule name)))
          end;

    fun sort_rrules rrs =
      let
        fun is_simple ({thm, ...}: rrule) =
          (case Thm.prop_of thm of
            Const ("Pure.eq", _) $ _ $ _ => true
          | _ => false);
        fun sort [] (re1, re2) = re1 @ re2
          | sort (rr :: rrs) (re1, re2) =
              if is_simple rr
              then sort rrs (rr :: re1, re2)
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
                   (case rews (mk_procrule ctxt raw_thm) of
                     NONE =>
                      (cond_tracing ctxt (fn () =>
                         print_term ctxt ("IGNORED result of simproc " ^ quote name ^
                             " -- does not match") (Thm.term_of t));
                       proc_rews ps)
                   | some => some))
              end))
          else proc_rews ps;
  in
    (case eta_t of
      Abs _ $ _ =>
        let
          val thm = Thm.transitive eta_thm (Thm.beta_conversion false eta_t');
          val _ = count_growth ctxt t (Thm.rhs_of thm);
        in SOME (thm, skel0, By_Beta) end
    | _ =>
      (case rews (sort_rrules (Net.match_term rules eta_t)) of
        NONE => proc_rews (Net.match_term simprocs eta_t)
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

fun app_congprocs ctxt ct =
  let
    val thy = Proof_Context.theory_of ctxt;
    val Simpset (_, {procs = (_, congprocs), ...}) = simpset_of ctxt;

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

fun transitive2 thm = transitive1 (SOME thm);
fun transitive3 thm = transitive1 thm o SOME;

fun bottomc ((simprem, useprem, mutsimp), prover, maxidx, stamp_ref) =
  let
    (*the steps of rewritec go through rewrite_step: the loop detection; stamp_ref: the
      Procedure_Stamp of the call*)
    fun botc skel ctxt t =
      if is_Var skel then NONE
      else
        let
          val thm1 = subc skel ctxt t;
          val t1 = (case thm1 of SOME th1 => Thm.rhs_of th1 | NONE => t);
          val began = Option.map ! stamp_ref;
        in
          (case rewritec (prover, maxidx) ctxt t1 of
            SOME (thm2, skel2, source) =>
              let
                val t2 = Thm.rhs_of thm2;
                val thm12 = (case thm1 of SOME th1 => Thm.transitive th1 thm2 | NONE => thm2);
              in
                rewrite_step ctxt NONE t t1 t2 began source
                  (fn () => Thm.prop_of thm2)
                  (fn ctxt' => transitive2 thm12 (botc skel2 ctxt' t2)) (fn () => thm1)
              end
          | NONE => thm1)
        end

    and try_botc ctxt t =
      (case botc skel0 ctxt t of
        SOME trec1 => trec1
      | NONE => Thm.reflexive t)

    and subc skel ctxt t0 =
        let
          val _ = Simp_Visits.step ctxt;  (*a visit*)
          val Simpset (_, {congs, ...}) = simpset_of ctxt;
        in
          (case Thm.term_of t0 of
              Abs (a, _, _) =>
                let val ((v, t'), ctxt') = Variable.dest_abs_cterm t0 ctxt in
                  (case botc (skel_body skel) ctxt' t' of
                    SOME thm => SOME (Thm.abstract_rule a v thm)
                  | NONE => NONE)
                end
            | t $ _ =>
              (case t of
                Const ("Pure.imp", _) $ _  => impc t0 ctxt
              | Abs _ =>
                  let
                    val thm = Thm.beta_conversion false t0;
                    val _ = count_growth ctxt t0 (Thm.rhs_of thm);
                  in
                    (case subc skel0 ctxt (Thm.rhs_of thm) of
                      NONE => SOME thm
                    | SOME thm' => SOME (Thm.transitive thm thm'))
                  end
              | _  =>
                  let
                    fun appc () =
                      let val (ct, cu) = Thm.dest_comb t0 in
                        (case botc (skel_fun skel) ctxt ct of
                          SOME thm1 =>
                            (case botc (skel_arg skel) ctxt cu of
                              SOME thm2 => SOME (Thm.combination thm1 thm2)
                            | NONE => SOME (Thm.combination thm1 (Thm.reflexive cu)))
                        | NONE =>
                            (case botc (skel_arg skel) ctxt cu of
                              SOME thm1 => SOME (Thm.combination (Thm.reflexive ct) thm1)
                            | NONE => NONE))
                      end;

                    val (h, ts) = strip_comb t;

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
                          val dVar = Var (("", 0), dummyT);
                          val skel = list_comb (h, replicate (length ts) dVar);
                        in
                          (case botc skel ctxt cl of
                            NONE => thm
                          | SOME thm' => transitive3 thm (Thm.combination thm' (Thm.reflexive cr)))
                        end handle Pattern.MATCH => appc ()))
                  end)
            | _ => NONE)
        end
    and impc ct ctxt =
      if mutsimp then mut_impc0 [] ct [] [] ctxt
      else nonmut_impc ct ctxt

    and rules_of_prem prem ctxt =
      if maxidx_of_term (Thm.term_of prem) <> ~1
      then
       (cond_tracing ctxt (fn () =>
          print_term ctxt "Cannot add premise as rewrite rule because it contains (type) unknowns:"
            (Thm.term_of prem));
        (([], NONE), ctxt))
      else
        let
          val (asm, ctxt') = Thm.assume_hyps prem ctxt;
          val (rews, ctxt'') = extract_safe_rrules asm ctxt';
        in ((rews, SOME asm), ctxt'') end

    and add_rrules (rrss, asms) ctxt =
      let val prems = map_filter I asms in
        (fold o fold) insert_rrule rrss ctxt
        |> add_prems prems
        |> assume_records (map Thm.prop_of prems)
      end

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

    and rebuild [] _ _ _ _ eq = eq
      | rebuild (prem :: prems) concl (_ :: rrss) (_ :: asms) ctxt eq =
          let
            val ctxt' = add_rrules (rev rrss, rev asms) ctxt;
            val concl' =
              Drule.mk_implies (prem, the_default concl (Option.map Thm.rhs_of eq));
            val dprem = Option.map (disch false prem);
          in
            (case rewritec (prover, maxidx) ctxt' concl' of
              NONE => rebuild prems concl' rrss asms ctxt (dprem eq)
            | SOME (eq', _, _) =>
                transitive2 (fold (disch false) prems (the (transitive3 (dprem eq) eq')))
                  (mut_impc0 (rev prems) (Thm.rhs_of eq') (rev rrss) (rev asms) ctxt))
          end

    and mut_impc0 prems concl rrss asms ctxt =
      let
        val prems' = strip_imp_prems concl;
        val ((rrss', asms'), ctxt') = fold_map rules_of_prem prems' ctxt |>> split_list;
      in
        mut_impc (prems @ prems') (strip_imp_concl concl) (rrss @ rrss')
          (asms @ asms') [] [] [] [] ctxt' ~1 ~1
      end

    and mut_impc [] concl [] [] prems' rrss' asms' eqns ctxt changed k =
        transitive1 (fold (fn (eq1, prem) => fn eq2 => transitive1 eq1
            (Option.map (disch false prem) eq2)) (eqns ~~ prems') NONE)
          (if changed > 0 then
             mut_impc (rev prems') concl (rev rrss') (rev asms')
               [] [] [] [] ctxt ~1 changed
           else rebuild prems' concl rrss' asms' ctxt
             (botc skel0 (add_rrules (rev rrss', rev asms') ctxt) concl))

      | mut_impc (prem :: prems) concl (rrs :: rrss) (asm :: asms)
          prems' rrss' asms' eqns ctxt changed k =
        (case (if k = 0 then NONE else botc skel0 (add_rrules
          (rev rrss' @ rrss, rev asms' @ asms) ctxt) prem) of
            NONE => mut_impc prems concl rrss asms (prem :: prems')
              (rrs :: rrss') (asm :: asms') (NONE :: eqns) ctxt changed
              (if k = 0 then 0 else k - 1)
        | SOME eqn =>
            let
              val prem' = Thm.rhs_of eqn;
              val tprems = map Thm.term_of prems;
              val i = 1 + fold Integer.max (map (fn p =>
                find_index (fn q => q aconv p) tprems) (Thm.hyps_of eqn)) ~1;
              val ((rrs', asm'), ctxt') = rules_of_prem prem' ctxt;
            in
              mut_impc prems concl rrss asms (prem' :: prems')
                (rrs' :: rrss') (asm' :: asms')
                (SOME (fold_rev (disch true)
                  (take i prems)
                  (Drule.imp_cong_rule eqn (Thm.reflexive (Drule.list_implies
                    (drop i prems, concl))))) :: eqns)
                ctxt' (length prems') ~1
            end)

    (*legacy code -- only for backwards compatibility*)
    and nonmut_impc ct ctxt =
      let
        val (prem, conc) = Thm.dest_implies ct;
        val thm1 = if simprem then botc skel0 ctxt prem else NONE;
        val prem1 = the_default prem (Option.map Thm.rhs_of thm1);
        val ctxt1 =
          if not useprem then ctxt
          else
            let val ((rrs, asm), ctxt') = rules_of_prem prem1 ctxt
            in add_rrules ([rrs], [asm]) ctxt' end;
      in
        (case botc skel0 ctxt1 conc of
          NONE =>
            (case thm1 of
              NONE => NONE
            | SOME thm1' => SOME (Drule.imp_cong_rule thm1' (Thm.reflexive conc)))
        | SOME thm2 =>
            let val thm2' = disch false prem1 thm2 in
              (case thm1 of
                NONE => SOME thm2'
              | SOME thm1' =>
                 SOME (Thm.transitive (Drule.imp_cong_rule thm1' (Thm.reflexive conc)) thm2'))
            end)
      end;

  in try_botc end;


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
      (mode, Option.map (Drule.flexflex_unique (SOME ctxt)) oo prover, maxidx,
        Procedure_Stamp.get ctxt) ctxt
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
