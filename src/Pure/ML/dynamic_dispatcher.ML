(*  Title:      Pure/ML/dynamic_dispatcher.ML
    Author:     Dynamic Dispatcher contributors

Typed ML values shared by independently compiled theory declarations.
*)

signature DYNAMIC_DISPATCHER =
sig
  val provide: string * Position.T -> string -> theory -> theory
  val setup_client: binding -> theory -> theory

  (*generated ML*)
  val make_inject: 'a Universal.tag -> 'a -> unit
  val request: string * Position.T -> string -> 'a Universal.tag -> theory -> 'a option
end;

structure Dynamic_Dispatcher: DYNAMIC_DISPATCHER =
struct

(* compiled declarations *)

type value = PolyML.NameSpace.Values.value;

(*The second Pure inside ML_Bootstrap is compiled in the host's name space.*)
fun declaration_space () =
  if Thread_Data.is_virtual then
    (case ML_Recursive.get () of
      SOME env => #name_space env
    | NONE => error "Missing ML bootstrap environment for dynamic feature")
  else ML_Env.make_name_space ML_Env.Isabelle;

fun check_name (name, pos) =
  if Long_Name.is_qualified name andalso Long_Name.is_identifier name then ()
  else error ("Expected qualified feature name, found " ^ quote name ^ Position.here pos);

fun capture pos path =
  let
    fun bad () = error ("Expected ML value " ^ quote path ^ Position.here pos);
    fun descend name (space: ML_Name_Space.T) =
      (case #lookupStruct space name of
        SOME str => PolyML.NameSpace.Structures.contents str
      | NONE => bad ());
    val (names, base) = split_last (Long_Name.explode path);
    val space = fold descend names (declaration_space ());
  in
    (case #lookupVal space base of
      NONE => bad ()
    | SOME v =>
        if PolyML.NameSpace.Values.isConstructor v orelse
          PolyML.NameSpace.Values.isException v
        then bad () else v)
  end;


(* compiler-checked application *)

structure Result = Theory_Data
(
  type T = Universal.universal option;
  val empty = NONE;
  fun merge _ = NONE;
);

fun send x = Theory.setup (Result.put (SOME x));

(*The local ref keeps Poly/ML from retaining the temporary ML_context
  in the captured injector. Recheck with a weak reference on upgrades.*)
fun make_inject tag =
  !(Unsynchronized.ref (fn x => send (Universal.tagInject tag x)));

(*An explicit environment avoids inheriting the enclosing ML compiler's
  name space. The two value names may have inherited infix status.*)
val flags: ML_Compiler.flags =
 {environment = ML_Env.Isabelle, redirect = false, verbose = false,
  catch_all = false, debug = SOME false, writeln = writeln, warning = warning};

val application = ML_Lex.tokenize "val _ = (op bridge_inject) (op bridge_value)";

fun link thy inject v =
  let
    val tmp = thy |> Config.put_global ML_Env.ML_write_global false |> Result.put NONE;
    fun eval () =
      let
        val space = ML_Env.make_name_space ML_Env.Isabelle;
        val _ = #enterVal space ("bridge_inject", inject);
        val _ = #enterVal space ("bridge_value", v);
        val _ = ML_Compiler.eval flags Position.none application;
      in
        (case Result.get (Context.the_global_context ()) of
          SOME x => x
        | NONE => error "Missing dynamic feature result")
      end;
  in Context.setmp_generic_context (SOME (Context.Theory tmp)) eval () end;


(* theory registry *)

fun join_provider name ((id, pos, _), (id', pos', _)) =
  if id = id' then raise Symtab.SAME
  else error ("Duplicate provider for dynamic feature " ^ quote name ^
    Position.here_list [pos, pos']);

structure Data = Theory_Data
(
  type T =
    (serial * Position.T * value) Symtab.table *
    (string * Position.T * value) Inttab.table *
    (serial * Universal.universal) Inttab.table;
  val empty = (Symtab.empty, Inttab.empty, Inttab.empty);
  fun merge ((providers, requests, bound), (providers', requests', bound')) =
    let val provs = Symtab.join join_provider (providers, providers')
    in
      (provs, Inttab.merge (K true) (requests, requests'),
        Inttab.merge (eq_fst op =) (bound, bound'))
    end;
);

(*Only after merging all parents. Siblings can link the same declarations
  independently: the identity in the last table is the provider's serial.*)
fun connect thy =
  let
    val (providers, requests, bound) = Data.get thy;
    fun add (id, (name, pos, inject)) tab =
      if Inttab.defined tab id then tab
      else
        (case Symtab.lookup providers name of
          NONE => tab
        | SOME (pid, pos', v) =>
            let
              val x = link thy inject v
                handle ERROR msg =>
                  error ("Cannot connect dynamic feature " ^ quote name ^
                    "\nRequested" ^ Position.here pos ^
                    "\nProvided" ^ Position.here pos' ^ "\n" ^ msg);
            in Inttab.update (id, (pid, x)) tab end);
    val bound' = Inttab.fold add requests bound;
  in
    if pointer_eq (bound, bound') then NONE
    else SOME (Data.put (providers, requests, bound') thy)
  end;

fun provide (key as (name, pos)) path =
  let
    val _ = check_name key;
    val _ =
      if map ML_Lex.kind_of (ML_Lex.tokenize path) = [ML_Lex.Long_Ident] then ()
      else error ("Expected qualified ML value path, found " ^ quote path ^ Position.here pos);
    val v = capture pos path;
    fun register (providers, requests, bound) =
      let val entry = Symtab.make [(name, (serial (), pos, v))]
      in (Symtab.join join_provider (providers, entry), requests, bound) end;
  in Data.map register #> perhaps connect end;

fun lookup id tag thy =
  Inttab.lookup (#3 (Data.get thy)) id |> Option.map (Universal.tagProject tag o snd);

fun request (key as (name, pos)) path tag =
  let
    val _ = check_name key;
    val id = serial ();
    val entry = (name, pos, capture pos path);
    fun register (providers, requests, bound) =
      (providers, Inttab.update_new (id, entry) requests, bound);
    val _ = Theory.setup (Data.map register #> perhaps connect);
  in lookup id tag end;


(* ML antiquotations *)

val print_key = ML_Syntax.print_pair ML_Syntax.print_string ML_Syntax.print_position;

val setup_provider =
  ML_Antiquotation.inline \<^binding>\<open>provide_feature\<close>
    (Scan.lift (Parse.name_position -- Scan.option (Parse.$$$ "=" |-- Parse.name)) >>
      (fn (key, path) =>
        ML_Syntax.atomic ("Dynamic_Dispatcher.provide " ^ print_key key ^ " " ^
          ML_Syntax.print_string (the_default (#1 key) path))));

fun setup_client binding =
  ML_Antiquotation.declaration binding
    (Scan.lift (Parse.name_position --| Parse.$$$ "::" -- Parse.embedded_input))
    (fn _ => fn (key, source) => fn ctxt =>
      let
        val (ty, pos) = Input.source_content source;
        val _ =
          if exists (fn tok => ML_Lex.kind_of tok = ML_Lex.Type_Var) (ML_Lex.tokenize ty)
          then error ("Expected closed ML type for dynamic feature " ^ quote (#1 key) ^
            Position.here pos)
          else ();
        val name = ML_Context.struct_name ctxt;
        val (tag, ctxt1) = ML_Context.variant (name ^ "_tag") ctxt;
        val (inject, ctxt2) = ML_Context.variant (name ^ "_inject") ctxt1;
        val (key_name, ctxt') = ML_Context.variant (name ^ "_key") ctxt2;
        val env =
          "val " ^ key_name ^ " = " ^ print_key key ^ ";\n" ^
          "val " ^ tag ^ ": " ^ ML_Syntax.atomic (" " ^ ty ^ " ") ^
            " Universal.tag = Universal.tag ();\n" ^
          "val " ^ inject ^ " = Dynamic_Dispatcher.make_inject " ^ tag ^ ";\n";
        val body =
          ML_Syntax.atomic ("Dynamic_Dispatcher.request " ^ name ^ "." ^ key_name ^ " " ^
            ML_Syntax.print_string (name ^ "." ^ inject) ^ " " ^ name ^ "." ^ tag);
      in (K (env, body), ctxt') end);

val _ = Theory.setup
  (Theory.at_begin connect #> setup_provider #>
    setup_client \<^binding>\<open>dynamic_feature\<close>);

end;
