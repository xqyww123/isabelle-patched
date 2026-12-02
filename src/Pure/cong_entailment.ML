(*  Title:      Pure/cong_entailment.ML
    Author:     Qiyuan Xu

Entailment between relations, for the congruence rules of the simplifier.

A relation is a closed term of type 'a => 'a => prop, kept in beta-eta normal form.  An
entailment rule is a theorem  C_1 ==> ... ==> C_k ==> A ?x ?y ==> B ?x ?y:  the relation A
entails the relation B under the conditions C_i.  Given the members of the relation of a
position and relations T_1 ... T_n, the engine says which T_i entail a member: by a path of
rules, found by walking from the members and from T_i until the walks meet.  It looks at
the relations only and proves no condition; the theorem of a path is made on demand.
Answers are kept in a cache that is a part of the table of rules.
*)

signature CONG_ENTAILMENT =
sig
  (*registered relations*)
  val register_relation: (Proof.context -> conv) ->
    {relation: term, reflexivity: thm, transitivity: thm} -> Context.generic -> Context.generic
  val has_relations: Proof.context -> bool   (*a relation other than == is registered*)
  val read_statement: Proof.context -> term -> (term * (term * term)) option
    (*a proposition: the instance of the registered relation it states, and the two related
      terms; one lookup in the registry, then a match for each form tried (a pattern as it
      was registered, then with its parameters in normal form), the latest registration
      first; no simplification, no proof*)
  val normal_form: Proof.context -> (Proof.context -> conv) -> term -> thm option
    (*R == R', each parameter normalised alone; NONE: R is in normal form; the conversion
      gets the context given, extended by Conv.abs_conv under an abstraction of the body*)
  val reflexivity: Proof.context -> int -> term -> thm option
    (*maxidx of the term being simplified; C_1 ==> ... ==> C_k ==> V ?x ?x, its conditions
      as premises*)
  val transitivity: Proof.context -> int -> term -> thm option
    (*maxidx; C_1 ==> ... ==> C_k ==> V ?x ?y ==> V ?y ?z ==> V ?x ?z;
      both: V is matched by a registered pattern, as it was registered or with its
      parameters in normal form, and the theorem is about V as given; NONE: V is neither ==
      nor an instance of such a pattern*)
  val entailment_of_reflexivity: cterm -> thm -> cterm * cterm -> thm
    (*R and  conds ==> R ?a ?a  (?a in neither R nor conds, as reflexivity returns it; conds
      may be discharged already) build the theorem once; the function returned gives
      conds ==> t == u ==> R t u  for t, u exactly of the type that R relates, with R,
      conds, t and u left as they are*)
  val written_by_user: Context.generic -> bool
    (*a visible proof context: there a bad declaration is an error, elsewhere it is skipped
      silently; also for the caller's own declarations*)

  (*rules: called by the attribute "cong entailment" with Simplifier.rewrite*)
  val declare_rule: (Proof.context -> conv) -> term option -> thm ->
    Context.generic -> Context.generic
    (*the term: a relation 'a => 'a => prop naming the conclusion relation; ERROR where
      written_by_user holds, silent elsewhere; a rule that passes both passes of the checks
      is stored and walked, never refused afterwards*)
  val delete_rule: thm -> Context.generic -> Context.generic
  val dest_rules: Context.generic -> thm list   (*the declared rules, as written, oldest first*)

  (*questions: the members S_0 ... S_m-1 of the relation of a position (at least one), then
    T_1 ... T_n; every relation in normal form; no maxidx.  The engine proves nothing and
    does not consult the registry.  An answer depends only on the relations, the table and
    the class algebra of the context's theory; it is kept in the cache of the context's
    table value and handed back for the same question*)
  type entailment =
   {member: int,             (*the member the path ends at, from 0: for entailed, in the list
                               of members passed; for join, in the list it returns*)
    conditions: term list,   (*exactly the premises of the theorem before the last, in order
                               from the member; no variable of a rule, variables of the
                               question may occur*)
    hyps: term list,         (*the hypotheses of the theorems of the path's rules*)
    thm: cterm * cterm -> thm}
                             (*the two related terms t, u, exactly of the type that T
                               relates, give  C_1 ==> ... ==> C_k ==> T t u ==> S_member t u,
                               about T and S_member as passed, t and u left as they are; made
                               in the context passed to entailed or join, from a kept general
                               theorem when there is one; calling it cannot fail*)
  datatype answer =
    No_Rule                  (*no path from T to a member*)
  | Entails of
     {first: entailment,              (*the least path: fewest conditional rules, then fewest
                                        steps, then the later stored rules from the member,
                                        then the member of smaller index*)
      ties: unit -> entailment list}  (*the other paths of the same cost, in the same order;
                                        searched at the first call, kept in the cache*)
  val entailed: Proof.context -> term list -> term list -> answer list
    (*the members, then T_1 ... T_n; the answers are aligned with the T_i: one answer per
      position, equal T_i get the same answer*)
  val join: Proof.context -> term list -> term list * entailment list
    (*the inputs: relations in normal form, none ==.  The standard list of members, dropping
      a member only when it entails another without conditions; for each input, in the order
      of the inputs, its entailment of one of the members returned, with no conditions*)
  val trace: bool Config.T
    (*"cong_entailment_trace": stores, silent refusals; for a question the lookup at the
      members, what each walk takes, arrivals, the stop, the answer, and "kept in the cache";
      for a hit the question, the answer and "answered from the cache"*)
end;

structure Cong_Entailment: CONG_ENTAILMENT =
struct

(** Relations **)

(*the body: the relation applied to Bound 1 and Bound 0, the related terms*)
fun body_of (Abs (_, _, Abs (_, _, b))) = b
  | body_of R = Envir.beta_norm (R $ Bound 1 $ Bound 0);

fun related_type R = Term.domain_type (Term.fastype_of R);

(*the relation of a proposition about the variables x and y*)
fun abstract_related (x, y) prop =
  Envir.beta_eta_contract (Term.lambda (Var x) (Term.lambda (Var y) prop));

fun is_equality (Const ("Pure.eq", _)) = true
  | is_equality _ = false;


(* size *)

type size = int * int;

fun size_of R : size =
  let val b = body_of R
  in (Term.size_of_term b, Term.fold_types (fn T => fn n => n + Term.size_of_typ T) b 0) end;

fun larger (size1: size, size2: size) = prod_ord int_ord int_ord (size1, size2) = GREATER;


(* heads and parameters *)

(*A body is a head applied to arguments.  An argument without loose bound variables is a
  parameter; any other argument is taken apart in the same way.*)

fun head_vars R =
  let
    fun walk (Abs (_, _, t)) = walk t
      | walk t =
          let val (h, args) = Term.strip_comb t
          in (case h of Var v => insert (op =) v | _ => I) #> fold arg args end
    and arg t = if Term.is_open t then walk t else I;
  in rev (walk (body_of R) []) end;

(*the statement of the shape of R about two new variables: every parameter is replaced by
  a new variable and every type variable is made schematic, since only the shape of a named
  relation is used: what is written for its parameters and types is not checked against
  the theorem*)
fun shape_statement R =
  let
    val idx = Term.maxidx_of_term R + 1;
    val R' = R |> Term.map_types (Term.map_atyps_same
      (fn TFree (a, S) => TVar ((a, idx), S) | _ => raise Same.SAME));
    val aT = related_type R';
    val l = (("l", idx), aT) and r = (("r", idx), aT);
    fun walk (Abs (a, T, t)) n =
          let val (t', n') = walk t n in (Abs (a, T, t'), n') end
      | walk t n =
          let
            val (h, args) = Term.strip_comb t;
            val (args', n') = fold_map arg args n;
          in (Term.list_comb (h, args'), n') end
    and arg t n =
      if Term.is_open t then walk t n
      else (Var (("p", idx + n), Term.fastype_of t), n + 1);
    val (body, _) = walk (body_of R') 0;
  in (Term.subst_bounds ([Var r, Var l], body), (l, r)) end;

(*variables renamed in the order of their occurrence: the same term for patterns that
  differ in the names of their variables only*)
fun canonical t =
  let
    val t' = t |> Term.subst_TVars
      (map_index (fn (i, (ai, S)) => (ai, TVar (("'a", i), S))) (rev (Term.add_tvars t [])));
  in
    t' |> Term.subst_Vars
      (map_index (fn (i, (xi, T)) => (xi, Var (("a", i), T))) (rev (Term.add_vars t' [])))
  end;


(* matching *)

type env = Type.tyenv * Envir.tenv;
val empty_env: env = (Vartab.empty, Vartab.empty);

fun match_from thy pat obj env =
  SOME (Pattern.match thy (pat, obj) env) handle Pattern.MATCH => NONE;

fun instance ((tyenv, tenv): env) t =
  if Vartab.is_empty tyenv andalso Vartab.is_empty tenv then t
  else Envir.beta_eta_contract (Envir.subst_term (tyenv, tenv) t);

(*the instantiation of a theorem by a match of a pattern with the theorem's variables*)
fun instantiation ctxt ((tyenv, tenv): env) =
  (TVars.build (Vartab.fold (fn (ai, (S, T)) => TVars.add ((ai, S), Thm.ctyp_of ctxt T)) tyenv),
   Vars.build (Vartab.fold (fn (xi, (T, t)) =>
     Vars.add ((xi, Envir.subst_type tyenv T), Thm.cterm_of ctxt t)) tenv));


(* theorems *)

fun beta_eta_rule th =
  let val prop = Thm.prop_of th in
    if prop aconv Envir.beta_eta_contract prop then th
    else Thm.equal_elim (Drule.beta_eta_conversion (Thm.cprop_of th)) th
  end;

(*A theorem instantiated by a match or by a stored instantiation.  Thm.instantiate_beta
  reduces one level where a value is put in; a value can be an eta redex and a redex can be
  nested, so the proposition is put into beta-eta normal form afterwards.*)
fun instantiate insts th = beta_eta_rule (Thm.instantiate_beta insts th);

(*R t u == R' t u with both sides normal, from R == R'*)
fun apply_eq eq (ct, cu) =
  Drule.fun_cong_rule (Drule.fun_cong_rule eq ct) cu
  |> Conv.fconv_rule (Conv.binop_conv Drule.beta_eta_conversion);

(*a proposition against a statement about the two variables l and r: the match, and the
  two related terms*)
fun match_statement thy (statement, ((l, _), (r, _))) prop =
  (case match_from thy statement prop empty_env of
    SOME (env as (_, tenv)) =>
      (case (Vartab.lookup tenv l, Vartab.lookup tenv r) of
        (SOME (_, t), SOME (_, u)) => SOME (env, (t, u))
      | _ => NONE)
  | NONE => NONE);

(*the two related terms of a proposition that states the relation R*)
fun dest_statement thy R prop =
  let
    val idx = Int.max (Term.maxidx_of_term R, Term.maxidx_of_term prop) + 1;
    val aT = related_type R;
    val l = (("l", idx), aT) and r = (("r", idx), aT);
  in
    match_statement thy (Envir.beta_eta_contract (R $ Var l $ Var r), (l, r)) prop
    |> Option.map #2
  end;



(** Records, paths, the cache **)

(* records: the rules of the table *)

type record =
 {written: thm,                 (*as declared, trimmed*)
  rule: thm,                    (*conds ==> A ?x ?y ==> B ?x ?y with both ends normal, trimmed*)
  prem: term,                   (*A*)
  concl: term,                  (*B*)
  conds: term list,
  conditional: bool,
  hyps: term list,
  related: (indexname * typ) * (indexname * typ),
  stamp: int,                   (*the order of storing: the later the larger*)
  prem_entry: int,              (*the entry of that end; ~1: it has a schematic variable*)
  concl_entry: int};

fun eq_record (record1: record, record2: record) = #stamp record1 = #stamp record2;
fun eq_written (record1: record, record2: record) =
  Thm.eq_thm_prop (#written record1, #written record2);

(*an end without schematic variables and the rules that leave and enter it, the later first*)
type entry = {relation: term, size: size, leaving: record list, entering: record list};


(* paths: entailments as they are kept *)

(*the instantiation of the record's rule for this edge, on the record's own variables; the
  two related variables get their values when the theorem is made*)
type edge =
 {record: record,
  instT: ((indexname * sort) * typ) list,
  inst: ((indexname * typ) * term) list,
  related: (indexname * typ) * (indexname * typ)};

type path =
 {member: int,
  edges: edge list,                           (*from the member*)
  conditions: term list,
  hyps: term list,
  general: thm option Unsynchronized.ref};    (*the general theorem made last, trimmed*)

datatype cached =
  No_Path
| Paths of
   {maxidx: int,                              (*the largest index of the question*)
    first: path,
    ties: path list option Unsynchronized.ref};


(* questions: found by an order that passes over two terms once *)

fun kind_of (Const _) = 0
  | kind_of (Free _) = 1
  | kind_of (Var _) = 2
  | kind_of (Bound _) = 3
  | kind_of (Abs _) = 4
  | kind_of (_ $ _) = 5;

fun relation_ord (t, u) =
  if pointer_eq (t, u) then EQUAL
  else
    (case (t, u) of
      (t1 $ t2, u1 $ u2) =>
        (case relation_ord (t1, u1) of EQUAL => relation_ord (t2, u2) | ord => ord)
    | (Abs (_, T, t'), Abs (_, U, u')) =>
        (case relation_ord (t', u') of EQUAL => Term_Ord.typ_ord (T, U) | ord => ord)
    | (Const (a, T), Const (b, U)) =>
        (case fast_string_ord (a, b) of EQUAL => Term_Ord.typ_ord (T, U) | ord => ord)
    | (Free (a, T), Free (b, U)) =>
        (case fast_string_ord (a, b) of EQUAL => Term_Ord.typ_ord (T, U) | ord => ord)
    | (Var (xi, T), Var (yj, U)) =>
        (case Term_Ord.fast_indexname_ord (xi, yj) of
          EQUAL => Term_Ord.typ_ord (T, U)
        | ord => ord)
    | (Bound i, Bound j) => int_ord (i, j)
    | _ => int_ord (kind_of t, kind_of u));


(* the cache of answers *)

(*by question, and by the class algebra of the asking context*)
structure Answers = Generation_Cache
(
  structure Key =
  struct
    type key = term list * term;
    val ord = prod_ord (dict_ord relation_ord) relation_ord;
  end;
  type dep = Sorts.algebra;
  val eq_dep = pointer_eq;
);

val limit = 4096;



(** The table **)

abstype table = Table of
 {declared: record Item_Net.T,       (*by the written theorems*)
  ids: int Termtab.table,            (*the ends without schematic variables*)
  entries: entry Inttab.table,
  next_entry: int,
  next_stamp: int,
  var_prems: record Item_Net.T,     (*the records whose premise relation has a variable*)
  var_concls: record Item_Net.T,
  cache: cached Answers.T}
with

fun rep_table (Table args) = args;

(*the only constructor: every table value has its own empty cache*)
fun make_table (declared, ids, entries, next_entry, next_stamp, var_prems, var_concls) =
  Table {declared = declared, ids = ids, entries = entries, next_entry = next_entry,
    next_stamp = next_stamp, var_prems = var_prems, var_concls = var_concls,
    cache = Answers.make limit};

end;

val empty_table =
  make_table
   (Item_Net.init eq_written (fn record: record => [Thm.full_prop_of (#written record)]),
    Termtab.empty, Inttab.empty, 0, 0,
    Item_Net.init eq_record (fn record: record => [body_of (#prem record)]),
    Item_Net.init eq_record (fn record: record => [body_of (#concl record)]));

fun declared_as table th =
  Item_Net.retrieve (#declared (rep_table table)) (Thm.full_prop_of th)
  |> filter (fn record: record => Thm.eq_thm_prop (#written record, th));

(*a rule that passed the checks*)
type spec =
 {written: thm, rule: thm, prem: term, concl: term, conds: term list, hyps: term list,
  related: (indexname * typ) * (indexname * typ)};

fun spec_of ({written, rule, prem, concl, conds, hyps, related, ...}: record) : spec =
  {written = written, rule = rule, prem = prem, concl = concl, conds = conds, hyps = hyps,
   related = related};

fun store ({written, rule, prem, concl, conds, hyps, related}: spec) table =
  let
    val {declared, ids, entries, next_entry, next_stamp, var_prems, var_concls, ...} =
      rep_table table;
    fun intern R (ids, entries, next) =
      if Term.maxidx_of_term R >= 0 then (~1, (ids, entries, next))
      else
        (case Termtab.lookup ids R of
          SOME i => (i, (ids, entries, next))
        | NONE =>
            (next,
              (Termtab.update (R, next) ids,
               Inttab.update
                (next, {relation = R, size = size_of R, leaving = [], entering = []}) entries,
               next + 1)));
    val (prem_entry, interned) = intern prem (ids, entries, next_entry);
    val (concl_entry, (ids', entries', next_entry')) = intern concl interned;
    val record: record =
     {written = written, rule = rule, prem = prem, concl = concl, conds = conds,
      conditional = not (null conds), hyps = hyps, related = related, stamp = next_stamp,
      prem_entry = prem_entry, concl_entry = concl_entry};
    fun add_leaving ({relation, size, leaving, entering}: entry) : entry =
      {relation = relation, size = size, leaving = record :: leaving, entering = entering};
    fun add_entering ({relation, size, leaving, entering}: entry) : entry =
      {relation = relation, size = size, leaving = leaving, entering = record :: entering};
    val entries'' = entries'
      |> prem_entry >= 0 ? Inttab.map_entry prem_entry add_leaving
      |> concl_entry >= 0 ? Inttab.map_entry concl_entry add_entering;
  in
    make_table
     (Item_Net.update record declared, ids', entries'', next_entry', next_stamp + 1,
      var_prems |> prem_entry < 0 ? Item_Net.update record,
      var_concls |> concl_entry < 0 ? Item_Net.update record)
  end;

fun remove_records records table =
  let
    val {declared, ids, entries, next_entry, next_stamp, var_prems, var_concls, ...} =
      rep_table table;
    fun drop (record: record) (declared, entries, var_prems, var_concls) =
      let
        val {prem_entry, concl_entry, ...} = record;
        fun without ({relation, size, leaving, entering}: entry) : entry =
          {relation = relation, size = size, leaving = remove eq_record record leaving,
           entering = remove eq_record record entering};
      in
        (Item_Net.remove record declared,
         entries
         |> prem_entry >= 0 ? Inttab.map_entry prem_entry without
         |> concl_entry >= 0 ? Inttab.map_entry concl_entry without,
         var_prems |> prem_entry < 0 ? Item_Net.remove record,
         var_concls |> concl_entry < 0 ? Item_Net.remove record)
      end;
    val (declared', entries', var_prems', var_concls') =
      fold drop records (declared, entries, var_prems, var_concls);
  in make_table (declared', ids, entries', next_entry, next_stamp, var_prems', var_concls') end;

(*a merge that adds no record gives one of its arguments, with its cache*)
fun merge_tables (table1, table2) =
  if pointer_eq (table1, table2) then table1
  else
    let val declared1 = #declared (rep_table table1) in
      if Item_Net.is_empty declared1 then table2
      else
        (case filter_out (Item_Net.member declared1)
            (rev (Item_Net.content (#declared (rep_table table2)))) of
          [] => table1
        | records => fold (store o spec_of) records table1)
    end;



(** The data: registered relations and the table **)

(*A registered pattern is recognised in two forms: as it was registered, and with its
  parameters in normal form where that is another pattern with all the variables of the
  first.  Each form has its statement about the two variables of the registration, which
  is a key of the registry, and the two theorems about it, trimmed.*)

type form = {pattern: term, statement: term, reflexivity: thm, transitivity: thm};

type registration =
 {written: form,
  normal: form option,
  related: (indexname * typ) * (indexname * typ),
  identity: term,               (*both patterns, their variables renamed canonically*)
  given: thm * thm};            (*the theorems as registered*)

fun forms_of ({written, normal, ...}: registration) = written :: the_list normal;

(*the same registration: the same written pattern and the same normal form, or none*)
fun identity_of written normal =
  canonical (Logic.mk_conjunction_list (map Logic.mk_term (written :: the_list normal)));

val equality: registration =
  let
    val aT = TVar (("'a", 0), []);
    val pattern = Const ("Pure.eq", aT --> aT --> propT);
    val l = (("l", 0), aT) and r = (("r", 0), aT);
  in
   {written =
     {pattern = pattern, statement = Logic.mk_equals (Var l, Var r),
      reflexivity = Thm.trim_context Drule.reflexive_thm,
      transitivity = Thm.trim_context Drule.transitive_thm},
    normal = NONE, related = (l, r), identity = identity_of pattern NONE,
    given =
     (Thm.trim_context Drule.reflexive_thm, Thm.trim_context Drule.transitive_thm)}
  end;

structure Data = Generic_Data
(
  type T = {registry: registration Item_Net.T, table: table};
  val empty: T =
   {registry =
      Item_Net.init
        (fn (reg1: registration, reg2: registration) => #identity reg1 aconv #identity reg2)
        (map #statement o forms_of)
      |> Item_Net.update equality,
    table = empty_table};
  fun merge (data1: T, data2: T) : T =
   {registry = Item_Net.merge (#registry data1, #registry data2),
    table = merge_tables (#table data1, #table data2)};
);

fun map_table f context =
  let val {registry, table} = Data.get context
  in Data.put {registry = registry, table = f table} context end;

val trace = Config.declare_bool ("cong_entailment_trace", \<^here>) (K false);

(*the option read once, for many messages*)
fun tracer ctxt =
  if Config.get ctxt trace then (fn text => tracing ("cong_entailment: " ^ text ())) else K ();

(*the equality is always registered, and no registration is ever removed*)
fun has_relations ctxt =
  (case Item_Net.content (#registry (Data.get (Context.Proof ctxt))) of
    _ :: _ :: _ => true
  | _ => false);

fun written_by_user (Context.Proof ctxt) = Context_Position.is_visible ctxt
  | written_by_user (Context.Theory _) = false;


(* normal form *)

fun normal_form ctxt conv R =
  let
    val R0 = Envir.beta_eta_contract R;
    val aT = related_type R0;
    (*two names that are new to the context and to R0*)
    val [(x, _), (y, _)] =
      Name.variant_names (Term.declare_free_names R0 (Variable.names_of ctxt))
        [("x", ()), ("y", ())];
    val related = [Free (x, aT), Free (y, aT)];
    val body = Thm.cterm_of ctxt (Term.subst_bounds (rev related, body_of R0));

    fun is_parameter fixed t = not (Term.exists_subterm (member (op aconv) fixed) t);
    fun walk fixed ctxt' ct =
      (case Thm.term_of ct of
        Abs _ => Conv.abs_conv (fn (v, ctxt'') => walk (Thm.term_of v :: fixed) ctxt'') ctxt' ct
      | _ $ _ => spine fixed ctxt' ct
      | _ => Conv.all_conv ct)
    and spine fixed ctxt' ct =
      (case Thm.term_of ct of
        _ $ _ => Conv.combination_conv (spine fixed ctxt') (arg fixed ctxt') ct
      | _ => Conv.all_conv ct)
    and arg fixed ctxt' ct =
      if is_parameter fixed (Thm.term_of ct) then conv ctxt' ct else walk fixed ctxt' ct;

    val body_eq = walk related ctxt body;
  in
    if Thm.is_reflexive body_eq andalso R aconv R0 then NONE
    else
      let
        val eq =
          body_eq
          |> Thm.abstract_rule y (Thm.cterm_of ctxt (Free (y, aT)))
          |> Thm.abstract_rule x (Thm.cterm_of ctxt (Free (x, aT)))
          |> Conv.fconv_rule (Conv.binop_conv Drule.beta_eta_conversion);
        val eq' =
          if R aconv R0 then eq
          else Thm.transitive (Drule.beta_eta_conversion (Thm.cterm_of ctxt R)) eq;
      in if Thm.is_reflexive eq' then NONE else SOME eq' end
  end;


(* registration *)

fun register_relation conv {relation, reflexivity, transitivity} context =
  let
    val ctxt = Context.proof_of context;
    val thy = Proof_Context.theory_of ctxt;
    val {registry, table} = Data.get context;
    val written = Envir.beta_eta_contract relation;
    fun same ({written = {pattern, ...}, given = (refl, trans), ...}: registration) =
      pattern aconv written andalso Thm.eq_thm_prop (refl, reflexivity) andalso
      Thm.eq_thm_prop (trans, transitivity);
  in
    if exists same (Item_Net.content registry) then context
    else
      let
        (*the normal form is kept where it has every variable of the written pattern:
          otherwise a condition of its theorems could have a variable that no match binds*)
        val normal =
          (case normal_form ctxt conv written of
            SOME eq =>
              let val pattern = Thm.term_of (Thm.rhs_of eq) in
                if subset (op =) (Term.add_vars written [], Term.add_vars pattern []) andalso
                  subset (op =) (Term.add_tvars written [], Term.add_tvars pattern [])
                then SOME (pattern, eq)
                else NONE
              end
          | NONE => NONE);
        val idx =
          fold Term.maxidx_term (written :: the_list (Option.map #1 normal)) ~1
            + 1;
        val aT = related_type written;
        val l = (("l", idx), aT) and r = (("r", idx), aT);

        (*the theorem given as a statement of the written pattern about the terms*)
        fun about terms th =
          let
            val th' = Thm.incr_indexes (idx + 1) (Thm.transfer' ctxt th);
            val target = Envir.beta_eta_contract (written $ #1 terms $ #2 terms);
          in
            (case match_from thy (Thm.concl_of th') target empty_env of
              SOME env => instantiate (instantiation ctxt env) th'
            | NONE => raise THM ("register_relation: not a theorem of the relation", 0, [th]))
          end;
        val refl = about (Var l, Var l) reflexivity;
        val trans = about (Var l, Var r) transitivity;
        (*the conclusions rewritten to the normal form; the conditions stay*)
        fun rewritten eq =
          let
            fun statement_conv ct =
              (case dest_statement thy written (Thm.term_of ct) of
                SOME (t, u) => apply_eq eq (Thm.cterm_of ctxt t, Thm.cterm_of ctxt u)
              | NONE => Conv.all_conv ct);
          in
            (Conv.fconv_rule (Conv.concl_conv (Thm.nprems_of refl) statement_conv) refl,
             Conv.fconv_rule
              (Conv.concl_conv (Thm.nprems_of trans - 2)
                (Conv.implies_conv statement_conv
                  (Conv.implies_conv statement_conv statement_conv))) trans)
          end;
        fun form pattern (refl, trans) : form =
          {pattern = pattern, statement = Envir.beta_eta_contract (pattern $ Var l $ Var r),
           reflexivity = Thm.trim_context refl, transitivity = Thm.trim_context trans};
        val registration: registration =
         {written = form written (refl, trans),
          normal = Option.map (fn (pattern, eq) => form pattern (rewritten eq)) normal,
          related = (l, r),
          identity = identity_of written (Option.map #1 normal),
          given = (Thm.trim_context reflexivity, Thm.trim_context transitivity)};
      in Data.put {registry = Item_Net.update registration registry, table = table} context end
  end;

(*the registrations that the net gives, the latest first; of each the written form, then
  the normal form*)
fun read_registry thy registry prop =
  let
    fun read ({related, ...}: registration) ({pattern, statement, ...}: form) =
      match_statement thy (statement, related) prop
      |> Option.map (fn (env, terms) => (instance env pattern, terms));
  in
    Item_Net.retrieve_matching registry prop
    |> get_first (fn registration => get_first (read registration) (forms_of registration))
  end;

fun read_statement ctxt prop =
  read_registry (Proof_Context.theory_of ctxt) (#registry (Data.get (Context.Proof ctxt))) prop;

local

fun registered select ctxt maxidx V =
  let
    val thy = Proof_Context.theory_of ctxt;
    val shift = maxidx + 1;
    fun about (form: form) =
      (case match_from thy (Logic.incr_indexes ([], shift) (#pattern form)) V empty_env of
        SOME env =>
          SOME
            (Thm.incr_indexes shift (Thm.transfer' ctxt (select form))
              |> instantiate (instantiation ctxt env))
      | NONE => NONE);
  in
    Item_Net.retrieve_matching (#registry (Data.get (Context.Proof ctxt))) (body_of V)
    |> get_first (get_first about o forms_of)
  end;

in

val reflexivity = registered #reflexivity;
val transitivity = registered #transitivity;

end;


(* from reflexivity: conds ==> t == u ==> R t u *)

local

(*?P ?x ?x ==> ?x == ?y ==> ?P ?x ?y*)
val lemma =
  let
    val cert = Thm.global_cterm_of (Context.the_global_context ());
    val aT = TFree ("'a", []);
    val P = Free ("P", aT --> aT --> propT) and x = Free ("x", aT) and y = Free ("y", aT);
    val Pxx = cert (P $ x $ x) and eq = cert (Logic.mk_equals (x, y));
  in
    Thm.equal_elim (Thm.combination (Thm.reflexive (cert (P $ x))) (Thm.assume eq))
      (Thm.assume Pxx)
    |> Thm.implies_intr eq
    |> Thm.implies_intr Pxx
    |> Drule.export_without_context
    |> Thm.trim_context
  end;

in

fun entailment_of_reflexivity cR refl =
  let
    val R = Thm.term_of cR;
    val aT = related_type R;
    val caT = Thm.dest_ctyp0 (Thm.ctyp_of_cterm cR);
    val a =
      (case subtract (op =) (Term.add_vars R []) (Term.add_vars (Thm.concl_of refl) []) of
        [a] => a
      | _ => raise THM ("entailment_of_reflexivity: not a reflexivity theorem", 0, [refl]));
    val b = (("b", Int.max (Term.maxidx_of_term R, Thm.maxidx_of refl) + 1), aT);
    val th =
      Thm.transfer (Thm.theory_of_cterm cR) lemma
      |> Thm.instantiate_beta
          (TVars.make1 ((("'a", 0), []), caT),
           Vars.make
            [((("P", 0), aT --> aT --> propT), cR),
             ((("x", 0), aT), Thm.var (#1 a, caT)),
             ((("y", 0), aT), Thm.var (#1 b, caT))]);
    (*the premises of refl in the place of the first premise of th: nothing is unified*)
    val general =
      Thm.bicompose NONE {flatten = false, match = false, incremented = true}
        (false, refl, Thm.nprems_of refl) 1 th
      |> Seq.hd;
  in fn (ct, cu) => Thm.instantiate (TVars.empty, Vars.make [(a, ct), (b, cu)]) general end;

end;



(** Rules **)

(* texts *)

local

fun enumerate [a] = a
  | enumerate [a, b] = a ^ " and " ^ b
  | enumerate xs = let val (xs', x) = split_last xs in commas xs' ^ " and " ^ x end;

val bad = prefix "Bad entailment rule: ";

in

val no_premise = bad "it has no premise:";
val not_registered =
  bad "its conclusion is not a statement of a registered relation; \
    \name its relation as in [cong entailment \"\<lambda>x y. \<dots>\"]:";
fun not_of_relation R = bad ("its conclusion is not a statement of the relation " ^ R ^ ":");
val not_variables =
  bad "the related terms of its conclusion are not distinct schematic variables:";

fun related_in_conditions [x] = bad ("the related variable " ^ x ^ " occurs in its conditions:")
  | related_in_conditions xs =
      bad ("the related variables " ^ enumerate xs ^ " occur in its conditions:");

fun undetermined [p] =
      bad ("the variable " ^ p ^
        " of its conditions occurs in neither of its relations, so it cannot be determined:")
  | undetermined ps =
      bad ("the variables " ^ enumerate ps ^
        " of its conditions occur in neither of its relations, so they cannot be determined:");

fun variable_heads which R [v] =
      bad ("its " ^ which ^ " relation " ^ R ^ " has the schematic variable " ^ v ^ " as a head:")
  | variable_heads which R vs =
      bad ("its " ^ which ^ " relation " ^ R ^ " has the schematic variables " ^ enumerate vs ^
        " as heads:");
val variable_heads_both = bad "both of its relations have a schematic variable as a head:";

val concludes_equality =
  bad "its conclusion relation is \<equiv>, which nothing but \<equiv> may entail:";

fun not_pattern which R =
  bad ("its " ^ which ^ " relation " ^ R ^ " is not a higher-order pattern:");
val not_pattern_both = bad "neither of its relations is a higher-order pattern:";

val same_relation =
  bad "its premise relation and its conclusion relation should not be the same:";

end;


(* reading and checking *)

datatype 'a result = Ok of 'a | Bad of string;

type reading =
 {thm: thm, prem: term, concl: term, conds: term list,
  related: (indexname * typ) * (indexname * typ)};

(*the checks of the two ends and the conditions, in their order; the first failure*)
fun check_rule ctxt ({prem, concl, conds, related = (x, y), ...}: reading) =
  let
    val string_of_relation = Syntax.string_of_term ctxt;
    fun string_of_var v = Syntax.string_of_term ctxt (Var v);
    fun string_of_tvar v = Syntax.string_of_typ ctxt (TVar v);

    fun heads () =
      (case (head_vars prem, head_vars concl) of
        ([], []) => NONE
      | (vs, []) => SOME (variable_heads "premise" (string_of_relation prem) (map string_of_var vs))
      | ([], vs) =>
          SOME (variable_heads "conclusion" (string_of_relation concl) (map string_of_var vs))
      | _ => SOME variable_heads_both);
    fun equality () = if is_equality concl then SOME concludes_equality else NONE;
    fun same () = if prem aconv concl then SOME same_relation else NONE;
    fun patterns () =
      (case (Pattern.pattern prem, Pattern.pattern concl) of
        (true, true) => NONE
      | (false, true) => SOME (not_pattern "premise" (string_of_relation prem))
      | (true, false) => SOME (not_pattern "conclusion" (string_of_relation concl))
      | (false, false) => SOME not_pattern_both);
    fun related () =
      (case filter (fn v => exists (Term.exists_subterm (fn t => t aconv Var v)) conds) [x, y] of
        [] => NONE
      | vs => SOME (related_in_conditions (map string_of_var vs)));
    fun determined () =
      let
        val vars =
          subtract (op =) (x :: y :: Term.add_vars prem (Term.add_vars concl []))
            (rev (fold Term.add_vars conds []));
        val tvars =
          subtract (op =) (Term.add_tvars prem (Term.add_tvars concl []))
            (rev (fold Term.add_tvars conds []));
      in
        if null vars andalso null tvars then NONE
        else SOME (undetermined (map string_of_var vars @ map string_of_tvar tvars))
      end;
  in get_first (fn check => check ()) [heads, equality, same, patterns, related, determined] end;

(*a theorem as a rule: its last premise and its conclusion state the two ends*)
fun read_rule ctxt registry opt_relation th : reading result =
  let
    val thy = Proof_Context.theory_of ctxt;
    val th' =
      (case Thm.prop_of th of
        Const ("Pure.all", _) $ _ => Thm.forall_elim_vars (Thm.maxidx_of th + 1) th
      | _ => th)
      |> beta_eta_rule;
    val prop = Thm.prop_of th';
    val (conds, pred) =
      (case Logic.strip_imp_prems prop of
        [] => ([], NONE)
      | prems => apsnd SOME (split_last prems));
    val concl = Logic.strip_imp_concl prop;
    fun related_terms () =
      (case opt_relation of
        NONE =>
          (case read_registry thy registry concl of
            SOME (_, terms) => Ok terms
          | NONE => Bad not_registered)
      | SOME R =>
          (case match_statement thy (shape_statement (Envir.beta_eta_contract R)) concl of
            SOME (_, terms) => Ok terms
          | NONE => Bad (not_of_relation (Syntax.string_of_term ctxt R))));
  in
    (case pred of
      NONE => Bad no_premise
    | SOME pred' =>
        (case related_terms () of
          Bad text => Bad text
        | Ok (Var x, Var y) =>
            if x = y then Bad not_variables
            else
              let
                val reading: reading =
                 {thm = th', prem = abstract_related (x, y) pred',
                  concl = abstract_related (x, y) concl, conds = conds, related = (x, y)};
              in (case check_rule ctxt reading of SOME text => Bad text | NONE => Ok reading) end
        | Ok _ => Bad not_variables))
  end;

(*both ends in normal form, the theorem rewritten to them*)
fun normalise_rule ctxt conv ({thm, prem, concl, conds, related = (x, y)}: reading) : reading =
  let
    val terms = (Thm.cterm_of ctxt (Var x), Thm.cterm_of ctxt (Var y));
    val eq_prem = normal_form ctxt conv prem and eq_concl = normal_form ctxt conv concl;
    fun at (SOME eq) = K (apply_eq eq terms)
      | at NONE = Conv.all_conv;
    fun normal R (SOME eq) = Thm.term_of (Thm.rhs_of eq)
      | normal R NONE = R;
    val thm' =
      if is_none eq_prem andalso is_none eq_concl then thm
      else
        thm
        |> Conv.fconv_rule
            (Conv.concl_conv (length conds) (Conv.implies_conv (at eq_prem) (at eq_concl)))
        |> beta_eta_rule;
  in
    {thm = thm', prem = normal prem eq_prem, concl = normal concl eq_concl, conds = conds,
     related = (x, y)}
  end;


(* declaration *)

fun declare_rule conv opt_relation th context =
  let
    val ctxt = Context.proof_of context;
    val {registry, table, ...} = Data.get context;
    val note = tracer ctxt;
    fun show text = text ^ "\n" ^ Thm.string_of_thm ctxt th;
    fun refused text = (note (fn () => "refused\n" ^ show text); context);
  in
    if not (null (declared_as table th)) then context
    else
      (case read_rule ctxt registry opt_relation th of
        Bad text => if written_by_user context then error (show text) else refused text
      | Ok reading =>
          let
            val reading' as {thm, prem, concl, conds, related} =
              normalise_rule ctxt conv reading;
          in
            (case check_rule ctxt reading' of
              SOME text => refused text
            | NONE =>
                let
                  val spec: spec =
                   {written = Thm.trim_context th, rule = Thm.trim_context thm, prem = prem,
                    concl = concl, conds = conds, hyps = Thm.hyps_of thm, related = related};
                  val _ = note (fn () => "stored\n" ^ Thm.string_of_thm ctxt thm);
                in map_table (store spec) context end)
          end)
  end;

fun delete_rule th context =
  (case declared_as (#table (Data.get context)) th of
    [] => context
  | records =>
      let val ctxt = Context.proof_of context in
        tracer ctxt (fn () => "deleted\n" ^ Thm.string_of_thm ctxt th);
        map_table (remove_records records) context
      end);

fun dest_rules context =
  rev (Item_Net.content (#declared (rep_table (#table (Data.get context)))))
  |> map (Thm.transfer'' context o #written);



(** The search **)

(* keys of paths: conditional rules, steps, stamps read from the member, member *)

type key = int * int * int list * int;

(*the later stored first*)
fun stamps_ord ([], []) = EQUAL
  | stamps_ord ([], _ :: _) = LESS
  | stamps_ord (_ :: _, []) = GREATER
  | stamps_ord (a :: xs, b :: ys) =
      (case int_ord (b, a) of EQUAL => stamps_ord (xs, ys) | ord => ord);

fun cost_ord ((c1, s1, _, _): key, (c2, s2, _, _): key) =
  prod_ord int_ord int_ord ((c1, s1), (c2, s2));

fun key_ord (key1 as (_, _, q1, j1): key, key2 as (_, _, q2, j2): key) =
  (case cost_ord (key1, key2) of
    EQUAL => (case stamps_ord (q1, q2) of EQUAL => int_ord (j1, j2) | ord => ord)
  | ord => ord);

fun root_key j : key = (0, 0, [], j);

(*the key of the path to member j by the rules of the records, read from the member*)
fun key_of j (records: record list) : key =
  (length (filter #conditional records), length records, map #stamp records, j);

(*the key of a path from the keys of its halves, that of the walk from the members first*)
fun whole_key ((c1, s1, q1, j): key) ((c2, s2, q2, _): key) : key =
  (c1 + c2, s1 + s2, q1 @ q2, j);

fun extend_key forth ((c, s, q, j): key) (record: record) : key =
  let val c' = if #conditional record then c + 1 else c in
    if forth then (c', s + 1, #stamp record :: q, j) else (c', s + 1, q @ [#stamp record], j)
  end;


(* steps *)

(*a record as one call uses it: its variables raised above those of the questions*)
type raised = {record: record, shift: int, prem: term, concl: term, conds: term list};

type call =
 {ctxt: Proof.context, table: table, raise_by: int,
  raised: raised Inttab.table Unsynchronized.ref,
  note: (unit -> string) -> unit};

fun raise_record ({raise_by, raised, ...}: call) (record: record) : raised =
  (*a record whose two ends have entries has no variable at all, since the variables of its
    conditions are those of its ends: nothing to raise*)
  if raise_by = 0 orelse (#prem_entry record >= 0 andalso #concl_entry record >= 0) then
    {record = record, shift = 0, prem = #prem record, concl = #concl record,
     conds = #conds record}
  else
    (case Inttab.lookup (! raised) (#stamp record) of
      SOME rule => rule
    | NONE =>
        let
          val incr = Logic.incr_indexes ([], raise_by);
          val rule: raised =
           {record = record, shift = raise_by, prem = incr (#prem record),
            concl = incr (#concl record), conds = map incr (#conds record)};
        in raised := Inttab.update (#stamp record, rule) (! raised); rule end);

(*the far end of a step: settled (with its entry or ~1), or with variables of the record*)
datatype far = Settled of term * int | Unsettled of term;

type step = raised * env * far;

(*the steps from a settled relation: back along the rules that conclude it, or forth along
  the rules that it is the premise of; a record that is not accepted is not matched*)
fun app_steps (call as {ctxt, table, raise_by, ...}: call) forth (X, entry: entry option)
    accept (act: step -> unit) =
  let
    val thy = Proof_Context.theory_of ctxt;
    val {var_prems, var_concls, ...} = rep_table table;
    fun result (rule: raised) env =
      let
        val (Y, id) =
          if forth then (#concl rule, #concl_entry (#record rule))
          else (#prem rule, #prem_entry (#record rule));
      in
        if id >= 0 then Settled (Y, id)
        else
          let val Y' = instance env Y
          in if Term.maxidx_of_term Y' >= raise_by then Unsettled Y' else Settled (Y', ~1) end
      end;
    fun at_entry record =
      if accept record then
        let val rule = raise_record call record
        in act (rule, empty_env, result rule empty_env) end
      else ();
    fun by_match record =
      if accept record then
        let val rule = raise_record call record in
          (case match_from thy (if forth then #prem rule else #concl rule) X empty_env of
            SOME env => act (rule, env, result rule env)
          | NONE => ())
        end
      else ();
    val net = if forth then var_prems else var_concls;
  in
    (case entry of
      SOME {leaving, entering, ...} => List.app at_entry (if forth then leaving else entering)
    | NONE => ());
    if Item_Net.is_empty net then ()
    else List.app by_match (Item_Net.retrieve_matching net (body_of X))
  end;

fun entry_of table X =
  let val {ids, entries, ...} = rep_table table in
    (case Termtab.lookup ids X of
      SOME i => Inttab.lookup entries i
    | NONE => NONE)
  end;

fun steps_back call S =
  let val steps = Unsynchronized.ref ([]: step list) in
    app_steps call false (S, entry_of (#table call) S) (K true)
      (fn step => steps := step :: ! steps);
    rev (! steps)
  end;


(* one search *)

(*a way to a settled relation: the step that reached it and the relation it was made from*)
type way = {rule: raised, env: env, source: int};
type unsettled = {rule: raised, env: env, source: int, key: key, relation: term};

datatype item = Walk of int | Compare of int | Compare_Unsettled of unsettled;

structure Agenda = Heap
(
  type elem = (key * int) * item;
  fun ord (((key1, n1), _): elem, ((key2, n2), _): elem) =
    (case key_ord (key1, key2) of EQUAL => int_ord (n1, n2) | ord => ord);
);

(*the kind in which a walk takes a settled relation*)
datatype kind = Walked_On | Compared_Only;

fun other_kind Walked_On = Compared_Only
  | other_kind Compared_Only = Walked_On;

(*what one walk knows of one settled relation in one kind*)
type kind_state =
 {key: key option Unsynchronized.ref, ways: way list Unsynchronized.ref,
  taken: bool Unsynchronized.ref};
type kinds = {walked: kind_state, compared: kind_state};

fun new_kind_state () : kind_state =
  {key = Unsynchronized.ref NONE, ways = Unsynchronized.ref [], taken = Unsynchronized.ref false};
fun new_kinds () : kinds = {walked = new_kind_state (), compared = new_kind_state ()};
fun kind_state_of ({walked, ...}: kinds) Walked_On = walked
  | kind_state_of ({compared, ...}: kinds) Compared_Only = compared;

type node = {relation: term, size: size, entry: entry option, from_members: kinds, from_T: kinds};

type walk =
 {forth: bool,                                        (*the walk from T*)
  queue: Agenda.T Unsynchronized.ref,
  count: int Unsynchronized.ref,                      (*items taken*)
  least_compared: key option Unsynchronized.ref,      (*of its results compared only or unsettled*)
  settled: int list Unsynchronized.ref,               (*the settled relations taken*)
  settled_net: int Net.net option Unsynchronized.ref, (*by their bodies, made when needed*)
  unsettled_net: unsettled Net.net Unsynchronized.ref};  (*the unsettled results taken*)

type found_edge = {rule: raised, env: env};
type found = {key: key, edges: found_edge list};      (*edges from the member*)

fun found_of j (edges: found_edge list) : found =
  {key = key_of j (map (#record o #rule) edges), edges = edges};

fun found_ord (found1: found, found2: found) = key_ord (#key found1, #key found2);

datatype arrival =
  One_Edge of found                         (*found by the lookup at the members*)
| Same of {node: int, from_members: kind, from_T: kind}
    (*one settled relation, taken by both walks, in the kind named for each*)
| Unsettled_Back of unsettled * int * kind * env
    (*an unsettled result of the walk from the members, a settled relation of the walk from
      T in the kind named*)
| Unsettled_Forth of unsettled * int * kind * env;
    (*an unsettled result of the walk from T, a settled relation of the walk from the
      members in the kind named*)

(*First: the least path; Within (c, s): every path with at most c conditional rules and at
  most s steps*)
datatype mode = First | Within of int * int;

fun search (call as {ctxt, table, note, ...}: call) member_steps mode members T : found list =
  let
    val thy = Proof_Context.theory_of ctxt;
    val {ids, entries, next_entry, ...} = rep_table table;
    val show = Syntax.string_of_term ctxt;

    (* the relations met: those with an entry by its number, the others numbered after them *)

    val nodes = Unsynchronized.ref (Inttab.empty: node Inttab.table);
    val others = Unsynchronized.ref (Termtab.empty: int Termtab.table);
    val next = Unsynchronized.ref next_entry;
    fun node i = the (Inttab.lookup (! nodes) i);
    fun new_node i R size entry =
      nodes := Inttab.update (i,
        {relation = R, size = size, entry = entry, from_members = new_kinds (),
         from_T = new_kinds ()}) (! nodes);
    fun node_of_entry i =
      (if Inttab.defined (! nodes) i then ()
       else
        let val entry as {relation, size, ...} = the (Inttab.lookup entries i)
        in new_node i relation size (SOME entry) end;
       i);
    fun node_of_term R =
      (case Termtab.lookup ids R of
        SOME i => node_of_entry i
      | NONE =>
          (case Termtab.lookup (! others) R of
            SOME i => i
          | NONE =>
              let val i = ! next in
                next := i + 1;
                others := Termtab.update (R, i) (! others);
                new_node i R (size_of R) NONE;
                i
              end));
    fun node_of (R, id) = if id >= 0 then node_of_entry id else node_of_term R;

    (* the two walks *)

    fun new_walk forth : walk =
     {forth = forth, queue = Unsynchronized.ref Agenda.empty, count = Unsynchronized.ref 0,
      least_compared = Unsynchronized.ref NONE, settled = Unsynchronized.ref [],
      settled_net = Unsynchronized.ref NONE, unsettled_net = Unsynchronized.ref Net.empty};
    val walk_S = new_walk false;
    val walk_T = new_walk true;
    fun other (A: walk) = if #forth A then walk_S else walk_T;
    fun kinds_in (A: walk) i = if #forth A then #from_T (node i) else #from_members (node i);
    fun name (A: walk) = if #forth A then "from T" else "from the members";

    val serial = Unsynchronized.ref 0;
    fun push (A: walk) key item =
      (serial := ! serial + 1; #queue A := Agenda.insert ((key, ! serial), item) (! (#queue A)));
    fun top (A: walk) =
      if Agenda.is_empty (! (#queue A)) then NONE else SOME (#1 (#1 (Agenda.min (! (#queue A)))));

    (* arrivals *)

    val best = Unsynchronized.ref (NONE: key option);
    val arrivals = Unsynchronized.ref ([]: arrival list);
    fun useless (key as (c, s, _, _): key) =
      (case mode of
        First => (case ! best of NONE => false | SOME key' => key_ord (key, key') <> LESS)
      | Within (c0, s0) => c > c0 orelse s > s0);
    (*only for keys that are not useless*)
    fun arrive key arrival =
      (note (fn () => "arrival " ^ @{make_string} key);
       case mode of
        First => (best := SOME key; arrivals := [arrival])
      | Within _ => arrivals := arrival :: ! arrivals);

    fun path_key (A: walk) key key' = if #forth A then whole_key key' key else whole_key key key';
    fun unsettled_pattern (A: walk) ({rule, ...}: unsettled) =
      if #forth A then #concl rule else #prem rule;
    fun taken_keys (A: walk) i =
      let val {walked, compared} = kinds_in A i in
        map_filter (fn (kind, {key, taken, ...}: kind_state) =>
          if ! taken then Option.map (pair kind) (! key) else NONE)
          [(Walked_On, walked), (Compared_Only, compared)]
      end;
    fun settled_net_of (A: walk) =
      (case ! (#settled_net A) of
        SOME net => net
      | NONE =>
          let
            val net =
              fold (fn i => Net.insert_term (K false) (body_of (#relation (node i)), i))
                (! (#settled A)) Net.empty;
          in #settled_net A := SOME net; net end);

    (*a settled relation is taken by walk A, in one of its two kinds: it is compared with
      what the other walk has taken*)
    fun take_settled (A: walk) i key kind =
      let
        val B = other A;
        val X = #relation (node i);
        val first_time = not (! (#taken (kind_state_of (kinds_in A i) (other_kind kind))));
        val _ = #count A := ! (#count A) + 1;
        val _ =
          note (fn () =>
            name A ^ ": " ^ (case kind of Walked_On => "walks on " | Compared_Only => "compares ") ^
            show X ^ " " ^ @{make_string} key);
        val _ =
          if first_time then
           (#settled A := i :: ! (#settled A);
            (case ! (#settled_net A) of
              SOME net => #settled_net A := SOME (Net.insert_term (K false) (body_of X, i) net)
            | NONE => ()))
          else ();
        val _ =
          taken_keys B i |> List.app (fn (kind', key') =>
            let val key'' = path_key A key key' in
              if useless key'' then ()
              else
                arrive key''
                  (Same
                    (if #forth A then {node = i, from_members = kind', from_T = kind}
                     else {node = i, from_members = kind, from_T = kind'}))
            end);
        val _ =
          Net.match_term (! (#unsettled_net B)) (body_of X) |> List.app (fn result: unsettled =>
            let val key'' = path_key A key (#key result) in
              if useless key'' then ()
              else
                (case match_from thy (unsettled_pattern B result) X (#env result) of
                  SOME env =>
                    arrive key''
                      (if #forth A then Unsettled_Back (result, i, kind, env)
                       else Unsettled_Forth (result, i, kind, env))
                | NONE => ())
            end);
      in () end;

    (*an unsettled result is taken by walk A: it is compared with the settled relations
      that the other walk has taken*)
    fun take_unsettled (A: walk) (result: unsettled) =
      let
        val B = other A;
        val _ = #count A := ! (#count A) + 1;
        val _ =
          note (fn () => name A ^ ": compares the unsettled " ^ show (#relation result) ^ " " ^
            @{make_string} (#key result));
        val _ =
          #unsettled_net A :=
            Net.insert_term (K false) (body_of (#relation result), result) (! (#unsettled_net A));
      in
        Net.unify_term (settled_net_of B) (body_of (#relation result)) |> List.app (fn i =>
          (case filter_out (fn (_, key') => useless (path_key A (#key result) key'))
              (taken_keys B i) of
            [] => ()
          | kinds =>
              (case
                  match_from thy (unsettled_pattern A result) (#relation (node i))
                    (#env result) of
                SOME env =>
                  kinds |> List.app (fn (kind', key') =>
                    let val key'' = path_key A (#key result) key' in
                      if useless key'' then ()
                      else
                        arrive key''
                          (if #forth A then Unsettled_Forth (result, i, kind', env)
                           else Unsettled_Back (result, i, kind', env))
                    end)
              | NONE => ())))
      end;

    fun note_compared (A: walk) key =
      (case ! (#least_compared A) of
        NONE => #least_compared A := SOME key
      | SOME key' => if key_ord (key, key') = LESS then #least_compared A := SOME key else ());

    (*walk A reaches a settled relation by a step*)
    fun reach (A: walk) kind i key (way: way) =
      if useless key then ()
      else
        let
          val {key = key_ref, ways, ...} = kind_state_of (kinds_in A i) kind;
          val item = (case kind of Walked_On => Walk i | Compared_Only => Compare i);
          fun put () = (key_ref := SOME key; ways := [way]; push A key item);
        in
          (case kind of Walked_On => () | Compared_Only => note_compared A key);
          (case ! key_ref of
            NONE => put ()
          | SOME key' =>
              (case mode of
                First => if key_ord (key, key') = LESS then put () else ()
              | Within _ =>
                  (case cost_ord (key, key') of
                    LESS => put ()
                  | EQUAL =>
                     (ways := ! ways @ [way];
                      if key_ord (key, key') = LESS then (key_ref := SOME key; push A key item)
                      else ())
                  | GREATER => ())))
        end;

    fun arrive_at (A: walk) i size key ((rule, env, far): step) =
      (case far of
        Settled Y =>
          let val y = node_of Y in
            reach A (if larger (#size (node y), size) then Compared_Only else Walked_On) y key
              {rule = rule, env = env, source = i}
          end
      | Unsettled Y =>
         (note_compared A key;
          push A key
            (Compare_Unsettled
              {rule = rule, env = env, source = i, key = key, relation = Y})));

    fun expand (A: walk) i key =
      let val {relation, size, entry, ...} = node i in
        app_steps call (#forth A) (relation, entry)
          (fn record => not (useless (extend_key (#forth A) key record)))
          (fn step as (rule, _, _) =>
            arrive_at A i size (extend_key (#forth A) key (#record rule)) step)
      end;

    (*the steps back from a member were made by the lookup at the members*)
    fun expand_member j i (steps: step list) =
      steps |> List.app (fn step as (rule, _, _) =>
        let val key = extend_key false (root_key j) (#record rule)
        in if useless key then () else arrive_at walk_S i (#size (node i)) key step end);

    fun root (A: walk) i key =
      let val {key = key_ref, taken, ...} = #walked (kinds_in A i) in
        if ! taken then ()
        else (key_ref := SOME key; taken := true; take_settled A i key Walked_On)
      end;

    (* the lookup at the members: every path of one edge *)

    fun one_edge j ((rule, env, far): step) =
      (case far of
        Settled (Y, _) => if Y aconv T then SOME (found_of j [{rule = rule, env = env}]) else NONE
      | Unsettled _ =>
          (case match_from thy (#prem rule) T env of
            SOME env' => SOME (found_of j [{rule = rule, env = env'}])
          | NONE => NONE));
    fun one_edges () =
      let
        val paths =
          flat (map_index (fn (j, steps) => map_filter (one_edge j) steps) member_steps)
          |> sort found_ord;
        val _ =
          note (fn () =>
            "the lookup at the members: " ^
            (case paths of
              [] => "no path of one rule"
            | _ => "paths of one rule " ^ commas (map (@{make_string} o #key) paths)));
      in paths end;

    (* stopping *)

    fun beyond NONE = true
      | beyond (SOME key) =
          (case ! best of NONE => false | SOME key' => key_ord (key, key') <> LESS);
    (*nothing better than the best arrival is left in the walk, and none of its steps better
      than that gave a result compared only or unsettled*)
    fun exhausted (A: walk) =
      (case ! best of
        NONE => is_none (top A) andalso is_none (! (#least_compared A))
      | SOME _ => beyond (top A) andalso beyond (! (#least_compared A)));
    fun finished () =
      (is_none (top walk_S) andalso is_none (top walk_T)) orelse
      (case mode of
        First =>
          exhausted walk_S orelse exhausted walk_T orelse
          (is_some (! best) andalso beyond (top walk_S) andalso beyond (top walk_T))
      | Within _ => false);

    (*the walk that has taken fewer items goes on, the walk from the members first*)
    fun pick () =
      (case (top walk_S, top walk_T) of
        (NONE, NONE) => NONE
      | (SOME _, NONE) => SOME walk_S
      | (NONE, SOME _) => SOME walk_T
      | (SOME _, SOME _) =>
          SOME (if ! (#count walk_S) <= ! (#count walk_T) then walk_S else walk_T));
    fun take_next (A: walk) =
      let
        val (((key, _), item), queue) = Agenda.min_elem (! (#queue A));
        val _ = #queue A := queue;
      in
        if useless key then ()
        else
          (case item of
            Walk i =>
              let val {taken, ...} = #walked (kinds_in A i) in
                if ! taken then ()
                else (taken := true; take_settled A i key Walked_On; expand A i key)
              end
          | Compare i =>
              let val {taken, ...} = #compared (kinds_in A i) in
                if ! taken then () else (taken := true; take_settled A i key Compared_Only)
              end
          | Compare_Unsettled result => take_unsettled A result)
      end;
    fun loop () =
      if finished () then note (fn () => "stop")
      else (case pick () of NONE => () | SOME A => (take_next A; loop ()));

    fun walk_both () =
      let
        val member_nodes = map node_of_term members;
        val _ = map_index (fn (j, i) => root walk_S i (root_key j)) member_nodes;
        val t = node_of_term T;
        val _ = root walk_T t (root_key 0);
        val _ =
          map_index (fn (j, (i, steps)) => expand_member j i steps)
            (member_nodes ~~ member_steps);
        val _ = expand walk_T t (root_key 0);
      in loop () end;

    (* the paths of the arrivals *)

    (*A kind without a way belongs to a root: a root is taken walked on with the key
      (0, 0, [], j), below that of every step, so reach never gives that kind a way; the
      member of a root is read from that key.  The source of a way was walked on.*)
    fun ways_of kinds kind i = ! (#ways (kind_state_of (kinds i) kind));
    fun back_half kind i : (found_edge list * int) list =
      (case ways_of (#from_members o node) kind i of
        [] => [([], #4 (the (! (#key (#walked (#from_members (node i)))))))]
      | ways =>
          ways |> maps (fn {rule, env, source} =>
            back_half Walked_On source
            |> map (fn (edges, j) => (edges @ [{rule = rule, env = env}], j))));
    fun forth_half kind i : found_edge list list =
      (case ways_of (#from_T o node) kind i of
        [] => [[]]
      | ways =>
          ways |> maps (fn {rule, env, source} =>
            map (fn edges => {rule = rule, env = env} :: edges) (forth_half Walked_On source)));
    fun join_halves backs own forths =
      map_product (fn (edges, j) => fn edges' => found_of j (edges @ own @ edges')) backs forths;
    fun paths_of (One_Edge found) = [found]
      | paths_of (Same {node, from_members, from_T}) =
          join_halves (back_half from_members node) [] (forth_half from_T node)
      | paths_of (Unsettled_Back (result, i, kind, env)) =
          join_halves (back_half Walked_On (#source result)) [{rule = #rule result, env = env}]
            (forth_half kind i)
      | paths_of (Unsettled_Forth (result, i, kind, env)) =
          join_halves (back_half kind i) [{rule = #rule result, env = env}]
            (forth_half Walked_On (#source result));
    fun paths () =
      maps paths_of (! arrivals)
      |> sort found_ord
      |> distinct (fn (found1, found2) => found_ord (found1, found2) = EQUAL);
  in
    (case mode of
      First =>
        let val direct = one_edges () in
          (case find_first (fn {key = (c, _, _, _), ...} => c = 0) direct of
            SOME found => [found]
          | NONE =>
             ((case direct of found :: _ => arrive (#key found) (One_Edge found) | [] => ());
              walk_both ();
              take 1 (paths ())))
        end
    | Within (c0, 1) => filter (fn {key = (c, _, _, _), ...} => c = c0) (one_edges ())
    | Within (c0, s0) =>
       (walk_both ();
        filter (fn {key = (c, s, _, _), ...} => c = c0 andalso s = s0) (paths ())))
  end;


(* a call: the questions that the cache does not answer, searched together *)

fun new_call ctxt table raise_by note : call =
  {ctxt = ctxt, table = table, raise_by = raise_by, raised = Unsynchronized.ref Inttab.empty,
   note = note};

(*from a path found to the path kept: every edge's final match becomes an instantiation on
  the record's own variables*)
fun keep_path ({key = (_, _, _, member), edges}: found) : path =
  let
    fun keep ({rule = {record, shift, ...}, env = (tyenv, tenv)}: found_edge) : edge =
      let
        fun typ T = Envir.subst_type tyenv (Logic.incr_tvar shift T);
        val instT =
          Term.add_tvars (Thm.prop_of (#rule record)) [] |> map_filter (fn v as ((a, i), _) =>
            Option.map (fn (_, T) => (v, T)) (Vartab.lookup tyenv (a, i + shift)));
        val inst =
          Term.add_vars (#prem record) (Term.add_vars (#concl record) [])
          |> map_filter (fn ((x, i), T) =>
            Option.map (fn (_, t) => (((x, i), typ T), t)) (Vartab.lookup tenv (x, i + shift)));
        val ((x, xT), (y, yT)) = #related record;
      in {record = record, instT = instT, inst = inst, related = ((x, typ xT), (y, typ yT))} end;
    val conditions =
      maps (fn {rule, env}: found_edge => map (instance env) (#conds rule)) edges;
    val hyps =
      fold (fn {rule, ...}: found_edge => union (op aconv) (#hyps (#record rule))) edges [];
  in
   {member = member, edges = map keep edges, conditions = conditions, hyps = hyps,
    general = Unsynchronized.ref NONE}
  end;



(** Theorems **)

fun pair_at idx aT = ((("x", idx), aT), (("y", idx), aT));

(*the general theorem of a string of edges that ends at the relation far:
  C_1 ==> ... ==> C_k ==> far ?x ?y ==> S ?x ?y  about the pair at idx*)
fun general_theorem ctxt idx far (edges: edge list) =
  let
    val (x, y) = pair_at idx (related_type far);
    val cx = Thm.cterm_of ctxt (Var x) and cy = Thm.cterm_of ctxt (Var y);
    fun edge_thm ({record, instT, inst, related = (x', y')}: edge) =
      Thm.transfer' ctxt (#rule record)
      |> instantiate
          (TVars.make (map (apsnd (Thm.ctyp_of ctxt)) instT),
           Vars.make ((x', cx) :: (y', cy) :: map (apsnd (Thm.cterm_of ctxt)) inst));
    (*the premises of the edge in the place of the last premise: nothing is unified, so the
      result is in normal form as the edges are*)
    fun compose edge th =
      Thm.bicompose NONE {flatten = false, match = false, incremented = true}
        (false, edge, Thm.nprems_of edge) (Thm.nprems_of th) th
      |> Seq.hd;
  in
    (case map edge_thm edges of
      [] => Thm.trivial (Thm.cterm_of ctxt (Envir.beta_eta_contract (far $ Var x $ Var y)))
    | th :: ths => fold compose ths th)
  end;

(*the last step: the two terms in the place of the pair*)
fun at_terms idx far general (ct, cu) =
  let val (x, y) = pair_at idx (related_type far)
  in Thm.instantiate (TVars.empty, Vars.make [(x, ct), (y, cu)]) general end;

(*the kept general theorem where its theory is contained in that of the context*)
fun kept_theorem ctxt idx far ({edges, general, ...}: path) =
  let
    val thy = Proof_Context.theory_of ctxt;
    fun make () =
      let val th = general_theorem ctxt idx far edges
      in general := SOME (Thm.trim_context th); th end;
  in
    (case ! general of
      SOME th =>
        if Context.subthy_id (Thm.theory_id th, Context.theory_id thy) then Thm.transfer thy th
        else make ()
    | NONE => make ())
  end;



(** Questions **)

type entailment =
 {member: int, conditions: term list, hyps: term list, thm: cterm * cterm -> thm};

datatype answer =
  No_Rule
| Entails of {first: entailment, ties: unit -> entailment list};

fun maxidx_of_question members T = fold Term.maxidx_term (T :: members) ~1;

(*what the engine knows of a question: the identity with a member, or the answer of the search*)
datatype decided = Identity of int | Decided of cached;

fun decide ctxt members Ts : decided list =
  let
    val thy = Proof_Context.theory_of ctxt;
    val table = #table (Data.get (Context.Proof ctxt));
    val {declared, cache, ...} = rep_table table;
    val algebra = Sign.classes_of thy;
    val note = tracer ctxt;
    val show = Syntax.string_of_term ctxt;
    fun show_question T = show T ^ "  <=  " ^ commas (map show members);
    fun count n what = string_of_int n ^ " " ^ what ^ (if n = 1 then "" else "s");
    fun note_answer T how cached =
      note (fn () =>
        show_question T ^ ": " ^
        (case cached of
          No_Path => "no rule"
        | Paths {first, ...} =>
            "member " ^ string_of_int (#member first) ^ " by " ^
            count (length (#edges first)) "rule" ^ ", " ^
            count (length (#conditions first)) "condition") ^ how);

    fun known T =
      (case find_index (fn S => S aconv T) members of
        ~1 =>
          if Item_Net.is_empty declared then SOME (Decided No_Path)
          else
            (case Answers.lookup cache ((members, T), algebra) of
              SOME cached =>
               (note_answer T "; answered from the cache" cached; SOME (Decided cached))
            | NONE => NONE)
      | j => SOME (Identity j));

    val distinct_Ts = distinct (op aconv) Ts;
    val known_Ts = map (fn T => (T, known T)) distinct_Ts;
    val missed = map_filter (fn (T, NONE) => SOME T | _ => NONE) known_Ts;
    val searched =
      if null missed then []
      else
        let
          val maxidxs = map (maxidx_of_question members) missed;
          val raise_by = fold Integer.max maxidxs ~1 + 1;
          val call = new_call ctxt table raise_by note;
          val member_steps = map (steps_back call) members;
          val answers =
            map2 (fn T => fn maxidx =>
              (note (fn () => "search " ^ show_question T);
               (T,
                (case search call member_steps First members T of
                  [] => No_Path
                | found :: _ =>
                    Paths {maxidx = maxidx, first = keep_path found,
                      ties = Unsynchronized.ref NONE})))) missed maxidxs;
          val _ =
            Answers.insert cache
              (map (fn (T, cached) => (((members, T), algebra), cached)) answers);
          val _ = List.app (fn (T, cached) => note_answer T "; kept in the cache" cached) answers;
        in answers end;
    fun decided T =
      (case AList.lookup (op aconv) known_Ts T of
        SOME (SOME known) => known
      | _ => Decided (the (AList.lookup (op aconv) searched T)));
  in map decided Ts end;

(*the paths of the same cost as the first, searched when first asked for*)
fun ties_of ctxt members T maxidx (first: path) ties =
  (case ! ties of
    SOME paths => paths
  | NONE =>
      let
        val table = #table (Data.get (Context.Proof ctxt));
        val raise_by = maxidx + 1;
        val call = new_call ctxt table raise_by (tracer ctxt);
        val first_key as (c, s, _, _) = key_of (#member first) (map #record (#edges first));
        val paths =
          search call (map (steps_back call) members) (Within (c, s)) members T
          |> filter_out (fn {key, ...} => key_ord (key, first_key) = EQUAL)
          |> map keep_path;
      in ties := SOME paths; paths end);

fun entailment_of ctxt idx far (path: path) : entailment =
  {member = #member path, conditions = #conditions path, hyps = #hyps path,
   thm = fn terms => at_terms idx far (kept_theorem ctxt idx far path) terms};

fun hand_back ctxt members T (Identity j) =
      Entails
       {first =
         {member = j, conditions = [], hyps = [],
          thm = fn terms =>
            let val idx = maxidx_of_question members T + 1
            in at_terms idx T (general_theorem ctxt idx T []) terms end},
        ties = fn () => []}
  | hand_back _ _ _ (Decided No_Path) = No_Rule
  | hand_back ctxt members T (Decided (Paths {maxidx, first, ties})) =
      Entails
       {first = entailment_of ctxt (maxidx + 1) T first,
        ties = fn () =>
          map (entailment_of ctxt (maxidx + 1) T) (ties_of ctxt members T maxidx first ties)};

fun entailed ctxt members Ts =
  map2 (hand_back ctxt members) Ts (decide ctxt members Ts);


(* join: the standard list of members *)

fun join ctxt inputs =
  let
    val sorted = sort_distinct Term_Ord.term_ord inputs;
    val idx = fold Term.maxidx_term inputs ~1 + 1;

    (*from the greatest: an input that entails another member without conditions is dropped*)
    fun scan R (kept, absorbed) =
      (case remove (op aconv) R kept of
        [] => (kept, absorbed)
      | others =>
          (case decide ctxt others [R] of
            [Decided (Paths {first, ...})] =>
              if null (#conditions first) then
                (others, (R, (nth others (#member first), first)) :: absorbed)
              else (kept, absorbed)
          | _ => (kept, absorbed)));
    val (kept, absorbed) = fold_rev scan sorted (sorted, []);

    (*the edges from a kept member to an input, and the hypotheses of their rules*)
    fun chain R =
      (case AList.lookup (op aconv) absorbed R of
        NONE => (R, [], [])
      | SOME (R', path: path) =>
          let val (member, edges, hyps) = chain R'
          in (member, edges @ #edges path, union (op aconv) (#hyps path) hyps) end);
    fun entailment R : entailment =
      let val (member, edges, hyps) = chain R in
        {member = find_index (fn R' => R' aconv member) kept, conditions = [], hyps = hyps,
         thm = fn terms => at_terms idx R (general_theorem ctxt idx R edges) terms}
      end;
  in (kept, map entailment inputs) end;

end;
