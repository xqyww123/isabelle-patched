(*  Title:      Pure/simplifier.ML
    Author:     Tobias Nipkow and Markus Wenzel, TU Muenchen

Generic simplifier, suitable for most logics (see also
raw_simplifier.ML for the actual meta-level rewriting engine).
*)

signature BASIC_SIMPLIFIER =
sig
  val simp_tac: Proof.context -> int -> tactic
  val asm_simp_tac: Proof.context -> int -> tactic
  val full_simp_tac: Proof.context -> int -> tactic
  val asm_lr_simp_tac: Proof.context -> int -> tactic
  val asm_full_simp_tac: Proof.context -> int -> tactic
  val safe_simp_tac: Proof.context -> int -> tactic
  val safe_asm_simp_tac: Proof.context -> int -> tactic
  val safe_full_simp_tac: Proof.context -> int -> tactic
  val safe_asm_lr_simp_tac: Proof.context -> int -> tactic
  val safe_asm_full_simp_tac: Proof.context -> int -> tactic
  val simplify: Proof.context -> thm -> thm
  val asm_simplify: Proof.context -> thm -> thm
  val full_simplify: Proof.context -> thm -> thm
  val asm_lr_simplify: Proof.context -> thm -> thm
  val asm_full_simplify: Proof.context -> thm -> thm
end;

signature SIMPLIFIER =
sig
  include BASIC_SIMPLIFIER
  include RAW_SIMPLIFIER
  val attrib: (thm -> Proof.context -> Proof.context) -> attribute
  val simp_add: attribute
  val simp_del: attribute
  val simp_flip: attribute
  val cong_add: attribute
  val cong_del: attribute
  val check_simproc: Proof.context -> xstring * Position.T -> string * simproc
  val the_simproc: Proof.context -> string -> simproc
  val make_simproc: Proof.context ->
    {name: string, kind: proc_kind, lhss: term list, proc: morphism -> proc, identifier: thm list} ->
    simproc
  type ('a, 'b, 'c) simproc_spec =
    {passive: bool, name: binding, kind: proc_kind, lhss: 'a list, proc: 'b, identifier: 'c}
  val read_simproc_spec: Proof.context ->
    (string, 'b, 'c) simproc_spec -> (term, 'b, 'c) simproc_spec
  val define_simproc: (term, morphism -> proc, thm list) simproc_spec -> local_theory ->
    simproc * local_theory
  val simproc_setup: (term, morphism -> proc, thm list) simproc_spec -> simproc
  val simproc_setup_cmd: (string, morphism -> proc, thm list) simproc_spec -> simproc
  val simproc_setup_command: (local_theory -> local_theory) parser
  val pretty_simpset: bool -> Proof.context -> Pretty.T
  (*read_simp_pattern: a pattern for simps_matching etc.  = (the equality of the object logic) at
    the top of the conclusion is read as \<equiv>, and A \<Longrightarrow> c, where c is no equation, as A \<Longrightarrow> c \<equiv> _.*)
  val read_simp_pattern: Proof.context -> string -> term
  (*the rules by such a pattern: the matching ones, then the others that unify; only the matching
    ones; all that unify*)
  val pretty_simps: Proof.context -> term -> Pretty.T
  val pretty_simps_matching: Proof.context -> term -> Pretty.T
  val pretty_simps_unifying: Proof.context -> term -> Pretty.T
  val set_mksimps: (Proof.context -> thm -> thm list) -> Proof.context -> Proof.context
  val rewrite: Proof.context -> conv
  val asm_rewrite: Proof.context -> conv
  val full_rewrite: Proof.context -> conv
  val asm_lr_rewrite: Proof.context -> conv
  val asm_full_rewrite: Proof.context -> conv
  (*extended_cong: the prover that the simplification tactics on ctxt (simp_tac,
    asm_full_simp_tac and the others) give the simplifier: the subgoaler with the unsafe solvers
    of ctxt, in their order*)
  val simp_tac_prover: Proof.context -> Proof.context -> thm -> thm option
  (*extended_cong: the first rewriting of asm_full_simp_tac ctxt on a subgoal prems ==> C without
    parameters, up to C: Raw_Simplifier.rewrite_premises on Concept.simp_entry ctxt, with
    simp_tac_prover of that context*)
  val asm_full_simp_premises: Proof.context -> cterm list -> thm * Proof.context option
  val cong_modifiers: Method.modifier parser list
  val simp_modifiers': Method.modifier parser list
  val simp_modifiers: Method.modifier parser list
  val method_setup: Method.modifier parser list -> theory -> theory
  val unsafe_solver_tac: Proof.context -> int -> tactic
  val unsafe_solver: solver
  val safe_solver_tac: Proof.context -> int -> tactic
  val safe_solver: solver
  val prune_params_tac: Proof.context -> tactic
  (*extended_cong: a theorem read as a congruence rule; the relation argument, if any, as
    [cong "R"] reads it, registered or not: as written, or as the kernel has it ('a => 'a => prop)*)
  datatype cong_reading =
      Ordinary                  (*neither an extended rule nor a reflexivity theorem; not checked*)
    | Reflexivity of term       (*C \<Longrightarrow> R x x: the relation R*)
    | Extended of ext_cong      (*checked*)
    | Refused of string         (*a failed check, with its message*)
  val read_cong: Proof.context -> term option -> thm -> cong_reading
  (*the relation of [cong "R"] read from the text R as the attribute reads it, in the form that
    read_cong takes; ERROR where the text does not read*)
  val read_cong_relation: Proof.context -> string -> term
  (*[cong "R"] with the relation R given as a term (HOL's [simplifier_relation])*)
  val cong_named: term -> attribute
  (*the relations Rs and the theorem th as the texts print them, the variables of all of them
    named as fixed ones*)
  val relation_texts: Proof.context -> thm -> term list -> string list * string
  (*the rule read from the theorem as read_cong reads it, declared as the last of its head;
    NONE: nothing added; never an error or a warning*)
  val add_extended_cong: term option -> thm -> Context.generic -> Context.generic option
  val del_extended_cong: term option -> thm -> Context.generic -> Context.generic
  (*covers_extended_cong ctxt opt_R general copy: general does at copy's left side what copy
    does, so concept need not import copy; both are read under opt_R, so a relation given must
    fit both, as the general rule's does; false unless both are extended congruence rules*)
  val covers_extended_cong: Proof.context -> term option -> thm -> thm -> bool
  (*extended_cong: the kind of a reasoning rule, for the declaration that fits it: [trans],
    [sym], [cong "R"], [cong entailment], [cong]; each relation as written in [cong "R"]; read
    by the shape, registered or not, with what the declaration lacks here: a reflexivity
    theorem a fitting transitivity rule, an extended rule its unregistered relations, an
    entailment the registration of its conclusion's relation*)
  datatype rule_kind =
      Transitivity_Rule of term
    | Symmetry_Rule of term
    | Reflexivity_Rule of term * {transitivity: bool}
    | Extended_Rule of term * {unregistered: term list}
    | Entailment_Rule of term * {registered: bool}
    | Ordinary_Rule
    | Other_Theorem
  val rule_kind: Proof.context -> thm -> rule_kind
end;

structure Simplifier: SIMPLIFIER =
struct

open Raw_Simplifier;


(** declarations **)

fun set_mksimps mk = set_mksimps_context (fn thm => fn ctxt => (mk ctxt thm, ctxt));


(* attributes *)

fun attrib f = Thm.declaration_attribute (map_simpset o f);

val simp_add = attrib add_simp;
val simp_del = attrib del_simp;
val cong_add = attrib add_cong;
val cong_del = attrib del_cong;


(** named simprocs **)

structure Simprocs = Generic_Data
(
  type T = simproc Name_Space.table;
  val empty : T = Name_Space.empty_table "simproc";
  fun merge data : T = Name_Space.merge_tables data;
);


(* get simprocs *)

val get_simprocs = Simprocs.get o Context.Proof;

val the_simproc = Name_Space.get o get_simprocs;
fun check_simproc ctxt = Name_Space.check (Context.Proof ctxt) (get_simprocs ctxt);

val _ = Theory.setup
  (ML_Antiquotation.value_embedded \<^binding>\<open>simproc\<close>
    (Args.context -- Scan.lift Parse.embedded_position >> (fn (ctxt, name) =>
      "Simplifier.the_simproc ML_context " ^ ML_Syntax.print_string (#1 (check_simproc ctxt name)))));


(* define simprocs *)

fun make_simproc ctxt {name, lhss, kind, proc, identifier} =
  let
    val ctxt' = fold Proof_Context.augment lhss ctxt;
    val lhss' = Variable.export_terms ctxt' ctxt lhss;
  in
    cert_simproc (Proof_Context.theory_of ctxt)
      {name = name, kind = kind, lhss = lhss', proc = Morphism.entity proc, identifier = identifier}
  end;

type ('a, 'b, 'c) simproc_spec =
  {passive: bool, name: binding, kind: proc_kind, lhss: 'a list, proc: 'b, identifier: 'c};

fun read_simproc_spec ctxt {passive, name, kind, lhss, proc, identifier} =
  let
    val lhss' =
      Syntax.read_terms ctxt lhss handle ERROR msg =>
        error (msg ^ Position.here_list (map Syntax.read_input_pos lhss));
  in
    {passive = passive, name = name, kind = kind, lhss = lhss', proc = proc, identifier = identifier}
  end;

fun define_simproc {passive, name, kind, lhss, proc, identifier} lthy =
  let
    val simproc0 =
      make_simproc lthy
        {name = Local_Theory.full_name lthy name,
          kind = kind, lhss = lhss, proc = proc, identifier = identifier};
  in
    lthy |> Local_Theory.declaration {syntax = false, pervasive = false, pos = Binding.pos_of name}
      (fn phi => fn context =>
        let
          val name' = Morphism.binding phi name;
          val simproc' = simproc0 |> transform_simproc phi |> trim_context_simproc;
        in
          context
          |> Simprocs.map (#2 o Name_Space.define context true (name', simproc'))
          |> not passive ? map_simpset (add_proc simproc')
        end)
    |> pair simproc0
  end;


(* simproc_setup with concrete syntax *)

val simproc_setup =
  Named_Target.setup_result transform_simproc o define_simproc;

fun simproc_setup_cmd args =
  Named_Target.setup_result transform_simproc
    (fn lthy => lthy |> define_simproc (read_simproc_spec lthy args));

val parse_proc_kind =
  Parse.$$$ "congproc" >> K (Congproc false) ||
  Parse.$$$ "weak_congproc" >> K (Congproc true) ||
  Scan.succeed Simproc;

fun print_proc_kind kind =
  (case kind of
    Simproc => "Simplifier.Simproc"
  | Congproc weak => "Simplifier.Congproc " ^ Bool.toString weak);

val parse_simproc_spec =
  Scan.optional (Parse.$$$ "passive" >> K true) false -- parse_proc_kind --
  Parse.binding --
    (Parse.$$$ "(" |-- Parse.enum1 "|" Parse.term --| Parse.$$$ ")") --
    (Parse.$$$ "=" |-- Parse.ML_source) --
    Scan.option ((Parse.position (Parse.$$$ "identifier") >> #2) -- Parse.thms1)
  >> (fn (((((a, b), c), d), e), f) =>
      {passive = a, kind = b, name = c, lhss = d, proc = e, identifier = f});

val _ = Theory.setup
  (ML_Context.add_antiquotation_embedded \<^binding>\<open>simproc_setup\<close>
    (fn _ => fn input => fn ctxt =>
      let
        val ml = ML_Lex.tokenize_no_range;

        val {passive, name, kind, lhss, proc, identifier} = input
          |> Parse.read_embedded ctxt (Thy_Header.get_keywords' ctxt) parse_simproc_spec
          |> read_simproc_spec ctxt;

        val (decl1, ctxt1) = ML_Context.read_antiquotes proc ctxt;
        val (decl2, ctxt2) =
          (case identifier of
            NONE => (K ("", "[]"), ctxt1)
          | SOME (_, thms) => ML_Thms.thm_binding "thms" false (Attrib.eval_thms ctxt1 thms) ctxt1);

        fun decl' ctxt' =
          let
            val (ml_env1, ml_body1) = decl1 ctxt';
            val (ml_env2, ml_body2) = decl2 ctxt' |> apply2 ml;
            val ml_body' =
              ml "Simplifier.simproc_setup {passive = " @ ml (Bool.toString passive) @
              ml ", name = " @ ml (ML_Syntax.make_binding (Binding.name_of name, Binding.pos_of name)) @
              ml ", kind = " @ ml (print_proc_kind kind) @
              ml ", lhss = " @ ml (ML_Syntax.print_list ML_Syntax.print_term lhss) @
              ml ", proc = (" @ ml_body1 @ ml ")" @
              ml ", identifier = (" @ ml_body2 @ ml ")}";
          in (ml_env1 @ ml_env2, ml_body') end;
      in (decl', ctxt2) end));

val simproc_setup_command =
  parse_simproc_spec >> (fn {passive, name, kind, lhss, proc, identifier} =>
    (case identifier of
      NONE =>
        Context.proof_map
          (ML_Context.expression (Input.pos_of proc)
            (ML_Lex.read
              ("Simplifier.simproc_setup_cmd {passive = " ^ Bool.toString passive ^
               ", name = " ^ ML_Syntax.make_binding (Binding.name_of name, Binding.pos_of name) ^
               ", kind = " ^ print_proc_kind kind ^
               ", lhss = " ^ ML_Syntax.print_strings lhss ^
               ", proc = (") @ ML_Lex.read_source proc @ ML_Lex.read "), identifier = []}"))
    | SOME (pos, _) =>
        error ("Bad command " ^ Markup.markup Markup.keyword1 "simproc_setup" ^
          " with " ^ Markup.markup Markup.keyword2 "identifier" ^
          ": this is only supported in\nML antiquotation \<^simproc_setup>\<open>...\<close>" ^ Position.here pos)));



(** congruence rule to protect foundational terms of local definitions **)

local

fun add_foundation_cong (binding, (const, target_params)) gthy =
  if null target_params then gthy
  else
    let
      val thy = Context.theory_of gthy;
      val cong =
        list_comb (const, target_params)
        |> Logic.varify_global
        |> Thm.global_cterm_of thy
        |> Thm.reflexive
        |> Thm.close_derivation \<^here>;
      val cong_binding = Binding.qualify_name true binding "cong";
    in
      gthy
      |> Attrib.generic_notes Thm.theoremK [((cong_binding, []), [([cong], [])])]
      |> #2
    end;

val _ = Theory.setup (Generic_Target.add_foundation_interpretation add_foundation_cong);

in end;



(** pretty_simpset **)

fun pretty_simpset verbose ctxt =
  let
    val pretty_term = Syntax.pretty_term ctxt;
    val pretty_thm = Thm.pretty_thm ctxt;
    val pretty_thm_item = Thm.pretty_thm_item ctxt;

    fun pretty_simproc (name, lhss) =
      Pretty.block
        (Pretty.marks_str name :: Pretty.str ":" :: Pretty.fbrk ::
          Pretty.fbreaks (map (Pretty.item o single o pretty_term) lhss));

    fun pretty_congproc (name, {lhss, proc}) =
      let
        val prt_rule =
          (case try (Morphism.form_context' ctxt proc) @{cterm dummy} of
            SOME (SOME thm) => [Pretty.fbrk, Pretty.str "rule:", Pretty.fbrk, pretty_thm thm]
          | NONE => []);
      in
        Pretty.block
          (Pretty.marks_str name :: Pretty.str ":" :: Pretty.fbrk ::
            Pretty.fbreaks (map (Pretty.item o single o pretty_term) lhss) @ prt_rule)
      end;

    fun pretty_cong_name (const, name) =
      pretty_term ((if const then Const else Free) (name, dummyT));
    fun pretty_cong (name, thm) =
      Pretty.block [pretty_cong_name name, Pretty.str ":", Pretty.brk 1, pretty_thm thm];

    fun pretty_mksimps_handler (name, {patterns, priority, kept_by_clear_simpset}) =
      Pretty.block
        (Pretty.str name :: Pretty.str ":" :: Pretty.brk 1 ::
          Pretty.str ("priority " ^ string_of_int priority ^
            ", kept_by_clear_simpset " ^ Bool.toString kept_by_clear_simpset) :: Pretty.fbrk ::
          Pretty.fbreaks (map (Pretty.item o single o pretty_term) patterns));

    (*extended_cong: printed only when not empty*)
    fun pretty_ext_cong (name, thms) =
      Pretty.block
        (pretty_cong_name name :: Pretty.str ":" :: Pretty.fbrk ::
          Pretty.fbreaks (map pretty_thm_item thms));
    fun pretty_condition_solver (name, {priority, has_solver}) =
      Pretty.str (name ^ ": priority " ^ string_of_int priority ^
        (if has_solver then ", with its solver" else ", by the prover"));
    fun nonempty_list title f xs = if null xs then [] else [Pretty.big_list title (map f xs)];

    val ss = dest_ss (simpset_of ctxt);
    val ext = dest_extended (simpset_of ctxt);
    val entailment_rules = Cong_Entailment.dest_rules (Context.Proof ctxt);
    val simproc_space = Name_Space.space_of_table (get_simprocs ctxt);
    val simprocs = Name_Space.markups_entries verbose ctxt simproc_space (#simprocs ss);
    val congprocs = Name_Space.markups_entries verbose ctxt simproc_space (#congprocs ss);
  in
    [Pretty.big_list "simplification rules:" (map (pretty_thm_item o #2) (#simps ss))] @
    nonempty_list "rules of relations:" (pretty_thm_item o #2) (#relation_simps ext) @
     [Pretty.big_list "simplification procedures:" (map pretty_simproc simprocs),
      Pretty.big_list "congruence procedures:" (map pretty_congproc congprocs),
      Pretty.big_list "congruences:" (map pretty_cong (#congs ss))] @
    nonempty_list "extended congruences:" pretty_ext_cong (#extended_congs ext) @
    nonempty_list "entailment rules:" pretty_thm_item entailment_rules @
    nonempty_list "condition solvers:" pretty_condition_solver (#condition_solvers ext) @
     [Pretty.big_list "mksimps handlers:" (map pretty_mksimps_handler (#mksimps_handlers ss)),
      Pretty.strs ("loopers:" :: map quote (#loopers ss)),
      Pretty.strs ("unsafe solvers:" :: map quote (#unsafe_solvers ss)),
      Pretty.strs ("safe solvers:" :: map quote (#safe_solvers ss))]
    |> Pretty.chunks
  end;



(** rules by a pattern **)

(* read *)

(*from the [atomize] rule for \<equiv>; Pure.eq if there is none*)
fun object_eq ctxt T =
  let val x = Free ("x", T)
  in head_of (Object_Logic.atomize_term ctxt (Logic.mk_equals (x, x))) end;

fun read_simp_pattern ctxt s =
  let
    val pat = Proof_Context.read_term_pattern ctxt s;
    val (conds, concl) = Logic.strip_horn pat;
    fun equation t = Logic.list_implies (conds, Logic.mk_equals t);
    fun no_equation t =
      if null conds then pat
      else
        #1 (Term.replace_dummy_patterns (equation (t, Term.dummy_pattern (fastype_of t)))
          (maxidx_of_term pat + 1));
  in
    (case Object_Logic.drop_judgment ctxt concl of
      Const ("Pure.eq", _) $ _ $ _ => pat
    | t as eq $ l $ r =>
        if eq aconv object_eq ctxt (fastype_of l) then equation (l, r) else no_equation t
    | t => no_equation t)
  end;


(* print *)

local

fun pretty_rules ctxt option pat groups =
  let
    fun pretty_rule (name, thm) =
      if Thm_Name.is_empty name then Thm.pretty_thm_item ctxt thm
      else
        Pretty.item [Proof_Context.pretty_thm_name ctxt name, Pretty.str ":", Pretty.brk 1,
          Thm.pretty_thm ctxt thm];
    val query =
      Pretty.keyword1 "print_simpset" :: map (Pretty.enclose "(" ")" o single o Pretty.str) option @
        [Pretty.quote (Syntax.pretty_term ctxt (Term.show_dummy_patterns pat))];
  in
    Pretty.chunks (Pretty.block (Pretty.breaks query) ::
      map (fn (heading, rules) => Pretty.big_list heading (map pretty_rule rules)) groups)
  end;

val matching_rules = pair "simplification rules that match the pattern:";

in

fun pretty_simps ctxt pat =
  let val (matching, others) = simps_unifying ctxt pat in
    pretty_rules ctxt [] pat
     [matching_rules matching,
      ("other simplification rules that unify with the pattern:", others)]
  end;

fun pretty_simps_matching ctxt pat =
  pretty_rules ctxt ["match"] pat [matching_rules (simps_matching ctxt pat)];

fun pretty_simps_unifying ctxt pat =
  pretty_rules ctxt ["unify"] pat
    [("simplification rules that unify with the pattern:", op @ (simps_unifying ctxt pat))];

end;



(** simplification tactics and rules **)

fun solve_all_tac solvers raw_ctxt =
  let
    val ctxt = set_solvers solvers raw_ctxt;
    fun solve_tac ctxt' = (subgoal_tac ctxt' THEN_ALL_NEW (K no_tac)) 1;

    (*a condition without schematic variables is proved as a goal of its own, so that its theorem
      can answer again; the others share one tactic, since a solver can visit all premises as soon
      as it gets the context*)
    fun prove ct ctxt' =
      SINGLE (solve_tac ctxt') (Goal.init ct)
      |> Option.map (Drule.flexflex_unique (SOME ctxt') o Goal.conclude);
    val schematic_tac = Synchronized.cache (fn () => solve_tac ctxt);
    fun condition_tac st =
      let val ct = Thm.adjust_maxidx_cterm ~1 (Thm.cprem_of st 1) in
        if Thm.maxidx_of_cterm ct = ~1 then
          (case condition ctxt ct (prove ct) of
            SOME th => Seq.single (Thm.implies_elim st th)
          | NONE => Seq.empty)
        else Synchronized.cache_eval {persistent = true} schematic_tac st
      end;
  in
    if Config.get ctxt simp_conditions_once then DEPTH_SOLVE condition_tac
    else DEPTH_SOLVE (solve_tac ctxt)
  end;

(*NOTE: may instantiate unknowns that appear also in other subgoals*)
fun generic_simp_tac safe mode ctxt0 =
  let
    val ctxt = Concept.simp_entry ctxt0;
    val loop_tac = loop_tac ctxt;
    val (unsafe_solvers, solvers) = solvers ctxt;
    val solve_tac = FIRST' (map (solver ctxt)
      (rev (if safe then solvers else unsafe_solvers)));

    fun simp_loop_tac i =
      generic_rewrite_goal_tac mode (solve_all_tac unsafe_solvers) ctxt i THEN
      (solve_tac i ORELSE TRY ((loop_tac THEN_ALL_NEW simp_loop_tac) i));
  in PREFER_GOAL (simp_loop_tac 1) end;

(*the prover that generic_simp_tac on ctxt gives the simplifier: the subgoaler with the unsafe
  solvers of ctxt in their order, not reversed as in simp_prover*)
fun simp_tac_prover ctxt = SINGLE o solve_all_tac (#1 (solvers ctxt));

(*the first rewriting of asm_full_simp_tac ctxt0 on a subgoal prems ==> C without parameters,
  up to C: on Concept.simp_entry ctxt0, as generic_simp_tac begins*)
fun asm_full_simp_premises ctxt0 =
  let val ctxt = Concept.simp_entry ctxt0
  in rewrite_premises (simp_tac_prover ctxt) ctxt end;

(*the prover of simp_thm and simp_cterm, so of simplify and rewrite, and of the relation checks:
  the subgoaler with the unsafe solvers of ctxt in the order they were added*)
fun simp_prover ctxt =
  let
    val (unsafe_solvers, _) = solvers ctxt;
    val tacf = solve_all_tac (rev unsafe_solvers);
  in fn s => fn th => Option.map #1 (Seq.pull (tacf s th)) end;

local

fun simp rew mode ctxt0 thm =
  let val ctxt = Concept.simp_entry ctxt0
  in rew mode (simp_prover ctxt) ctxt thm end;

in

val simp_thm = simp rewrite_thm;
val simp_cterm = simp rewrite_cterm;

end;


(* tactics *)

val simp_tac = generic_simp_tac false (false, false, false);
val asm_simp_tac = generic_simp_tac false (false, true, false);
val full_simp_tac = generic_simp_tac false (true, false, false);
val asm_lr_simp_tac = generic_simp_tac false (true, true, false);
val asm_full_simp_tac = generic_simp_tac false (true, true, true);

(*not totally safe: may instantiate unknowns that appear also in other subgoals*)
val safe_simp_tac = generic_simp_tac true (false, false, false);
val safe_asm_simp_tac = generic_simp_tac true (false, true, false);
val safe_full_simp_tac = generic_simp_tac true (true, false, false);
val safe_asm_lr_simp_tac = generic_simp_tac true (true, true, false);
val safe_asm_full_simp_tac = generic_simp_tac true (true, true, true);

(*Prunes all redundant parameters from the proof state by rewriting.*)
fun prune_params_tac ctxt = rewrite_goals_tac ctxt [Drule.triv_forall_equality];


(* conversions *)

val          simplify = simp_thm (false, false, false);
val      asm_simplify = simp_thm (false, true, false);
val     full_simplify = simp_thm (true, false, false);
val   asm_lr_simplify = simp_thm (true, true, false);
val asm_full_simplify = simp_thm (true, true, true);

val          rewrite = simp_cterm (false, false, false);
val      asm_rewrite = simp_cterm (false, true, false);
val     full_rewrite = simp_cterm (true, false, false);
val   asm_lr_rewrite = simp_cterm (true, true, false);
val asm_full_rewrite = simp_cterm (true, true, true);



(** extended congruence rules (extended_cong) **)

datatype cong_reading =
    Ordinary
  | Reflexivity of term
  | Extended of ext_cong
  | Refused of string;

datatype rule_kind =
    Transitivity_Rule of term
  | Symmetry_Rule of term
  | Reflexivity_Rule of term * {transitivity: bool}
  | Extended_Rule of term * {unregistered: term list}
  | Entailment_Rule of term * {registered: bool}
  | Ordinary_Rule
  | Other_Theorem;

local

fun is_eq_relation (Const ("Pure.eq", _)) = true
  | is_eq_relation _ = false;


(* printing *)

(*A text names the variables of a rule as fixed variables: Variable.import fixes the variables
  of ts in the context, and the printer maps terms and theorems over them into it*)
type printer = {ctxt: Proof.context, term: term -> term, thm: thm -> thm};

fun printer ctxt ts : printer =
  let
    val ((instT, inst), ctxt') = Variable.import_inst true ts ctxt;
    val cinst = (TVars.map (K (Thm.ctyp_of ctxt')) instT, Vars.map (K (Thm.cterm_of ctxt')) inst);
  in {ctxt = ctxt', term = Term_Subst.instantiate (instT, inst), thm = Thm.instantiate cinst} end;

fun rule_printer ctxt th = printer ctxt [Thm.full_prop_of th];

fun string_of (pr: printer) t = Syntax.string_of_term (#ctxt pr) (#term pr t);

(*a term in a sentence: a compound one quoted*)
fun term_text pr t =
  (case t of
    _ $ _ => quote (string_of pr t)
  | Abs _ => quote (string_of pr t)
  | _ => string_of pr t);

(*the text, then the theorem on the next line*)
fun with_thm (pr: printer) th text = text ^ "\n" ^ Thm.string_of_thm (#ctxt pr) (#thm pr th);

(*a relation as the user writes it: without the judgment, eta-contracted*)
fun relation_term ctxt (Abs (x, T, Abs (y, U, body))) =
      Envir.eta_contract (Abs (x, T, Abs (y, U, Object_Logic.drop_judgment ctxt body)))
  | relation_term _ R = R;
fun relation_text (pr: printer) R = term_text pr (relation_term (#ctxt pr) R);
(*inside [cong "R"], whose quotes are the attribute's*)
fun relation_arg (pr: printer) R = quote (string_of pr (relation_term (#ctxt pr) R));

(*the names that the printer gives to the variables of the leading binders of t*)
fun printed_bounds (pr: printer) strip_vars strip_body t =
  let val t' = #term pr t
  in map #1 (Syntax_Trans.variant_bounds (#ctxt pr) (strip_body t') (strip_vars t')) end;


(* texts *)

fun var_text pr v = term_text pr (Var v);

fun no_transitivity pr R =
  "The simplification cannot work on the relation " ^ relation_text pr R ^
    ": missing transitivity rule";
fun outside_relation pr v R =
  "A condition of this rule mentions the variable " ^ var_text pr v ^
    ", which does not occur in the relation " ^ relation_text pr R ^
    "; for efficiency, the simplifier does not allow this:";
fun bad_head pr R =
  "Bad relation " ^ relation_text pr R ^ ": its head must be a constant or fixed variable";
fun bad_arguments pr R (x, y) head =
  "Bad relation " ^ relation_text pr R ^ ": " ^ x ^ " and " ^ y ^
    " must be arguments of its head " ^ term_text pr head ^ ", each occurring nowhere else";
fun converse_of_equality pr R =
  "Bad relation " ^ relation_text pr R ^ ": the converse of an equality cannot be registered";
fun not_registered pr R =
  "The simplification cannot work on the relation " ^ relation_text pr R ^
    ": missing reflexivity theorem";
fun not_statement pr R =
  "The conclusion is not a statement of the relation " ^ relation_text pr R ^ ":";
fun other_parameters pr R kappa =
  "This rule is about the relation " ^ relation_text pr kappa ^
    ", not about the relation " ^ relation_text pr R ^ ":";
fun undetermined pr v =
  "Bad congruence rule: the variable " ^ var_text pr v ^ " occurs neither on the left-hand \
  \side nor in the relation of the conclusion, so the simplifier cannot instantiate it:";
fun result_in_condition pr P v =
  "Bad congruence rule: the simplifier proves the condition " ^ term_text pr P ^
    " before any rewriting, but " ^ var_text pr v ^ " is the result of a rewriting:";
fun result_in_relation pr P v =
  "Bad congruence rule: the simplifier needs the relation of the rewriting " ^ term_text pr P ^
    " before any rewriting, but " ^ var_text pr v ^ " is the result of a rewriting:";
fun declare_it add pr R =
  (if add then ": declare it with [cong " else ": delete it with [cong del ") ^
    relation_arg pr R ^ "]:";
fun concludes add pr R =
  "This congruence rule concludes a statement of the relation " ^ relation_text pr R ^
    declare_it add pr R;
(*[cong] or [cong "(=)"] on an extended rule that concludes an equality; [cong "R"] on such a
  rule when R is the relation of none of its rewritings*)
fun rewrites_by add pr R =
  "This congruence rule rewrites by the relation " ^ relation_text pr R ^ declare_it add pr R;
fun no_rewriting pr R =
  "Neither the conclusion nor a rewriting of this rule is a statement of the relation " ^
    relation_text pr R ^ ":";
val bad_shape =
  "Bad congruence rule: its conclusion must relate f t\<^sub>1 \<dots> t\<^sub>n to \
  \f u\<^sub>1 \<dots> u\<^sub>n, where f is a constant or fixed variable:";
fun two_rewritings pr t =
  "Bad congruence rule: the argument " ^ term_text pr t ^ " has two rewritings:";
fun not_frozen pr u t =
  "Bad congruence rule: the argument " ^ term_text pr u ^ " of the right-hand side must be \
  \the argument " ^ term_text pr t ^ " of the left-hand side, or the result of a rewriting \
  \of " ^ term_text pr t ^ ":";
fun bound_in_relation pr P z =
  "Bad congruence rule: the relation of the rewriting " ^ term_text pr P ^ " mentions " ^ z ^
    ", which is bound in this rewriting:";
fun hypothesis_mentions pr P v which =
  "Bad congruence rule: a hypothesis of the rewriting " ^ term_text pr P ^ " mentions " ^
    var_text pr v ^ ", which " ^ which ^ ":";
val by_later = "is determined only by a later rewriting";
val by_itself = "is determined only by this rewriting itself";
val by_nothing =
  "occurs neither on the left-hand side nor as the result of a rewriting, so the simplifier \
  \cannot instantiate it";
fun not_new pr v P =
  "Bad congruence rule: " ^ var_text pr v ^ ", the result of the rewriting " ^ term_text pr P ^
    ", can occur only in that rewriting, at its place on the right-hand side and in \
    \hypotheses of later rewritings:";
fun converse_of_registered pr R S =
  "The relation " ^ relation_text pr R ^ " is the converse of the registered relation " ^
    relation_text pr S ^ ": register only one of them";
(*[cong] or a modifier on a reflexivity theorem; [cong del] and [cong del "R"] on one*)
fun reflexivity_declared add pr R =
  if add then "This is a reflexivity theorem: register its relation with [cong " ^
    relation_arg pr R ^ "]:"
  else "A registered relation cannot be removed:";
fun frozen_warning pr ts =
  (case map (term_text pr) ts of
    [t] =>
      "This congruence rule does not rewrite the argument " ^ t ^ ", so the simplifier leaves " ^
        t ^ " unchanged wherever it uses this rule:"
  | ss =>
      "This congruence rule does not rewrite the arguments " ^ commas ss ^
        ", so the simplifier leaves them unchanged wherever it uses this rule:");
(*the walk order differs from the written order; the rule in effect follows*)
val reordered_warning =
  "The simplifier uses this congruence rule with its premises in another order:";
(*simp flip: on a rule of a relation that has no symmetry rule*)
fun cannot_flip pr R =
  "This rule of the relation " ^ relation_text pr R ^ " cannot be flipped, since the relation \
  \has no symmetry rule: declare one with [sym]:";


(* relations *)

(*the relation of [cong "R"] as a proposition-valued relation; its free variables that are
  not fixed made schematic: they stand for parameters*)
fun kernel_relation ctxt R =
  let
    val T = Term.domain_type (Term.fastype_of R);
    val R' =
      R |> Term.map_aterms (fn t as Free (x, U) =>
        if Variable.is_fixed ctxt x then t else Var ((x, 0), U) | t => t);
  in
    Envir.beta_eta_contract
      (Abs ("x", T, Abs ("y", T, Object_Logic.ensure_propT ctxt (R' $ Bound 1 $ Bound 0))))
  end;

(*the statement of R about two new variables*)
fun statement R =
  let
    val T = Term.domain_type (Term.fastype_of R);
    val i = Term.maxidx_of_term R + 1;
    val l = Var (("l", i), T) and r = Var (("r", i), T);
  in (Envir.beta_norm (R $ l $ r), (l, r)) end;

(*a proposition as a statement: its relation (Pure.eq for \<equiv>), the related terms, and
  whether the object logic's equality was rewritten to \<equiv>*)
fun read_prop ctxt prop =
  (case prop of
    Const ("Pure.eq", T) $ l $ r => SOME (Const ("Pure.eq", T), (l, r), false)
  | _ =>
      (case Local_Defs.meta_rewrite_conv ctxt (Thm.cterm_of ctxt prop) |> Thm.rhs_of
          |> Thm.term_of of
        Const ("Pure.eq", T) $ l $ r => SOME (Const ("Pure.eq", T), (l, r), true)
      | _ =>
          (case Cong_Entailment.read_statement ctxt prop of
            SOME (U, lr) => SOME (U, lr, false)
          | NONE => NONE)));

(*as read_prop; else a statement of written, the relation of [cong "R"] (its variables above
  those of prop), which need not be registered*)
fun read_prop_written ctxt written prop =
  (case (read_prop ctxt prop, written) of
    (NONE, SOME R) =>
      let val (st, (l, r)) = statement R in
        (case try (Pattern.match (Proof_Context.theory_of ctxt) (st, prop))
            (Vartab.empty, Vartab.empty) of
          SOME env =>
            SOME (Envir.beta_eta_contract (Envir.subst_term env R),
              apply2 (Envir.subst_term env) (l, r), false)
        | NONE => NONE)
      end
  | (reading, _) => reading);

(*\<equiv> or the object logic's equality*)
fun is_equality ctxt R =
  let val (st, (l, r)) = statement R in
    (case read_prop ctxt st of
      SOME (U, (l', r'), _) => is_eq_relation U andalso l' aconv l andalso r' aconv r
    | NONE => false)
  end;

fun converse R =
  let val T = Term.domain_type (Term.fastype_of R)
  in Envir.beta_eta_contract (Abs ("x", T, Abs ("y", T, R $ Bound 0 $ Bound 1))) end;

fun var_occurrences v t =
  Term.fold_aterms (fn Var w => if w = v then Integer.add 1 else I | _ => I) t 0;

fun head_args ctxt prop = #2 (Term.strip_comb (Object_Logic.drop_judgment ctxt prop));

(*a constant or a fixed variable*)
fun fixed_head _ (Const _) = true
  | fixed_head ctxt (Free (x, _)) = Variable.is_fixed ctxt x
  | fixed_head _ _ = false;

(*the relation \<lambda>x y. P' of a proposition P whose head has the arguments at places j and k
  related, P' being P with x and y there; NONE unless the head is a constant or a fixed
  variable*)
fun relation_at ctxt prop (j, k) =
  let
    val (head, args) = Term.strip_comb (Object_Logic.drop_judgment ctxt prop);
  in
    if not (fixed_head ctxt head) then NONE
    else
      let
        val idx = Term.maxidx_of_term prop + 1;
        val x = Var (("x", idx), Term.fastype_of (nth args j));
        val y = Var (("y", idx), Term.fastype_of (nth args k));
        val args' = map_index (fn (i, t) => if i = j then x else if i = k then y else t) args;
        val prop' = Object_Logic.ensure_propT ctxt (Term.list_comb (head, args'));
      in
        SOME (Envir.beta_eta_contract (Term.lambda x (Term.lambda y prop')),
          (nth args j, nth args k))
      end
  end;

(*the relation of a reflexivity theorem: as read where it is registered; otherwise by the shape
  of the conclusion, one variable at exactly two places, both arguments of a head that is a
  constant or a fixed variable, the first place on the left; never an equality*)
fun reflexivity_relation ctxt concl =
  (case read_prop ctxt concl of
    SOME (U, (l, r), _) =>
      if not (is_eq_relation U) andalso l aconv r andalso is_Var l then SOME U else NONE
  | NONE =>
      let
        val args = head_args ctxt concl;
        fun places v =
          map_filter I (map_index (fn (k, t) => if t = Var v then SOME k else NONE) args);
        val twice =
          distinct (op =) (map_filter (fn Var v => SOME v | _ => NONE) args)
          |> filter (fn v => var_occurrences v concl = 2 andalso length (places v) = 2);
      in
        (case map places twice of
          [[i, j]] => Option.map #1 (relation_at ctxt concl (i, j))
        | _ => NONE)
      end);


(* reading a congruence rule *)

fun prepare_rule ctxt th =
  Thm.transfer' ctxt th
  |> (fn th' =>
      (case Thm.prop_of th' of
        Const ("Pure.all", _) $ _ => Thm.forall_elim_vars (Thm.maxidx_of th' + 1) th'
      | _ => th'))
  |> Drule.zero_var_indexes;

datatype premise_reading =
    Condition
  | Argument of
     {arg: int, params: (string * typ) list, hyps: term list, rel: term, new: indexname * typ,
      converted: bool, own: int,   (*the first \<And>-variable that rel mentions, or ~1*)
      shaped: bool};   (*rel read by the shape: neither registered nor written*)

(*a premise \<And>z. H \<Longrightarrow> S (t z) (u z), u the i-th variable of the right-hand side and unlike t,
  S a registered relation or written (read_prop_written); where neither reads the premise, S by
  the shape, the two arguments of its head that are t z and u z*)
fun read_premise written ctxt ts us prem =
  let
    val params = Logic.strip_params prem;
    val (zs, ctxt') = Variable.variant_fixes (map #1 params) ctxt;
    val frees = map2 (fn z => fn (_, T) => Free (z, T)) zs params;
    val concl = Term.subst_bounds (rev frees, Logic.strip_assums_concl prem);
    fun abstract t = Envir.eta_contract (fold_rev Term.lambda frees t);
    fun changes i = not (nth us i aconv nth ts i);
    fun argument shaped (S, (a, b), converted) =
      (case abstract b of
        b' as Var v =>
          (case find_index (fn u => u aconv b') us of
            ~1 => Condition
          | i =>
              if changes i andalso nth ts i aconv abstract a then
                Argument {arg = i, params = params, hyps = Logic.strip_assums_hyp prem,
                  rel = S, new = v, converted = converted,
                  own = find_index (fn z => Term.exists_subterm (fn t => t aconv z) S) frees,
                  shaped = shaped}
              else Condition)
      | _ => Condition);
    (*the one pair (t, u) of places of the head, u a variable unlike t, t first; otherwise a
      condition (R u t)*)
    fun shaped () =
      let
        val args = head_args ctxt' concl;
        val places = 0 upto length args - 1;
        fun related i =
          map_filter (fn k =>
              if abstract (nth args k) aconv nth us i then
                (case filter (fn j => j <> k andalso abstract (nth args j) aconv nth ts i) places of
                  [j] => SOME (j, k)
                | _ => NONE)
              else NONE)
            places;
        val found =
          maps related
            (filter (fn i => is_Var (nth us i) andalso changes i) (0 upto length us - 1));
      in
        (case found of
          [jk as (j, k)] =>
            if j > k then Condition
            else
              (case relation_at ctxt' concl jk of
                SOME (S, ab) => argument true (S, ab, false)
              | NONE => Condition)
        | _ => Condition)
      end;
  in
    (case read_prop_written ctxt' written concl of
      SOME reading => argument false reading
    | NONE => shaped ())
  end;

(*a refusal of the rule thm: the text, then the rule, printed by the lazy printer pr*)
fun refused pr thm text = Refused (with_thm (Lazy.force pr) thm text);

(*the record of an extended rule, after the checks of its shape; Ordinary when every relation
  in it is \<equiv>, with by_shape (rule_kind) only if it passes those checks too; a relation read
  by the shape counts only if strict (a declaration that writes a relation), so that a rule
  stock takes stays with stock otherwise; written as read_premise; pr prints the variables of
  thm*)
fun read_extended by_shape strict written ctxt pr thm kappa (l, r) concl_converted =
  let
    fun p () = Lazy.force pr;
    val fail = refused pr thm;
    (*the rule is stored as declared (a condition \<forall>n. P n must keep its binder for the
      prover); only its patterns are read eta-contracted, and the traversal eliminates the
      premises of an instance up to beta-eta*)
    val prems = Thm.prems_of thm;
    val (f, ts) = Term.strip_comb l ||> map Envir.eta_contract;
    val (g, us) = Term.strip_comb r ||> map Envir.eta_contract;
    val positions = 0 upto length ts - 1;
  in
    if not (is_Const f orelse is_Free f) orelse not (f aconv g) orelse length us <> length ts
    then if is_eq_relation kappa andalso not by_shape then Ordinary else fail bad_shape
    else
      let
        val readings =
          map (read_premise written (Variable.declare_thm thm ctxt) ts us) prems;
        (*the argument premises with their places among the premises*)
        val args =
          map_filter I (map_index (fn (j, Argument a) => SOME (j, a) | _ => NONE) readings);
        val conds = map_filter I (map_index (fn (j, Condition) => SOME j | _ => NONE) readings);
        val cond_props = map (nth prems) conds;
        val lvars = Term.add_vars l [];
        val kvars = Term.add_vars kappa [];
        val news = map (#new o #2) args;
        fun has_premise k = exists (fn (_, a) => #arg a = k) args;
        fun occurs v t = var_occurrences v t > 0;
        (*the name of the k-th \<And>-variable of premise j as printed (params: its own)*)
        fun bound_name j params k =
          (case
            drop k (printed_bounds (p ()) (Term.strip_qnt_vars "Pure.all")
              (Term.strip_qnt_body "Pure.all") (nth prems j)) of
            z :: _ => z
          | [] => #1 (nth params k));

        (*one premise per argument, whose relation does not mention its own \<And>-variables*)
        fun check_args () =
          (case duplicates (op =) (map (#arg o #2) args) of
            k :: _ => SOME (two_rewritings (p ()) (nth ts k))
          | [] =>
              get_first (fn (j, a) =>
                  if #own a < 0 then NONE
                  else
                    SOME (bound_in_relation (p ()) (nth prems j)
                      (bound_name j (#params a) (#own a))))
                args);
        fun check_frozen () =
          get_first (fn k =>
              if has_premise k orelse nth us k aconv nth ts k then NONE
              else SOME (not_frozen (p ()) (nth us k) (nth ts k)))
            positions;
        (*a new variable is not on the left-hand side, nowhere else on the
          right-hand side, not in the conclusion relation*)
        fun check_new () =
          get_first (fn (j, a) =>
              let val v = #new a in
                if member (op =) lvars v orelse occurs v kappa orelse
                  exists (fn k => k <> #arg a andalso occurs v (nth us k)) positions
                then SOME (not_new (p ()) v (nth prems j)) else NONE
              end)
            args;
        (*conditions and premise relations mention no new variable, and
          their variables are fixed by the left-hand side or the conclusion relation*)
        fun check_determined () =
          let
            fun determined result_in j t =
              get_first (fn v =>
                  if member (op =) lvars v orelse member (op =) kvars v then NONE
                  else if member (op =) news v then SOME (result_in (p ()) (nth prems j) v)
                  else SOME (undetermined (p ()) v))
                (rev (Term.add_vars t []));
          in
            get_first (fn j => determined result_in_condition j (nth prems j)) conds
            |> (fn NONE => get_first (fn (j, a) => determined result_in_relation j (#rel a)) args
                 | some => some)
          end;
        (*hypotheses mention the left-hand side and new variables of earlier premises*)
        fun check_hyps () =
          get_first (fn (j, a) =>
              let
                val earlier = map (#new o #2) (filter (fn (i, _) => i < j) args);
                val later = map (#new o #2) (filter (fn (i, _) => i > j) args);
                fun which v =
                  if v = #new a then by_itself
                  else if member (op =) later v then by_later
                  else by_nothing;
              in
                (case
                  find_first (fn v => not (member (op =) lvars v orelse member (op =) earlier v))
                    (rev (fold Term.add_vars (#hyps a) [])) of
                  NONE => NONE
                | SOME v => SOME (hypothesis_mentions (p ()) (nth prems j) v (which v)))
              end)
            args;
        val ordinary =
          is_eq_relation kappa andalso
            forall (fn (_, a) => is_eq_relation (#rel a) orelse not strict andalso #shaped a) args;
      in
        if ordinary andalso not by_shape then Ordinary
        else
          (case get_first (fn check => check ())
              [check_args, check_frozen, check_new, check_determined, check_hyps] of
            SOME text => fail text
          | NONE =>
              if ordinary then Ordinary
              else
                let
                  fun meets vs t = exists (member (op =) vs) (Term.add_vars t []);
                  fun arg_vars k = Term.add_vars (nth ts k) [];
                  val reads =
                    positions |> filter (fn k =>
                      (case nth ts k of
                        Var v =>
                          var_occurrences v l <> 1 orelse
                          exists (occurs v) (kappa :: cond_props @ map (#rel o #2) args)
                      | _ => true));
                  val all_hyps = maps (#hyps o #2) args;
                  val hyp_reads =
                    positions |> filter (fn k => exists (meets (arg_vars k)) all_hyps);
                  (*the walk order, of the premises by their places j: first the
                    premises of the read arguments with those whose new values their hypotheses
                    name, then the rest; in a part, p before q where a hypothesis of q names p's
                    new value, or the old value of p's argument unless q reaches p (a cycle);
                    else the theorem's order*)
                  val prem = the o AList.lookup (op =) args;
                  fun first p q = exists (occurs (#new (prem p))) (#hyps (prem q));
                  fun second p q =
                    p <> q andalso exists (meets (arg_vars (#arg (prem p)))) (#hyps (prem q));
                  val part1 =
                    let
                      fun close ps =
                        (case filter (fn p => not (member (op =) ps p) andalso exists (first p) ps)
                            (map #1 args) of
                          [] => ps
                        | ps' => close (ps @ ps'));
                    in close (map #1 (filter (fn (_, a) => member (op =) reads (#arg a)) args)) end;
                  val part2 = filter_out (member (op =) part1) (map #1 args);
                  fun order part =
                    let
                      fun edge p q = first p q orelse second p q;
                      fun reaches a b =
                        let
                          fun go _ [] = false
                            | go seen (x :: xs) =
                                let
                                  val next =
                                    filter (fn y => edge x y andalso not (member (op =) seen y))
                                      part;
                                in member (op =) next b orelse go (next @ seen) (next @ xs) end;
                        in go [a] [a] end;
                      fun required p q = first p q orelse (second p q andalso not (reaches q p));
                      fun walk taken [] = rev taken
                        | walk taken rest =
                            let
                              fun ready q =
                                forall (fn p => member (op =) taken p orelse not (required p q))
                                  part;
                              val j = the (find_first ready rest);
                            in walk (j :: taken) (remove (op =) j rest) end;
                    in walk [] (sort int_ord part) end;
                  val walk_order = order part1 @ order part2;
                  val premises =
                    walk_order |> map (fn j =>
                      let val a = prem j in
                        {arg = #arg a, index = j, params = #params a, hyps = #hyps a, rel = #rel a,
                          new = #new a}
                      end);
                  (*restart_reads: an argument with a premise whose old value a
                    hypothesis or a premise relation names, but no hypothesis of its premise or of
                    a premise before it in the walk order*)
                  val restart_reads =
                    walk_order |> map_index I |> map_filter (fn (n, j) =>
                      let
                        val k = #arg (prem j);
                        val named =
                          member (op =) hyp_reads k orelse
                            exists (fn (_, a) => meets (arg_vars k) (#rel a)) args;
                        val earlier_hyps = maps (#hyps o prem) (take (n + 1) walk_order);
                      in
                        if named andalso not (exists (meets (arg_vars k)) earlier_hyps)
                        then SOME k else NONE
                      end)
                    |> sort int_ord;
                  val position_fixed =
                    exists (not o member (op =) lvars) kvars orelse
                    exists (not o member (op =) (Term.add_tvars l [])) (Term.add_tvars kappa []);
                  (*argument premises and the conclusion with \<equiv>; conditions as written*)
                  fun meta_rewrite ctxt' = Local_Defs.meta_rewrite_conv ctxt';
                  fun prem_conv (Argument {converted = true, ...}) =
                        Conv.params_conv ~1 (fn ctxt' => Conv.concl_conv ~1 (meta_rewrite ctxt'))
                          ctxt
                    | prem_conv _ = Conv.all_conv;
                  val concl_conv = if concl_converted then meta_rewrite ctxt else Conv.all_conv;
                  val thm' =
                    Conv.fconv_rule (fold_rev (Conv.implies_conv o prem_conv) readings concl_conv)
                      thm;
                in
                  Extended
                   {thm = Thm.trim_context thm', id = serial (), lhs = Envir.eta_contract l,
                    concl = kappa, conds = conds,
                    premises = premises, frozen = filter_out has_premise positions, reads = reads,
                    hyp_reads = hyp_reads, restart_reads = restart_reads,
                    position_fixed = position_fixed}
                end)
      end
  end;

(*the text of a relation that cannot be registered; NONE: R has the shape
  of a relation.  Checked on R as read in ctxt, printed by the lazy printer pr*)
fun relation_refusal ctxt pr R =
  let
    fun p () = Lazy.force pr;
    val (head, args) =
      Term.strip_comb (Object_Logic.drop_judgment ctxt (Envir.beta_norm (R $ Bound 1 $ Bound 0)));
    val head_ok = fixed_head ctxt head;
    val args_ok =
      length (filter (fn t => t = Bound 1) args) = 1 andalso
      length (filter (fn t => t = Bound 0) args) = 1 andalso
      forall (fn t => t = Bound 0 orelse t = Bound 1 orelse not (Term.is_open t)) args;
    (*the related variables as the relation prints them*)
    fun related () =
      (case relation_term ctxt R of
        t as Abs (_, _, Abs _) =>
          (case printed_bounds (p ()) Term.strip_abs_vars Term.strip_abs_body t of
            x :: y :: _ => (x, y)
          | _ => ("x", "y"))
      | _ => ("x", "y"));
  in
    if not head_ok then SOME (bad_head (p ()) R)
    else if not args_ok then SOME (bad_arguments (p ()) R (related ()) head)
    else if is_equality ctxt (converse R) then SOME (converse_of_equality (p ()) R)
    else NONE
  end;

(*what a declaration says of the relation of the rule: [cong "R"]; [cong], which declares
  ordinary rules only; [cong "(=)"], the same, but its relations read by the shape count;
  [cong "R"] whose R a morphism instantiated by an equality, its relations read by the shape
  counting as in [cong "R"]; nothing (the modifiers, the ML functions)*)
datatype named =
  Relation of term | Equality | Written_Equality | Instantiated_Equality | From_Theorem;

(*the relation of the first rewriting in the theorem that is not \<equiv>*)
fun first_relation (rule: ext_cong) =
  #rel (the (find_first (not o is_eq_relation o #rel)
    (sort (int_ord o apply2 #index) (#premises rule))));

(*the relations of the rule, other than \<equiv>, that are not registered*)
fun unregistered_relations ctxt (rule: ext_cong) =
  distinct (op aconv) (filter_out is_eq_relation (#concl rule :: map #rel (#premises rule)))
  |> filter_out (fn R => is_some (Cong_Entailment.read_statement ctxt (#1 (statement R))));

(*the reading of th0 under a declaration (add) or a deletion; by_shape as read_extended*)
fun read_rule by_shape add ctxt named th0 =
  let
    val thy = Proof_Context.theory_of ctxt;
    val thm = prepare_rule ctxt th0;
    val concl = Thm.concl_of thm;
    (*the relation named prints with the names of the variables it shares with the rule*)
    val pr =
      Lazy.lazy (fn () =>
        printer ctxt (Thm.full_prop_of thm :: (case named of Relation R => [R] | _ => [])));
    fun p () = Lazy.force pr;
    val fail = refused pr thm;
    (*the relation of [cong "R"], its variables above those of the rule: its statements are read
      as rewritings even where it is not registered yet*)
    val written =
      (case named of
        Relation R0 => SOME (Logic.incr_indexes ([], Thm.maxidx_of thm + 1) R0)
      | _ => NONE);
    (*a declaration that writes a relation (also where a morphism made it an equality), or
      rule_kind: relations read by the shape count*)
    val strict =
      by_shape orelse
        (case named of
          Relation _ => true
        | Written_Equality => true
        | Instantiated_Equality => true
        | From_Theorem => false
        | Equality => false);
    fun reading kappa lr converted =
      read_extended by_shape strict written ctxt pr thm kappa lr converted;
    (*the pairs of places of arguments of the head of prop that apply one constant or fixed
      variable to as many arguments*)
    fun shaped_conclusion prop =
      let
        val args = head_args ctxt prop;
        fun application t =
          let val (f, us) = Term.strip_comb t
          in if fixed_head ctxt f then SOME (f, length us) else NONE end;
        val places = 0 upto length args - 1;
        fun related j k =
          (case (application (nth args j), application (nth args k)) of
            (SOME (f, n), SOME (g, m)) => f aconv g andalso n = m
          | _ => false);
      in
        maps (fn j => map (pair j) (filter (fn k => k > j andalso related j k) places)) places
      end;
    fun from_theorem equality =
      (case read_prop ctxt concl of
        SOME (kappa, (l, r), converted) =>
          if not (is_eq_relation kappa) andalso l aconv r andalso is_Var l
          then fail (reflexivity_declared add (p ()) kappa)
          else if equality andalso not (is_eq_relation kappa)
          then fail (concludes add (p ()) kappa)
          else reading kappa (l, r) converted
      | NONE =>
          (*a reflexivity theorem of a relation not registered*)
          (case (add, reflexivity_relation ctxt concl) of
            (true, SOME R) => fail (reflexivity_declared true (p ()) R)
          | _ =>
              (*by_shape (rule_kind): the relation by the shape, the one pair of arguments of
                the head that apply one constant or fixed variable to as many arguments*)
              (case if by_shape then shaped_conclusion concl else [] of
                [jk] =>
                  (case relation_at ctxt concl jk of
                    SOME (kappa, lr) => reading kappa lr false
                  | NONE => Ordinary)
              | _ => Ordinary)));
    (*[cong] or [cong "(=)"]: an extended rule is refused*)
    fun equality () =
      (case from_theorem true of
        Extended rule => fail (rewrites_by add (p ()) (first_relation rule))
      | other => other);
  in
    (case named of
      From_Theorem => from_theorem false
    | Equality => equality ()
    | Written_Equality => equality ()
    | Instantiated_Equality => from_theorem true
    | Relation R0 =>
        let
          val R = the written;
          val (st, (lv, rv)) = statement R;
          (*a relation not registered yet has not had the check of its form*)
          val refusal = if is_none (read_prop ctxt st) then relation_refusal ctxt pr R0 else NONE;
          (*a conclusion with the head of R but other parameters: its relation named*)
          fun not_statement_of () =
            let
              val (head, args) =
                Term.strip_comb (Object_Logic.drop_judgment ctxt
                  (Envir.beta_norm (R0 $ Bound 1 $ Bound 0)));
              val (head', args') = Term.strip_comb (Object_Logic.drop_judgment ctxt concl);
              val j = find_index (fn t => t = Bound 1) args;
              val k = find_index (fn t => t = Bound 0) args;
            in
              (case
                if Term.aconv_untyped (head, head') andalso length args = length args' andalso
                  j >= 0 andalso k >= 0
                then relation_at ctxt concl (j, k) else NONE of
                SOME (kappa, _) => fail (other_parameters (p ()) R0 kappa)
              | NONE => fail (not_statement (p ()) R0))
            end;
        in
          (case (refusal, try (Pattern.match thy (st, concl)) (Vartab.empty, Vartab.empty)) of
            (SOME text, _) => Refused text
          | (NONE, NONE) =>
              (*an equality concluded: R is the relation of one of the rewritings*)
              (case read_prop ctxt concl of
                SOME (kappa, lr, converted) =>
                  if not (is_eq_relation kappa) then not_statement_of ()
                  else
                    (case reading kappa lr converted of
                      Extended rule =>
                        if exists (fn {rel, ...} => Pattern.matches thy (R, rel)) (#premises rule)
                        then Extended rule
                        else fail (no_rewriting (p ()) R0)
                    | Ordinary => fail (no_rewriting (p ()) R0)
                    | other => other)
              | NONE => not_statement_of ())
          | (NONE, SOME env) =>
              let val (l, r) = apply2 (Envir.subst_term env) (lv, rv) in
                if l aconv r andalso is_Var l then
                  if add then Reflexivity (Envir.beta_eta_contract (Envir.subst_term env R))
                  else fail (reflexivity_declared false (p ()) R0)
                else
                  (case read_prop_written ctxt written concl of
                    SOME (kappa, lr, converted) =>
                      if is_eq_relation kappa then
                        (case relation_refusal ctxt pr R0 of
                          SOME text => Refused text
                        | NONE => fail (not_statement (p ()) R0))
                      else reading kappa lr converted
                  | NONE => fail (not_statement (p ()) R0))
              end)
        end)
  end;

in

fun read_cong ctxt opt_R =
  read_rule false true ctxt
    (case opt_R of
      NONE => From_Theorem
    | SOME R =>
        let val R' = kernel_relation ctxt R
        in if is_equality ctxt R' then Written_Equality else Relation R' end);


(* the relation solvers: one pair shared by all relations *)

(*the subgoal states a registered relation other than \<equiv> that does not mention its
  parameters; closed by the relation's reflexivity, its conditions proved as conditions*)
fun relation_solver_tac match ctxt =
  SUBGOAL (fn (goal, i) => fn st =>
    let
      val names = Term.declare_free_names goal (Variable.names_of ctxt);
      val frees = map Free (Name.invent_names names "z" (map #2 (Logic.strip_params goal)));
      val concl = Term.subst_bounds (rev frees, Logic.strip_assums_concl goal);
      fun param t = member (op aconv) frees t;
    in
      (case Cong_Entailment.read_statement ctxt concl of
        SOME (U, _) =>
          if is_eq_relation U orelse Term.exists_subterm param U then no_tac st
          else
            (case Cong_Entailment.reflexivity ctxt (Thm.maxidx_of st) (Thm.cterm_of ctxt U) of
              SOME refl0 =>
                (case prove_conditions (simp_prover ctxt) ctxt refl0 of
                  SOME refl => (if match then match_tac else resolve_tac) ctxt [refl] i st
                | NONE => no_tac st)
            | NONE => no_tac st)
      | NONE => no_tac st)
    end);

val relation_unsafe_solver = mk_solver "relation unsafe" (relation_solver_tac false);
val relation_safe_solver = mk_solver "relation safe" (relation_solver_tac true);

(*the object logic's judgment, for the closure step of conditions (Raw_Simplifier.Judgment)*)
val _ = Theory.setup (set_judgment (try Object_Logic.judgment_name));


(* registering a relation by its reflexivity theorem *)

datatype 'a checked = Good of 'a | Bad of string;

(*R a b about variables of these names, above maxidx and those of R*)
fun statement_about maxidx cR a b =
  let
    val cT = Thm.dest_ctyp0 (Thm.ctyp_of_cterm cR);
    val i = Int.max (maxidx, Thm.maxidx_of_cterm cR) + 1;
  in Cong_Entailment.statement_of cR (Thm.var ((a, i), cT), Thm.var ((b, i), cT)) end;

(*what a transitivity and a symmetry rule of R have as premises and conclusion, for
  fitting_rules*)
fun transitivity_props maxidx cR =
  let val st = statement_about maxidx cR in ([st "x" "y", st "y" "z"], st "x" "z") end;
fun symmetry_props maxidx cR =
  let val st = statement_about maxidx cR in ([st "x" "y"], st "y" "x") end;

(*the instances of the rules that have premises, in this order but at any places, which with
  their conclusion match props and concl, the latest rule first, each with the places of these
  premises; the other premises are conditions*)
fun fitting_rules ctxt rules (props, concl) =
  let
    val target = fold_rev (curry Conjunction.mk_conjunction) props concl;
    fun instances th0 =
      let
        val th = Thm.incr_indexes (Thm.maxidx_of_cterm target + 1) (Thm.transfer' ctxt th0);
        val prems = Thm.prems_of th;
        (*n increasing places from i on*)
        fun places 0 _ = [[]]
          | places n i =
              if i >= length prems then []
              else map (cons i) (places (n - 1) (i + 1)) @ places n (i + 1);
        fun fits js =
          let val pattern = Logic.mk_conjunction_list (map (nth prems) js @ [Thm.concl_of th]) in
            try Thm.match (Thm.cterm_of ctxt pattern, target)
            |> Option.map (fn insts => (Thm.instantiate_beta insts th, js))
          end;
      in Seq.map_filter fits (Seq.of_list (places (length props) 0)) end;
  in Seq.maps instances (Seq.of_list rules) end;

(*the rules declared [trans] as transitivity rules of R, each with the places of R x y and
  R y z*)
fun transitivity_rules ctxt maxidx cR =
  fitting_rules ctxt (Calculation.get_trans_rules ctxt) (transitivity_props maxidx cR);

(*a variable that a condition mentions and R does not*)
fun outside_variable R conds =
  let val rvars = Term.add_vars R [] in
    get_first (fn c => find_first (not o member (op =) rvars) (rev (Term.add_vars c []))) conds
  end;

(*the conditions of a fitting transitivity rule: its premises but R x y and R y z*)
fun trans_conditions (trans, js) = fold nth_drop (rev js) (Thm.prems_of trans);

(*the transitivity rule of the relation instance V where it is used (Raw_Simplifier.Transitivity):
  conds \<Longrightarrow> V x y \<Longrightarrow> V y z \<Longrightarrow> V x z from the latest fitting rule declared [trans] whose
  conditions mention no variable outside V, V as given, the rule's own variables above maxidx*)
fun transitivity_of ctxt maxidx cV =
  transitivity_rules ctxt maxidx cV
  |> Seq.filter (is_none o outside_variable (Thm.term_of cV) o trans_conditions)
  |> Seq.pull
  |> Option.map (fn ((trans, js), _) => Thm.permute_prems 0 2 (Drule.rearrange_prems js trans));

val _ = Theory.setup (set_transitivity transitivity_of);

(*thm has the shape of a symmetry rule of R: R x y \<Longrightarrow> conds \<Longrightarrow> R y x*)
fun symmetry_shaped ctxt cR thm =
  is_some (Seq.pull (fitting_rules ctxt [thm] (symmetry_props ~1 cR)));

(*the symmetry rule of the relation instance V where it is used (Raw_Simplifier.Symmetry):
  V x y \<Longrightarrow> conds \<Longrightarrow> V y x from the latest fitting rule declared [sym], V as given, the rule's
  own variables above maxidx*)
fun symmetry_of ctxt maxidx cV =
  fitting_rules ctxt (Calculation.get_sym_rules ctxt) (symmetry_props maxidx cV)
  |> Seq.pull
  |> Option.map (fn ((sym, js), _) => Drule.rearrange_prems js sym);

val _ = Theory.setup (set_symmetry symmetry_of);

(*the checks of a relation to be registered, each with its complete text; Good with the text of
  the warning that no transitivity rule fits yet (it is looked up where it is used)*)
fun check_registration ctxt R thm =
  let
    val pr = Lazy.lazy (fn () => rule_printer ctxt thm);
    fun p () = Lazy.force pr;
    val registered_converse =
      let val (st, (l, r)) = statement R in
        (case Cong_Entailment.read_statement ctxt st of
          SOME (S, (a, b)) => if a aconv r andalso b aconv l then SOME S else NONE
        | NONE => NONE)
      end;
    (*a condition of rule that mentions a variable not in R, with rule attached*)
    fun outside rule_pr rule conds =
      outside_variable R conds
      |> Option.map (fn v =>
        let val pr' = rule_pr () in with_thm pr' rule (outside_relation pr' v R) end);
    fun trans_outside (fit as (trans, _)) =
      outside (fn () => rule_printer ctxt trans) trans (trans_conditions fit);
  in
    (case relation_refusal ctxt pr R of
      SOME text => Bad text
    | NONE =>
        (case registered_converse of
          SOME S => Bad (converse_of_registered (p ()) R S)
        | NONE =>
            (case outside p thm (Thm.prems_of thm) of
              SOME text => Bad text
            | NONE =>
                let val fitting = transitivity_rules ctxt ~1 (Thm.cterm_of ctxt R) in
                  (case Seq.pull fitting of
                    NONE => Good (SOME (no_transitivity (printer ctxt [R]) R))
                  | SOME (latest, _) =>
                      if is_some (Seq.pull (Seq.filter (is_none o trans_outside) fitting))
                      then Good NONE
                      else (*no fitting rule passes: the text for the latest*)
                        Bad (the (trans_outside latest)))
                end)))
  end;

(*a statement of R with all the arguments of its head variables: it matches the statements of R
  in every form of R's parameters*)
fun head_pattern ctxt R =
  let val (head, args) = Term.strip_comb (Object_Logic.drop_judgment ctxt (#1 (statement R)))
  in Term.list_comb (head, map_index (fn (i, t) => Var (("x", i), Term.fastype_of t)) args) end;

(*where the user writes the declaration, in the real run: the place of the warnings*)
fun really_visible (Context.Proof ctxt) = Context_Position.is_really_visible ctxt
  | really_visible (Context.Theory _) = false;

(*the relation with the engine, the reflexivity theorem a simp rule, the rules of the statements
  declared [simp] before, the relation solvers*)
fun register_relation R th0 context =
  let
    val ctxt = Context.proof_of context;
    val thm = prepare_rule ctxt th0;
  in
    (case check_registration ctxt R thm of
      Bad text => if Cong_Entailment.written_by_user context then error text else context
    | Good hint =>
        (if really_visible context then Option.app warning hint else ();
         context
        |> Cong_Entailment.register_relation rewrite {relation = R, reflexivity = thm}
        |> map_simpset (fn ctxt' =>
            ctxt'
            |> Context_Position.set_visible false
            |> add_simp th0
            |> Context_Position.restore_visible ctxt'
            |> add_statement_rules (head_pattern ctxt' R)
            |> add_unsafe_solver relation_unsafe_solver
            |> add_safe_solver relation_safe_solver)))
  end;


(* declarations *)

(*[cong], [cong del]; [cong "R"], [cong del "R"]; the modifiers simp cong:, cong add:, cong del:*)
datatype source = Plain | Named of term | Modifier;

(*an equality written in [cong "R"] is kept as a term that no morphism produces, so a later
  application tells it from a relation that a morphism has turned into an equality*)
fun written_equality T = Term.dummy_pattern (T --> T --> propT);
val is_written_equality = Term.is_dummy_pattern;

fun cong_declaration add source th context =
  let
    val ctxt = Context.proof_of context;
    val user = Cong_Entailment.written_by_user context;
    fun bad text = if user then error text else context;
    fun today () = map_simpset ((if add then add_cong else del_cong) th) context;
    fun extended (rule: ext_cong) =
     (if add andalso really_visible context then
        let
          val ts = snd (Term.strip_comb (#lhs rule));
          val thm = prepare_rule ctxt th;
          val pr = rule_printer ctxt thm;
          (*the argument premises in the walk order, at the places they have in the theorem;
            the conditions stay where they are*)
          val walked = map #index (#premises rule);
          val written = sort int_ord walked;
          val perm =
            map (fn j => (case find_index (fn i => i = j) written of ~1 => j | k => nth walked k))
              (0 upto Thm.nprems_of thm - 1);
        in
          if null (#frozen rule) then ()
          else warning (with_thm pr thm (frozen_warning pr (map (nth ts) (#frozen rule))));
          if walked = written then ()
          else warning (with_thm pr (Drule.rearrange_prems perm thm) reordered_warning);
          unregistered_relations ctxt rule
          |> List.app (fn R => warning (not_registered (printer ctxt [R]) R))
        end
      else ();
      map_simpset ((if add then add_ext_cong else del_ext_cong) rule) context);
    (*an equality as written on an ordinary rule is [cong], in every application of the
      declaration; a rule that became ordinary where a morphism instantiated its relation by an
      equality is skipped*)
    val written = (case source of Named R => is_written_equality R | _ => true);
    fun declare named =
      (case read_rule false add ctxt named th of
        Ordinary => if written orelse user then today () else context
      | Reflexivity kappa => register_relation kappa th context
      | Extended rule => extended rule
      | Refused text => bad text);
  in
    (case source of
      Plain => declare Equality
    | Named R =>
        if written then declare Written_Equality
        else
          let val R' = kernel_relation ctxt R in
            if is_equality ctxt R' then declare Instantiated_Equality
            (*an entailment rule into R', not a symmetry rule: as [cong entailment "R"]*)
            else if Cong_Entailment.reads_as_rule ctxt (SOME R') th andalso
              not (symmetry_shaped ctxt (Thm.cterm_of ctxt R') (prepare_rule ctxt th))
            then
              if add then Cong_Entailment.declare_rule rewrite (SOME R') th context
              else Cong_Entailment.delete_rule th context
            else declare (Relation R')
          end
    | Modifier =>
        if Cong_Entailment.has_relations ctxt then declare From_Theorem else today ())
  end;

fun cong_attribute add source = Thm.declaration_attribute (cong_declaration add source);

fun cong_named R = cong_attribute true (Named R);

fun relation_texts ctxt th Rs =
  let val pr = printer ctxt (Thm.full_prop_of th :: Rs)
  in (map (relation_text pr) Rs, Thm.string_of_thm (#ctxt pr) (#thm pr th)) end;

fun entailment_attribute opt_R =
  Thm.declaration_attribute (fn th => fn context =>
    Cong_Entailment.declare_rule rewrite
      (Option.map (kernel_relation (Context.proof_of context)) opt_R) th context);

(*the relation of [cong "R"]: a binary relation on one type; its
  result type, if undetermined, the object logic's truth values (Object_Logic.ensure_propT)*)
fun read_relation ctxt s =
  let
    val ctxt' = Proof_Context.set_mode Proof_Context.mode_pattern ctxt;
    val aT = TVar (("'a", 0), []) and bT = TVar (("'b", 0), []);
    val R =
      Syntax.parse_term ctxt' s
      |> Type.constraint (Type_Infer.paramify_vars (aT --> aT --> bT))
      |> Syntax.check_term ctxt';
    fun truth () = Term.domain_type (#2 (Object_Logic.judgment_const ctxt)) handle TERM _ => propT;
  in
    (case Term.range_type (Term.range_type (Term.fastype_of R)) of
      TVar v =>
        Term.map_types (Term.map_type_tvar (fn w => if w = v then truth () else TVar w)) R
    | _ => R)
  end;

val relation_arg =
  Scan.peek (fn context => Args.named_term (read_relation (Context.proof_of context)));

(*the relation of [cong "R"], [cong del "R"]; an equality (\<equiv> or the object logic's) as
  written_equality*)
fun read_named_relation ctxt s =
  let val R = read_relation ctxt s in
    if is_equality ctxt (kernel_relation ctxt R)
    then written_equality (Term.domain_type (Term.fastype_of R))
    else R
  end;

val cong_relation_arg =
  Scan.peek (fn context => Args.named_term (read_named_relation (Context.proof_of context)));

(*the relation of [cong "R"] in the form read_cong takes; an equality there reads as
  Written_Equality, as cong_declaration reads a written one*)
fun read_cong_relation ctxt s = kernel_relation ctxt (read_relation ctxt s);

val cong_att =
  Scan.lift (Args.$$$ "entailment") |--
    (Scan.lift Args.del >> K (Thm.declaration_attribute Cong_Entailment.delete_rule) ||
      Scan.option relation_arg >> entailment_attribute) ||
  Scan.lift Args.del |-- Scan.option cong_relation_arg >>
    (fn opt_R => cong_attribute false (case opt_R of NONE => Plain | SOME R => Named R)) ||
  Scan.lift (Scan.option Args.add) |-- Scan.option cong_relation_arg >>
    (fn opt_R => cong_attribute true (case opt_R of NONE => Plain | SOME R => Named R));

val cong_modifier_add = cong_attribute true Modifier;
val cong_modifier_del = cong_attribute false Modifier;

fun add_extended_cong opt_R th context =
  (case read_cong (Context.proof_of context) opt_R th of
    Extended rule => SOME (map_simpset (add_ext_cong rule) context)
  | _ => NONE);

fun del_extended_cong opt_R th context =
  (case read_cong (Context.proof_of context) opt_R th of
    Extended rule => map_simpset (del_ext_cong rule) context
  | _ => context);

fun covers_extended_cong ctxt opt_R general copy =
  (case (read_cong ctxt opt_R general, read_cong ctxt opt_R copy) of
    (Extended G, Extended C) => ext_covers ctxt G C
  | _ => false);


(* the kind of a reasoning rule *)

local

(*the pairs (x, y) that a conclusion P may relate: distinct variables of one type that are
  arguments of its head and occur nowhere else in P, the place of x first*)
fun candidate_pairs ctxt concl =
  let
    val vs =
      map_filter (fn Var v => if var_occurrences v concl = 1 then SOME v else NONE | _ => NONE)
        (head_args ctxt concl);
    fun pairs (v :: ws) = map (pair v) (filter (fn w => #2 w = #2 v) ws) @ pairs ws
      | pairs [] = [];
  in pairs vs end;

fun relation_of concl (x, y) =
  Envir.beta_eta_contract (Term.lambda (Var x) (Term.lambda (Var y) concl));

fun candidate_relations ctxt concl = map (relation_of concl) (candidate_pairs ctxt concl);

(*the relation to write for an extended rule: that of its conclusion, or of its first rewriting
  where the conclusion is \<equiv>*)
fun extended_relation (rule: ext_cong) =
  if is_eq_relation (#concl rule) then first_relation rule else #concl rule;

in

fun rule_kind ctxt th =
  let
    val thm = prepare_rule ctxt th;
    val concl = Thm.concl_of thm;
    val candidates = candidate_relations ctxt concl;
    val cert = Thm.cterm_of ctxt;
    fun transitive R =
      is_some (Seq.pull (fitting_rules ctxt [thm] (transitivity_props ~1 (cert R))));
    fun symmetric R = symmetry_shaped ctxt (cert R) thm;
    (*the one candidate that the rule fits*)
    fun the_one test = (case filter test candidates of [R] => SOME R | _ => NONE);
    val written = relation_term ctxt;
    (*an entailment, read by the registry where it reads the conclusion; otherwise by the one
      candidate whose two variables are also arguments of the head of the last premise (each
      pair in one order: the engine would read the other as the converse)*)
    fun entailment () =
      (case Cong_Entailment.read_statement ctxt concl of
        SOME (W, _) =>
          if Cong_Entailment.reads_as_rule ctxt NONE thm then SOME (W, true) else NONE
      | NONE =>
          (case Logic.strip_imp_prems (Thm.prop_of thm) of
            [] => NONE
          | prems =>
              let
                val args = head_args ctxt (List.last prems);
                fun in_premise (x, y) =
                  member (op aconv) args (Var x) andalso member (op aconv) args (Var y);
                val Rs =
                  map (relation_of concl) (filter in_premise (candidate_pairs ctxt concl))
                  |> filter (fn R => Cong_Entailment.reads_as_rule ctxt (SOME R) thm);
              in (case Rs of [R] => SOME (R, false) | _ => NONE) end));
  in
    (case (the_one transitive, the_one symmetric) of
      (SOME R, _) => Transitivity_Rule (written R)
    | (NONE, SOME R) => Symmetry_Rule (written R)
    | (NONE, NONE) =>
        (case reflexivity_relation ctxt concl of
          SOME R =>
            Reflexivity_Rule
              (written R,
                {transitivity = is_some (Seq.pull (transitivity_rules ctxt ~1 (cert R)))})
        | NONE =>
            (*an ordinary rule: one that stock takes and that has the shape of an extended
              rule*)
            (case read_rule true true ctxt From_Theorem thm of
              Extended rule =>
                Extended_Rule (written (extended_relation rule),
                  {unregistered = map written (unregistered_relations ctxt rule)})
            | reading =>
                (case entailment () of
                  SOME (W, reg) => Entailment_Rule (written W, {registered = reg})
                | NONE =>
                    if
                      (case reading of
                        Ordinary => can (Raw_Simplifier.add_cong thm) ctxt
                      | _ => false)
                    then Ordinary_Rule
                    else Other_Theorem))))
  end;

end;


(* simp flip: *)

val simp_flip =
  attrib (fn th => fn ctxt =>
    flip_simp th ctxt handle NO_SYMMETRY (R, rule) =>
      let val pr = rule_printer ctxt rule
      in error (with_thm pr rule (cannot_flip pr R)) end);

end;



(** concrete syntax of attributes **)

(* add / del *)

val simpN = "simp";
val flipN = "flip"
val congN = "cong";
val onlyN = "only";
val no_asmN = "no_asm";
val no_asm_useN = "no_asm_use";
val no_asm_simpN = "no_asm_simp";
val asm_lrN = "asm_lr";


(* simprocs *)

local

val add_del =
  (Args.del -- Args.colon >> K del_proc ||
    Scan.option (Args.add -- Args.colon) >> K add_proc)
  >> (fn f => fn simproc => Morphism.entity (fn phi => Thm.declaration_attribute
      (K (map_simpset (f (transform_simproc phi simproc))))));

in

val simproc_att =
  (Args.context -- Scan.lift add_del) :|-- (fn (ctxt, decl) =>
    Scan.repeat1 (Scan.lift (Args.named_attribute (decl o #2 o check_simproc ctxt))))
  >> (fn atts => Thm.declaration_attribute (fn th =>
        fold (fn att => Thm.attribute_declaration (Morphism.form att) th) atts));

end;


(* conversions *)

local

fun conv_mode x =
  ((Args.parens (Args.$$$ no_asmN) >> K simplify ||
    Args.parens (Args.$$$ no_asm_simpN) >> K asm_simplify ||
    Args.parens (Args.$$$ no_asm_useN) >> K full_simplify ||
    Scan.succeed asm_full_simplify) |> Scan.lift) x;

in

val simplified = conv_mode -- Attrib.thms >>
  (fn (f, ths) => Thm.rule_attribute ths (fn context =>
    f (Context.proof_of context |>
      (if null ths then I else clear_simpset #> add_simps ths))));

end;


(* rules by a pattern *)

val del_pattern =
  Scan.lift (Args.del -- Args.colon) |--
    Scan.repeat1 (Scan.peek (Args.named_term o read_simp_pattern o Context.proof_of))
  >> (fn pats => Thm.declaration_attribute (K (map_simpset (fold del_simps_matching pats))));


(* setup attributes *)

val cong_format = Scan.succeed (Thm.rule_attribute [] (Context.proof_of #> mk_cong));

val _ = Theory.setup
 (Attrib.setup \<^binding>\<open>simp\<close> (del_pattern || Attrib.add_del simp_add simp_del)
    "declaration of Simplifier rewrite rule" #>
  Attrib.setup \<^binding>\<open>cong\<close> cong_att
    "declaration of Simplifier congruence rule" #>
  Attrib.setup \<^binding>\<open>simproc\<close> simproc_att
    "declaration of simplification procedures" #>
  Attrib.setup \<^binding>\<open>simplified\<close> simplified "simplified rule" #>
  Attrib.setup \<^binding>\<open>cong_format\<close> cong_format "internal format of Simplifier cong rule");



(** method syntax **)

val cong_modifiers =
 [Args.$$$ congN -- Args.colon >> K (Method.modifier cong_modifier_add \<^here>),
  Args.$$$ congN -- Args.add -- Args.colon >> K (Method.modifier cong_modifier_add \<^here>),
  Args.$$$ congN -- Args.del -- Args.colon >> K (Method.modifier cong_modifier_del \<^here>)];

val simp_modifiers =
 [Args.$$$ simpN -- Args.colon >> K (Method.modifier simp_add \<^here>),
  Args.$$$ simpN -- Args.add -- Args.colon >> K (Method.modifier simp_add \<^here>),
  Args.$$$ simpN -- Args.del -- Args.colon >> K (Method.modifier simp_del \<^here>),
  Args.$$$ simpN -- Args.$$$ flipN -- Args.colon >> K (Method.modifier simp_flip \<^here>),
  Args.$$$ simpN -- Args.$$$ onlyN -- Args.colon >>
    K {init = clear_simpset, attribute = simp_add, pos = \<^here>}]
   @ cong_modifiers;

val simp_modifiers' =
 [Args.add -- Args.colon >> K (Method.modifier simp_add \<^here>),
  Args.del -- Args.colon >> K (Method.modifier simp_del \<^here>),
  Args.$$$ flipN -- Args.colon >> K (Method.modifier simp_flip \<^here>),
  Args.$$$ onlyN -- Args.colon >>
    K {init = clear_simpset, attribute = simp_add, pos = \<^here>}]
   @ cong_modifiers;

val simp_options =
 (Args.parens (Args.$$$ no_asmN) >> K simp_tac ||
  Args.parens (Args.$$$ no_asm_simpN) >> K asm_simp_tac ||
  Args.parens (Args.$$$ no_asm_useN) >> K full_simp_tac ||
  Args.parens (Args.$$$ asm_lrN) >> K asm_lr_simp_tac ||
  Scan.succeed asm_full_simp_tac);

fun simp_method more_mods meth =
  Scan.lift simp_options --|
    Method.sections (more_mods @ simp_modifiers') >>
    (fn tac => fn ctxt => METHOD (fn facts => meth ctxt tac facts));



(** setup **)

fun method_setup more_mods =
  Method.setup \<^binding>\<open>simp\<close>
    (simp_method more_mods (fn ctxt => fn tac => fn facts =>
      HEADGOAL (Method.insert_tac ctxt facts THEN'
        (CHANGED_PROP oo tac) ctxt)))
    "simplification" #>
  Method.setup \<^binding>\<open>simp_all\<close>
    (simp_method more_mods (fn ctxt => fn tac => fn facts =>
      ALLGOALS (Method.insert_tac ctxt facts) THEN
        (CHANGED_PROP o PARALLEL_ALLGOALS o tac) ctxt))
    "simplification (all goals)";

fun unsafe_solver_tac ctxt =
  FIRST' [resolve_tac ctxt (Drule.reflexive_thm :: prems_of ctxt), assume_tac ctxt];
val unsafe_solver = mk_solver "Pure unsafe" unsafe_solver_tac;

(*no premature instantiation of variables during simplification*)
fun safe_solver_tac ctxt =
  FIRST' [match_tac ctxt (Drule.reflexive_thm :: prems_of ctxt), eq_assume_tac];
val safe_solver = mk_solver "Pure safe" safe_solver_tac;

val _ =
  Theory.setup
    (method_setup [] #> Context.theory_map (map_simpset (
      empty_simpset
      #> set_safe_solver safe_solver
      #> set_unsafe_solver unsafe_solver
      #> set_subgoaler asm_simp_tac)));

end;

structure Basic_Simplifier: BASIC_SIMPLIFIER = Simplifier;
open Basic_Simplifier;


(* for libraries that must also build without this feature *)

val _ = Theory.setup
  @{provide_feature Raw_Simplifier.loop_detection = Raw_Simplifier.simp_loop_detection};
val _ = Theory.setup @{provide_feature Raw_Simplifier.catch_loop};
val _ = Theory.setup
  @{provide_feature Raw_Simplifier.conditions_once = Raw_Simplifier.simp_conditions_once};
val _ = Theory.setup @{provide_feature Simp_Steps.limited};
