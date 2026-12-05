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
  val set_mksimps: (Proof.context -> thm -> thm list) -> Proof.context -> Proof.context
  val rewrite: Proof.context -> conv
  val asm_rewrite: Proof.context -> conv
  val full_rewrite: Proof.context -> conv
  val asm_lr_rewrite: Proof.context -> conv
  val asm_full_rewrite: Proof.context -> conv
  val cong_modifiers: Method.modifier parser list
  val simp_modifiers': Method.modifier parser list
  val simp_modifiers: Method.modifier parser list
  val method_setup: Method.modifier parser list -> theory -> theory
  val unsafe_solver_tac: Proof.context -> int -> tactic
  val unsafe_solver: solver
  val safe_solver_tac: Proof.context -> int -> tactic
  val safe_solver: solver
  val prune_params_tac: Proof.context -> tactic
  (*extended_cong: a theorem read as a congruence rule; the relation argument, if any, is a
    relation 'a => 'a => prop*)
  datatype cong_reading =
      Ordinary                  (*no registered relation other than \<equiv> in it*)
    | Reflexivity of term       (*C \<Longrightarrow> R x x: the relation R*)
    | Extended of ext_cong      (*checked*)
    | Refused of string         (*a failed check, with its message*)
  val read_cong: Proof.context -> term option -> thm -> cong_reading
  (*the relations read from the theorem; NONE: nothing added, never an error*)
  val add_extended_cong: thm -> Context.generic -> Context.generic option
  val del_extended_cong: thm -> Context.generic -> Context.generic
  (*covers_extended_cong ctxt general copy: general does at copy's left side what copy does,
    so concept need not import copy (rule3/final.md 1.5); false unless both are extended
    congruence rules*)
  val covers_extended_cong: Proof.context -> thm -> thm -> bool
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
val simp_flip = attrib flip_simp;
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
    nonempty_list "condition solvers:" pretty_condition_solver (#condition_solvers ext) @
     [Pretty.big_list "mksimps handlers:" (map pretty_mksimps_handler (#mksimps_handlers ss)),
      Pretty.strs ("loopers:" :: map quote (#loopers ss)),
      Pretty.strs ("unsafe solvers:" :: map quote (#unsafe_solvers ss)),
      Pretty.strs ("safe solvers:" :: map quote (#safe_solvers ss))]
    |> Pretty.chunks
  end;



(** simplification tactics and rules **)

fun solve_all_tac solvers ctxt =
  let
    val subgoal_tac = subgoal_tac (set_solvers solvers ctxt);
    val solve_tac = subgoal_tac THEN_ALL_NEW (K no_tac);
  in DEPTH_SOLVE (solve_tac 1) end;

(*NOTE: may instantiate unknowns that appear also in other subgoals*)
fun generic_simp_tac safe mode ctxt =
  let
    val loop_tac = loop_tac ctxt;
    val (unsafe_solvers, solvers) = solvers ctxt;
    val solve_tac = FIRST' (map (solver ctxt)
      (rev (if safe then solvers else unsafe_solvers)));

    fun simp_loop_tac i =
      generic_rewrite_goal_tac mode (solve_all_tac unsafe_solvers) ctxt i THEN
      (solve_tac i ORELSE TRY ((loop_tac THEN_ALL_NEW simp_loop_tac) i));
  in PREFER_GOAL (simp_loop_tac 1) end;

(*the prover of the simplification tactics: the subgoaler with the unsafe solvers of ctxt*)
fun simp_prover ctxt =
  let
    val (unsafe_solvers, _) = solvers ctxt;
    val tacf = solve_all_tac (rev unsafe_solvers);
  in fn s => fn th => Option.map #1 (Seq.pull (tacf s th)) end;

local

fun simp rew mode ctxt thm = rew mode (simp_prover ctxt) ctxt thm;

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



(** extended congruence rules (extended_cong, F8.1, F8.2) **)

datatype cong_reading =
    Ordinary
  | Reflexivity of term
  | Extended of ext_cong
  | Refused of string;

local

fun is_eq_relation (Const ("Pure.eq", _)) = true
  | is_eq_relation _ = false;

fun string_of ctxt = Syntax.string_of_term ctxt;
fun with_thm ctxt th text = text ^ "\n" ^ Thm.string_of_thm ctxt th;

(*a term in a warning or error: a compound one quoted (the owner, 12-05)*)
fun term_text ctxt t =
  (case t of
    _ $ _ => quote (string_of ctxt t)
  | Abs _ => quote (string_of ctxt t)
  | _ => string_of ctxt t);

(*assumption three and its case six (plan 2, 12-05): warnings, approved by the owner 12-05*)
fun conflict_text ctxt th
    {rule = E: Raw_Simplifier.ext_cong, lhs, arg, premises = (P, Q), same} =
  let
    fun name n th' =
      if Thm_Name.is_empty n then Thm.string_of_thm ctxt th' else Thm_Name.print n;
    val N = name (Thm.get_name_hint th) th and M = name (#name E) (#thm E);
    val T = term_text ctxt (nth (snd (Term.strip_comb lhs)) arg);
  in
    "The congruence rules " ^ N ^ " and " ^ M ^ " give the argument " ^ T ^ " of " ^
    term_text ctxt lhs ^ " the premises " ^ term_text ctxt P ^ " and " ^ term_text ctxt Q ^
    (if same then " of the same relation, neither of which has all the hypotheses of the other"
     else " of different relations under different hypotheses about other arguments") ^
    ": simplifying terms of this form nested in one another at " ^ T ^
    " takes time exponential in the depth of nesting" ^
    (if same then "; state one rule whose premise for " ^ T ^ " has the hypotheses of both"
     else "")
  end;

(*a relation as the user writes it: without the judgment, eta-contracted*)
fun relation_term ctxt (Abs (x, T, Abs (y, U, body))) =
      Envir.eta_contract (Abs (x, T, Abs (y, U, Object_Logic.drop_judgment ctxt body)))
  | relation_term _ R = R;
fun string_of_relation ctxt R = string_of ctxt (relation_term ctxt R);
fun relation_text ctxt R = term_text ctxt (relation_term ctxt R);


(* texts (drafts, plan 3.7) *)

(*R as a term in the text, src as written in the attribute*)
fun no_transitivity R src =
  "No transitivity rule for the relation " ^ R ^ ": declare one with [trans] before [cong " ^
    quote src ^ "]";
fun not_accepted P R =
  "The condition " ^ P ^ " of this rule of the relation " ^ R ^
    " is not accepted by any condition solver:";
fun not_of_relation P R =
  "The condition " ^ P ^ " of this rule of the relation " ^ R ^
    " mentions a variable that is not a variable of the relation:";
fun bad_relation R =
  "Bad relation " ^ R ^ ": it must be a constant or fixed variable other than = applied to \
  \arguments, two of which are the related terms";
fun not_registered R src =
  R ^ " is not a registered relation: declare its reflexivity theorem with [cong " ^ quote src ^
    "] first:";
fun not_statement R = "The conclusion is not a statement of the relation " ^ R ^ ":";
fun undetermined v P =
  "Bad congruence rule: the conclusion does not determine the variable " ^ v ^
    " of the premise " ^ P ^ ":";
fun bad_premise P =
  "Bad congruence rule: the premise " ^ P ^ " must relate an argument of the left-hand side \
  \to a new variable, or must not mention the right-hand side:";
fun relates_by R =
  "This congruence rule relates by " ^ R ^ ": declare it with [cong \"S\"], where S is the \
  \relation of its conclusion:";
fun delete_by R =
  "This congruence rule relates by " ^ R ^ ": delete it with [cong del \"S\"], where S is the \
  \relation of its conclusion:";
val bad_shape =
  "Bad congruence rule: its conclusion must relate f t\<^sub>1 \<dots> t\<^sub>n to \
  \f u\<^sub>1 \<dots> u\<^sub>n, f a constant or free variable:";
fun two_premises t =
  "Bad congruence rule: the argument " ^ t ^ " has two premises:";
fun not_frozen u t =
  "Bad congruence rule: the argument " ^ u ^ " of the right-hand side is neither the \
  \argument " ^ t ^ " of the left-hand side nor the new variable of a premise:";
fun own_variables P =
  "Bad congruence rule: the relation of the premise " ^ P ^
    " mentions a variable bound in this premise:";
fun bad_hypothesis P =
  "Bad congruence rule: a hypothesis of the premise " ^ P ^ " mentions a variable that is \
  \neither on the left-hand side nor the new variable of an earlier premise:";
fun not_new v P =
  "Bad congruence rule: the new variable " ^ v ^ " of the premise " ^ P ^ " occurs elsewhere \
  \than in this premise, its place on the right-hand side and hypotheses of later premises:";
fun converse_of_registered R S =
  "The relation " ^ R ^ " is the converse of the registered relation " ^ S ^
    ": register only one of them:";
val is_reflexivity =
  "This is a reflexivity theorem: register its relation R with [cong \"R\"]:";
val no_unregistering = "A registered relation cannot be removed:";
fun frozen_warning ts =
  "This congruence rule gives no premise to the " ^
    (case ts of [t] => "argument " ^ t ^ ", so it is" | _ => "arguments " ^ commas ts ^
      ", so they are") ^
    " frozen: never simplified where the rule is taken:";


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


(* reading a congruence rule (F8.1) *)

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
      converted: bool, own: bool};

(*a premise \<And>z. H \<Longrightarrow> S (t z) (u z), u the i-th variable of the right-hand side*)
fun read_premise ctxt ts us prem =
  let
    val params = Logic.strip_params prem;
    val (zs, ctxt') = Variable.variant_fixes (map #1 params) ctxt;
    val frees = map2 (fn z => fn (_, T) => Free (z, T)) zs params;
    val concl = Term.subst_bounds (rev frees, Logic.strip_assums_concl prem);
    fun abstract t = Envir.eta_contract (fold_rev Term.lambda frees t);
  in
    (case read_prop ctxt' concl of
      SOME (S, (a, b), converted) =>
        (case abstract b of
          b' as Var v =>
            (case find_index (fn u => u aconv b') us of
              ~1 => Condition
            | i =>
                if nth ts i aconv abstract a then
                  Argument {arg = i, params = params, hyps = Logic.strip_assums_hyp prem,
                    rel = S, new = v, converted = converted,
                    own = exists (fn z => Term.exists_subterm (fn t => t aconv z) S) frees}
                else Condition)
        | _ => Condition)
    | NONE => Condition)
  end;

fun var_occurrences v t =
  Term.fold_aterms (fn Var w => if w = v then Integer.add 1 else I | _ => I) t 0;

(*the record of an extended rule (F2.4), after the checks of plan 3.2 with restriction 6;
  Ordinary when every relation in it is \<equiv>*)
fun read_extended ctxt th0 thm kappa (l, r) concl_converted =
  let
    val fail = Refused o with_thm ctxt th0;
    (*the rule is stored as declared (a condition \<forall>n. P n must keep its binder for the
      prover); only its patterns are read eta-contracted, and the traversal eliminates the
      premises of an instance up to beta-eta*)
    val prems = Thm.prems_of thm;
    val (f, ts) = Term.strip_comb l ||> map Envir.eta_contract;
    val (g, us) = Term.strip_comb r ||> map Envir.eta_contract;
    val positions = 0 upto length ts - 1;
  in
    if not (is_Const f orelse is_Free f) orelse not (f aconv g) orelse length us <> length ts
    then if is_eq_relation kappa then Ordinary else fail bad_shape
    else
      let
        val readings = map (read_premise (Variable.declare_thm thm ctxt) ts us) prems;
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
        fun prem j = term_text ctxt (nth prems j);
        fun var v = term_text ctxt (Var v);

        (*restriction 1: one premise per argument; restriction 6*)
        fun check_args () =
          (case duplicates (op =) (map (#arg o #2) args) of
            k :: _ => SOME (two_premises (term_text ctxt (nth ts k)))
          | [] => get_first (fn (j, a) => if #own a then SOME (own_variables (prem j)) else NONE)
              args);
        fun check_frozen () =
          get_first (fn k =>
              if has_premise k orelse nth us k aconv nth ts k then NONE
              else SOME (not_frozen (term_text ctxt (nth us k)) (term_text ctxt (nth ts k))))
            positions;
        (*restriction 1: a new variable is not on the left-hand side, nowhere else on the
          right-hand side, not in the conclusion relation*)
        fun check_new () =
          get_first (fn (j, a) =>
              let val v = #new a in
                if member (op =) lvars v orelse occurs v kappa orelse
                  exists (fn k => k <> #arg a andalso occurs v (nth us k)) positions
                then SOME (not_new (var v) (prem j)) else NONE
              end)
            args;
        (*restrictions 2 and 3: conditions and premise relations mention no new variable, and
          their variables are fixed by the left-hand side or the conclusion relation*)
        fun check_determined () =
          let
            fun determined j t =
              get_first (fn v =>
                  if member (op =) lvars v orelse member (op =) kvars v then NONE
                  else if member (op =) news v then SOME (bad_premise (prem j))
                  else SOME (undetermined (var v) (prem j)))
                (rev (Term.add_vars t []));
          in
            get_first (fn j => determined j (nth prems j)) conds
            |> (fn NONE => get_first (fn (j, a) => determined j (#rel a)) args | some => some)
          end;
        (*restriction 4: hypotheses mention the left-hand side and new variables of earlier
          premises*)
        fun check_hyps () =
          get_first (fn (j, a) =>
              let val earlier = map (#new o #2) (filter (fn (i, _) => i < j) args) in
                if forall (fn v => member (op =) lvars v orelse member (op =) earlier v)
                  (fold Term.add_vars (#hyps a) [])
                then NONE else SOME (bad_hypothesis (prem j))
              end)
            args;
      in
        if is_eq_relation kappa andalso forall (is_eq_relation o #rel o #2) args then Ordinary
        else
          (case get_first (fn check => check ())
              [check_args, check_frozen, check_new, check_determined, check_hyps] of
            SOME text => fail text
          | NONE =>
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
                val hyp_reads = positions |> filter (fn k => exists (meets (arg_vars k)) all_hyps);
                fun hyp_vars hyps =
                  positions |> filter (fn k =>
                    exists (meets (arg_vars k)) hyps orelse
                    exists (fn (_, a) => #arg a = k andalso exists (occurs (#new a)) hyps) args);
                fun hyp_news hyps =
                  args |> map_filter (fn (_, a) =>
                    if exists (occurs (#new a)) hyps then SOME (#arg a) else NONE);
                val premises =
                  args |> map (fn (j, a) =>
                    {arg = #arg a, index = j, params = #params a, hyps = #hyps a, rel = #rel a,
                      new = #new a, hyp_vars = hyp_vars (#hyps a),
                      hyp_news = hyp_news (#hyps a)});
                val position_fixed =
                  exists (not o member (op =) lvars) kvars orelse
                  exists (not o member (op =) (Term.add_tvars l [])) (Term.add_tvars kappa []);
                (*argument premises and the conclusion with \<equiv> (F8.1); conditions as written*)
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
                 {thm = Thm.trim_context thm', name = Thm.get_name_hint th0, id = serial (),
                  lhs = Envir.eta_contract l, concl = kappa, conds = conds, premises = premises,
                  frozen = filter_out has_premise positions, reads = reads,
                  hyp_reads = hyp_reads, position_fixed = position_fixed}
              end)
      end
  end;

in

fun read_cong ctxt opt_R th0 =
  let
    val thy = Proof_Context.theory_of ctxt;
    val thm = prepare_rule ctxt th0;
    val concl = Thm.concl_of thm;
    val fail = Refused o with_thm ctxt th0;
    fun reading kappa (l, r) converted =
      if not (is_eq_relation kappa) andalso l aconv r andalso is_Var l
      then Reflexivity kappa
      else read_extended ctxt th0 thm kappa (l, r) converted;
  in
    (case opt_R of
      NONE =>
        (case read_prop ctxt concl of
          SOME (kappa, lr, converted) => reading kappa lr converted
        | NONE => Ordinary)
    | SOME R0 =>
        let
          val R = Logic.incr_indexes ([], Thm.maxidx_of thm + 1) R0;
          val name = relation_text ctxt R0;
          val (st, (lv, rv)) = statement R;
        in
          if is_equality ctxt R then
            (case read_prop ctxt concl of
              SOME (kappa, lr, converted) =>
                if is_eq_relation kappa then reading kappa lr converted
                else fail (not_statement name)
            | NONE => Ordinary)
          else
            (case try (Pattern.match thy (st, concl)) (Vartab.empty, Vartab.empty) of
              NONE => fail (not_statement name)
            | SOME env =>
                let val (l, r) = apply2 (Envir.subst_term env) (lv, rv) in
                  if l aconv r andalso is_Var l
                  then Reflexivity (Envir.beta_eta_contract (Envir.subst_term env R))
                  else
                    (case read_prop ctxt concl of
                      SOME (kappa, lr, converted) =>
                        if is_eq_relation kappa then fail (bad_relation name)
                        else reading kappa lr converted
                    | NONE => fail (not_registered name (string_of_relation ctxt R0)))
                end)
        end)
  end;


(* the relation solvers (F8.2): one pair shared by all relations *)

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
            (case Cong_Entailment.reflexivity ctxt (Thm.maxidx_of st) U of
              SOME refl0 =>
                (case prove_conditions (simp_prover ctxt) ctxt refl0 of
                  SOME refl => (if match then match_tac else resolve_tac) ctxt [refl] i st
                | NONE => no_tac st)
            | NONE => no_tac st)
      | NONE => no_tac st)
    end);

val relation_unsafe_solver = mk_solver "relation unsafe" (relation_solver_tac false);
val relation_safe_solver = mk_solver "relation safe" (relation_solver_tac true);


(* registering a relation by its reflexivity theorem (F8.2, plan 3.1) *)

datatype 'a checked = Good of 'a | Bad of string;

(*conds \<Longrightarrow> R x y \<Longrightarrow> R y z \<Longrightarrow> R x z, an instance of a rule declared [trans]*)
fun transitivity_of ctxt R =
  let
    val T = Term.domain_type (Term.fastype_of R);
    val i = Term.maxidx_of_term R + 1;
    val x = Var (("x", i), T) and y = Var (("y", i), T) and z = Var (("z", i), T);
    fun st a b = Envir.beta_norm (R $ a $ b);
    val target = Thm.cterm_of ctxt (Logic.mk_conjunction_list [st x y, st y z, st x z]);
    fun instance th0 =
      let val th = Thm.incr_indexes (i + 1) (Thm.transfer' ctxt th0) in
        (case rev (Thm.prems_of th) of
          p2 :: p1 :: _ =>
            let val pattern = Logic.mk_conjunction_list [p1, p2, Thm.concl_of th] in
              (case try Thm.match (Thm.cterm_of ctxt pattern, target) of
                SOME insts => SOME (Thm.instantiate_beta insts th)
              | NONE => NONE)
            end
        | _ => NONE)
      end;
  in get_first instance (Calculation.get_trans_rules ctxt) end;

(*the checks of plan 3.1 (and the converse, F8.2): the transitivity rule*)
fun check_registration ctxt R thm =
  let
    val name = relation_text ctxt R;
    val (head, args) =
      Term.strip_comb (Object_Logic.drop_judgment ctxt (Envir.beta_norm (R $ Bound 1 $ Bound 0)));
    val shape =
      (case head of Const _ => true | Free (x, _) => Variable.is_fixed ctxt x | _ => false) andalso
      length (filter (fn t => t = Bound 1) args) = 1 andalso
      length (filter (fn t => t = Bound 0) args) = 1 andalso
      forall (fn t => t = Bound 0 orelse t = Bound 1 orelse not (Term.is_open t)) args;
    val registered_converse =
      let val (st, (l, r)) = statement R in
        (case Cong_Entailment.read_statement ctxt st of
          SOME (S, (a, b)) => if a aconv r andalso b aconv l then SOME S else NONE
        | NONE => NONE)
      end;
    val rvars = Term.add_vars R [];
    fun check_conditions conds =
      get_first (fn c =>
          if exists (not o member (op =) rvars) (Term.add_vars c [])
          then SOME (not_of_relation (term_text ctxt c) name)
          else if not (condition_accepted ctxt (Envir.beta_eta_contract c))
          then SOME (not_accepted (term_text ctxt c) name)
          else NONE)
        conds;
  in
    if not shape orelse is_equality ctxt (converse R) then Bad (bad_relation name)
    else
      (case registered_converse of
        SOME S => Bad (converse_of_registered name (relation_text ctxt S))
      | NONE =>
          (case transitivity_of ctxt R of
            NONE => Bad (no_transitivity name (string_of_relation ctxt R))
          | SOME trans =>
              (case check_conditions (Thm.prems_of thm) of
                SOME text => Bad text
              | NONE =>
                  (case check_conditions (take (Thm.nprems_of trans - 2) (Thm.prems_of trans)) of
                    SOME text => Bad text
                  | NONE => Good trans))))
  end;

(*the relation with the engine, the reflexivity theorem a simp rule, the relation solvers*)
fun register_relation R th0 context =
  let
    val ctxt = Context.proof_of context;
    val thm = prepare_rule ctxt th0;
  in
    (case check_registration ctxt R thm of
      Bad text =>
        if Cong_Entailment.written_by_user context then error (with_thm ctxt th0 text)
        else context
    | Good trans =>
        context
        |> Cong_Entailment.register_relation rewrite
            {relation = R, reflexivity = thm, transitivity = trans}
        |> map_simpset (fn ctxt' =>
            ctxt'
            |> Context_Position.set_visible false
            |> add_simp th0
            |> Context_Position.restore_visible ctxt'
            |> add_unsafe_solver relation_unsafe_solver
            |> add_safe_solver relation_safe_solver))
  end;


(* declarations (F8.1) *)

(*[cong], [cong del]; [cong "R"], [cong del "R"]; the modifiers simp cong:, cong add:, cong del:*)
datatype source = Plain | Named of term | Modifier;

fun cong_declaration add source th context =
  let
    val ctxt = Context.proof_of context;
    val user = Cong_Entailment.written_by_user context;
    fun bad text = if user then error text else context;
    fun today () = map_simpset ((if add then add_cong else del_cong) th) context;
    fun extended (rule: ext_cong) =
     (if add andalso user then
        let val ts = snd (Term.strip_comb (#lhs rule)) in
          if null (#frozen rule) then ()
          else
            warning
              (with_thm ctxt th (frozen_warning (map (term_text ctxt o nth ts) (#frozen rule))));
          List.app (warning o conflict_text ctxt th) (Raw_Simplifier.ext_conflicts ctxt rule)
        end
      else ();
      map_simpset ((if add then add_ext_cong else del_ext_cong) rule) context);
    (*a relation in the rule other than \<equiv>*)
    fun rule_relation (rule: ext_cong) =
      relation_text ctxt
        (if is_eq_relation (#concl rule) then
          the_default (#concl rule)
            (find_first (not o is_eq_relation) (map #rel (#premises rule)))
        else #concl rule);
  in
    (case source of
      Named R =>
        (case read_cong ctxt (SOME (kernel_relation ctxt R)) th of
          (*an equality as written (read_cong_relation records it as \<equiv>) on an ordinary
            rule is [cong], in every application of the declaration; a rule that became
            ordinary where a morphism instantiated its relation by an equality is skipped*)
          Ordinary => if is_eq_relation R orelse user then today () else context
        | Reflexivity kappa =>
            if add then register_relation kappa th context
            else bad (with_thm ctxt th no_unregistering)
        | Extended rule => extended rule
        | Refused text => bad text)
    | _ =>
        if not (Cong_Entailment.has_relations ctxt) then today ()
        else
          (case read_cong ctxt NONE th of
            Ordinary => today ()
          | Reflexivity _ =>
              bad (with_thm ctxt th (if add then is_reflexivity else no_unregistering))
          | Extended rule =>
              (case source of
                Modifier => extended rule
              | _ =>
                  bad (with_thm ctxt th
                    ((if add then relates_by else delete_by) (rule_relation rule))))
          | Refused text => bad text))
  end;

fun cong_attribute add source = Thm.declaration_attribute (cong_declaration add source);

fun entailment_attribute opt_R =
  Thm.declaration_attribute (fn th => fn context =>
    Cong_Entailment.declare_rule rewrite
      (Option.map (kernel_relation (Context.proof_of context)) opt_R) th context);

(*the relation of [cong "R"]: a binary relation on one type (interface_for_phase2 0.1)*)
fun read_relation ctxt s =
  let
    val ctxt' = Proof_Context.set_mode Proof_Context.mode_pattern ctxt;
    val aT = TVar (("'a", 0), []) and bT = TVar (("'b", 0), []);
  in
    Syntax.parse_term ctxt' s
    |> Type.constraint (Type_Infer.paramify_vars (aT --> aT --> bT))
    |> Syntax.check_term ctxt'
  end;

val relation_arg =
  Scan.peek (fn context => Args.named_term (read_relation (Context.proof_of context)));

(*the relation of [cong "R"], [cong del "R"]: an equality as written (\<equiv> or the object
  logic's) is kept as \<equiv>, which no morphism changes; so a later application can tell it
  from a relation that a morphism has turned into an equality*)
fun read_cong_relation ctxt s =
  let val R = read_relation ctxt s in
    if is_equality ctxt (kernel_relation ctxt R) then
      let val T = Term.domain_type (Term.fastype_of R)
      in Const ("Pure.eq", T --> T --> propT) end
    else R
  end;

val cong_relation_arg =
  Scan.peek (fn context => Args.named_term (read_cong_relation (Context.proof_of context)));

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

fun add_extended_cong th context =
  (case read_cong (Context.proof_of context) NONE th of
    Extended rule => SOME (map_simpset (add_ext_cong rule) context)
  | _ => NONE);

fun del_extended_cong th context =
  (case read_cong (Context.proof_of context) NONE th of
    Extended rule => map_simpset (del_ext_cong rule) context
  | _ => context);

fun covers_extended_cong ctxt general copy =
  (case (read_cong ctxt NONE general, read_cong ctxt NONE copy) of
    (Extended G, Extended C) => ext_covers ctxt G C
  | _ => false);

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


(* setup attributes *)

val cong_format = Scan.succeed (Thm.rule_attribute [] (Context.proof_of #> mk_cong));

val _ = Theory.setup
 (Attrib.setup \<^binding>\<open>simp\<close> (Attrib.add_del simp_add simp_del)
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
