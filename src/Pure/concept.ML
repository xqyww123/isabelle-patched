(*  Title:      Pure/concept.ML

Concepts as Pure sees them: the table from the predicate constant of each concept to the
concept, the hook that rewrites a theorem after its concept premises are instantiated, and
what the cache of the searches for concept facts needs from outside session Concept: the
simpset of a call, and the calls that share one table.
Loaded before ML_Antiquotations: no antiquotations.
*)

signature CONCEPT =
sig
  val add_predicate: string (*predicate constant*) -> string (*concept*) -> theory -> theory
  val concept_of_predicate: theory -> string -> string option
  val concept_of_prop: Proof.context -> term -> string option
  val is_concept_prop: Proof.context -> term -> bool
  structure Instantiation_Rewrite: HOOKS where type arg = Proof.context and type state = thm
  val rewrite_instantiated: Proof.context -> thm -> thm
  val call_simpset: Proof.context -> Raw_Simplifier.simpset option
  val note_call_simpset: Raw_Simplifier.simpset -> Proof.context -> Proof.context
  datatype cache_slot = New_Table | Table_If_None | No_Table
  structure Cache_Slot: HOOKS
    where type arg = cache_slot
    and type state = Proof.context * (Proof.context -> Proof.context)
  val with_concept_cache: (Proof.context -> 'a -> 'b * Proof.context) ->
    Proof.context -> 'a -> 'b * Proof.context
  val without_concept_cache: (Proof.context -> 'a -> 'b * Proof.context) ->
    Proof.context -> 'a -> 'b * Proof.context
  val tactic_entry: Proof.context -> Proof.context
  val simp_entry: Proof.context -> Proof.context
end;

structure Concept: CONCEPT =
struct

(* the concept table *)

structure Data = Theory_Data
(
  type T = string Symtab.table;  (*predicate constant ~> concept*)
  val empty = Symtab.empty;
  val merge = Symtab.merge (K true);
);

fun add_predicate c concept = Data.map (Symtab.update (c, concept));

val concept_of_predicate = Symtab.lookup o Data.get;

(*the concept whose predicate heads the HHF conclusion of t, judgment dropped*)
fun concept_of_prop ctxt t =
  (case Term.head_of (Object_Logic.drop_judgment ctxt (Logic.strip_assums_concl t)) of
    Const (c, _) => concept_of_predicate (Proof_Context.theory_of ctxt) c
  | _ => NONE);

val is_concept_prop = is_some oo concept_of_prop;


(* rewriting after instantiation *)

(*identity without hooks; session Concept rewrites selectors applied to instances*)
structure Instantiation_Rewrite = Hooks(type arg = Proof.context type state = thm);

fun rewrite_instantiated ctxt = Instantiation_Rewrite.invoke (Context.Proof ctxt) ctxt;


(* the cache of the searches for concept facts *)

(*The simpset of a call: the one that the outermost call of simp came in with, or that a search
  outside any simp starts from.  The first one noted stays: a simplification inside does not
  replace it.  Searches under simpsets that are not the same value share no record*)
structure Call_Simpset = Proof_Data
(
  type T = Raw_Simplifier.simpset option;
  fun init _ = NONE;
);

val call_simpset = Call_Simpset.get;

fun note_call_simpset ss = Call_Simpset.map (fn NONE => SOME ss | noted => noted);

(*what session Concept does to the slot of its table in a context: a new empty table, one
  where none is open, or none; and what puts the slot of a context back as it was.  Identity
  without hooks: session Concept keeps the table*)
datatype cache_slot = New_Table | Table_If_None | No_Table;

structure Cache_Slot =
  Hooks(type arg = cache_slot type state = Proof.context * (Proof.context -> Proof.context));

fun slot what f ctxt x =
  let
    val (ctxt', put_back) = Cache_Slot.invoke (Context.Proof ctxt) what (ctxt, I);
    val (y, ctxt'') = f ctxt' x;
  in (y, put_back ctxt'') end;

(*While f runs, the assumptions of the context, its facts and its options are to stay as they
  are: a search is remembered for the same goal under the same premises and the same simpset
  of its call.  Who changes them wraps again, or takes the table away*)
fun with_concept_cache f = slot New_Table f;

(*f without a table: every outermost search and every call of simp in it has one of its own*)
fun without_concept_cache f = slot No_Table f;

(*at an entry of a tactic that calls simp more than once (those of clasimp): its calls of simp
  share a table, the one open or else a new one.  No simpset is noted: each call of simp notes
  its own.  Nothing where session Concept is not loaded*)
fun tactic_entry ctxt =
  if Cache_Slot.is_empty (Context.Proof ctxt) then ctxt
  else #1 (Cache_Slot.invoke (Context.Proof ctxt) Table_If_None (ctxt, I));

(*at an entry of simp: its simpset is noted as that of the call, and its searches share a
  table.  Nothing where session Concept is not loaded*)
fun simp_entry ctxt =
  if Cache_Slot.is_empty (Context.Proof ctxt) then ctxt
  else tactic_entry (note_call_simpset (Raw_Simplifier.simpset_of ctxt) ctxt);

end;
