(*  Title:      Pure/Isar/typedecl.ML
    Author:     Makarius

Type declarations (with object-logic arities) and type abbreviations.
*)

signature TYPEDECL =
sig
  val read_constraint: Proof.context -> string option -> sort
  structure Local_Type_Names: HOOKS
    where type arg = local_theory * string list
    and type state = (binding * string list * mixfix * typ -> local_theory -> local_theory) option
  val local_alias: bool Config.T
  val fixed_names: Proof.context -> typ -> string list
  val basic_typedecl: {final: bool} -> binding * int * mixfix ->
    local_theory -> string * local_theory
  val typedecl: {final: bool} -> binding * (string * sort) list * mixfix ->
    local_theory -> typ * local_theory
  val typedecl_global: {final: bool} -> binding * (string * sort) list * mixfix ->
    theory -> typ * theory
  (*the result is the name of the type; where abbrev offers the abbreviation to a package of
    Local_Type_Names that keeps its short name, the name that the type would have had: the theory
    has no such type*)
  val abbrev: binding * string list * mixfix -> typ -> local_theory -> string * local_theory
  val abbrev_cmd: binding * string list * mixfix -> string -> local_theory -> string * local_theory
  val abbrev_global: binding * string list * mixfix -> typ -> theory -> string * theory
end;

structure Typedecl: TYPEDECL =
struct

(* constraints *)

fun read_constraint _ NONE = dummyS
  | read_constraint ctxt (SOME s) = Syntax.read_sort ctxt s;


(* short names *)

(*Packages that keep the short names of the types of a local theory.  Asked with the names of the
  block-fixed type variables that the meaning of a short name mentions; a package that keeps such
  names here answers with the function that registers one: binding, parameters, mixfix, meaning.
  In the meaning, a type variable with the name of a parameter is that parameter.  The meaning of
  the short name of a type that the theory gets is that type, named by the full name of the
  binding in this local theory (Local_Theory.full_name); a type abbreviation that abbrev offers to
  a package that keeps its short name gives the theory no type*)
structure Local_Type_Names =
  Hooks(type arg = local_theory * string list
        type state = (binding * string list * mixfix * typ -> local_theory -> local_theory) option);

(*the block-fixed type variables of T that ctxt can name*)
fun fixed_names ctxt T =
  Term.add_tfree_namesT (Logic.type_map (singleton (Variable.polymorphic ctxt)) T) []
  |> filter (Variable.is_declared ctxt);

(*the short name of the type constructor name with n arguments: registered by the package that
  keeps the short names of this local theory, an alias otherwise*)
fun give_short_name (b, n) name lthy =
  (case Local_Type_Names.invoke (Context.Proof lthy) (lthy, []) NONE of
    NONE => Local_Theory.type_alias b name lthy
  | SOME register =>
      let val args = Name.invent_global_types n in
        register (b, args, NoSyn, Type (name, map (fn a => TFree (a, [])) args)) lthy
      end);


(* primitives *)

(*switch for the short name of basic_decl: ML only, no attribute*)
val local_alias = Config.declare_bool ("local_alias", \<^here>) (K true);

fun basic_decl decl (b, n, mx) lthy =
  let val name = Local_Theory.full_name lthy b in
    lthy
    |> Local_Theory.background_theory (decl name)
    |> Local_Theory.type_notation true Syntax.mode_default [(Type (name, replicate n dummyT), mx)]
    |> Config.get lthy local_alias ? give_short_name (b, n) name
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

(*A right-hand side that mentions block-fixed type variables is offered, with their names, to the
  package that keeps the short names of this local theory: then the theory gets no type, the
  result is the name that the type would have had, and the sort constraints of the block-fixed
  type variables are kept*)
fun gen_abbrev prep_typ (b, vs, mx) raw_rhs lthy =
  let
    val Type (name, _) = global_type lthy (b, map (rpair dummyS) vs);
    val (rhs, constrained) = prep_typ lthy raw_rhs
      handle ERROR msg => cat_error msg ("in type abbreviation " ^ Binding.print b);
    val fixed = fixed_names lthy rhs;
    val register =
      if null fixed orelse Term.exists_subtype Term.is_TVar rhs orelse
        not (subset (op =) (Term.add_tfree_namesT rhs [], vs @ fixed))
      then NONE
      else Local_Type_Names.invoke (Context.Proof lthy) (lthy, fixed) NONE;
    val ignored =
      constrained |> is_some register ?
        filter_out (fn TFree (a, _) => member (op =) fixed a | _ => false);
    val _ =
      if not (null ignored) andalso Context_Position.is_visible lthy then
        warning
          ("Ignoring sort constraints in type variables(s): " ^
            commas_quote (map (Syntax.string_of_typ lthy) (rev ignored)) ^
            "\nin type abbreviation " ^ Binding.print b)
      else ();
  in
    (case register of
      NONE =>
        lthy
        |> basic_decl (fn _ => Sign.add_type_abbrev lthy (b, vs, rhs)) (b, length vs, mx)
        |> snd
        |> pair name
    | SOME register => (name, register (b, vs, mx, rhs) lthy))
  end;

(*the type variables with a sort constraint, which a type abbreviation ignores*)
fun read_abbrev ctxt raw_rhs =
  let val rhs = Proof_Context.read_typ_syntax (ctxt |> Proof_Context.set_defsort []) raw_rhs
  in (rhs, Term.fold_atyps_sorts (fn (_, []) => I | (T, _) => insert (op =) T) rhs []) end;

in

val abbrev = gen_abbrev (fn lthy => fn rhs => (Proof_Context.cert_typ_syntax lthy rhs, []));
val abbrev_cmd = gen_abbrev read_abbrev;

end;

fun abbrev_global decl rhs =
  Named_Target.theory_map_result (K I) (abbrev decl rhs);

end;
