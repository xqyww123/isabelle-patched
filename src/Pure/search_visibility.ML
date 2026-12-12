(*  Title:      Pure/search_visibility.ML
    Author:     Qiyuan Xu

Names that a side of search must not find.  A name is given by the kind of
its name space (Name_Space.kind_of, e.g. Markup.factN) and its full name; it
can be made invisible on either side, or on both:

  Find      Isabelle's own search: find_theorems, find_consts, and the
            candidate facts of Sledgehammer;
  Semantic  the semantic search of Semantic_Embedding.

An invisible name can still be written and is printed as before.  Making a
name invisible cannot be undone: the names of a theory are the union of those
of its parents.
*)

signature SEARCH_VISIBILITY =
sig
  datatype side = Find | Semantic
  val make_invisible: side list -> string * string -> theory -> theory
  val is_invisible: Context.generic -> side -> string * string -> bool
  val any_invisible: Context.generic -> side -> bool
end;

structure Search_Visibility: SEARCH_VISIBILITY =
struct

datatype side = Find | Semantic;

(*per side: the invisible (name space kind, full name) pairs*)
structure Data = Theory_Data
(
  type T = Symreltab.set * Symreltab.set;  (*Find, Semantic*)
  val empty = (Symreltab.empty, Symreltab.empty);
  fun merge ((find1, semantic1), (find2, semantic2)) =
    (Symreltab.merge (K true) (find1, find2), Symreltab.merge (K true) (semantic1, semantic2));
);

fun names_of Find = #1
  | names_of Semantic = #2;

fun map_names Find = apfst
  | map_names Semantic = apsnd;

fun invisible_names context side = names_of side (Data.get (Context.theory_of context));

fun make_invisible sides name =
  Data.map (fold (fn side => map_names side (Symreltab.insert_set name)) sides);

fun is_invisible context side = Symreltab.defined (invisible_names context side);

fun any_invisible context side = not (Symreltab.is_empty (invisible_names context side));

end;
