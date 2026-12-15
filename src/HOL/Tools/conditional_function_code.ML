(*  Title:      HOL/Tools/conditional_function_code.ML
    Author:     Qiyuan Xu

Code equations for constants defined by conditional equations.

The code generator takes only unconditional equations.  From the default code
equations of a constant f, some of them conditional, this module derives
unconditional ones, whose patterns are disjoint:

  f p = (if A1 then r1 else if A2 then r2 else ... Code.abort (STR ''f'') (%_. f) p)

Code.abort is applied to the constant f alone: normalization by evaluation
would unfold f p under the abstraction without end.
*)

signature CONDITIONAL_FUNCTION_CODE =
sig
  datatype result = Derived of thm list | Declined of string
  val derive: theory -> string -> thm list -> result
  val prep_default_eqns: theory -> (thm * bool) list -> (thm * bool) list
end;

structure Conditional_Function_Code: CONDITIONAL_FUNCTION_CODE =
struct

(** conditional equations **)

(* destructors *)

fun lhs_of prop =
  (case Logic.strip_imp_concl prop of
    \<^Const_>\<open>Trueprop for \<open>\<^Const_>\<open>HOL.eq _ for lhs _\<close>\<close>\<close> => SOME lhs
  | \<^Const_>\<open>Pure.eq _ for lhs _\<close> => SOME lhs
  | _ => NONE);

(*the constant under which the code generator registers the equation*)
fun code_const_of thy prop =
  (case Option.map head_of (lhs_of prop) of
    SOME (Const (c, T)) => SOME (Axclass.unoverload_const thy (c, T), T)
  | _ => NONE);


(* normal form: f p == r or A ==> f p == r *)

(*by rewriting only: resolution may eta-expand the left side*)
fun normalize ctxt =
  rewrite_rule ctxt @{thms atomize_eq atomize_conjL} #> Local_Defs.meta_rewrite_rule ctxt;

val clhs_of = Thm.dest_equals_lhs o Thm.cconcl_of;
val strip_lhs = strip_comb o Thm.term_of o clhs_of;

(*f p == f p or A ==> f p == f p*)
fun trivialize thm = Drule.implies_intr_list (Thm.cprems_of thm) (Thm.reflexive (clhs_of thm));


(* shape *)

fun is_pattern _ (Var _) = true
  | is_pattern ctxt t =
      let
        val (c, ts) = strip_comb t;
        val constrs = these (try (Function_Lib.inst_constrs_of ctxt) (fastype_of t));
      in member (op aconv) constrs c andalso forall (is_pattern ctxt) ts end;

fun is_linear ts =
  not (has_duplicates (op =) ((fold o fold_aterms) (fn Var (xi, _) => cons xi | _ => I) ts []));

fun check_shape ctxt thms =
  let
    val (fs, argss) = split_list (map strip_lhs thms);
    val prems = maps Thm.prems_of thms;
    fun is_hol_type T = Sign.of_sort (Proof_Context.theory_of ctxt) (T, \<^sort>\<open>type\<close>);
  in
    if not (is_hol_type (fastype_of (hd fs))) then SOME "Not a HOL type"
    else if exists null argss then SOME "No arguments"
    else if length (distinct (op =) (map length argss)) > 1 then SOME "Different numbers of arguments"
    else if not (forall (forall (is_pattern ctxt)) argss) then SOME "Non-constructor pattern"
    else if not (forall is_linear argss) then SOME "Non-linear pattern"
    else if not (forall (can HOLogic.dest_Trueprop) prems) then SOME "Condition is not a HOL formula"
    else NONE
  end;



(** disjoint patterns **)

(* Schematic variables of a piece are distinct and stand for arbitrary arguments. *)

exception DISJOINT;

(*the variables of the piece to split until it is an instance of the pattern*)
fun split_vars (Var _, _) = []
  | split_vars (_, Var v) = [v]
  | split_vars (p, t) =
      let
        val (c, ps) = strip_comb p;
        val (d, ts) = strip_comb t;
      in
        if dest_Const_name c = dest_Const_name d then maps split_vars (ps ~~ ts)
        else raise DISJOINT
      end;

fun split_piece ctxt ps ts =
  (case maps split_vars (ps ~~ ts) handle DISJOINT => [] of
    [] => [ts]
  | (v as (_, T)) :: _ =>
      let
        val i = fold Term.maxidx_term ts ~1 + 1;
        fun constr_term constr =
          list_comb (constr,
            map_index (fn (j, U) => Var (("x", i + j), U)) (binder_types (fastype_of constr)));
        fun split constr = map (subst_atomic [(Var v, constr_term constr)]) ts;
      in Function_Lib.inst_constrs_of ctxt T |> maps (split_piece ctxt ps o split) end);

fun disjoint_pieces ctxt patss Ts =
  fold (maps o split_piece ctxt) patss [map_index (fn (i, T) => Var (("x", i), T)) Ts];



(** derivation **)

(* unconditional equations *)

fun abort_eqn ctxt piece =
  let
    val (f, args) = Drule.strip_comb piece;
    val msg = Long_Name.base_name (dest_Const_name (Thm.term_of f));
    val eq =
      \<^instantiate>\<open>'a = \<open>Thm.ctyp_of_cterm f\<close> and f
        and s = \<open>Thm.cterm_of ctxt (HOLogic.mk_literal msg)\<close>
        in lemma (open) \<open>f \<equiv> Code.abort s (\<lambda>_. f)\<close> for f :: 'a by simp\<close>;
  in fold (fn arg => fn th => Drule.fun_cong_rule th arg) args eq end;

(*from A ==> x == y and x == z*)
fun if_eqn cond_eqn else_eqn =
  let
    val A = Thm.dest_arg (Thm.cprem_of cond_eqn 1);
    val (x, y) = Thm.dest_equals (Thm.cconcl_of cond_eqn);
    val rule =
      \<^instantiate>\<open>'a = \<open>Thm.ctyp_of_cterm x\<close> and A and x and y and z = \<open>Thm.rhs_of else_eqn\<close>
        in lemma (open) \<open>(A \<Longrightarrow> x \<equiv> y) \<Longrightarrow> x \<equiv> z \<Longrightarrow> x \<equiv> (if A then y else z)\<close>
          for x y z :: 'a by (atomize (full)) simp\<close>;
  in Thm.implies_elim (Thm.implies_elim rule cond_eqn) else_eqn end;

fun instance_of piece thm =
  let val thm' = Thm.incr_indexes (Thm.maxidx_of_cterm piece + 1) thm in
    SOME (Thm.instantiate (Thm.first_order_match (clhs_of thm', piece)) thm')
      handle Pattern.MATCH => NONE
  end;

fun derive_eqns ctxt thms =
  let
    val (fs, patss) = split_list (map strip_lhs thms);
    val f = hd fs;
    val Ts = take (length (hd patss)) (binder_types (fastype_of f));

    fun if_chain piece [] = abort_eqn ctxt piece
      | if_chain piece (thm :: thms) =
          if Thm.no_prems thm then thm else if_eqn thm (if_chain piece thms);
    fun eqn_of args =
      let val piece = Thm.cterm_of ctxt (list_comb (f, args)) in
        (case map_filter (instance_of piece) thms of
          [] => NONE
        | insts => SOME (Drule.zero_var_indexes (if_chain piece insts)))
      end;
  in map_filter eqn_of (disjoint_pieces ctxt patss Ts) end;


(* check and result *)

datatype result = Derived of thm list | Declined of string;

(*Strict declaration, because default equations are dropped without notice.  The check needs
  Code_Target: Code_Thingol does not report constants without code equations.*)
fun check_code thy c eqns =
  let
    val thy' = Code.declare_eqns_global (map (rpair true) eqns) thy;
    val _ =
      Code_Target.produce_code (Proof_Context.init_global thy') false [c]
        Code_Runtime.target Code_Target.generatedN NONE [];
  in NONE end handle ERROR msg => SOME msg;

(*Only the conditions need to be executable: the check replaces the right sides.*)
fun derive thy c raw_thms =
  let
    val ctxt = Proof_Context.init_global thy;
    val thms = map (normalize ctxt o Thm.transfer thy) raw_thms;
  in
    (case check_shape ctxt thms of
      SOME reason => Declined reason
    | NONE =>
        (case check_code thy c (derive_eqns ctxt (map trivialize thms)) of
          SOME reason => Declined reason
        | NONE => Derived (derive_eqns ctxt thms)))
  end;

fun prep_default_eqns thy =
  let
    fun key_of (thm, proper) = if proper then code_const_of thy (Thm.prop_of thm) else NONE;
    fun eq_key ((c, T), (c', T')) = c = c' andalso Sign.typ_equiv thy (T, T');
    fun prep (SOME (c, _), eqns) =
          if forall (Thm.no_prems o fst) eqns then eqns
          else
            (case derive thy c (map fst eqns) of
              Derived thms => map (rpair true) thms
            | Declined _ => eqns)
      | prep (NONE, eqns) = eqns;
  in map (`key_of) #> AList.group (eq_option eq_key) #> maps prep end;

end;
