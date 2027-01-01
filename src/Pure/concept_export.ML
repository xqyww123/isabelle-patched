(*  Title:      Pure/concept_export.ML

Concept operations for optional clients, after the dispatcher is available.
*)

signature CONCEPT_EXPORT =
sig
  val fresh_cache: Proof.context -> Proof.context
  val is_concept_prop: Proof.context -> term -> bool
  val rule_cases:
   {concept_positions: Proof.context -> thm -> int list,
    consumes: Proof.context -> thm -> int}
  val concept_consume_facts: Proof.context -> thm -> thm list -> thm list
end;

structure Concept_Export: CONCEPT_EXPORT =
struct

val fresh_cache = Concept.put_slot Concept.New_Table;
val is_concept_prop = Concept.is_concept_prop;
val rule_cases =
 {concept_positions = Concept.concept_positions,
  consumes = #consumes oo Rule_Cases.concept_get};
fun concept_consume_facts ctxt th =
  let val {consumes, positions, ...} = Rule_Cases.concept_get ctxt th
  in Rule_Cases.concept_consume_facts ctxt consumes positions end;

end;

val _ = Theory.setup @{provide_feature Concept.fresh_cache = Concept_Export.fresh_cache};
val _ = Theory.setup @{provide_feature Concept.is_concept_prop = Concept_Export.is_concept_prop};
val _ = Theory.setup @{provide_feature Rule_Cases.concept = Concept_Export.rule_cases};
val _ = Theory.setup
  @{provide_feature Rule_Cases.concept_consume_facts = Concept_Export.concept_consume_facts};
