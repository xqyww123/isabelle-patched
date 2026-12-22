(*  Title:      Pure/search_visibility_export.ML

The semantic side of search visibility, after the dispatcher is available.
*)

signature SEARCH_VISIBILITY_EXPORT =
sig
  val semantic:
   {is_invisible: Context.generic -> string * string -> bool,
    any_invisible: Context.generic -> bool}
end;

structure Search_Visibility_Export: SEARCH_VISIBILITY_EXPORT =
struct

val semantic =
 {is_invisible = fn context => Search_Visibility.is_invisible context Search_Visibility.Semantic,
  any_invisible = fn context => Search_Visibility.any_invisible context Search_Visibility.Semantic};

end;

val _ = Theory.setup
  @{provide_feature Search_Visibility.semantic = Search_Visibility_Export.semantic};
