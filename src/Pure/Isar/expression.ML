(*  Title:      Pure/Isar/expression.ML
    Author:     Clemens Ballarin, TU Muenchen

Locale expressions and user interface layer of locales.
*)

signature EXPRESSION =
sig
  (* Locale expressions *)
  datatype 'term map = Positional of 'term option list | Named of (string * 'term) list
  type 'term rewrites = (Attrib.binding * 'term) list
  type ('name, 'term) expr = ('name * ((string * bool) * ('term map * 'term rewrites))) list
  type expression_i = (string, term) expr * (binding * typ option * mixfix) list
  type expression = (xstring * Position.T, string) expr * (binding * string option * mixfix) list

  (* Processing of context statements *)
  val parse_context: Proof.context -> (indexname * term) list -> Proof.context
  val check_abbrevs: Proof.context -> (indexname * term) list list -> (indexname * term) list list
  val expand_abbrevs: (indexname * term) list -> term -> term
  val cert_statement: Element.context_i list -> Element.statement_i ->
    Proof.context -> (Attrib.binding * (term * term list) list) list * Proof.context
  val read_statement: Element.context list -> Element.statement ->
    Proof.context -> (Attrib.binding * (term * term list) list) list * Proof.context

  (* Declaring locales *)
  val cert_declaration: expression_i -> (Proof.context -> Proof.context) ->
    Element.context_i list ->
    Proof.context -> (((string * typ) * mixfix) list * (string * morphism) list
      * Element.context_i list * Proof.context) * ((string * typ) list * Proof.context)
  val cert_read_declaration: expression_i -> (Proof.context -> Proof.context) ->
    Element.context list ->
    Proof.context -> (((string * typ) * mixfix) list * (string * morphism) list
      * Element.context_i list * Proof.context) * ((string * typ) list * Proof.context)
      (*FIXME*)
  val read_declaration: expression -> (Proof.context -> Proof.context) -> Element.context list ->
    Proof.context -> (((string * typ) * mixfix) list * (string * morphism) list
      * Element.context_i list * Proof.context) * ((string * typ) list * Proof.context)
  val class_context: sort -> Proof.context -> Proof.context
  val add_class_locale: sort -> binding -> binding -> Bundle.name list ->
    expression_i -> Element.context_i list -> theory -> string * local_theory
  val add_locale: binding -> binding -> Bundle.name list ->
    expression_i -> Element.context_i list -> theory -> string * local_theory
  val add_locale_cmd: binding -> binding -> Bundle.xname list ->
    expression -> Element.context list -> theory -> string * local_theory

  (* Processing of locale expressions *)
  val cert_goal_expression: expression_i -> Proof.context ->
    (term list list * term list list * (string * morphism) list * (Attrib.binding * term) list list * morphism) * Proof.context
  val cert_subclass_expression: sort -> expression_i -> Proof.context ->
    (term list list * term list list * (string * morphism) list * (Attrib.binding * term) list list * morphism) * Proof.context
  val read_goal_expression: expression -> Proof.context ->
    (term list list * term list list * (string * morphism) list * (Attrib.binding * term) list list * morphism) * Proof.context
end;

structure Expression : EXPRESSION =
struct

datatype ctxt = datatype Element.ctxt;


(*** Expressions ***)

datatype 'term map =
  Positional of 'term option list |
  Named of (string * 'term) list;

type 'term rewrites = (Attrib.binding * 'term) list;

type ('name, 'term) expr = ('name * ((string * bool) * ('term map * 'term rewrites))) list;

type expression_i = (string, term) expr * (binding * typ option * mixfix) list;
type expression = (xstring * Position.T, string) expr * (binding * string option * mixfix) list;


(** Internalise locale names in expr **)

fun check_expr ctxt instances = map (apfst (Locale.check ctxt)) instances;


(** Parameters of expression **)

(*Sanity check of instantiations and extraction of implicit parameters.
  The latter only occurs iff strict = false.
  Positional instantiations are extended to match full length of parameter list
  of instantiated locale.*)

fun parameters_of thy strict (expr, fixed) =
  let
    val ctxt = Proof_Context.init_global thy;

    fun reject_dups message xs =
      (case duplicates (op =) xs of
        [] => ()
      | dups => error (message ^ commas dups));

    fun parm_eq ((p1, mx1), (p2, mx2)) =
      p1 = p2 andalso
        (Mixfix.equal (mx1, mx2) orelse
          error ("Conflicting syntax for parameter " ^ quote p1 ^ " in expression" ^
            Position.here_list [Mixfix.pos_of mx1, Mixfix.pos_of mx2]));

    fun params_loc loc = Locale.params_of thy loc |> map (apfst #1);
    fun params_inst (loc, (prfx, (Positional insts, eqns))) =
          let
            val ps = params_loc loc;
            val d = length ps - length insts;
            val insts' =
              if d < 0 then
                error ("More arguments than parameters in instantiation of locale " ^
                  quote (Locale.markup_name ctxt loc))
              else insts @ replicate d NONE;
            val ps' = (ps ~~ insts') |>
              map_filter (fn (p, NONE) => SOME p | (_, SOME _) => NONE);
          in (ps', (loc, (prfx, (Positional insts', eqns)))) end
      | params_inst (loc, (prfx, (Named insts, eqns))) =
          let
            val _ =
              reject_dups "Duplicate instantiation of the following parameter(s): "
                (map fst insts);
            val ps' = (insts, params_loc loc) |-> fold (fn (p, _) => fn ps =>
              if AList.defined (op =) ps p then AList.delete (op =) p ps
              else error (quote p ^ " not a parameter of instantiated expression"));
          in (ps', (loc, (prfx, (Named insts, eqns)))) end;
    fun params_expr is =
      let
        val (is', ps') = fold_map (fn i => fn ps =>
          let
            val (ps', i') = params_inst i;
            val ps'' = distinct parm_eq (ps @ ps');
          in (i', ps'') end) is []
      in (ps', is') end;

    val (implicit, expr') = params_expr expr;

    val implicit' = map #1 implicit;
    val fixed' = map (Variable.check_name o #1) fixed;
    val _ = reject_dups "Duplicate fixed parameter(s): " fixed';
    val implicit'' =
      if strict then []
      else
        let
          val _ =
            reject_dups
              "Parameter(s) declared simultaneously in expression and for clause: "
              (implicit' @ fixed');
        in map (fn (x, mx) => (Binding.name x, NONE, mx)) implicit end;

  in (expr', (implicit'', fixed)) end;


(** Read instantiation **)

(* Parse positional or named instantiation *)

local

fun prep_inst prep_term ctxt parms (Positional insts) =
      (insts ~~ parms) |> map
        (fn (NONE, p) => Free (p, dummyT)
          | (SOME t, _) => prep_term ctxt t)
  | prep_inst prep_term ctxt parms (Named insts) =
      parms |> map (fn p =>
        (case AList.lookup (op =) insts p of
          SOME t => prep_term ctxt t |
          NONE => Free (p, dummyT)));

in

fun parse_inst x = prep_inst Syntax.parse_term x;
fun make_inst x = prep_inst (K I) x;

end;


(* A superclass without term parameters still has the class type. *)

structure Class_Context = Proof_Data
(
  type T = sort option;
  fun init _ = NONE;
);

val class_context = Class_Context.put o SOME;

fun class_dependency thy S (loc, phi) =
  if null (Locale.params_of thy loc) andalso Class.is_class thy loc andalso
      Class.base_sort thy loc <> S andalso Sign.subsort thy (S, Class.base_sort thy loc) then
    let
      val instT = TFrees.make1 ((Name.aT, Class.base_sort thy loc),
        Thm.trim_context_ctyp (Thm.global_ctyp_of thy (Term.aT S)));
    in (loc, phi $> Element.instantiate_normalize_morphism (instT, Frees.empty)) end
  else (loc, phi);

fun class_dependencies S thy deps =
  if Locale.has_abbrevs thy (map #1 deps) then map (class_dependency thy S) deps else deps;


(* Instantiation morphism *)

fun inst_morphism params ((prfx, mandatory), insts') ctxt =
  let
    (* parameters *)
    val parm_types = map #2 params;
    val type_parms = fold Term.add_tfreesT parm_types [];

    (* type inference *)
    val parm_types' = map (Type_Infer.paramify_vars o Logic.varifyT_global) parm_types;
    val type_parms' = fold Term.add_tvarsT parm_types' [];
    val checked =
      (map (Logic.mk_type o TVar) type_parms' @ map2 Type.constraint parm_types' insts')
      |> Syntax.check_terms (Config.put Type_Infer.object_logic false ctxt)
    val (type_parms'', insts'') = chop (length type_parms') checked;

    (* context *)
    val ctxt' = fold Proof_Context.augment checked ctxt;
    val certT = Thm.trim_context_ctyp o Thm.ctyp_of ctxt';
    val cert = Thm.trim_context_cterm o Thm.cterm_of ctxt';

    (* instantiation *)
    val instT =
      TFrees.build
        (fold2 (fn v => fn T => not (TFree v = T) ? TFrees.add (v, T))
          type_parms (map Logic.dest_type type_parms''));
    val cert_inst =
      Frees.build
        (fold2 (fn v => fn t => not (Free v = t) ? Frees.add (v, cert t))
          (map #1 params ~~ map (Term_Subst.instantiateT_frees instT) parm_types) insts'');
  in
    (Element.instantiate_normalize_morphism (TFrees.map (K certT) instT, cert_inst) $>
      Morphism.binding_morphism "Expression.inst" (Binding.prefix mandatory prfx), ctxt')
  end;


(*** Locale processing ***)

(** Parsing **)

(* Freshen only the binding's own polymorphic types, once per occurrence. *)
fun expand_abbrevs [] = I
  | expand_abbrevs inherited =
      let
        fun fresh t =
          let
            val instT = TVars.build (t |> (Term.fold_types o Term.fold_atyps)
              (fn TVar (v as (xi, S)) =>
                  if Type_Infer.is_param xi then I
                  else TVars.add (v, Type_Infer.mk_param (serial ()) S)
                | _ => I));
          in Term_Subst.instantiate (instT, Vars.empty) t end;
        fun expand (Var (xi, _)) =
              (case AList.lookup (op =) inherited xi of
                NONE => raise Same.SAME
              | SOME t => fresh t)
          | expand _ = raise Same.SAME;
      in Term.map_aterms expand end;

(* Each occurrence may disambiguate at a different type. *)
fun hide_abbrevs bs =
  fold (fn (xi, _) => Variable.unbind_term xi #>
    Variable.declare_constraints (Var (xi, Type.mark_polymorphic dummyT))) bs;

fun parse_context ctxt [] = ctxt
  | parse_context ctxt bs =
      hide_abbrevs bs ctxt |> Proof_Context.set_mode Proof_Context.mode_schematic
      |> Syntax_Phases.set_disambiguation (expand_abbrevs bs);

fun read_structure ctxt m =
  let val (t, pos) = Proof_Context.read_structure_mark ctxt m
  in Proof_Context.structure_mark pos t end;

fun cert_structure _ (t, T) =
  Proof_Context.structure_mark Position.none (fold Type.constraint (the_list T) t);

(*a parsed structure element holds the whole mark of each structure*)
fun parse_elem prep_typ prep_term prep_prop prep_structure ctxt inherited abbrevs elem =
  let
    val ctxt' = parse_context (Proof_Context.set_mode Proof_Context.mode_schematic ctxt)
      (abbrevs @ inherited);
    fun parse read = read ctxt' #> Term.subst_Vars abbrevs;
  in
    (case elem of
      Structures marks => Structures (marks |> map (fn (m, x) => ((parse prep_structure m, NONE), x)))
    | _ => Element.map_ctxt
       {binding = I,
        typ = prep_typ ctxt,
        term = parse (case elem of Abbrevs _ => prep_term | _ => prep_prop),
        pattern = prep_prop (Proof_Context.set_mode Proof_Context.mode_pattern ctxt),
        fact = I,
        attrib = I} elem)
  end;

fun drop_patterns (_, pats) abbrevs =
  if null abbrevs then []
  else fold (AList.delete (op =)) (fold Term.add_var_names pats []) abbrevs;

fun update_abbrevs (Abbrevs bs) = fold (AList.update (op =)) bs
  | update_abbrevs (Structures marks) =
      fold (fn ((mark, _), SOME xi) => AList.update (op =) (xi, #2 (Term.dest_comb mark))
        | _ => I) marks
  | update_abbrevs (Assumes asms) = fold (fold drop_patterns o snd) asms
  | update_abbrevs (Defines defs) = fold (drop_patterns o snd) defs
  | update_abbrevs _ = I;

fun prepare_stmt prep_prop prep_obtains ctxt abbrevs stmt =
  (case stmt of
    Element.Shows raw_shows =>
      raw_shows |> (map o apsnd o map) (fn (t, ps) =>
        (prep_prop (parse_context (Proof_Context.set_mode Proof_Context.mode_schematic ctxt) abbrevs) t,
          map (prep_prop (Proof_Context.set_mode Proof_Context.mode_pattern ctxt)) ps))
  | Element.Obtains raw_obtains =>
      let
        val ((_, thesis), thesis_ctxt) = Obtain.obtain_thesis (parse_context ctxt abbrevs);
        val obtains = prep_obtains thesis_ctxt thesis raw_obtains;
      in map (fn (b, t) => ((b, []), [(t, [])])) obtains end);


(** Simultaneous type inference: instantiations + elements + statement **)

local

fun mk_type T = (Logic.mk_type T, []);
fun mk_term t = (t, []);
fun mk_propp (p, pats) = (Type.constraint propT p, pats);

fun dest_type (T, []) = Logic.dest_type T;
fun dest_term (t, []) = t;
fun dest_propp (p, pats) = (p, pats);

fun extract_inst (_, (_, ts)) = map mk_term ts;
fun restore_inst ((l, (p, _)), cs) = (l, (p, map dest_term cs));

fun extract_eqns es = map (mk_term o snd) es;
fun restore_eqns (es, cs) = map2 (fn (b, _) => fn c => (b, dest_term c)) es cs;

fun extract_elem (Fixes fixes) = map (#2 #> the_list #> map mk_type) fixes
  | extract_elem (Abbrevs _) = []
  | extract_elem (Constrains csts) = map (#2 #> single #> map mk_type) csts
  | extract_elem (Assumes asms) = map (#2 #> map mk_propp) asms
  | extract_elem (Defines defs) = map (fn (_, (t, ps)) => [mk_propp (t, ps)]) defs
  | extract_elem (Notes _) = []
  | extract_elem (Lazy_Notes _) = []
  | extract_elem (Structures marks) = map (fn ((t, _), _) => [mk_term t]) marks;

fun restore_elem (Fixes fixes, css) =
      (fixes ~~ css) |> map (fn ((x, _, mx), cs) =>
        (x, cs |> map dest_type |> try hd, mx)) |> Fixes
  | restore_elem (Constrains csts, css) =
      (csts ~~ css) |> map (fn ((x, _), cs) =>
        (x, cs |> map dest_type |> hd)) |> Constrains
  | restore_elem (Assumes asms, css) =
      (asms ~~ css) |> map (fn ((b, _), cs) => (b, map dest_propp cs)) |> Assumes
  | restore_elem (Defines defs, css) =
      (defs ~~ css) |> map (fn ((b, _), [c]) => (b, dest_propp c)) |> Defines
  | restore_elem (elem as Abbrevs _, _) = elem
  | restore_elem (elem as Notes _, _) = elem
  | restore_elem (elem as Lazy_Notes _, _) = elem
  | restore_elem (Structures marks, css) =
      (marks ~~ css) |> map (fn (((_, T), x), [c]) => ((dest_term c, T), x)) |> Structures;

(*the patterns are read with the marks that govern the whole statement*)
fun prep marks (_, pats) (ctxt, t :: ts) =
  let val ctxt' = Proof_Context.augment t ctxt
  in
    ((t, Syntax.check_props
        (Proof_Context.set_mode Proof_Context.mode_pattern (Proof_Context.store_marks marks ctxt'))
        pats),
      (ctxt', ts))
  end;

fun check cs ctxt =
  let
    val (ts, marks) =
      Syntax.check_terms_marks (Proof_Context.set_mode Proof_Context.mode_schematic ctxt)
        (map fst cs);
    val (cs', (ctxt', _)) = fold_map (prep marks) cs (ctxt, ts);
  in (cs', (ctxt', marks)) end;

in

(*with the marks that govern the whole statement*)
fun check_autofix insts eqnss elems concl ctxt =
  let
    val inst_cs = map extract_inst insts;
    val eqns_cs = map extract_eqns eqnss;
    val elem_css = map extract_elem elems;
    val concl_cs = (map o map) mk_propp (map snd concl);
    (* Type inference *)
    val (inst_cs' :: eqns_cs' :: css', (ctxt', marks)) =
      (fold_burrow o fold_burrow) check (inst_cs :: eqns_cs :: elem_css @ [concl_cs]) ctxt;
    val (elem_css', [concl_cs']) = chop (length elem_css) css';
  in
    ((map restore_inst (insts ~~ inst_cs'),
      map restore_eqns (eqnss ~~ eqns_cs'),
      map restore_elem (elems ~~ elem_css'),
      map fst concl ~~ concl_cs',
      marks), ctxt')
  end;

end;


(** Prepare locale elements **)

fun declare_elem prep_var (Fixes fixes) ctxt =
      let val (vars, _) = fold_map prep_var fixes ctxt
      in ctxt |> Proof_Context.add_fixes vars |> snd end
  | declare_elem _ (Abbrevs _) ctxt = ctxt
  | declare_elem prep_var (Constrains csts) ctxt =
      ctxt |> fold_map (fn (x, T) => prep_var (Binding.name x, SOME T, NoSyn)) csts |> snd
  | declare_elem _ (Assumes _) ctxt = ctxt
  | declare_elem _ (Defines _) ctxt = ctxt
  | declare_elem _ (Notes _) ctxt = ctxt
  | declare_elem _ (Lazy_Notes _) ctxt = ctxt
  | declare_elem _ (Structures _) ctxt = ctxt;

fun elem_terms (Assumes asms) = maps (map #1 o #2) asms
  | elem_terms (Defines defs) = map (#1 o #2) defs
  | elem_terms (Structures marks) = map (#1 o #1) marks
  | elem_terms _ = [];


(** Finish locale elements **)

fun finish_inst ctxt (loc, (prfx, inst)) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val (morph, _) = inst_morphism (map #1 (Locale.params_of thy loc)) (prfx, inst) ctxt;
  in (loc, morph) end;

fun finish_fixes (parms: (string * typ) list) = map (fn (binding, _, mx) =>
  let val x = Binding.name_of binding
  in (binding, AList.lookup (op =) parms x, mx) end);

local

fun closeup _ _ false elem = elem
  | closeup (outer_ctxt, ctxt) parms true elem =
      let
        (* FIXME consider closing in syntactic phase -- before type checking *)
        fun add_frees t =
          Term.fold_aterms (fn Free (x, T) =>
            if Variable.is_fixed outer_ctxt x orelse AList.defined (op =) parms x then I
            else insert (op =) (x, T) | _ => I) t;
        fun close_frees t = fold (Logic.all o Free) (add_frees t []) t;

        fun no_binds [] = []
          | no_binds _ = error "Illegal term bindings in context element";
      in
        (case elem of
          Abbrevs abbrevs =>
            (case rev (fold (add_frees o snd) abbrevs []) of
              [] => elem
            | frees =>
                error ((if length frees = 1 then "Extra variable" else "Extra variables") ^
                  " on rhs: " ^ commas_quote (map (Syntax.string_of_term ctxt o Free) frees)))
        | Assumes asms => Assumes (asms |> map (fn (a, propps) =>
            (a, map (fn (t, ps) => (close_frees t, no_binds ps)) propps)))
        | Defines defs => Defines (defs |> map (fn ((name, atts), (t, ps)) =>
            let val ((c, _), t') = Local_Defs.cert_def ctxt (K []) (close_frees t)
            in ((Thm.def_binding_optional (Binding.name c) name, atts), (t', no_binds ps)) end))
        | Structures marks => let val _ = no_binds (map_filter #2 marks) in Constrains [] end
        | e => e)
      end;

in

fun finish_elems (ctxts as (_, ctxt)) parms do_close elems =
  let
    fun finish (Fixes fixes) names = (Fixes (finish_fixes parms fixes), names)
      | finish (Constrains _) names = (Constrains [], names)
      | finish (Abbrevs bs) names =
          let
            (*a mark in one right-hand side does not govern the others of its group*)
            val ts = Syntax.check_terms (Proof_Context.separate_statements names) (map #2 bs);
            val ts' = Variable.exportT_terms (fold Variable.declare_term ts ctxt) ctxt ts;
            val elem = closeup ctxts parms do_close (Abbrevs (map #1 bs ~~ ts'));
            val names' = names
              |> fold Variable.declare_names ts'
              |> fold (Variable.declare_constraints o Logic.mk_type o TFree)
                  (fold Term.add_tfrees ts' []);
          in (elem, names') end
      | finish elem names = (closeup ctxts parms do_close elem, names);
    fun reserve (Abbrevs bs) = fold (Variable.declare_names o snd) bs
      | reserve _ = I;
  in
    ctxt |> Proof_Context.set_mode Proof_Context.mode_default
    |> fold reserve elems |> fold_map finish elems |> fst
  end;

fun check_abbrevs ctxt groups =
  let fun dest (Abbrevs bs) = bs | dest _ = raise Match
  in map dest (finish_elems (ctxt, ctxt) [] true (map Abbrevs groups)) end;

end;


(** Process full context statement: instantiations + elements + statement **)

(* Interleave incremental parsing and type inference over entire parsed stretch. *)

fun props_of thy (name, morph) =
  let val (asm, defs) = Locale.specification_of thy name
  in map (Morphism.term morph) (the_list asm @ defs) end;

local

fun abs_def ctxt =
  Thm.cterm_of ctxt #> Assumption.assume ctxt #> Local_Defs.abs_def_rule ctxt #> Thm.prop_of;

(* As for the simplifier: no extra variables on the right-hand side. *)
fun is_rule (lhs, rhs) =
  subset (op =) (Term.add_tvars rhs [], Term.add_tvars lhs []) andalso
  subset (op =) (Term.add_vars rhs [], Term.add_vars lhs []);

fun prep_full_context_statement
    parse_typ parse_term parse_prop prep_obtains prep_var_elem prep_inst prep_eqns
    prep_attr prep_var_inst prep_expr take_structure_var prep_structure
    {strict, do_close, fixed_frees} raw_import init_body raw_elems raw_stmt ctxt1 =
  let
    val thy = Proof_Context.theory_of ctxt1;

    val (raw_insts, (implicit, fixed)) =
      parameters_of thy strict (apfst (prep_expr ctxt1) raw_import);

    val class_sort = Class_Context.get ctxt1;
    val term_of = Morphism.term o Morphism.set_context thy;

    (* Bindings of imported locales: the instances so far select them, as terms in the
       parameter space of their direct import, with its index. *)
    val seen = Locale.has_abbrevs thy (map #1 raw_insts);
    val select = Locale.imported_abbrevs strict ctxt1;
    fun import_terms deps =
      map (fn (xi, (i, t)) => (xi, term_of (snd (nth deps i)) t)) (select deps);

    (* Arguments are checked again after later instances have hidden these names. *)
    val enclosing =
      if seen then map (apsnd #2) (Vartab.dest (Variable.binds_of ctxt1)) else [];

    (* A name that is no longer imported, since its instance turned out to be redundant,
       denotes the enclosing binding again. *)
    fun outer_terms imported inherited =
      inherited |> map_filter (fn (xi, _) =>
        if AList.defined (op =) imported xi then NONE
        else Option.map (pair xi) (AList.lookup (op =) enclosing xi));

    (* The types of import i that its instance determines, as inference parameters. *)
    fun instT (loc, i) =
      (case (class_sort, map #1 (Locale.params_of thy loc)) of
        (SOME _, []) => TFrees.make1 ((Name.aT, Class.base_sort thy loc), Term.aT dummyS)
      | (_, params) => TFrees.build (fold (TFrees.add_tfreesT o snd) params)
          |> TFrees.map (fn v => fn _ => Type_Infer.param i v));

    (* The other types of an imported term stay as they are. A use mentions those
       that its type does not show, as the term written out does. *)
    fun hidden_types inst t =
      subtract (op =) (Term.add_tfreesT (fastype_of t) []) (rev (Term.add_tfrees t []))
      |> filter_out (TFrees.defined (instT inst))
      |> map (Logic.mk_type o TFree);

    (* A use is a variable of the type of the closed instance. The check links it to
       the arguments of that instance; the instance replaces it afterwards. *)
    fun typed_var deps (xi, (i, t)) =
      let
        val (loc, phi) = nth deps i;
        val typ = Term_Subst.instantiateT_frees (instT (loc, i));
        val actual = term_of phi t;
        val vars = Term.add_vars t [];
        val types = hidden_types (loc, i) t;
        val Ts = map fastype_of types @
          map (Term.itselfT o TVar) (rev (Term.hidden_polymorphism actual)) @
          map (fn (v, T) => typ (the_default T (AList.lookup (op =) vars v)))
            (rev (Term.add_vars actual []));
      in (xi, Term.list_comb (Var (xi, Ts ---> typ (fastype_of t)), types)) end;

    fun expand_imported carrier deps table =
      let
        fun instance (i, t) =
          let
            val (loc, phi) = nth deps i;
            val u = fold_rev Term.lambda (hidden_types (loc, i) t)
              (Term.close_schematic_term (carrier (term_of phi t)));
          in (fastype_of u, u) end;
        fun get (Var (xi, _)) = Option.map instance (AList.lookup (op =) table xi)
          | get _ = NONE;
      in Envir.beta_norm o Envir.expand_term get end;

    (* Finish the instances in order: an argument can refer to the instances before it. *)
    fun finish_insts ctxt tables rewrites insts =
      fold (fn ((table, rewrite), (loc, (prfx, args))) => fn (insts, deps, binds) =>
        let
          val args' = map (expand_imported I binds table) args;
          val inst = (loc, (prfx, args'));
          val (_, phi) = finish_inst ctxt inst;
        in (insts @ [inst], deps @ [(loc, phi)], binds @ [(loc, phi $> rewrite)]) end)
        ((tables ~~ rewrites) ~~ insts) ([], [], []);

    fun prep_insts_cumulative (loc, (prfx, (inst, eqns)))
        (i, insts, eqnss, tables, rewrites, (table, inherited), ctxt) =
      let
        val params = map #1 (Locale.params_of thy loc);
        val inst' = prep_inst (parse_context ctxt inherited) (map #1 params) inst
          |> map (expand_abbrevs (inherited @ enclosing));
        val parm_types' =
          params |> map (#2 #> Logic.varifyT_global #>
              Term.map_type_tvar (fn ((x, _), S) => TVar ((x, i), S)) #>
              Type_Infer.paramify_vars);
        val inst'' = map2 Type.constraint parm_types' inst';
        val insts' = insts @ [(loc, (prfx, inst''))];
        val ((insts'', _, _, _, _), ctxt2) = check_autofix insts' [] [] [] ctxt;
        val tables' = tables @ [table];
        val (resolved, _, binds) =
          if seen then finish_insts ctxt tables' (rewrites @ [Morphism.identity]) insts''
          else (insts'', [], [finish_inst ctxt (List.last insts'')]);
        val (prior, dep as (_, inst_morph)) = split_last binds;
        val ctxt' = Locale.activate_import dep ctxt2
          handle ERROR msg => if null eqns then error msg else
            (Locale.tracing ctxt1
             (msg ^ "\nFalling back to reading rewrites clause before activation.");
             ctxt2);
        val ctxt' =
          if seen andalso not (null eqns) then
            let val bs = import_terms binds
            in fold Variable.bind_abbrev (bs @ outer_terms bs inherited) ctxt' end
          else ctxt';

        val attrss = map (apsnd (map (prep_attr ctxt)) o fst) eqns;
        val eqns' = (prep_eqns ctxt' o map snd) eqns;
        val eqnss' = [attrss ~~ eqns'];
        val ((_, [eqns''], _, _, _), _) = check_autofix resolved eqnss' [] [] ctxt';
        val defs = map (abs_def ctxt') eqns' |> Variable.export_terms ctxt' ctxt;
        val rewrite = Morphism.default o Element.eq_term_morphism ctxt;
        val ctxt'' = Locale.activate_import (loc, inst_morph $> rewrite defs) ctxt;
        val eqnss' = eqnss @ [attrss ~~ Variable.export_terms ctxt' ctxt eqns'];

        (* Later instances can still change the inferred types of this one: its equations
           follow them. An equation that is no rewrite rule after export leaves the
           bindings alone, as in the body. *)
        val k = serial ();
        fun open_type (T as TFree (a, S)) =
              if Variable.is_declared ctxt a then T else TVar ((a, k), S)
          | open_type (TVar ((a, j), S)) = TVar ((a, k + j + 1), S)
          | open_type T = T;
        val rewrite' = defs
          |> filter (is_rule o Logic.dest_equals o singleton (Variable.export_terms ctxt' ctxt1))
          |> (map o Term.map_types o Term.map_atyps) open_type
          |> rewrite;
        val binds' = prior @ [(loc, inst_morph $> rewrite')];
        val table' = if seen then select binds' else [];
        val inherited' = map (typed_var binds') table' @ outer_terms table' inherited;
      in
        (i + 1, insts', eqnss', tables', rewrites @ [rewrite'], (table', inherited'),
          hide_abbrevs inherited' ctxt'')
      end;

    (*the implicit parameters of the imported locales are stored declarations, not text*)
    val fors =
      ctxt1 |> fold_map Proof_Context.cert_var implicit ||>> fold_map prep_var_inst fixed
      |> fst |> op @;
    val ctxt2 = ctxt1 |> Proof_Context.add_fixes fors |> snd;
    val (_, insts', eqnss', tables, rewrites, (table, inherited), ctxt3) =
      fold prep_insts_cumulative raw_insts (0, [], [], [], [], ([], []), ctxt2);

    (*the marks of a piece hold for the type names of the pieces after it.  abbrevs: the
      variables of abbrevs and of structure "(is ?X)" so far, each with its latest term as
      parsed; it stands for that term in the parsed terms after it, until an "(is ...)" pattern
      of assumes or defines names it*)
    fun prep_piece (raw_elem, var_mark) (ctxt, abbrevs) =
      let
        val ctxt' = ctxt
          |> Context_Position.set_visible false
          |> declare_elem prep_var_elem raw_elem
          |> Context_Position.restore_visible ctxt;
        val elem' = parse_elem parse_typ parse_term parse_prop prep_structure
          ctxt' inherited abbrevs raw_elem;
        val elems' =
          elem' :: map (fn var =>
            Structures [((Proof_Context.structure_var_mark ctxt' var, NONE), NONE)])
              (the_list var_mark);
        val ctxt'' =
          Proof_Context.add_statement_marks (Proof_Context.parsed_marks (maps elem_terms elems'))
            ctxt';
      in (elems', (ctxt'', update_abbrevs elem' abbrevs)) end;

    (*a fixes element is cut after each variable that gives a mark, asked in the context where
      that variable is declared; a structure element after each structure*)
    fun prep_fixes acc [] st = prep_piece (Fixes (rev acc), NONE) st
      | prep_fixes acc (var :: vars) (st as (ctxt, _)) =
          (case take_structure_var ctxt var of
            (var', NONE) => prep_fixes (var' :: acc) vars st
          | (var', SOME mark) =>
              let val (elems, st') = prep_piece (Fixes (rev (var' :: acc)), SOME mark) st in
                if null vars then (elems, st')
                else prep_fixes [] vars st' |>> append elems
              end);

    fun prep_elem (Fixes vars) st = prep_fixes [] vars st
      | prep_elem (Structures marks) st =
          fold_map (fn m => prep_piece (Structures [m], NONE)) marks st |>> flat
      | prep_elem raw_elem st = prep_piece (raw_elem, NONE) st;

    fun map_elem _ (elem as Abbrevs _) = elem
      | map_elem f elem = Element.map_ctxt
          {binding = I, typ = I, term = f, pattern = I, fact = I, attrib = I} elem;

    (*the propositions of the conclusion with the terms for their "?X", not the patterns*)
    fun prep_stmt elems (ctxt, abbrevs) =
      let
        val concl = prepare_stmt parse_prop prep_obtains ctxt abbrevs raw_stmt
          |> not (null abbrevs) ? (map o apsnd o map o apfst) (Term.subst_Vars abbrevs);
        val elems' =
          if null inherited then elems else map (map_elem (expand_abbrevs inherited)) elems;
      in check_autofix insts' [] elems' concl ctxt end;

    val _ =
      if fixed_frees then ()
      else
        (case fold (fold (Variable.add_frees ctxt3) o snd o snd) insts' [] of
          [] => ()
        | frees => error ("Illegal free variables in expression: " ^
            commas_quote (map (Syntax.string_of_term ctxt3 o Free) (rev frees))));

    val ((insts, _, elems', concl, marks), ctxt4) = (init_body ctxt3, [])
      |> fold_map prep_elem raw_elems
      |-> (prep_stmt o flat);


    (* parameters from expression and elements *)

    val xs = maps (fn Fixes fixes => map (Variable.check_name o #1) fixes | _ => [])
      (Fixes fors :: elems');
    val (parms, ctxt5) = fold_map Proof_Context.inferred_param xs ctxt4;

    val fors' = finish_fixes parms fors;
    val fixed = map (fn (b, SOME T, mx) => ((Binding.name_of b, T), mx)) fors';
    val (_, deps, binds) =
      if seen then finish_insts ctxt5 tables rewrites insts
      else ([], map (finish_inst ctxt5) insts, []);
    fun defining (Fixes (_ :: _)) = true
      | defining (Assumes (_ :: _)) = true
      | defining _ = false;
    val imports = if seen then import_terms binds else [];
    val (carrier, rhs_ctxt) =
      (case if null imports andalso not (exists (fn Abbrevs _ => true | _ => false) elems')
          then NONE else class_sort of
        NONE => (I, ctxt5)
      | SOME proto =>
          let
            (* A lone constrains is checked but does not define the class sort. *)
            val S = if exists defining elems' then
                the_default proto (Variable.def_sort ctxt5 (Name.aT, ~1))
              else proto;
            val T = Term.aT S;
            val carrier = Term.map_type_tfree (K T);
            val ctxt = ctxt5 |> Variable.declare_typ T
              |> fold (Variable.declare_constraints o Free o apsnd carrier) parms;
          in (Term.map_types carrier, ctxt) end);
    val imports' = map (apsnd carrier) imports;
    (* The body fixes the types of imported assumptions as well. *)
    val ctxt6 = rhs_ctxt
      |> fold (fold Variable.declare_names o props_of thy) deps
      |> fold Variable.bind_abbrev imports'
      |> Proof_Context.store_marks marks;

    (* the uses of imported bindings in the checked header *)
    val resolve = if null table then I else expand_imported carrier binds table;
    val elems'' = finish_elems (ctxt1, ctxt6) parms do_close (map (map_elem resolve) elems');

  in ((fixed, deps, eqnss', elems'', concl, marks), (parms, ctxt5, imports')) end;

in

fun cert_full_context_statement x =
  prep_full_context_statement (K I) (K I) (K I) Obtain.cert_obtains
    Proof_Context.cert_var make_inst Syntax.check_props (K I) Proof_Context.cert_var (K I)
    (K (rpair NONE)) cert_structure x;

fun cert_read_full_context_statement x =
  prep_full_context_statement Syntax.parse_typ Syntax.parse_term Syntax.parse_prop Obtain.parse_obtains
    Proof_Context.read_var make_inst Syntax.check_props (K I) Proof_Context.cert_var (K I)
    Proof_Context.take_structure_var read_structure x;

fun read_full_context_statement x =
  prep_full_context_statement Syntax.parse_typ Syntax.parse_term Syntax.parse_prop Obtain.parse_obtains
    Proof_Context.read_var parse_inst Syntax.read_props Attrib.check_src Proof_Context.read_var check_expr
    Proof_Context.take_structure_var read_structure x;

end;


(* Context statement: elements + statement *)

local

fun prep_statement prep activate raw_elems raw_stmt ctxt =
  let
    val ((_, _, _, elems, concl, marks), _) =
      prep {strict = true, do_close = false, fixed_frees = true}
        ([], []) I raw_elems raw_stmt ctxt;
    val ctxt' = ctxt
      |> Proof_Context.set_stmt true
      |> fold_map activate elems |> #2
      |> Proof_Context.restore_stmt ctxt
      |> Proof_Context.add_marks marks;
  in (concl, ctxt') end;

in

fun cert_statement x = prep_statement cert_full_context_statement Element.activate_i x;
fun read_statement x = prep_statement read_full_context_statement Element.activate x;

end;


(* Locale declaration: import + elements *)

fun fix_params params =
  Proof_Context.add_fixes (map (fn ((x, T), mx) => (Binding.name x, SOME T, mx)) params) #> snd;

local

fun prep_declaration prep activate raw_import init_body raw_elems ctxt =
  let
    val ((fixed, deps, eqnss, elems, _, marks), (parms, ctxt0, imports)) =
      prep {strict = false, do_close = true, fixed_frees = false}
        raw_import init_body raw_elems (Element.Shows []) ctxt;
    val _ = null (flat eqnss) orelse error "Illegal rewrites clause(s) in declaration of locale";
    (* Declare parameters and imported facts *)
    val ctxt' = ctxt
      |> fix_params fixed
      |> fold (Context.proof_map o Locale.activate_facts NONE) deps
      |> fold Variable.bind_abbrev imports;
    val (elems', ctxt'') = ctxt'
      |> Proof_Context.set_stmt true
      |> fold_map activate elems
      ||> Proof_Context.restore_stmt ctxt'
      ||> Proof_Context.add_marks marks;
  in ((fixed, deps, elems', ctxt''), (parms, ctxt0)) end;

in

fun cert_declaration x = prep_declaration cert_full_context_statement Element.activate_i x;
fun cert_read_declaration x = prep_declaration cert_read_full_context_statement Element.activate x;
fun read_declaration x = prep_declaration read_full_context_statement Element.activate x;

end;


(* Locale expression to set up a goal *)

local

fun prep_goal_expression prep adjust_deps expression ctxt =
  let
    val thy = Proof_Context.theory_of ctxt;

    val ((fixed, raw_deps, eqnss, _, _, _), _) =
      prep {strict = true, do_close = true, fixed_frees = true} expression I []
        (Element.Shows []) (Proof_Context.refuse_marks ctxt);
    val deps = adjust_deps thy raw_deps;
    (* proof obligations *)
    val propss = map (props_of thy) deps;
    val eq_propss = (map o map) snd eqnss;

    val goal_ctxt = ctxt
      |> fix_params fixed
      |> (fold o fold) Proof_Context.augment (propss @ eq_propss);

    val export = Proof_Context.export_morphism goal_ctxt ctxt;
    val exp_fact = Drule.zero_var_indexes_list o map Thm.strip_shyps o Morphism.fact export;
    val exp_term = Term_Subst.zero_var_indexes o Morphism.term export;
    val exp_typ = Logic.type_map exp_term;
    val export' =
      Morphism.morphism "Expression.prep_goal"
        {binding = [], typ = [K exp_typ], term = [K exp_term], fact = [K exp_fact]};
  in ((propss, eq_propss, deps, eqnss, export'), goal_ctxt) end;

in

fun cert_goal_expression x = prep_goal_expression cert_full_context_statement (K I) x;
fun read_goal_expression x = prep_goal_expression read_full_context_statement (K I) x;
fun cert_subclass_expression S =
  prep_goal_expression cert_full_context_statement (class_dependencies S);

end;


(*** Locale declarations ***)

(* extract specification text *)

val norm_term = Envir.beta_norm oo Term.subst_atomic;

fun bind_def ctxt eq (env, eqs) =
  let
    val _ = Local_Defs.cert_def ctxt (K []) eq;
    val ((y, T), b) = Local_Defs.abs_def eq;
    val b' = norm_term env b;
    fun err msg = error (msg ^ ": " ^ quote y);
  in
    (case filter (fn (Free (y', _), _) => y = y' | _ => false) env of
      [] => ((Free (y, T), b') :: env, eq :: eqs)
    | dups =>
        if forall (fn (_, b'') => b' aconv b'') dups then (env, eqs)
        else err "Attempt to redefine variable")
  end;

(* text has the following structure:
       (((exts, exts'), (ints, ints')), (xs, env, defs))
   where
     exts: external assumptions (terms in assumes elements)
     exts': dito, normalised wrt. env
     ints: internal assumptions (terms in assumptions from insts)
     ints': dito, normalised wrt. env
     xs: the free variables in exts' and ints' and rhss of definitions,
       this includes parameters except defined parameters
     env: list of term pairs encoding substitutions, where the first term
       is a free variable; substitutions represent defines elements and
       the rhs is normalised wrt. the previous env
     defs: the equations from the defines elements
   *)

fun eval_text _ _ (Fixes _) text = text
  | eval_text _ _ (Abbrevs _) text = text
  | eval_text _ _ (Constrains _) text = text
  | eval_text _ is_ext (Assumes asms)
        (((exts, exts'), (ints, ints')), (env, defs)) =
      let
        val ts = maps (map #1 o #2) asms;
        val ts' = map (norm_term env) ts;
        val spec' =
          if is_ext then ((exts @ ts, exts' @ ts'), (ints, ints'))
          else ((exts, exts'), (ints @ ts, ints' @ ts'));
      in (spec', (env, defs)) end
  | eval_text ctxt _ (Defines defs) (spec, binds) =
      (spec, fold (bind_def ctxt o #1 o #2) defs binds)
  | eval_text _ _ (Notes _) text = text
  | eval_text _ _ (Lazy_Notes _) text = text
  | eval_text _ _ (Structures _) text = text;

fun eval_inst ctxt (loc, morph) text =
  let
    val thy = Proof_Context.theory_of ctxt;
    val (asm, defs) = Locale.specification_of thy loc;
    val asm' = Option.map (Morphism.term morph) asm;
    val defs' = map (Morphism.term morph) defs;
    val text' =
      text |>
       (if is_some asm then
          eval_text ctxt false (Assumes [(Binding.empty_atts, [(the asm', [])])])
        else I) |>
       (if not (null defs) then
          eval_text ctxt false (Defines (map (fn def => (Binding.empty_atts, (def, []))) defs'))
        else I)
(* FIXME clone from locale.ML *)
  in text' end;

fun eval_elem ctxt elem text =
  eval_text ctxt true elem text;

fun eval ctxt deps elems =
  let
    val text' = fold (eval_inst ctxt) deps ((([], []), ([], [])), ([], []));
    val ((spec, (_, defs))) = fold (eval_elem ctxt) elems text';
  in (spec, defs) end;

(* axiomsN: name of theorem set with destruct rules for locale predicates,
     also name suffix of delta predicates and assumptions. *)

val axiomsN = "axioms";

local

(* introN: name of theorems for introduction rules of locale and
     delta predicates *)

val introN = "intro";

fun atomize_spec ctxt ts =
  let
    val t = Logic.mk_conjunction_balanced ts;
    val body = Object_Logic.atomize_term ctxt t;
    val bodyT = Term.fastype_of body;
  in
    if bodyT = propT
    then (t, propT, Thm.reflexive (Thm.cterm_of ctxt t))
    else (body, bodyT, Object_Logic.atomize ctxt (Thm.cterm_of ctxt t))
  end;

(* achieve plain syntax for locale predicates (without "PROP") *)

fun aprop_tr' n c =
  let
    val c' = Lexicon.mark_const c;
    fun tr' (_: Proof.context) T args =
      if T <> dummyT andalso length args = n
      then Syntax.const "_aprop" $ Term.list_comb (Syntax.const c', args)
      else raise Match;
  in (c', tr') end;

(* define one predicate including its intro rule and axioms
   - binding: predicate name
   - parms: locale parameters
   - defs: thms representing substitutions from defines elements
   - ts: terms representing locale assumptions (not normalised wrt. defs)
   - norm_ts: terms representing locale assumptions (normalised wrt. defs)
   - thy: the theory
*)

fun def_pred binding parms defs ts norm_ts thy =
  let
    val name = Sign.full_name thy binding;

    val thy_ctxt = Proof_Context.init_global thy;

    val (body, bodyT, body_eq) = atomize_spec thy_ctxt norm_ts;
    val env = Names.build (Names.add_free_names body);
    val xs = filter (Names.defined env o #1) parms;
    val Ts = map #2 xs;
    val type_tfrees = TFrees.build (fold TFrees.add_tfreesT Ts);
    val extra_tfrees =
      TFrees.build (TFrees.add_tfrees_unless (TFrees.defined type_tfrees) body)
      |> TFrees.keys |> map TFree;
    val predT = map Term.itselfT extra_tfrees ---> Ts ---> bodyT;

    val args = map Logic.mk_type extra_tfrees @ map Free xs;
    val head = Term.list_comb (Const (name, predT), args);
    val statement = Object_Logic.ensure_propT thy_ctxt head;

    val (pred_def, defs_thy) =
      thy
      |> bodyT = propT ? Sign.typed_print_translation [aprop_tr' (length args) name]
      |> Sign.declare_const_global ((binding, predT), NoSyn) |> snd
      |> Global_Theory.add_def (Thm.def_binding binding, Logic.mk_equals (head, body));
    val defs_ctxt = Proof_Context.init_global defs_thy |> Variable.declare_term head;

    val intro = Goal.prove_global defs_thy [] norm_ts statement
      (fn {context = ctxt, ...} =>
        rewrite_goals_tac ctxt [pred_def] THEN
        compose_tac defs_ctxt (false, body_eq RS Drule.equal_elim_rule1, 1) 1 THEN
        compose_tac defs_ctxt
          (false,
            Conjunction.intr_balanced (map (Thm.assume o Thm.cterm_of defs_ctxt) norm_ts), 0) 1);

    val conjuncts =
      (Drule.equal_elim_rule2 OF
        [body_eq, rewrite_rule defs_ctxt [pred_def] (Thm.assume (Thm.cterm_of defs_ctxt statement))])
      |> Conjunction.elim_balanced (length ts);

    val (_, axioms_ctxt) = defs_ctxt
      |> Assumption.add_assumes (maps Thm.chyps_of (defs @ conjuncts));
    val axioms = ts ~~ conjuncts |> map (fn (t, ax) =>
      Element.prove_witness axioms_ctxt t
       (rewrite_goals_tac axioms_ctxt defs THEN compose_tac axioms_ctxt (false, ax, 0) 1));
  in ((statement, intro, axioms), defs_thy) end;

in

(* main predicate definition function *)

fun define_preds binding parms (((exts, exts'), (ints, ints')), defs) thy =
  let
    val ctxt = Proof_Context.init_global thy;
    val defs' = map (Thm.cterm_of ctxt #> Assumption.assume ctxt #> Drule.abs_def) defs;

    val (a_pred, a_intro, a_axioms, thy2) =
      if null exts then (NONE, NONE, [], thy)
      else
        let
          val abinding =
            if null ints then binding else Binding.suffix_name ("_" ^ axiomsN) binding;
          val ((statement, intro, axioms), thy1) =
            thy
            |> def_pred abinding parms defs' exts exts';
          val ((_, [intro']), thy2) =
            thy1
            |> Sign.qualified_path true abinding
            |> Global_Theory.note_thms ""
              ((Binding.name introN, []), [([intro], [Locale.unfold_add])])
            ||> Sign.restore_naming thy1;
          in (SOME statement, SOME intro', axioms, thy2) end;
    val (b_pred, b_intro, b_axioms, thy4) =
      if null ints then (NONE, NONE, [], thy2)
      else
        let
          val ((statement, intro, axioms), thy3) =
            thy2
            |> def_pred binding parms defs' (ints @ the_list a_pred) (ints' @ the_list a_pred);
          val conclude_witness =
            Drule.export_without_context o Element.conclude_witness (Proof_Context.init_global thy3);
          val ([(_, [intro']), _], thy4) =
            thy3
            |> Sign.qualified_path true binding
            |> Global_Theory.note_thmss ""
                 [((Binding.name introN, []), [([intro], [Locale.intro_add])]),
                  ((Binding.name axiomsN, []),
                    [(map conclude_witness axioms, [])])]
            ||> Sign.restore_naming thy3;
        in (SOME statement, SOME intro', axioms, thy4) end;
  in ((a_pred, a_intro, a_axioms), (b_pred, b_intro, b_axioms), thy4) end;

end;


local

fun assumes_to_notes (Assumes asms) axms =
      fold_map (fn (a, spec) => fn axs =>
          let val (ps, qs) = chop (length spec) axs
          in ((a, [(ps, [])]), qs) end) asms axms
      |> apfst (curry Notes "")
  | assumes_to_notes e axms = (e, axms);

fun defines_to_notes ctxt (Defines defs) =
      Notes ("", map (fn (a, (def, _)) =>
        (a, [([Assumption.assume ctxt (Thm.cterm_of ctxt def)],
          [Attrib.internal \<^here> (K Locale.witness_add)])])) defs)
  | defines_to_notes _ e = e;

val is_hyp = fn Assumes _ => true | Defines _ => true | _ => false;

fun gen_add_locale prep_include prep_decl class_sort
    binding raw_predicate_binding raw_includes raw_import raw_body thy =
  let
    val name = Sign.full_name thy binding;
    val _ = Locale.defined thy name andalso
      error ("Duplicate definition of locale " ^ quote name);

    val ctxt = Proof_Context.init_global thy;
    val includes = map (prep_include ctxt) raw_includes;

    val ((fixed, deps, body_elems, _), (parms, ctxt')) =
      ctxt
      |> Bundle.includes includes
      |> Proof_Context.refuse_marks
      |> prep_decl raw_import I raw_body;
    val text as (((_, exts'), _), defs) = eval ctxt' deps body_elems;

    val type_tfrees = TFrees.build (fold (TFrees.add_tfreesT o #2) parms);
    val extra_tfrees =
      TFrees.build (fold (TFrees.add_tfrees_unless (TFrees.defined type_tfrees)) exts')
      |> TFrees.keys;
    val _ =
      if null extra_tfrees then ()
      else warning ("Additional type variable(s) in locale specification " ^
          Binding.print binding ^ ": " ^
          commas (map (Syntax.string_of_typ ctxt' o TFree) extra_tfrees));

    val predicate_binding =
      if Binding.is_empty raw_predicate_binding then binding
      else raw_predicate_binding;
    val first = serial ();  (*the names of the declaration, for Locale.record_names*)
    val ((a_statement, a_intro, a_axioms), (b_statement, b_intro, b_axioms), thy') =
      define_preds predicate_binding parms text thy;
    val pred_ctxt = Proof_Context.init_global thy';

    val a_satisfy = Element.satisfy_morphism a_axioms;
    val b_satisfy = Element.satisfy_morphism b_axioms;

    val params = fixed @
      maps (fn Fixes fixes =>
        map (fn (b, SOME T, mx) => ((Binding.name_of b, T), mx)) fixes | _ => []) body_elems;
    val asm = if is_some b_statement then b_statement else a_statement;

    val hyp_spec = filter is_hyp body_elems;

    val notes =
      if is_some asm then
        [("", [((Binding.suffix_name ("_" ^ axiomsN) binding, []),
          [([Assumption.assume pred_ctxt (Thm.cterm_of pred_ctxt (the asm))],
            [Attrib.internal \<^here> (K Locale.witness_add)])])])]
      else [];

    val elems =
      body_elems
      |> map (Element.transfer_ctxt thy')
      |> map (defines_to_notes pred_ctxt)
      |> map (Element.transform_ctxt a_satisfy)
      |> (fn elems =>
        fold_map assumes_to_notes elems (map (Element.conclude_witness pred_ctxt) a_axioms))
      |> fst
      |> map (Element.transform_ctxt b_satisfy);

    fun add_elem (Notes (kind, facts)) = Local_Theory.notes_kind kind facts #> snd
      | add_elem (Abbrevs bs) = Locale.add_abbrevs name (Binding.pos_of binding) bs
      | add_elem _ = I;

    val deps' = deps
      |> (case class_sort of NONE => I | SOME S => class_dependencies S thy)
      |> map (fn (l, morph) => (l, morph $> b_satisfy));
    val axioms = map (Element.conclude_witness pred_ctxt) b_axioms;

    val loc_ctxt = thy'
      |> Locale.register_locale binding (extra_tfrees, params)
          (asm, rev defs) (a_intro, b_intro) axioms hyp_spec [] (rev notes) (rev deps')
      |> Locale.record_names name first NONE
      |> Named_Target.init includes name
      |> fold add_elem elems;

  in (name, loc_ctxt) end;

in

fun add_class_locale S = gen_add_locale (K I) cert_declaration (SOME S);
val add_locale = gen_add_locale (K I) cert_declaration NONE;

fun add_locale_cmd binding raw_predicate_binding raw_includes raw_import raw_body thy =
 (Locale.check_enabled thy;
  gen_add_locale Bundle.check_name read_declaration NONE
    binding raw_predicate_binding raw_includes raw_import raw_body thy);

end;

end;
