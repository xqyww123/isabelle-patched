(*  Title:      Pure/concept.ML

Concepts as Pure sees them: the table from the predicate constant of each concept to the
concept; the concept premises of a rule as proof methods treat them (no method discharges them:
they go behind the other premises, and their subgoals in front); the hooks by which the attribute
xOF fills concept premises; and what the cache of the searches for concept facts needs from
outside session Concept: the entries of simp and of tactics, and the calls that share one table.
Loaded before ML_Antiquotations: no antiquotations.
*)

signature CONCEPT =
sig
  val add_predicate: string (*predicate constant*) -> string (*concept*) -> theory -> theory
  val concept_of_predicate: theory -> string -> string option
  val concept_of_prop: Proof.context -> term -> string option
  val is_concept_prop: Proof.context -> term -> bool
  val concept_positions: Proof.context -> thm -> int list
  val concept_prems: Proof.context -> thm -> term list
  val own_prems: Proof.context -> thm -> term list
  val is_concept_fact: Proof.context -> thm -> bool
  val major_prem_position: Proof.context -> thm -> int
  val kind_make_elim: Proof.context -> Bires.kind -> thm -> thm
  val major_prem_key: Proof.context -> thm -> term
  val move_prems_last: int list -> thm -> thm
  val prems_last_tac: Proof.context -> {major_prem_first: bool} ->
    (thm -> int -> tactic) -> thm -> int -> tactic
  type fill = {context: Proof.context, rule: thm, fact: thm, i: int, pos: Position.T}
  structure Fill_Premise: HOOKS where type arg = fill and type state = thm
  structure Copy_Rule: HOOKS where type arg = fill and type state = thm
  structure Iff_Premise_Count: HOOKS
    where type arg = Proof.context * thm and type state = int option
  val fill_premise: fill -> (fill -> thm -> thm) -> thm -> thm
  val copy_rule: fill -> (fill -> thm -> thm) -> thm -> thm
  val iff_premise_count: Proof.context -> thm -> int option
  datatype cache_slot =
    New_Table | Table_If_None | Simp_Entry | No_Table | Slot_Of of Proof.context
  structure Cache_Slot: HOOKS where type arg = cache_slot and type state = Proof.context
  val put_slot: cache_slot -> Proof.context -> Proof.context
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


(* the concept premises of a rule *)

(*A concept premise is a premise for which is_concept_prop holds, at any position, unless one
  of its premises does too; the rule's own premises are the others.  Positions count from 1.
  NONE on an empty table, where every reader below behaves as stock*)
fun concept_test ctxt =
  if Symtab.is_empty (Data.get (Proof_Context.theory_of ctxt)) then NONE
  else
    let val test = is_concept_prop ctxt
    in SOME (fn P => test P andalso not (exists test (Logic.strip_assums_hyp P))) end;

fun concept_positions ctxt th =
  (case concept_test ctxt of
    NONE => []
  | SOME test =>
      map_filter I (map_index (fn (i, P) => if test P then SOME (i + 1) else NONE)
        (Thm.prems_of th)));

fun concept_prems ctxt th =
  (case concept_test ctxt of
    NONE => []
  | SOME test => filter test (Thm.prems_of th));

fun own_prems ctxt th =
  (case concept_test ctxt of
    NONE => Thm.prems_of th
  | SOME test => filter_out test (Thm.prems_of th));

fun is_concept_fact ctxt th = Thm.nprems_of th = 0 andalso is_concept_prop ctxt (Thm.prop_of th);


(* the main premise *)

(*the first eligible own premise -- for an elim-shaped rule one whose HHF conclusion is not the
  rule's conclusion variable, otherwise any -- else the last concept premise; 1 for a rule
  without concept premises, as stock*)
fun major_prem_position ctxt th =
  (case concept_positions ctxt th of
    [] => 1
  | ps =>
      let
        val concl = Thm.concl_of th;
        val elim = is_some (Object_Logic.elim_concl ctxt th);
        fun eligible (i, P) =
          not (member (op =) ps i) andalso
            not (elim andalso Logic.strip_assums_concl P aconv concl);
      in
        (case find_first eligible (map_index (apfst (Integer.add 1)) (Thm.prems_of th)) of
          SOME (i, _) => i
        | NONE => List.last ps)
      end);

(*the others keep their order; th itself when nothing moves*)
fun put_major_prem_first ctxt th =
  (case major_prem_position ctxt th of
    1 => th
  | i => Drule.rearrange_prems [i - 1] th);

fun kind_make_elim ctxt kind =
  Bires.kind_is_elim kind ? put_major_prem_first ctxt #> Bires.kind_make_elim kind;

(*the index of a rule by its main premise: the HHF conclusion of its first own premise;
  Thm.major_prem_of when there is none, or when that conclusion has a schematic head (such a key
  would match every fact)*)
fun major_prem_key ctxt th =
  (case own_prems ctxt th of
    P :: _ =>
      let val C = Logic.strip_assums_concl P in
        if is_Var (Term.head_of (Object_Logic.drop_judgment ctxt C)) then Thm.major_prem_of th
        else C
      end
  | [] => Thm.major_prem_of th);


(* concept premises last in a rule, their subgoals first *)

(*the premises at positions ps (increasing) move behind the others, which keep their order;
  th itself when nothing moves*)
fun move_prems_last ps th =
  let
    val n = Thm.nprems_of th;
    val others = subtract (op =) ps (1 upto n);
  in
    if ps = (n - length ps + 1 upto n) then th
    else if others = (length ps + 1 upto n) then Thm.permute_prems 0 (length ps) th
    else Drule.rearrange_prems (map (fn i => i - 1) (others @ ps)) th
  end;

(*tac applies one rule to subgoal i.  A rule with concept premises: they go last (the main
  premise first, if asked), tac runs on subgoal i alone, and the subgoals they leave move in
  front of those the rule made.  A rule without concept premises gets tac alone*)
fun prems_last_tac ctxt {major_prem_first} tac r =
  (case concept_positions ctxt r of
    [] => tac r
  | _ =>
      let
        val r' = if major_prem_first then put_major_prem_first ctxt r else r;
        val ps = concept_positions ctxt r' |> major_prem_first ? remove (op =) 1;
      in
        SELECT_GOAL
          (tac (move_prems_last ps r') 1 THEN PRIMITIVE (Drule.rotate_prems (~ (length ps))))
      end);


(* filling premises by xOF *)

(*Premise number i of a rule, to be filled by a fact written at pos.  The rule being filled is the
  state of the hooks; rule: as xOF was given it, with its name, before other positions were
  filled*)
type fill = {context: Proof.context, rule: thm, fact: thm, i: int, pos: Position.T};

(*a concept premise filled by a concept fact: session Concept fills it along parent edges*)
structure Fill_Premise = Hooks(type arg = fill type state = thm);

(*the same, where the result is the copy of the rule at the fact: session Concept rewrites the
  filled rule by its selector Simpset*)
structure Copy_Rule = Hooks(type arg = fill type state = thm);

(*the number of premises of the rule that an iff or a definition is read as; none: one for each
  conjunct on the right spine*)
structure Iff_Premise_Count = Hooks(type arg = Proof.context * thm type state = int option);

(*the rule filled by the hooks, else by the fallback*)
fun fill_premise (arg as {context, ...}: fill) fallback =
  Fill_Premise.invoke_until_success (Context.Proof context) fallback arg;

fun copy_rule (arg as {context, ...}: fill) fallback =
  Copy_Rule.invoke_until_success (Context.Proof context) fallback arg;

fun iff_premise_count ctxt th = Iff_Premise_Count.invoke (Context.Proof ctxt) (ctxt, th) NONE;


(* the cache of the searches for concept facts *)

(*what session Concept does to the slot of its table in a context: a new empty table; one where
  none is open, at an entry of a tactic; the same at an entry of simp, whose simpset it notes
  as that of the call where none is noted yet; none; the slot of another context.  Identity
  without hooks: session Concept keeps the table and the simpset of a call*)
datatype cache_slot =
  New_Table | Table_If_None | Simp_Entry | No_Table | Slot_Of of Proof.context;

structure Cache_Slot = Hooks(type arg = cache_slot type state = Proof.context);

fun put_slot what ctxt = Cache_Slot.invoke (Context.Proof ctxt) what ctxt;

(*f under the slot what, the slot put back as it was on the context f returns*)
fun slot what f ctxt x =
  let val (y, ctxt') = f (put_slot what ctxt) x
  in (y, put_slot (Slot_Of ctxt) ctxt') end;

(*While f runs, the assumptions of the context, its facts and its options other than those of
  session Concept, whose values are in the key, are to stay as they are: a search is remembered
  for the same goal under the same premises and the same simpset of its call.  Who changes
  them wraps again, or takes the table away*)
fun with_concept_cache f = slot New_Table f;

(*f without a table: in it, each tactic entry, call of simp and outermost search opens one where
  none is open*)
fun without_concept_cache f = slot No_Table f;

(*at an entry of a tactic that calls simp more than once (those of clasimp): its calls of simp
  share a table, the one open or else a new one.  No simpset is noted: each call of simp notes
  its own*)
val tactic_entry = put_slot Table_If_None;

(*at an entry of simp: its simpset is noted as that of the call, and its searches share a
  table*)
val simp_entry = put_slot Simp_Entry;

end;
