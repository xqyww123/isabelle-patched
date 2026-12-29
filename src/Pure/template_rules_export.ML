(*  Title:      Pure/template_rules_export.ML

The hook on indexed facts and the flag of the header of a context block for optional clients, after
the dispatcher is available.
*)

val _ = Theory.setup @{provide_feature Proof_Context.Indexed_Facts.add};
val _ = Theory.setup @{provide_feature Proof_Context.is_header};
