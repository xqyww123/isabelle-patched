(*  Title:      Pure/Isar/locale.ML
    Author:     Clemens Ballarin, TU Muenchen

Locales -- managed Isar proof contexts, based on Pure predicates.

Draws basic ideas from Florian Kammueller's original version of
locales, but uses the richer infrastructure of Isar instead of the raw
meta-logic.  Furthermore, structured composition of contexts (with merge
and instantiation) is provided, as well as type-inference of the
signature parts and predicate definitions of the specification text.

Interpretation enables the transfer of declarations and theorems to other
contexts, namely those defined by theories, structured proofs and locales
themselves.

A comprehensive account of locales is available:

[1] Clemens Ballarin. Locales: a module system for mathematical theories.
    Journal of Automated Reasoning, 52(2):123-153, 2014.

See also:

[2] Clemens Ballarin. Locales and Locale Expressions in Isabelle/Isar.
    In Stefano Berardi et al., Types for Proofs and Programs: International
    Workshop, TYPES 2003, Torino, Italy, LNCS 3085, pages 34-50, 2004.
[3] Clemens Ballarin. Interpretation of Locales in Isabelle: Managing
    Dependencies between Locales. Technical Report TUM-I0607, Technische
    Universitaet Muenchen, 2006.
[4] Clemens Ballarin. Interpretation of Locales in Isabelle: Theories and
    Proof Contexts. In J.M. Borwein and W.M. Farmer, MKM 2006, LNAI 4108,
    pages 31-43, 2006.
*)

signature LOCALE =
sig
  (* Locale specification *)
  val register_locale: binding ->
    (string * sort) list * ((string * typ) * mixfix) list ->
    term option * term list ->
    thm option * thm option -> thm list ->
    Element.context_i list ->
    Morphism.declaration_entity list ->
    (string * Attrib.fact list) list ->
    (string * morphism) list -> theory -> theory
  val locale_space: theory -> Name_Space.T
  val intern: theory -> xstring -> string
  val check_global: theory -> xstring * Position.T -> string
  val check: Proof.context -> xstring * Position.T -> string
  val extern: Proof.context -> string -> xstring
  val markup_name: Proof.context -> string -> string
  val pretty_name: Proof.context -> string -> Pretty.T
  val defined: theory -> string -> bool
  val parameters_of: theory -> string -> (string * sort) list * ((string * typ) * mixfix) list
  val params_of: theory -> string -> ((string * typ) * mixfix) list
  val intros_of: theory -> string -> thm option * thm option
  val axioms_of: theory -> string -> thm list
  val instance_of: theory -> string -> morphism -> term list
  val specification_of: theory -> string -> term option * term list
  val hyp_spec_of: theory -> string -> Element.context_i list

  (* Storing results *)
  val add_facts: string -> string -> Attrib.fact list -> Proof.context -> Proof.context
  val add_declaration: string -> {syntax: bool, pos: Position.T} ->
    Morphism.declaration_entity -> Proof.context -> Proof.context

  (* Activation *)
  val activate_facts: morphism option -> string * morphism -> Context.generic -> Context.generic
  val activate_declarations: string * morphism -> Proof.context -> Proof.context
  val activate_import: string * morphism -> Proof.context -> Proof.context
  val has_abbrevs: theory -> string list -> bool
  val imported_abbrevs: bool -> Proof.context -> (string * morphism) list ->
    (indexname * (int * term)) list
  val add_abbrevs: string -> Position.T -> (indexname * term) list -> local_theory -> local_theory
  val init: string -> theory -> Proof.context

  (* Reasoning about locales *)
  val get_witnesses: Proof.context -> thm list
  val get_intros: Proof.context -> thm list
  val get_unfolds: Proof.context -> thm list
  val witness_add: attribute
  val intro_add: attribute
  val unfold_add: attribute
  val intro_locales_tac: {strict: bool, eager: bool} -> Proof.context -> thm list -> tactic

  (* Registrations and dependencies *)
  type registration = {inst: string * morphism, mixin: (morphism * bool) option, export: morphism}
  val amend_registration: registration -> Context.generic -> Context.generic
  val add_registration: registration -> Context.generic -> Context.generic
  val registrations_of: Context.generic -> string -> (string * morphism) list
  val add_dependency: string -> registration -> theory -> theory

  (* Hiding locales *)
  val record_names: string -> serial -> string option -> theory -> theory
  val hide: string -> theory -> theory
  val hide_all: theory -> theory
  val hide_class_locales: bool Config.T
  val check_enabled: theory -> unit

  (* Diagnostic *)
  val get_locales: theory -> string list
  val locale_notes: theory -> string -> (string * Attrib.fact list) list
  val pretty_locales: theory -> bool -> Pretty.T
  val pretty_locale: theory -> bool -> string -> Pretty.T
  val pretty_registrations: Proof.context -> string -> Pretty.T
  val pretty_locale_deps: theory -> {name: string, parents: string list, body: Pretty.T} list
  type locale_dependency =
    {source: string, target: string, prefix: (string * bool) list, morphism: morphism,
      pos: Position.T, serial: serial}
  val dest_dependencies: theory list -> theory -> locale_dependency list
  val tracing : Proof.context -> string -> unit
end;

structure Locale: LOCALE =
struct

datatype ctxt = datatype Element.ctxt;


(*** Locales ***)

type dep = {name: string, morphisms: morphism * morphism, pos: Position.T, serial: serial};
fun eq_dep (dep1: dep, dep2: dep) = #serial dep1 = #serial dep2;

fun transfer_dep thy ({name, morphisms, pos, serial}: dep) : dep =
  {name = name, morphisms = apply2 (Morphism.set_context thy) morphisms, pos = pos, serial = serial};

fun make_dep (name, morphisms) : dep =
 {name = name,
  morphisms = apply2 Morphism.reset_context morphisms,
  pos = Position.thread_data (),
  serial = serial ()};

(*table of mixin lists, per list mixins in reverse order of declaration;
  lists indexed by registration/dependency serial,
  entries for empty lists may be omitted*)
type mixin = (morphism * bool) * serial;
type mixins = mixin list Inttab.table;

fun lookup_mixins (mixins: mixins) serial' = Inttab.lookup_list mixins serial';

val merge_mixins: mixins * mixins -> mixins = Inttab.merge_list (eq_snd op =);

fun insert_mixin serial' (morph, b) : mixins -> mixins =
  Inttab.cons_list (serial', ((Morphism.reset_context morph, b), serial ()));

fun rename_mixin (old, new) (mixins: mixins) =
  (case Inttab.lookup mixins old of
    NONE => mixins
  | SOME mixin => Inttab.delete old mixins |> Inttab.update_new (new, mixin));

fun compose_mixins (mixins: mixin list) =
  fold_rev Morphism.compose (map (fst o fst) mixins) Morphism.identity;

datatype syntax_decl =
  Declaration of Morphism.declaration_entity |
  Term_Bindings of (indexname * term) list;

datatype locale = Loc of {
  (* static part *)

  (*type and term parameters*)
  parameters: (string * sort) list * ((string * typ) * mixfix) list,
  (*assumptions (as a single predicate expression) and defines*)
  spec: term option * term list,
  intros: thm option * thm option,
  axioms: thm list,
  (*diagnostic device: theorem part of hypothetical body as specified by the user*)
  hyp_spec: Element.context_i list,

  (* dynamic part *)

  (*syntax declarations*)
  syntax_decls: (syntax_decl * serial) list,
  (*theorem declarations*)
  notes: ((string * Attrib.fact list) * serial) list,
  (*locale dependencies (sublocale relation) in reverse order*)
  dependencies: dep list,
  (*mixin part of dependencies*)
  mixins: mixins
};

fun mk_locale ((parameters, spec, intros, axioms, hyp_spec),
    ((syntax_decls, notes), (dependencies, mixins))) =
  Loc {parameters = parameters, spec = spec, intros = intros, axioms = axioms, hyp_spec = hyp_spec,
    syntax_decls = syntax_decls, notes = notes, dependencies = dependencies, mixins = mixins};

fun map_locale f (Loc {parameters, spec, intros, axioms, hyp_spec,
    syntax_decls, notes, dependencies, mixins}) =
  mk_locale (f ((parameters, spec, intros, axioms, hyp_spec),
    ((syntax_decls, notes), (dependencies, mixins))));

fun merge_locale
 (Loc {parameters, spec, intros, axioms, hyp_spec, syntax_decls, notes, dependencies, mixins},
  Loc {syntax_decls = syntax_decls', notes = notes',
      dependencies = dependencies', mixins = mixins', ...}) =
    mk_locale
      ((parameters, spec, intros, axioms, hyp_spec),
        ((merge (eq_snd op =) (syntax_decls, syntax_decls'),
          merge (eq_snd op =) (notes, notes')),
            (merge eq_dep (dependencies, dependencies'),
              (merge_mixins (mixins, mixins')))));

structure Locales = Theory_Data
(
  type T = locale Name_Space.table;
  val empty : T = Name_Space.empty_table Markup.localeN;
  val merge = Name_Space.join_tables (K merge_locale);
);

val locale_space = Name_Space.space_of_table o Locales.get;
val intern = Name_Space.intern o locale_space;

fun check_global thy =
  #1 o Name_Space.check (Context.Theory thy) (Locales.get thy);

fun check ctxt =
  #1 o Name_Space.check (Context.Proof ctxt) (Locales.get (Proof_Context.theory_of ctxt));

val _ = Theory.setup
 (ML_Antiquotation.inline_embedded \<^binding>\<open>locale\<close>
   (Args.context -- Scan.lift Parse.embedded_position >>
      (ML_Syntax.print_string o uncurry check)));

fun extern ctxt =
  Name_Space.extern ctxt (locale_space (Proof_Context.theory_of ctxt));

fun markups_extern ctxt =
  Name_Space.markups_extern ctxt (locale_space (Proof_Context.theory_of ctxt));

fun markup_name ctxt name = markups_extern ctxt name |-> Markup.markups;
fun pretty_name ctxt name = markups_extern ctxt name |> Pretty.marks_str;

val get_locale = Name_Space.lookup o Locales.get;
val defined = is_some oo get_locale;

fun the_locale thy name =
  (case get_locale thy name of
    SOME (Loc loc) => loc
  | NONE => error ("Unknown locale " ^ quote name));

fun register_locale
    binding parameters spec intros axioms hyp_spec syntax_decls notes dependencies thy =
  thy |> Locales.map (Name_Space.define (Context.Theory thy) true
    (binding,
      mk_locale ((parameters, spec, (apply2 o Option.map) Thm.trim_context intros,
          map Thm.trim_context axioms,
          map Element.trim_context_ctxt hyp_spec),
        ((map (fn decl => (Declaration (Morphism.entity_reset_context decl), serial ())) syntax_decls,
          map (fn (a, facts) => ((a, map Attrib.trim_context_fact facts), serial ())) notes),
          (map (fn (name, morph) => make_dep (name, (morph, Morphism.identity))) dependencies,
            Inttab.empty)))) #> snd);
          (* FIXME Morphism.identity *)

fun change_locale name =
  Locales.map o Name_Space.map_table_entry name o map_locale o apsnd;



(** Primitive operations **)

fun parameters_of thy = #parameters o the_locale thy;
val params_of = #2 oo parameters_of;

fun intros_of thy = (apply2 o Option.map) (Thm.transfer thy) o #intros o the_locale thy;

fun axioms_of thy = map (Thm.transfer thy) o #axioms o the_locale thy;

fun instance_of thy name morph = params_of thy name |>
  map (Morphism.term (Morphism.set_context thy morph) o Free o #1);

fun specification_of thy = #spec o the_locale thy;

fun hyp_spec_of thy = map (Element.transfer_ctxt thy) o #hyp_spec o the_locale thy;

fun dependencies_of thy = map (transfer_dep thy) o #dependencies o the_locale thy;

fun mixins_of thy name serial =
  lookup_mixins (#mixins (the_locale thy name)) serial
  |> (map o apfst o apfst) (Morphism.set_context thy);


(* Print instance and qualifiers *)

fun pretty_reg_inst ctxt qs (name, ts) =
  let
    fun print_qual (qual, mandatory) = qual ^ (if mandatory then "" else "?");
    fun prt_quals qs = Pretty.str (space_implode "." (map print_qual qs));
    val prt_term = Pretty.quote o Syntax.pretty_term ctxt;
    fun prt_term' t =
      if Config.get ctxt show_types
      then Pretty.block [prt_term t, Pretty.brk 1, Pretty.str "::",
        Pretty.brk 1, (Pretty.quote o Syntax.pretty_typ ctxt) (type_of t)]
      else prt_term t;
    fun prt_inst ts =
      Pretty.block (Pretty.breaks (pretty_name ctxt name :: map prt_term' ts));
  in
    (case qs of
      [] => prt_inst ts
    | qs => Pretty.block [prt_quals qs, Pretty.brk 1, Pretty.str ":", Pretty.brk 1, prt_inst ts])
  end;

fun pretty_reg ctxt export (name, morph) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val morph' = morph $> export;
    val qs = Morphism.binding_prefix morph';
    val ts = instance_of thy name morph';
  in pretty_reg_inst ctxt qs (name, ts) end;


(*** Identifiers: activated locales in theory or proof context ***)

type idents = term list list Symtab.table;  (* name ~> instance (grouped by name) *)

val empty_idents : idents = Symtab.empty;
val insert_idents = Symtab.insert_list (eq_list (op aconv));
val merge_idents = Symtab.merge_list (eq_list (op aconv));

fun redundant_ident thy idents (name, instance) =
  exists (fn pat => Pattern.matchess thy (pat, instance)) (Symtab.lookup_list idents name);

structure Idents = Generic_Data
(
  type T = idents;
  val empty = empty_idents;
  val merge = merge_idents;
);


(** Resolve locale dependencies in a depth-first fashion **)

local

val roundup_bound = 120;

fun add thy depth stem export (name, morph) (deps, marked) =
  if depth > roundup_bound
  then error "Roundup bound exceeded (sublocale relation probably not terminating)."
  else
    let
      val instance = instance_of thy name (morph $> stem $> export);
    in
      if redundant_ident thy marked (name, instance) then (deps, marked)
      else
        let
          (*no inheritance of mixins, regardless of requests by clients*)
          val dependencies =
            dependencies_of thy name |> map (fn dep as {morphisms = (morph', export'), ...} =>
              (#name dep, morph' $> export' $> compose_mixins (mixins_of thy name (#serial dep))));
          val marked' = insert_idents (name, instance) marked;
          val (deps', marked'') =
            fold_rev (add thy (depth + 1) (morph $> stem) export) dependencies
              ([], marked');
        in ((name, morph $> stem) :: deps' @ deps, marked'') end
    end;

in

(* Note that while identifiers always have the external (exported) view, activate_dep
   is presented with the internal view. *)

fun roundup thy activate_dep export (name, morph) (marked, input) =
  let
    (* Find all dependencies including new ones (which are dependencies enriching
      existing registrations). *)
    val (dependencies, marked') =
      add thy 0 Morphism.identity export (name, morph) ([], empty_idents);
    (* Filter out fragments from marked; these won't be activated. *)
    val dependencies' = filter_out (fn (name, morph) =>
      redundant_ident thy marked (name, instance_of thy name (morph $> export))) dependencies;
  in
    (merge_idents (marked, marked'), input |> fold_rev activate_dep dependencies')
  end;

end;


(*** Registrations: interpretations in theories or proof contexts ***)

val total_ident_ord = prod_ord fast_string_ord (list_ord Term_Ord.fast_term_ord);
structure Idtab = Table(type key = string * term list val ord = total_ident_ord);

type reg = {morphisms: morphism * morphism, pos: Position.T, serial: serial};
val eq_reg: reg * reg -> bool = op = o apply2 #serial;

(* FIXME consolidate with locale dependencies, consider one data slot only *)
structure Global_Registrations = Theory_Data'
(
  (*registrations, indexed by locale name and instance;
    unique registration serial points to mixin list*)
  type T = reg Idtab.table * mixins;
  val empty: T = (Idtab.empty, Inttab.empty);
  fun merge args =
    let
      val ctxt0 = Syntax.init_pretty_global (#1 (hd args));
      fun recursive_merge ((regs1, mixins1), (regs2, mixins2)) : T =
        (Idtab.merge eq_reg (regs1, regs2), merge_mixins (mixins1, mixins2))
        handle Idtab.DUP id =>
          (*distinct interpretations with same base: merge their mixins*)
          let
            val reg1 = Idtab.lookup regs1 id |> the;
            val reg2 = Idtab.lookup regs2 id |> the;
            val reg2' =
             {morphisms = #morphisms reg2,
              pos = Position.thread_data (),
              serial = #serial reg1};
            val regs2' = Idtab.update (id, reg2') regs2;
            val mixins2' = rename_mixin (#serial reg2, #serial reg1) mixins2;
            val _ =
              warning ("Removed duplicate interpretation after retrieving its mixins" ^
                Position.here_list [#pos reg1, #pos reg2] ^ ":\n  " ^
                Pretty.string_of (pretty_reg_inst ctxt0 [] id));
          in recursive_merge ((regs1, mixins1), (regs2', mixins2')) end;
    in Library.foldl1 recursive_merge (map #2 args) end;
);

structure Local_Registrations = Proof_Data
(
  type T = Global_Registrations.T;
  val init = Global_Registrations.get;
);

val get_registrations = Context.cases Global_Registrations.get Local_Registrations.get;

fun map_registrations f (Context.Theory thy) = Context.Theory (Global_Registrations.map f thy)
  | map_registrations f (Context.Proof ctxt) = Context.Proof (Local_Registrations.map f ctxt);


(* Primitive operations *)

fun add_reg thy export (name, morph) =
  let
    val reg =
     {morphisms = (Morphism.reset_context morph, Morphism.reset_context export),
      pos = Position.thread_data (),
      serial = serial ()};
    val id = (name, instance_of thy name (morph $> export));
  in (map_registrations o apfst) (Idtab.insert (K false) (id, reg)) end;

fun add_mixin serial' mixin =
  (* registration to be amended identified by its serial id *)
  (map_registrations o apsnd) (insert_mixin serial' mixin);

val get_regs = #1 o get_registrations;

fun get_mixins context (name, morph) =
  let
    val thy = Context.theory_of context;
    val (regs, mixins) = get_registrations context;
  in
    (case Idtab.lookup regs (name, instance_of thy name morph) of
      NONE => []
    | SOME {serial, ...} => lookup_mixins mixins serial)
  end;

fun collect_mixins context (name, morph) =
  let
    val thy = Context.theory_of context;
  in
    roundup thy (fn dep => fn mixins => merge (eq_snd op =) (mixins, get_mixins context dep))
      Morphism.identity (name, morph)
      (insert_idents (name, instance_of thy name morph) empty_idents, [])
    |> snd |> filter (snd o fst)  (* only inheritable mixins *)
    |> (fn x => merge (eq_snd op =) (x, get_mixins context (name, morph)))
    |> compose_mixins
  end;


(*** Activate context elements of locale ***)

fun activate_err msg kind (name, morph) context =
  cat_error msg ("The above error(s) occurred while activating " ^ kind ^ " of locale instance\n" ^
    (pretty_reg (Context.proof_of context) Morphism.identity (name, morph) |>
      Pretty.string_of));

fun init_element elem context =
  context
  |> Context.mapping I
      (Thm.unchecked_hyps #> Context_Position.set_application Context_Position.Activation)
  |> Element.init elem
  |> Context.mapping I (fn ctxt =>
      let val ctxt0 = Context.proof_of context
      in ctxt |> Context_Position.restore_visible ctxt0 |> Thm.restore_hyps ctxt0 end);


(* Potentially lazy notes *)

fun make_notes kind = map (fn ((b, atts), facts) =>
  if null atts andalso forall (null o #2) facts
  then Lazy_Notes (kind, (b, Lazy.value (maps #1 facts)))
  else Notes (kind, [((b, atts), facts)]));

fun locale_notes thy loc =
  fold (cons o #1) (#notes (the_locale thy loc)) [];

fun lazy_notes thy loc =
  locale_notes thy loc
  |> maps (fn (kind, notes) => make_notes kind notes);

fun consolidate_notes elems =
  elems
  |> map_filter (fn Lazy_Notes (_, (_, ths)) => SOME ths | _ => NONE)
  |> Lazy.consolidate
  |> ignore;

fun force_notes (Lazy_Notes (kind, (b, ths))) = Notes (kind, [((b, []), [(Lazy.force ths, [])])])
  | force_notes elem = elem;


(* Declarations, facts and entire locale content *)

val trace_locales =
  Attrib.setup_config_bool (Binding.make ("trace_locales", \<^here>)) (K false);

fun tracing context msg =
  if Config.get context trace_locales then Output.tracing msg else ();
  
fun trace kind (name, morph) context =
  tracing (Context.proof_of context) ("Activating " ^ kind ^ " of " ^
    (pretty_reg (Context.proof_of context) Morphism.identity (name, morph) |> Pretty.string_of));

fun activate_syntax_decls bind (name, morph) context =
  let
    val _ = trace "syntax" (name, morph) context;
    val thy = Context.theory_of context;
    val {syntax_decls, ...} = the_locale thy name;
    fun activate (Declaration decl, _) =
          Morphism.form (Morphism.transform morph (Morphism.entity_set_context thy decl))
      | activate (Term_Bindings bs, _) = bind ?
          Element.init (Element.transform_ctxt (Morphism.set_context thy morph) (Element.Abbrevs bs));
  in
    fold_rev activate syntax_decls context
      handle ERROR msg => activate_err msg "syntax" (name, morph) context
  end;

fun activate_notes activ_elem context export' (name, morph) input =
  let
    val thy = Context.theory_of context;
    val mixin =
      (case export' of
        NONE => Morphism.identity
      | SOME export => collect_mixins context (name, morph $> export) $> export);
    val morph' = Morphism.set_context thy (morph $> mixin);
    val notes' = map (Element.transform_ctxt morph') (lazy_notes thy name);
  in
    (notes', input) |-> fold (fn elem => fn res =>
      activ_elem (Element.transfer_ctxt thy elem) res)
  end handle ERROR msg => activate_err msg "facts" (name, morph) context;

fun activate_notes_trace activ_elem context export' (name, morph) context' =
  let
    val _ = trace "facts" (name, morph) context';
  in
    activate_notes activ_elem context export' (name, morph) context'
  end;

fun activate_all name thy activ_elem (marked, input) =
  let
    val {parameters = (_, params), spec = (asm, defs), ...} = the_locale thy name;
    val input' = input |>
      (not (null params) ?
        activ_elem (Fixes (map (fn ((x, T), mx) => (Binding.name x, SOME T, mx)) params))) |>
      (* FIXME type parameters *)
      (case asm of SOME A => activ_elem (Assumes [(Binding.empty_atts, [(A, [])])]) | _ => I) |>
      (not (null defs) ?
        activ_elem (Defines (map (fn def => (Binding.empty_atts, (def, []))) defs)));
    val activate = activate_notes activ_elem (Context.Theory thy) NONE;
  in
    roundup thy activate Morphism.identity (name, Morphism.identity) (marked, input')
  end;


(** Public activation functions **)

fun activate_facts export dep context =
  context
  |> Context_Position.set_visible_generic false
  |> pair (Idents.get context)
  |> roundup (Context.theory_of context)
      (activate_notes_trace init_element context export)
      (Morphism.default export) dep
  |-> Idents.put
  |> Context_Position.restore_visible_generic context;

fun gen_activate_declarations bind dep = Context.proof_map (fn context =>
  context
  |> Context_Position.set_visible_generic false
  |> Context.mapping I (Context_Position.set_application Context_Position.Activation)
  |> pair (Idents.get context)
  |> roundup (Context.theory_of context) (activate_syntax_decls bind) Morphism.identity dep
  |-> Idents.put
  |> Context_Position.restore_visible_generic context);

val activate_declarations = gen_activate_declarations true;

(* The types of an import are still open while its header is read:
   Expression selects the term bindings itself. *)
val activate_import = gen_activate_declarations false;

fun has_abbrevs thy names =
  let
    fun has name (found, seen) =
      if found orelse Symtab.defined seen name then (found, seen)
      else
        let val {syntax_decls, dependencies, ...} = the_locale thy name in
          (exists (fn (Term_Bindings _, _) => true | _ => false) syntax_decls,
            Symtab.update (name, ()) seen)
          |> fold (has o #name) dependencies
        end;
  in #1 (fold has names (false, Symtab.empty)) end;

(* A new target starts like init, not with the theory's registrations. Keep
   terms in the parameter space of their direct import until instantiation. *)
fun imported_abbrevs strict ctxt deps =
  let
    val thy = Proof_Context.theory_of ctxt;
    val marked = if strict then Idents.get (Context.Proof ctxt) else empty_idents;
    fun collect i (name, morph) =
      let
        val term = Morphism.term (Morphism.set_context thy morph);
        fun add (Term_Bindings bs, _) = fold (AList.update (op =) o apsnd (pair i o term)) bs
          | add _ = I;
      in fold_rev add (#syntax_decls (the_locale thy name)) end;
    fun collect_import (i, (name, phi)) = roundup thy (collect i) phi (name, Morphism.identity);
  in fold_index collect_import deps (marked, []) |> snd end;

fun init name thy =
  let
    val context = Context.Proof (Proof_Context.init_global thy);
    val marked = Idents.get context;
  in
    context
    |> Context_Position.set_visible_generic false
    |> pair empty_idents
    |> activate_all name thy init_element
    |-> (fn marked' => Idents.put (merge_idents (marked, marked')))
    |> Context_Position.restore_visible_generic context
    |> Context.proof_of
  end;


(*** Add and extend registrations ***)

type registration = Locale.registration;

fun amend_registration {mixin = NONE, ...} context = context
  | amend_registration {inst = (name, morph), mixin = SOME mixin, export} context =
      let
        val thy = Context.theory_of context;
        val ctxt = Context.proof_of context;

        val regs = get_regs context;
        val base = instance_of thy name (morph $> export);
        val serial' =
          (case Idtab.lookup regs (name, base) of
            NONE =>
              error ("No interpretation of locale " ^ quote (markup_name ctxt name) ^
                " with\nparameter instantiation " ^
                implode_space (map (quote o Syntax.string_of_term_global thy) base) ^
                " available")
          | SOME {serial = serial', ...} => serial');
      in
        add_mixin serial' mixin context
      end;

(* Note that a registration that would be subsumed by an existing one will not be
   generated, and it will not be possible to amend it. *)

fun add_registration {inst = (name, base_morph), mixin, export} context =
  let
    val thy = Context.theory_of context;
    val morph_pos = Position.label_interpreted (Position.thread_data ());
    val pos_morph = Morphism.binding_morphism "position" (Binding.new_pos morph_pos);
    val mix_morph = (case mixin of NONE => base_morph | SOME (mix, _) => base_morph $> mix);
    val inst = instance_of thy name mix_morph;
    val idents = Idents.get context;
  in
    if redundant_ident thy idents (name, inst) then context  (* FIXME amend mixins? *)
    else
      (idents, context)
      (* add new registrations with inherited mixins *)
      |> roundup thy (add_reg thy export) export (name, mix_morph) |> #2
      (* add mixin *)
      |> amend_registration {inst = (name, mix_morph), mixin = mixin, export = export}
      (* activate import hierarchy as far as not already active *)
      |> activate_facts (SOME export) (name, mix_morph $> pos_morph)
  end;



(*** Dependencies ***)

fun registrations_of context loc =
  Idtab.fold_rev (fn ((name, _), {morphisms, ...}) =>
    name = loc ? cons (name, morphisms)) (get_regs context) []
  (*with inherited mixins*)
  |> map (fn (name, (base, export)) =>
      (name, base $> (collect_mixins context (name, base $> export)) $> export));

fun add_dependency loc {inst = (name, morph), mixin, export} thy =
  let
    val dep = make_dep (name, (morph, export));
    val add_dep =
      apfst (cons dep) #>
      apsnd (case mixin of NONE => I | SOME mixin => insert_mixin (#serial dep) mixin);
    val thy' = change_locale loc (apsnd add_dep) thy;
    val context' = Context.Theory thy';
    val (_, regs) =
      fold_rev (roundup thy' cons export)
        (registrations_of context' loc) (Idents.get context', []);
  in
    fold_rev (fn inst => Context.theory_map (add_registration {inst = inst, mixin = NONE, export = export}))
      regs thy'
  end;



(*** Storing results ***)

fun add_facts loc kind facts ctxt =
  if null facts then ctxt
  else
    let
      val stored_notes = ((kind, map Attrib.trim_context_fact facts), serial ());
      val applied_notes = make_notes kind facts;

      fun apply_notes morph = applied_notes |> fold (fn elem => fn thy =>
        let val elem' = Element.transform_ctxt (Morphism.set_context thy morph) elem
        in Context.theory_map (Element.init elem') thy end);
      fun apply_registrations thy =
        fold_rev (apply_notes o #2) (registrations_of (Context.Theory thy) loc) thy;
    in
      ctxt
      |> Attrib.local_notes kind facts |> #2
      |> Proof_Context.background_theory
        ((change_locale loc o apfst o apsnd) (cons stored_notes) #> apply_registrations)
    end;

fun add_declaration loc {syntax, pos} decl =
  let val decl0 = Morphism.entity_reset_context decl in
    syntax ?
      Proof_Context.background_theory ((change_locale loc o apfst o apfst) (cons (Declaration decl0, serial ())))
    #> add_facts loc "" [(Binding.empty_atts, Attrib.internal_declaration pos decl0)]
  end;


fun add_abbrevs _ _ [] = I
  | add_abbrevs loc pos bs = fn lthy =>
      let
        val decl = Term_Bindings (map (apsnd (Morphism.term (Local_Theory.target_morphism lthy))) bs);
      in
        lthy
        |> Local_Theory.background_theory
          ((change_locale loc o apfst o apfst) (cons (decl, serial ())))
        |> Local_Theory.declaration {syntax = false, pervasive = false, pos = pos}
          (fn phi => Element.init (Element.transform_ctxt phi (Abbrevs bs)))
      end;


(*** Reasoning about locales ***)

(* Storage for witnesses, intro and unfold rules *)

structure Thms = Generic_Data
(
  type T = thm Item_Net.T * thm Item_Net.T * thm Item_Net.T;
  val empty = (Thm.item_net, Thm.item_net, Thm.item_net);
  fun merge ((witnesses1, intros1, unfolds1), (witnesses2, intros2, unfolds2)) =
   (Item_Net.merge (witnesses1, witnesses2),
    Item_Net.merge (intros1, intros2),
    Item_Net.merge (unfolds1, unfolds2));
);

fun get_thms which ctxt =
  map (Thm.transfer' ctxt) (which (Thms.get (Context.Proof ctxt)));

val get_witnesses = get_thms (Item_Net.content o #1);
val get_intros = get_thms (Item_Net.content o #2);
val get_unfolds = get_thms (Item_Net.content o #3);

val witness_add =
  Thm.declaration_attribute (fn th =>
    Thms.map (fn (x, y, z) => (Item_Net.update (Thm.trim_context th) x, y, z)));

val intro_add =
  Thm.declaration_attribute (fn th =>
    Thms.map (fn (x, y, z) => (x, Item_Net.update (Thm.trim_context th) y, z)));

val unfold_add =
  Thm.declaration_attribute (fn th =>
    Thms.map (fn (x, y, z) => (x, y, Item_Net.update (Thm.trim_context th) z)));


(* Tactics *)

fun intro_locales_tac {strict, eager} ctxt =
  (if strict then Method.intros_tac else Method.try_intros_tac) ctxt
    (get_witnesses ctxt @ get_intros ctxt @ (if eager then get_unfolds ctxt else []));

val _ = Theory.setup
 (Method.setup \<^binding>\<open>intro_locales\<close>
    (Scan.succeed (METHOD o intro_locales_tac {strict = false, eager = false}))
    "back-chain introduction rules of locales without unfolding predicates" #>
  Method.setup \<^binding>\<open>unfold_locales\<close>
    (Scan.succeed (METHOD o intro_locales_tac {strict = false, eager = true}))
    "back-chain all introduction rules of locales");


(*** Hiding locales ***)

(* data *)

(*the names that a locale's declaration or one of its targets made in one
  theory: their entries have serials from the record's key to last and, with a
  path, full names under it*)
type record = {locale: string, theory: string, last: serial, path: string option};

structure Hiding = Theory_Data
(
  type T =
   {records: record Inttab.table,
    hidden: Symtab.set,
    disabled: bool,  (*hide_all called: no new locales*)
    rehide: Symtab.set};  (*hidden in some parent theory, not in all*)
  val empty: T =
    {records = Inttab.empty, hidden = Symtab.empty, disabled = false, rehide = Symtab.empty};
  fun merge
    ({records = records1, hidden = hidden1, disabled = disabled1, rehide = rehide1},
     {records = records2, hidden = hidden2, disabled = disabled2, rehide = rehide2}) : T =
    let
      fun add_missing tab1 tab2 =
        Symtab.fold (fn (name, ()) => not (Symtab.defined tab2 name) ? Symtab.insert_set name) tab1;
    in
     {records = Inttab.merge (K true) (records1, records2),
      hidden = Symtab.merge (K true) (hidden1, hidden2),
      disabled = disabled1 orelse disabled2,
      rehide =
        Symtab.merge (K true) (rehide1, rehide2)
        |> add_missing hidden1 hidden2
        |> add_missing hidden2 hidden1}
    end;
);

fun map_hiding f =
  Hiding.map (fn {records, hidden, disabled, rehide} =>
    let val (records', hidden', disabled', rehide') = f (records, hidden, disabled, rehide)
    in {records = records', hidden = hidden', disabled = disabled', rehide = rehide'} end);

fun map_records f = map_hiding (fn (r, h, d, x) => (f r, h, d, x));
fun map_hidden f = map_hiding (fn (r, h, d, x) => (r, f h, d, x));
fun map_disabled f = map_hiding (fn (r, h, d, x) => (r, h, f d, x));
fun map_rehide f = map_hiding (fn (r, h, d, x) => (r, h, d, f x));


(* names *)

type name_space_ops =
 {space: theory -> Name_Space.T,
  hide: string -> theory -> theory,
  alias: binding -> string -> theory -> theory};

val name_spaces: name_space_ops list =
 [{space = Consts.space_of o Sign.consts_of, hide = Sign.hide_const true,
   alias = Sign.const_alias},
  {space = Facts.space_of o Global_Theory.facts_of, hide = Global_Theory.hide_fact true,
   alias = Global_Theory.alias_fact},
  {space = Sign.type_space, hide = Sign.hide_type true, alias = Sign.type_alias},
  {space = locale_space, hide = Locales.map o Name_Space.hide_table true,
   alias = fn b => fn name => fn thy =>
    Locales.map (Name_Space.alias_table (Sign.naming_of thy) b name) thy}];

(*the names whose entries the records cover*)
fun covered_names (records: (serial * record) list) thy =
  let
    val by_theory =
      fold (fn (first, {theory, last, path, ...}) => Symtab.cons_list (theory, (first, last, path)))
        records Symtab.empty;
    fun covered space name =
      let val {theory_long_name, serial = i, ...} = Name_Space.the_entry space name in
        Symtab.lookup_list by_theory theory_long_name |> exists (fn (first, last, path) =>
          first <= i andalso i <= last andalso
          (case path of NONE => true | SOME p => String.isPrefix (p ^ ".") name))
      end;
  in
    if Symtab.is_empty by_theory then []
    else
      name_spaces |> maps (fn ops =>
        let val space = #space ops thy
        in map (pair ops) (filter (covered space) (Name_Space.get_names space)) end)
  end;

fun full_name_binding name =
  let val (qualifiers, base) = split_last (Long_Name.explode name)
  in fold_rev (Binding.qualify true) qualifiers (Binding.name base) end;

(*the names the records cover: only the full name accesses each, and search does
  not find it*)
fun hide_names records thy =
  let val names = covered_names records thy in
    thy
    |> fold (fn (ops, name) => #hide ops name) names
    |> Sign.root_path
    |> fold (fn (ops, name) => #alias ops (full_name_binding name) name) names
    |> Sign.restore_naming thy
    |> fold (fn (ops, name) => fn thy' =>
        Search_Visibility.make_invisible [Search_Visibility.Find, Search_Visibility.Semantic]
          (Name_Space.kind_of (#space ops thy'), name) thy') names
  end;


(* hiding *)

(*invariant: every name of every hidden locale is hidden*)

fun hide_locales locales thy =
  let
    val thy' = map_hidden (fn hidden => Symtab.merge (K true) (hidden, locales)) thy;
    val records =
      Inttab.fold (fn entry as (_, {locale, ...}: record) =>
          Symtab.defined locales locale ? cons entry)
        (#records (Hiding.get thy')) [];
  in hide_names records thy' end;

fun hide locale = hide_locales (Symtab.make_set [locale]);

fun hide_all thy =
  thy
  |> map_disabled (K true)
  |> hide_locales (Name_Space.fold_table (Symtab.insert_set o #1) (Locales.get thy) Symtab.empty);

(*for the declarations of locales and classes and for their targets: the names
  made since first, under the path if any; if the locale is hidden, hides them at
  once*)
fun record_names locale first path thy =
  let
    val record =
      (first,
        {locale = locale, theory = Context.theory_long_name thy, last = serial (), path = path});
    val hidden = Symtab.defined (#hidden (Hiding.get thy)) locale;
  in
    thy
    |> map_records (Inttab.update record)
    |> hidden ? hide_names [record]
  end;

(*a merge shows the names that only some parent theories hid*)
val _ =
  Theory.setup (Theory.at_begin (fn thy =>
    let val {rehide, ...} = Hiding.get thy in
      if Symtab.is_empty rehide then NONE
      else SOME (thy |> map_rehide (K Symtab.empty) |> hide_locales rehide)
    end));

val hide_class_locales =
  Attrib.setup_config_bool \<^binding>\<open>hide_class_locales\<close> (K false);

fun check_enabled thy =
  if #disabled (Hiding.get thy)
  then error "Locales are disabled and replaced by the concept command"
  else ();


(*** diagnostic commands and interfaces ***)

fun get_locales thy = map #1 (Name_Space.dest_table (Locales.get thy));

fun pretty_locales thy verbose =
  let val hidden = #hidden (Hiding.get thy) in
    Pretty.block
      (Pretty.breaks
        (Pretty.str "locales:" ::
          map (Pretty.marks_str o #1)
            (Name_Space.dest_table (Locales.get thy)
              |> not verbose ? filter_out (Symtab.defined hidden o #1)
              |> Name_Space.markups_entries verbose (Proof_Context.init_global thy)
                (locale_space thy))))
  end;

fun pretty_locale thy show_facts name =
  let
    val locale_ctxt = init name thy;
    fun cons_elem (elem as Notes _) = show_facts ? cons elem
      | cons_elem (elem as Lazy_Notes _) = show_facts ? cons elem
      | cons_elem elem = cons elem;
    val elems =
      activate_all name thy cons_elem (empty_idents, [])
      |> snd |> rev
      |> tap consolidate_notes
      |> map force_notes;
  in
    Pretty.block (Pretty.keyword1 "locale" :: Pretty.brk 1 :: pretty_name locale_ctxt name ::
      maps (fn elem => [Pretty.fbrk, Pretty.chunks (Element.pretty_ctxt locale_ctxt elem)]) elems)
  end;

fun pretty_registrations ctxt name =
  (case registrations_of (Context.Proof ctxt) name of
    [] => Pretty.str "no interpretations"
  | regs => Pretty.big_list "interpretations:" (map (pretty_reg ctxt Morphism.identity) (rev regs)));

fun pretty_locale_deps thy =
  let
    val shown = not o Symtab.defined (#hidden (Hiding.get thy));
    fun make_node name =
     {name = name,
      parents = filter shown (map #name (dependencies_of thy name)),
      body = pretty_locale thy false name};
    val names =
      sort_strings
        (Name_Space.fold_table (fn (name, _) => shown name ? cons name) (Locales.get thy) []);
  in map make_node names end;

type locale_dependency =
  {source: string, target: string, prefix: (string * bool) list, morphism: morphism,
    pos: Position.T, serial: serial};

fun dest_dependencies prev_thys thy =
  let
    fun remove_prev loc prev_thy deps =
      (case get_locale prev_thy loc of
        NONE => deps
      | SOME (Loc {dependencies = prev_deps, ...}) =>
          if eq_list eq_dep (prev_deps, deps) then []
          else subtract eq_dep prev_deps deps);
    fun result loc (dep: dep) =
      let val morphism = op $> (#morphisms dep) in
       {source = #name dep,
        target = loc,
        prefix = Morphism.binding_prefix morphism,
        morphism = morphism,
        pos = #pos dep,
        serial = #serial dep}
      end;
    fun add (loc, Loc {dependencies = deps, ...}) =
      fold (cons o result loc) (fold (remove_prev loc) prev_thys deps);
  in
    Name_Space.fold_table add (Locales.get thy) []
    |> sort (int_ord o apply2 #serial)
  end;

end;
