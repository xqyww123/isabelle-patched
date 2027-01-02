(*  Title:      Pure/Isar/typedecl.ML
    Author:     Makarius

Type declarations (with object-logic arities) and type abbreviations.
*)

signature TYPEDECL =
sig
  val read_constraint: Proof.context -> string option -> sort
  val shadow_type_parameters: Proof.context -> string list -> (unit -> string list) ->
    (string -> string) * (Proof.context -> Proof.context)
  val basic_typedecl: {final: bool} -> binding * int * mixfix ->
    local_theory -> string * local_theory
  val typedecl: {final: bool} -> binding * (string * sort) list * mixfix ->
    local_theory -> typ * local_theory
  val typedecl_global: {final: bool} -> binding * (string * sort) list * mixfix ->
    theory -> typ * theory
  val abbrev: binding * string list * mixfix -> typ -> local_theory -> string * local_theory
  val abbrev_cmd: binding * string list * mixfix -> string -> local_theory -> string * local_theory
  val abbrev_global: binding * string list * mixfix -> typ -> theory -> string * theory
end;

structure Typedecl: TYPEDECL =
struct

(* constraints *)

fun read_constraint _ NONE = dummyS
  | read_constraint ctxt (SOME s) = Syntax.read_sort ctxt s;


(* type parameters shadowing fixed variables *)

local

(*Reserve even undeclared variables, without parsing recursive types or selector defaults.
  A type identifier may itself contain another apostrophe.*)
fun reserve_source (syms, _) =
  let
    val scan = Scan.option (Scan.ahead Lexicon.scan_tid) --| Scan.one (not o Symbol_Pos.is_eof);
    val ids = #1 (Scan.finite Symbol_Pos.stopper (Scan.repeat scan) syms);
  in fold (Name.declare o Symbol_Pos.content) (map_filter I ids) end;

(*Term_XML encodes free names in attributes. Do not resolve constants here.*)
fun reserve_xml (XML.Text _) = I
  | reserve_xml (XML.Elem ((_, atts), body)) =
      fold (fn (_, x) => String.isPrefix "'" x ? Name.declare x) atts #>
      fold reserve_xml body;

fun reserve_input ctxt =
  Syntax.parse_input (Context_Position.set_visible false ctxt)
    (fold reserve_xml) (K Markup.empty) reserve_source;

(*Avoid literals, because the header is re-lexed after renaming, and syntax constants,
  because AST rules identify a variable with a constant of the same name.*)
fun fresh_names syntax params used =
  let
    fun reserved a = Syntax.is_keyword syntax a orelse Syntax.is_const syntax a;
    val names = Name.invent_types used params;
    val bad = filter (reserved o Name.internal o #1) names;
  in
    if null bad then map (fn (x, a) => (a, Name.internal x)) names
    else fresh_names syntax params (fold (Name.declare o #1) bad used)
  end;

in

(*The same renaming for explicit binders and for type identifiers read in the body.
  Apply the context operation only to readers, never to the local theory being extended.*)
fun shadow_type_parameters ctxt params body =
  let
    fun fixed a =
      Term.is_TFree (Logic.type_map (singleton (Variable.polymorphic ctxt)) (TFree (a, dummyS)));
    val args = filter fixed (distinct (op =) params);
  in
    if null args then (I, I)
    else
      let
        val used = Variable.names_of ctxt
          |> fold Name.declare params |> fold (reserve_input ctxt) (body ());
        val tab = Symtab.make (fresh_names (Proof_Context.syntax_of ctxt) args used);
        val rename = perhaps (Symtab.lookup tab);
      in (rename, Syntax_Phases.put_type_parameter_renaming rename) end
  end;

end;


(* primitives *)

fun basic_decl decl (b, n, mx) lthy =
  let val name = Local_Theory.full_name lthy b in
    lthy
    |> Local_Theory.background_theory (decl name)
    |> Local_Theory.type_notation true Syntax.mode_default [(Type (name, replicate n dummyT), mx)]
    |> Local_Theory.type_alias b name
    |> pair name
  end;


(* global type -- without dependencies on type parameters of the context *)

fun global_type lthy (b, raw_args) =
  let
    fun err msg = error (msg ^ " in type declaration " ^ Binding.print b);

    val _ = has_duplicates (eq_fst op =) raw_args andalso err "Duplicate parameters";
    val args = map (TFree o Proof_Context.check_tfree lthy) raw_args;
    val T = Type (Local_Theory.full_name lthy b, args);

    val bad_args =
      Term.dest_Type_args (Logic.type_map (singleton (Variable.polymorphic lthy)) T)
      |> filter_out Term.is_TVar;
    val _ = null bad_args orelse
      err ("Locally fixed type arguments " ^
        commas_quote (map (Syntax.string_of_typ lthy) bad_args));
  in T end;

fun final_type (b, n) lthy =
  let
    val c = Local_Theory.full_name lthy b;
    val args = map (fn a => TFree (a, [])) (Name.invent_global_types n);
  in
    Local_Theory.background_theory
      (Theory.add_deps (Proof_Context.defs_context lthy) "" (Theory.type_dep (c, args)) []) lthy
  end;

fun basic_typedecl {final} (b, n, mx) lthy =
  lthy
  |> basic_decl (fn name =>
    Sign.add_type lthy (b, n, NoSyn) #>
    (case Object_Logic.get_base_sort lthy of
      SOME S => Axclass.arity_axiomatization (name, replicate n S, S)
    | NONE => I)) (b, n, mx)
  ||> final ? final_type (b, n);


(* type declarations *)

fun typedecl {final} (b, raw_args, mx) lthy =
  let val T = global_type lthy (b, raw_args) in
    lthy
    |> basic_typedecl {final = final} (b, length raw_args, mx)
    |> snd
    |> Variable.declare_typ T
    |> pair T
  end;

fun typedecl_global {final} decl =
  Named_Target.theory_map_result Morphism.typ (typedecl {final = final} decl);


(* type abbreviations *)

local

fun gen_abbrev prep_typ (b, vs, mx) raw_rhs lthy =
  let
    val Type (name, _) = global_type lthy (b, map (rpair dummyS) vs);
    val rhs = prep_typ b lthy raw_rhs
      handle ERROR msg => cat_error msg ("in type abbreviation " ^ Binding.print b);
  in
    lthy
    |> basic_decl (fn _ => Sign.add_type_abbrev lthy (b, vs, rhs)) (b, length vs, mx)
    |> snd
    |> pair name
  end;

fun read_abbrev b ctxt raw_rhs =
  let
    val rhs = Proof_Context.read_typ_syntax (ctxt |> Proof_Context.set_defsort []) raw_rhs;
    val ignored = Term.fold_atyps_sorts (fn (_, []) => I | (T, _) => insert (op =) T) rhs [];
    val _ =
      if not (null ignored) andalso Context_Position.is_visible ctxt then
        warning
          ("Ignoring sort constraints in type variables(s): " ^
            commas_quote (map (Syntax.string_of_typ ctxt) (rev ignored)) ^
            "\nin type abbreviation " ^ Binding.print b)
      else ();
  in rhs end;

in

val abbrev = gen_abbrev (K Proof_Context.cert_typ_syntax);

fun abbrev_cmd (b, vs, mx) rhs lthy =
  let
    val (rename, reading) = shadow_type_parameters lthy vs (fn () => [rhs]);
  in gen_abbrev (fn b' => read_abbrev b' o reading) (b, map rename vs, mx) rhs lthy end;

end;

fun abbrev_global decl rhs =
  Named_Target.theory_map_result (K I) (abbrev decl rhs);

end;
