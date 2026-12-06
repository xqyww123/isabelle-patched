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
  (*the relations read from the theorem; NONE: nothing added, never an error; conflicts warned
    as for a declaration, the frozen arguments not*)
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


(* printing (plan 3.7) *)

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

(*a term in a sentence: a compound one quoted (the owner, 12-05)*)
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


(* texts (plan 3.7, approved by the owner 12-05 and 12-06) *)

fun var_text pr v = term_text pr (Var v);

fun no_transitivity pr R statement =
  "No transitivity rule for the relation " ^ relation_text pr R ^
    ": declare the transitivity rule with [trans] first:\n" ^ string_of pr statement;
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
  relation_text pr R ^ " is not a registered relation: declare its reflexivity theorem with \
  \[cong " ^ relation_arg pr R ^ "] first:";
fun not_statement pr R =
  "The conclusion is not a statement of the relation " ^ relation_text pr R ^ ":";
fun undetermined pr v =
  "Bad congruence rule: the variable " ^ var_text pr v ^ " occurs neither on the left-hand \
  \side nor in the relation of the conclusion, so the simplifier cannot instantiate it:";
fun result_in_condition pr P v =
  "Bad congruence rule: the simplifier proves the condition " ^ term_text pr P ^
    " before any rewriting, but " ^ var_text pr v ^ " is the result of a rewriting:";
fun result_in_relation pr P v =
  "Bad congruence rule: the simplifier needs the relation of the rewriting " ^ term_text pr P ^
    " before any rewriting, but " ^ var_text pr v ^ " is the result of a rewriting:";
fun concludes add pr R =
  "This congruence rule concludes a statement of the relation " ^ relation_text pr R ^
    (if add then ": declare it with [cong " else ": delete it with [cong del ") ^
    relation_arg pr R ^ "]:";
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

(*the name of a theorem, empty without a name hint (Thm.get_name_hint gives "??.unknown")*)
fun name_hint th = if Thm.has_name_hint th then Thm.get_name_hint th else Thm_Name.empty;

(*assumption three, its case six and cost 12 (plan 2, 3.7): warnings.  N, the rule entering,
  with the theorem that prints it; E, the rule there.  As simp's "Ignoring duplicate rewrite
  rule:", a rule without a name is not named in the sentence: the sentence ends with a colon,
  and the statement of each such rule follows on a line of its own, N's first*)
fun conflict_text ctxt (N: ext_cong, thN) (E: ext_cong) conflict =
  let
    val rules = [(#name N, thN), (#name E, Thm.transfer' ctxt (#written E))];
    fun name (n, _) = if Thm_Name.is_empty n then NONE else SOME (Thm_Name.print n);
    fun unnamed rule = is_none (name rule);
    val subject =
      (case map name rules of
        [SOME n, SOME m] => "The congruence rules " ^ n ^ " and " ^ m
      | [NONE, SOME m] => "The congruence rule below and " ^ m
      | [SOME n, NONE] => "The congruence rule " ^ n ^ " and the one below"
      | _ => "The two congruence rules below");
    val text =
      (case conflict of
        Hypotheses_Differ {lhs, arg, premises = (P, Q), same} =>
          let
            val pr = printer ctxt [lhs, P, Q];
            val T = term_text pr (nth (snd (Term.strip_comb lhs)) arg);
          in
            subject ^ " give the argument " ^ T ^ " of " ^ term_text pr lhs ^
            " the rewritings " ^ term_text pr P ^ " and " ^ term_text pr Q ^
            (if same
             then " of the same relation, neither of which has all the hypotheses of the other"
             else " of different relations under different hypotheses") ^
            ": simplifying terms of this form nested in one another at " ^ T ^
            " can take time exponential in the depth of nesting" ^
            (if same then
              "; please state one rule whose rewriting of " ^ T ^ " has the hypotheses of \
              \both, to prevent the performance issue"
             else "")
          end
      | Opposite_Orders {lhs, args = (i, j)} =>
          let
            val pr = printer ctxt [lhs];
            fun arg k = term_text pr (nth (snd (Term.strip_comb lhs)) k);
          in
            subject ^ " rewrite the arguments " ^ arg i ^ " and " ^ arg j ^ " of " ^
            term_text pr lhs ^ " in opposite orders, each under a hypothesis about the result \
            \of the other: simplifying terms of this form can become exponentially slow"
          end);
  in
    (case filter unnamed rules of
      [] => text
    | below => fold (fn (_, th) => with_thm (rule_printer ctxt th) th) below (text ^ ":"))
  end;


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
      converted: bool, own: int};   (*the first \<And>-variable that rel mentions, or ~1*)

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
                    own = find_index (fn z => Term.exists_subterm (fn t => t aconv z) S) frees}
                else Condition)
        | _ => Condition)
    | NONE => Condition)
  end;

fun var_occurrences v t =
  Term.fold_aterms (fn Var w => if w = v then Integer.add 1 else I | _ => I) t 0;

(*a refusal of the rule thm: the text, then the rule, printed by the lazy printer pr*)
fun refused pr thm text = Refused (with_thm (Lazy.force pr) thm text);

(*the record of an extended rule (F2.4), after the checks of plan 3.2 with restriction 6;
  Ordinary when every relation in it is \<equiv>; pr prints the variables of thm*)
fun read_extended ctxt pr name thm kappa (l, r) concl_converted =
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
        (*the name of the k-th \<And>-variable of premise j as printed (params: its own)*)
        fun bound_name j params k =
          (case
            drop k (printed_bounds (p ()) (Term.strip_qnt_vars "Pure.all")
              (Term.strip_qnt_body "Pure.all") (nth prems j)) of
            z :: _ => z
          | [] => #1 (nth params k));

        (*restriction 1: one premise per argument; restriction 6*)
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
        (*restriction 1: a new variable is not on the left-hand side, nowhere else on the
          right-hand side, not in the conclusion relation*)
        fun check_new () =
          get_first (fn (j, a) =>
              let val v = #new a in
                if member (op =) lvars v orelse occurs v kappa orelse
                  exists (fn k => k <> #arg a andalso occurs v (nth us k)) positions
                then SOME (not_new (p ()) v (nth prems j)) else NONE
              end)
            args;
        (*restrictions 2 and 3: conditions and premise relations mention no new variable, and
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
        (*restriction 4: hypotheses mention the left-hand side and new variables of earlier
          premises*)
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
                 {thm = Thm.trim_context thm', written = Thm.trim_context thm, name = name,
                  id = serial (), lhs = Envir.eta_contract l, concl = kappa, conds = conds,
                  premises = premises, frozen = filter_out has_premise positions, reads = reads,
                  hyp_reads = hyp_reads, position_fixed = position_fixed}
              end)
      end
  end;

(*the text of a relation that cannot be registered (plan 3.7, text 4); NONE: R has the shape
  of a relation.  Checked on R as read in ctxt, printed by the lazy printer pr*)
fun relation_refusal ctxt pr R =
  let
    fun p () = Lazy.force pr;
    val (head, args) =
      Term.strip_comb (Object_Logic.drop_judgment ctxt (Envir.beta_norm (R $ Bound 1 $ Bound 0)));
    val head_ok =
      (case head of Const _ => true | Free (x, _) => Variable.is_fixed ctxt x | _ => false);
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

(*what a declaration says of the relation of the conclusion: [cong "R"]; [cong] and
  [cong "(=)"], the same (the owner, 12-06); nothing (the modifiers, the ML functions)*)
datatype named = Relation of term | Equality | From_Theorem;

(*the reading of th0 under a declaration (add) or a deletion*)
fun read_rule add ctxt named th0 =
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
    fun reading kappa lr converted =
      read_extended ctxt pr (name_hint th0) thm kappa lr converted;
    fun from_theorem equality =
      (case read_prop ctxt concl of
        SOME (kappa, (l, r), converted) =>
          if not (is_eq_relation kappa) andalso l aconv r andalso is_Var l
          then fail (reflexivity_declared add (p ()) kappa)
          else if equality andalso not (is_eq_relation kappa)
          then fail (concludes add (p ()) kappa)
          else reading kappa (l, r) converted
      | NONE => Ordinary);
  in
    (case named of
      From_Theorem => from_theorem false
    | Equality => from_theorem true
    | Relation R0 =>
        let
          val R = Logic.incr_indexes ([], Thm.maxidx_of thm + 1) R0;
          val (st, (lv, rv)) = statement R;
        in
          (case try (Pattern.match thy (st, concl)) (Vartab.empty, Vartab.empty) of
            NONE => fail (not_statement (p ()) R0)
          | SOME env =>
              let val (l, r) = apply2 (Envir.subst_term env) (lv, rv) in
                if l aconv r andalso is_Var l then
                  if add then Reflexivity (Envir.beta_eta_contract (Envir.subst_term env R))
                  else fail (reflexivity_declared false (p ()) R0)
                else
                  (case read_prop ctxt concl of
                    SOME (kappa, lr, converted) =>
                      if is_eq_relation kappa then
                        (case relation_refusal ctxt pr R0 of
                          SOME text => Refused text
                        | NONE => fail (not_statement (p ()) R0))
                      else reading kappa lr converted
                  | NONE => fail (not_registered (p ()) R0))
              end)
        end)
  end;

in

fun read_cong ctxt opt_R =
  read_rule true ctxt
    (case opt_R of
      NONE => From_Theorem
    | SOME R => if is_equality ctxt R then Equality else Relation R);


(* the relation solvers (F8.2): one pair shared by all relations *)

(*the subgoal states a registered relation other than \<equiv> that does not mention its
  parameters; closed by the relation's reflexivity, its conditions proved by the slot*)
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
                (case prove_refl_trans_conditions (simp_prover ctxt) ctxt refl0 of
                  SOME refl => (if match then match_tac else resolve_tac) ctxt [refl] i st
                | NONE => no_tac st)
            | NONE => no_tac st)
      | NONE => no_tac st)
    end);

val relation_unsafe_solver = mk_solver "relation unsafe" (relation_solver_tac false);
val relation_safe_solver = mk_solver "relation safe" (relation_solver_tac true);


(* registering a relation by its reflexivity theorem (F8.2, plan 3.1) *)

datatype 'a checked = Good of 'a | Bad of string;

(*R x y, R y z, R x z about three new variables*)
fun transitivity_props R =
  let
    val T = Term.domain_type (Term.fastype_of R);
    val i = Term.maxidx_of_term R + 1;
    val x = Var (("x", i), T) and y = Var (("y", i), T) and z = Var (("z", i), T);
    fun st a b = Envir.beta_norm (R $ a $ b);
  in (st x y, st y z, st x z) end;

(*conds \<Longrightarrow> R x y \<Longrightarrow> R y z \<Longrightarrow> R x z, an instance of a rule declared [trans]*)
fun transitivity_of ctxt R =
  let
    val (xy, yz, xz) = transitivity_props R;
    val target = Logic.mk_conjunction_list [xy, yz, xz];
    val ctarget = Thm.cterm_of ctxt target;
    fun instance th0 =
      let val th = Thm.incr_indexes (Term.maxidx_of_term target + 1) (Thm.transfer' ctxt th0) in
        (case rev (Thm.prems_of th) of
          p2 :: p1 :: _ =>
            let val pattern = Logic.mk_conjunction_list [p1, p2, Thm.concl_of th] in
              (case try Thm.match (Thm.cterm_of ctxt pattern, ctarget) of
                SOME insts => SOME (Thm.instantiate_beta insts th)
              | NONE => NONE)
            end
        | _ => NONE)
      end;
  in get_first instance (Calculation.get_trans_rules ctxt) end;

(*the checks of plan 3.1 (and the converse, F8.2), each with its complete text: the
  transitivity rule.  The conditions of the reflexivity theorem and the transitivity rule
  are not checked against the slot (the owner, 12-06)*)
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
    val rvars = Term.add_vars R [];
    (*a condition of rule that mentions a variable not in R, with rule attached*)
    fun outside rule_pr rule conds =
      get_first (fn c =>
          find_first (not o member (op =) rvars) (rev (Term.add_vars c []))
          |> Option.map (fn v =>
              let val pr' = rule_pr () in with_thm pr' rule (outside_relation pr' v R) end))
        conds;
  in
    (case relation_refusal ctxt pr R of
      SOME text => Bad text
    | NONE =>
        (case registered_converse of
          SOME S => Bad (converse_of_registered (p ()) R S)
        | NONE =>
            (case transitivity_of ctxt R of
              NONE =>
                let
                  val (xy, yz, xz) = transitivity_props R;
                  val statement = Logic.list_implies ([xy, yz], xz);
                in Bad (no_transitivity (printer ctxt [statement]) R statement) end
            | SOME trans =>
                (case outside p thm (Thm.prems_of thm) of
                  SOME text => Bad text
                | NONE =>
                    (case
                      outside (fn () => rule_printer ctxt trans) trans
                        (take (Thm.nprems_of trans - 2) (Thm.prems_of trans)) of
                      SOME text => Bad text
                    | NONE => Good trans)))))
  end;

(*the relation with the engine, the reflexivity theorem a simp rule, the relation solvers*)
fun register_relation R th0 context =
  let
    val ctxt = Context.proof_of context;
    val thm = prepare_rule ctxt th0;
  in
    (case check_registration ctxt R thm of
      Bad text => if Cong_Entailment.written_by_user context then error text else context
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


(* warnings of a rule entering a simpset (plan 3.7) *)

(*R, a rule of the proof context ctxt, reaches the theory: the theory's simpset has R; in a
  theory target, R as Proof_Context.export gives it; in a locale or class, an instance of R with
  its fixed variables generalized (among the rules of every head if its head is one of them)*)
fun reaches_theory ctxt (R: ext_cong) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val thy_ctxt = Proof_Context.init_global thy;
    val rules = #extended_congs (dest_extended (simpset_of thy_ctxt));
    val props =
      map Thm.prop_of
        (case Term.head_of (#lhs R) of
          Const (c, _) => these (AList.lookup (op =) rules (true, c))
        | _ => maps #2 rules);
    val th = Thm.transfer thy (#thm R);
    fun has prop = member (op aconv) props prop;
  in
    has (Thm.prop_of th) orelse
    (case Named_Target.bottom_locale_of ctxt of
      NONE =>
        singleton (Proof_Context.export ctxt thy_ctxt) th
        |> Drule.zero_var_indexes |> Thm.prop_of |> has
    | SOME _ =>
        let val pattern = singleton (Variable.export_terms ctxt thy_ctxt) (Thm.prop_of th) in
          exists (fn prop =>
            can (Pattern.first_order_match thy (pattern, prop)) (Vartab.empty, Vartab.empty)) props
        end)
  end;

(*the conflicts of N with the rules of the simpset of context, when N is new to it: in a theory
  always; in a proof context really visible (the user's declarations) or invisible in a proof
  body (interpret, include, including, unbundle), unless both rules reach the theory, whose
  simpset reports them; elsewhere not.  thN prints N if it has no name*)
fun report_conflicts context (N: ext_cong, thN) =
  let
    val ctxt = Context.proof_of context;
    (*which rules in conflict with N are reported; NONE: none*)
    val reported =
      (case context of
        Context.Theory _ => SOME (K true)
      | Context.Proof ctxt' =>
          if Context_Position.is_really_visible ctxt' orelse
            not (Context_Position.is_visible ctxt') andalso Variable.is_body ctxt'
          then
            let val N_reaches = Lazy.lazy (fn () => reaches_theory ctxt' N)
            in SOME (fn E => not (Lazy.force N_reaches andalso reaches_theory ctxt' E)) end
          else NONE);
  in
    (case reported of
      NONE => ()
    | SOME pred =>
        if has_ext_cong ctxt N then ()
        else
          ext_conflicts ctxt N |> List.app (fn (E, conflicts) =>
            if pred E then List.app (warning o conflict_text ctxt (N, thN) E) conflicts else ()))
  end;

(*the conflicts the parents of a theory bring together, reported once as it begins*)
structure Merge_Reported = Theory_Data
(
  type T = bool;
  val empty = false;
  fun merge _ = false;
);

val _ =
  Theory.setup (Theory.at_begin (fn thy =>
    if Merge_Reported.get thy orelse length (Theory.parents_of thy) < 2 then NONE
    else
      ((case merge_conflicts thy of
          [] => ()
        | conflicts =>
            let val ctxt = Proof_Context.init_global thy in
              conflicts |> List.app (fn (N, E, cs) =>
                List.app (warning o conflict_text ctxt (N, Thm.transfer thy (#written N)) E) cs)
            end);
       SOME (Merge_Reported.put true thy))));


(* declarations (F8.1) *)

(*[cong], [cong del]; [cong "R"], [cong del "R"]; the modifiers simp cong:, cong add:, cong del:*)
datatype source = Plain | Named of term | Modifier;

fun cong_declaration add source th context =
  let
    val ctxt = Context.proof_of context;
    val user = Cong_Entailment.written_by_user context;
    fun bad text = if user then error text else context;
    fun today () = map_simpset ((if add then add_cong else del_cong) th) context;
    (*the frozen warning: where the user writes the declaration, in the real run*)
    val really_visible =
      (case context of
        Context.Proof ctxt' => Context_Position.is_really_visible ctxt'
      | Context.Theory _ => false);
    fun extended (rule: ext_cong) =
     (if add then
        (if really_visible andalso not (null (#frozen rule)) then
          let
            val ts = snd (Term.strip_comb (#lhs rule));
            val thm = prepare_rule ctxt th;
            val pr = rule_printer ctxt thm;
          in warning (with_thm pr thm (frozen_warning pr (map (nth ts) (#frozen rule)))) end
         else ();
         report_conflicts context (rule, th))
      else ();
      map_simpset ((if add then add_ext_cong else del_ext_cong) rule) context);
    (*an equality as written (read_cong_relation records it as \<equiv>) on an ordinary rule is
      [cong], in every application of the declaration; a rule that became ordinary where a
      morphism instantiated its relation by an equality is skipped*)
    val written = (case source of Named R => is_eq_relation R | _ => true);
    fun declare named =
      (case read_rule add ctxt named th of
        Ordinary => if written orelse user then today () else context
      | Reflexivity kappa => register_relation kappa th context
      | Extended rule => extended rule
      | Refused text => bad text);
  in
    (case source of
      Plain => declare Equality
    | Named R =>
        let val R' = kernel_relation ctxt R
        in declare (if is_equality ctxt R' then Equality else Relation R') end
    | Modifier =>
        if Cong_Entailment.has_relations ctxt then declare From_Theorem else today ())
  end;

fun cong_attribute add source = Thm.declaration_attribute (cong_declaration add source);

fun entailment_attribute opt_R =
  Thm.declaration_attribute (fn th => fn context =>
    Cong_Entailment.declare_rule rewrite
      (Option.map (kernel_relation (Context.proof_of context)) opt_R) th context);

(*the relation of [cong "R"]: a binary relation on one type (interface_for_phase2 0.1); its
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
    Extended rule =>
      (report_conflicts context (rule, th); SOME (map_simpset (add_ext_cong rule) context))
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
