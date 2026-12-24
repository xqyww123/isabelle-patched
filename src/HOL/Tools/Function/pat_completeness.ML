(*  Title:      HOL/Tools/Function/pat_completeness.ML
    Author:     Alexander Krauss, TU Muenchen

Method "pat_completeness" to prove completeness of datatype patterns.
*)

signature PAT_COMPLETENESS =
sig
  val pat_completeness_tac: Proof.context -> int -> tactic
  val prove_completeness: Proof.context -> term list -> term -> term list list ->
    term list list -> thm
end

structure Pat_Completeness : PAT_COMPLETENESS =
struct

open Function_Lib
open Function_Common


fun mk_argvar i T = Free ("_av" ^ (string_of_int i), T)
fun mk_patvar i T = Free ("_pv" ^ (string_of_int i), T)

fun inst_free var inst = Thm.forall_elim inst o Thm.forall_intr var

fun inst_case_thm ctxt x P thm =
  let val [P_name, x_name] = Term.add_var_names (Thm.prop_of thm) []
  in
    thm |> infer_instantiate ctxt [(x_name, Thm.cterm_of ctxt x), (P_name, Thm.cterm_of ctxt P)]
  end

fun invent_vars constr i =
  let
    val Ts = binder_types (fastype_of constr)
    val j = i + length Ts
    val is = i upto (j - 1)
    val avs = map2 mk_argvar is Ts
    val pvs = map2 mk_patvar is Ts
 in
   (avs, pvs, j)
 end

fun filter_pats _ _ _ [] = []
  | filter_pats _ _ _ (([], _) :: _) = raise Match
  | filter_pats ctxt cons pvars (((pat as Free _) :: pats, thm) :: pts) =
      let val inst = list_comb (cons, pvars) in
        (inst :: pats, inst_free (Thm.cterm_of ctxt pat) (Thm.cterm_of ctxt inst) thm) ::
          filter_pats ctxt cons pvars pts
      end
  | filter_pats ctxt cons pvars ((pat :: pats, thm) :: pts) =
      if fst (strip_comb pat) = cons
      then (pat :: pats, thm) :: filter_pats ctxt cons pvars pts
      else filter_pats ctxt cons pvars pts


fun transform_pat _ _ _ ([] , _) = raise Match
  | transform_pat ctxt avars c_assum (pat :: pats, thm) =
      let
        val (_, subps) = strip_comb pat
        val eqs = map (Thm.cterm_of ctxt o HOLogic.mk_Trueprop o HOLogic.mk_eq) (avars ~~ subps)
        val c_eq_pat =
          simplify (put_simpset HOL_basic_ss ctxt
            |> Simplifier.add_simps (map Thm.assume eqs)) c_assum
      in
        (subps @ pats,
         fold_rev Thm.implies_intr eqs (Thm.implies_elim thm c_eq_pat))
      end


exception COMPLETENESS

fun occurs_in t u = Term.exists_subterm (fn s => s aconv u) t

(*thms: the cases whose patterns match this leaf; each proves P or, with conditions,
  "\<And>ks. conds \<Longrightarrow> P".  Unless one proves P, assume that their conditions cover the leaf, and
  return this residual beside the theorem, as o_alg does for the leaves below it, in their order.
  path: the equations "v = C avars" leading to the leaf; the residual keeps them, except
  those on a variable of params that nothing else in it mentions.
  params: the variables to generalise, with the names to bind them by.*)
fun close_leaf ctxt P params path thms =
  let val concl = HOLogic.mk_Trueprop P in
    (case find_first (fn thm => Thm.prop_of thm aconv concl) thms of
      SOME thm => (thm, [])
    | NONE =>
        let
          (*The path must still hold when the thesis is generalised.*)
          val _ = exists (fn eq => Logic.occs (P, Thm.prop_of eq)) path andalso raise COMPLETENESS
          (*for every conclusion, so that it becomes the disjunction of the conditions*)
          val cover = Logic.list_implies (map Thm.prop_of thms, concl)
            |> (fn t => Logic.all_const HOLogic.boolT $
                 Abs ("thesis", HOLogic.boolT, abstract_over (P, t)))
          fun keep kept [] = kept
            | keep kept (eq :: eqs) =
                let
                  val v = fst (HOLogic.dest_eq (HOLogic.dest_Trueprop (Thm.prop_of eq)))
                  val rest = cover :: map Thm.prop_of (kept @ eqs)
                in
                  if member (op aconv) (map snd params) v andalso
                    not (exists (fn t => occurs_in t v) rest)
                  then keep kept eqs else keep (kept @ [eq]) eqs
                end
          val eqs = keep [] path
          val residual = Logic.list_implies (map Thm.prop_of eqs, cover)
          val xs = filter (occurs_in residual o snd) params
          val cresidual = Thm.cterm_of ctxt (fold_rev mk_forall_rename xs residual)
        in
         (Thm.assume cresidual
          |> fold (Thm.forall_elim o Thm.cterm_of ctxt o snd) xs
          |> fold (fn eq => fn th => Thm.implies_elim th eq) eqs
          |> Thm.forall_elim (Thm.cterm_of ctxt P)
          |> fold (fn thm => fn th => Thm.implies_elim th thm) thms, [cresidual])
        end)
  end

fun constr_case ctxt P params path idx (v :: vs) pats cons =
      let
        val (avars, pvars, newidx) = invent_vars cons idx
        val c_hyp =
          Thm.cterm_of ctxt
            (HOLogic.mk_Trueprop (HOLogic.mk_eq (v, list_comb (cons, avars))))
        val c_assum = Thm.assume c_hyp
        val newpats = map (transform_pat ctxt avars c_assum) (filter_pats ctxt cons pvars pats)
      in
        o_alg ctxt P (params @ map (pair "a") avars) (path @ [c_assum]) newidx (avars @ vs)
          newpats
        |>> Thm.implies_intr c_hyp
        |>> fold_rev (Thm.forall_intr o Thm.cterm_of ctxt) avars
      end
  | constr_case _ _ _ _ _ _ _ _ = raise Match
and o_alg ctxt P params path _ [] (pts as (([], _) :: _)) =
      close_leaf ctxt P params path (map snd pts)
  | o_alg _ _ _ _ _ (_ :: _) [] = raise COMPLETENESS
  | o_alg ctxt P params path idx (v :: vs) pts =
      if forall (is_Free o hd o fst) pts (* Var case *)
      then o_alg ctxt P params path idx vs
             (map (fn (pv :: pats, thm) =>
               (pats, refl RS
                (inst_free (Thm.cterm_of ctxt pv)
                  (Thm.cterm_of ctxt v) thm))) pts)
      else (* Cons case *)
        let
          val T as Type (tname, _) = fastype_of v
          val SOME {exhaust=case_thm, ...} = Ctr_Sugar.ctr_sugar_of ctxt tname
          val constrs = inst_constrs_of ctxt T
          (*a case dropped for a non-constructor pattern could have been needed
            to cover the residual of a leaf below*)
          fun non_constr (pat :: _, _) =
            not (is_Free pat) andalso not (member (op =) constrs (head_of pat))
          fun has_conds (pats, thm) =
            not (snd (Logic.strip_prems (length pats, [], Thm.prop_of thm))
              aconv HOLogic.mk_Trueprop P)
          val _ = if exists non_constr pts andalso exists has_conds pts
            then raise COMPLETENESS else ()
          val (c_cases, residualss) =
            split_list (map (constr_case ctxt P params path idx (v :: vs) pts) constrs)
        in
          (inst_case_thm ctxt v P case_thm |> fold (curry op COMP) c_cases, flat residualss)
        end
  | o_alg _ _ _ _ _ _ _ = raise Match

fun prove_completeness ctxt xs P qss patss =
  let
    fun mk_assum qs pats =
      HOLogic.mk_Trueprop P
      |> fold_rev (curry Logic.mk_implies o HOLogic.mk_Trueprop o HOLogic.mk_eq) (xs ~~ pats)
      |> fold_rev Logic.all qs
      |> Thm.cterm_of ctxt

    val hyps = map2 mk_assum qss patss
    fun inst_hyps hyp qs = fold (Thm.forall_elim o Thm.cterm_of ctxt) qs (Thm.assume hyp)
    val assums = map2 inst_hyps hyps qss
    in
      o_alg ctxt P [] [] 2 xs (patss ~~ assums)
      |> fst
      |> fold_rev Thm.implies_intr hyps
    end

fun pat_completeness_tac ctxt = SUBGOAL (fn (subgoal, i) =>
  let
    val cert = Thm.cterm_of ctxt
    val (vs, subgf) = dest_all_all subgoal
    (*Use the same normal form for matching and certification, keeping case binders.*)
    fun norm_case c = Logic.list_all (Term.strip_all_vars c, Envir.beta_eta_contract (Term.strip_all_body c))
    val (cases, _ $ thesis) = Logic.strip_horn subgf |> apfst (map norm_case) ||> Envir.beta_eta_contract
    (*a case is "\<And>qs. prems \<Longrightarrow> P"; its qs are named apart from the variables of the goal*)
    val used = Name.build_context (Term.declare_free_names subgf)
    fun dest_case c =
      let
        val qs = map Free (Name.variant_names used (Term.strip_all_vars c))
        val imp = subst_bounds (rev qs, Term.strip_all_body c)
      in
        if Logic.strip_imp_concl imp aconv HOLogic.mk_Trueprop thesis
        then (qs, Logic.strip_imp_prems imp) else raise COMPLETENESS
      end
    val dcases = map dest_case cases

    (*a premise "t = pat" is a pattern, if t does not depend on the variables of its case
      and every case has such a premise for t; any other premise is a condition*)
    fun lhs_of qs prem =
      (case try (fst o HOLogic.dest_eq o HOLogic.dest_Trueprop) prem of
        SOME t => if exists (occurs_in t) qs then NONE else SOME t
      | NONE => NONE)
    val lhsss = map (fn (qs, prems) => map_filter (lhs_of qs) prems) dcases
    fun is_pat qs prem =
      (case lhs_of qs prem of
        SOME t => forall (fn lhss => member (op aconv) lhss t) lhsss
      | NONE => false)

    fun case_thm (c, (qs, prems)) =
      let
        val (eqs, conds) = List.partition (is_pat qs) prems
        val (lhss, pats) = split_list (map (HOLogic.dest_eq o HOLogic.dest_Trueprop) eqs)
        val ks = filter (fn q => exists (fn c => occurs_in c q) conds andalso
          not (exists (fn p => occurs_in p q) pats)) qs
        val thm =
          Thm.assume (cert c)
          |> fold (Thm.forall_elim o cert) qs
          |> fold (fn p => fn th => Thm.implies_elim th (Thm.assume (cert p))) prems
          |> fold_rev (Thm.implies_intr o cert) conds
          |> fold_rev (Thm.forall_intr o cert) ks
          |> fold_rev (Thm.implies_intr o cert) eqs
      in (lhss, (pats, thm)) end

    (*all cases must give their patterns for the same terms, in the same order*)
    val (xss, pts) = split_list (map case_thm (cases ~~ dcases))
    val xs =
      (case xss of
        xs :: xss' => if forall (fn ys => eq_list (op aconv) (xs, ys)) xss' then xs
          else raise COMPLETENESS
      | [] => raise COMPLETENESS)
    (*nothing to analyse, and no case without conditions*)
    val _ = null xs andalso
      not (exists (fn (_, thm) => Thm.prop_of thm aconv HOLogic.mk_Trueprop thesis) pts)
      andalso raise COMPLETENESS

    val (thm, residuals) =
      o_alg ctxt thesis (map (`(fst o dest_Free)) vs) [] 2 xs pts ||> distinct (op aconvc)
    val complete_thm = thm
      |> fold_rev (Thm.implies_intr o cert) cases
      |> fold_rev (Thm.forall_intr o cert) vs
      |> fold_rev Thm.implies_intr residuals
  in
    (compose_tac ctxt (false, complete_thm, length residuals) THEN_ALL_NEW
      (TRY o Atomize_Elim.atomize_elim_tac ctxt)) i
  end
  handle COMPLETENESS => no_tac | Match => no_tac | Bind => no_tac | THM _ => no_tac)

end
