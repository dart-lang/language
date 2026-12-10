module
public import DartLang.DartType

/-!
# Syntactic type predicates (`TOP`, `OBJECT`, `BOTTOM`, `NULL`, `MORETOP`, `MOREBOTTOM`)

This module defines the six syntactic helper predicates from the Dart null-safety specification
(`accepted/2.12/nnbd/feature-specification.md`, "Helper predicates"), omitting pre-Dart-3 legacy
(`*`) types, all as `Prop`s matching the specification directly without fuel:

- `IsObject` (**OBJECT**): types in the equivalence class of `Object` (`Object`,
  `FutureOr<Object>`, `FutureOr<FutureOr<Object>>`, and so on).
- `IsTop` (**TOP**): types in the equivalence class of top types (`dynamic`, `void`, `Object?`,
  `FutureOr<Object?>`, `Object??`, `FutureOr<dynamic>?`, and so on).
- `IsBottom` (**BOTTOM**): types in the equivalence class of `Never` (`Never`, `X` where
  `X extends Never`, `X & Never`, and so on).
- `IsNull` (**NULL**): types in the equivalence class of `Null` (`Null`, `Null?`, `Never?`,
  `X?` where `X extends Never`, and so on).
- `MoreTop` (**MORETOP**): the specification's top-to-bottom ordering predicate on top and `Object`
  types.
- `MoreBottom` (**MOREBOTTOM**): the specification's top-to-bottom ordering predicate on bottom and
  `Null` types.

The four unary predicates (`IsObject`, `IsTop`, `IsBottom`, `IsNull`) are defined as inductive
propositions mirroring the specification rules directly. The two binary priority-table predicates
(`MoreTop`, `MoreBottom`) are defined as recursive `Prop` functions matching the specification's
top-to-bottom tables line by line (`MoreBottom` terminates by well-founded recursion on
`(max (env.headDepth T) (env.headDepth S), sizeOf T)`).

Each predicate is paired with a computational `Bool` decision procedure (`checkIsObject`,
`checkIsTop`, `checkIsBottom`, `checkIsNull`, `checkMoreTop`, `checkMoreBottom`), an equivalence
theorem, and a `Decidable` instance, so `decide` reduces all six predicates directly in the Lean
kernel.
-/

namespace DartLang

namespace DartType

/-! ## Specification predicates -/

/--
Whether `T` is in the equivalence class of `Object` (**OBJECT** in the language specification):
`Object`, `FutureOr<Object>`, `FutureOr<FutureOr<Object>>`, and so on.
-/
public inductive IsObject : DartType → Prop where
  /-- `Object` is an `Object` type. -/
  | object : IsObject .Object
  /-- `FutureOr<T>` is an `Object` type when `T` is (`h : IsObject T`). -/
  | futureOr {T : DartType} (h : IsObject T) : IsObject (.futureOr T)

/--
Whether `T` is a top type (**TOP** in the language specification): `dynamic`, `void`,
`FutureOr<T>` where `T` is a top type, or `T?` where `T` is a top or `Object` type.
-/
public inductive IsTop : DartType → Prop where
  /-- `dynamic` is a top type. -/
  | dynamic : IsTop .dynamic
  /-- `void` is a top type. -/
  | void : IsTop .void
  /-- `FutureOr<T>` is a top type when `T` is (`h : IsTop T`). -/
  | futureOr {T : DartType} (h : IsTop T) : IsTop (.futureOr T)
  /-- `T?` is a top type when `T` is a top type (`h : IsTop T`). -/
  | nullableTop {T : DartType} (h : IsTop T) : IsTop (.nullable T)
  /-- `T?` is a top type when `T` is an `Object` type (`h : IsObject T`). -/
  | nullableObject {T : DartType} (h : IsObject T) : IsTop (.nullable T)

/--
Whether `T` is a bottom type in environment `env` (**BOTTOM** in the language specification):
`Never`, a promoted type `X & S` whose promoted bound `S` is bottom, or a free type variable `X`
whose declared bound in `env` is bottom.
-/
public inductive IsBottom (env : TypeEnv) : DartType → Prop where
  /-- `Never` is a bottom type. -/
  | never : IsBottom env .Never
  /-- `X & S` is a bottom type when its promoted bound `S` is (`h : IsBottom env S`). -/
  | promoted {varId : Nat} {S : DartType} (h : IsBottom env S) :
      IsBottom env (.promoted varId S)
  /--
  A free type variable `X` is a bottom type when its declared bound in `env` is
  (`h : IsBottom env (env.boundOf varId)`).
  -/
  | fvar {varId : Nat} (h : IsBottom env (env.boundOf varId)) : IsBottom env (.fvar varId)

/--
Whether `T` is in the equivalence class of `Null` in environment `env` (**NULL** in the language
specification): `Null`, or `S?` where `S` is a `Null` or bottom type.
-/
public inductive IsNull (env : TypeEnv) : DartType → Prop where
  /-- `Null` is a `Null` type. -/
  | null : IsNull env .Null
  /-- `S?` is a `Null` type when `S` is a `Null` type (`h : IsNull env S`). -/
  | nullableNull {S : DartType} (h : IsNull env S) : IsNull env (.nullable S)
  /-- `S?` is a `Null` type when `S` is a bottom type (`h : IsBottom env S`). -/
  | nullableBottom {S : DartType} (h : IsBottom env S) : IsNull env (.nullable S)

/--
The **MORETOP** predicate from the null-safety specification, applied top-to-bottom on `T` and `S`
(omitting pre-Dart-3 legacy `*` cases). Evaluates to `False` on pairs that match none of the
specification's clauses.
-/
@[expose]
public def MoreTop : DartType → DartType → Prop
  | .void, _ => True
  | _, .void => False
  | .dynamic, _ => True
  | _, .dynamic => False
  | .Object, _ => True
  | _, .Object => False
  | .nullable T, .nullable S => MoreTop T S
  | _, .nullable _ => True
  | .nullable _, _ => False
  | .futureOr T, .futureOr S => MoreTop T S
  | _, _ => False

/--
The **MOREBOTTOM** predicate from the null-safety specification in environment `env`, applied
top-to-bottom on `T` and `S` (omitting pre-Dart-3 legacy `*` cases). Evaluates to `False` on pairs
that match none of the specification's clauses.
-/
@[expose]
public def MoreBottom (env : TypeEnv) (T S : DartType) : Prop :=
  match T, S with
  | .Never, _ => True
  | _, .Never => False
  | .Null, _ => True
  | _, .Null => False
  | .nullable T', .nullable S' => MoreBottom env T' S'
  | _, .nullable _ => True
  | .nullable _, _ => False
  | .promoted _ T', .promoted _ S' => MoreBottom env T' S'
  | .promoted _ _, _ => True
  | _, .promoted _ _ => False
  | .fvar id₁, .fvar id₂ => MoreBottom env (env.boundOf id₁) (env.boundOf id₂)
  | _, _ => False
termination_by (max (env.headDepth T) (env.headDepth S), sizeOf T)
decreasing_by
  · simp only [TypeEnv.headDepth]
    exact Prod.Lex.right _ (by simp)
  · simp only [TypeEnv.headDepth]
    exact Prod.Lex.right _ (by simp; omega)
  · have h₁ := env.headDepth_boundOf_lt id₁
    have h₂ := env.headDepth_boundOf_lt id₂
    exact Prod.Lex.left _ _ (by omega)

/-! ## Decidable checkers and equivalence theorems -/

/-- Boolean decision procedure for `IsObject T`. -/
@[expose]
public def checkIsObject : DartType → Bool
  | .Object => true
  | .futureOr T => checkIsObject T
  | _ => false

/-- `IsObject T` holds iff `checkIsObject T = true` (`IsObject T ↔ checkIsObject T = true`). -/
public theorem isObject_iff_check (T : DartType) : IsObject T ↔ checkIsObject T = true := by
  match T with
  | .Object => exact ⟨fun _ => rfl, fun _ => .object⟩
  | .futureOr T' =>
    have ih := isObject_iff_check T'
    exact ⟨fun h => by cases h with | futureOr hT => exact ih.1 hT, fun h => .futureOr (ih.2 h)⟩
  | .dynamic | .void | .Never | .Null | .Function | .Record | .nullable _ | .fvar _ | .bvar _ _
  | .promoted _ _ | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    exact ⟨(fun h => nomatch h), fun h => by simp [checkIsObject] at h⟩

/-- Decidability of `IsObject T`, computed via `checkIsObject`. -/
public instance instDecidableIsObject (T : DartType) : Decidable (IsObject T) :=
  if h : checkIsObject T = true then
    isTrue ((isObject_iff_check T).2 h)
  else
    isFalse fun ho => h ((isObject_iff_check T).1 ho)

/-- Boolean decision procedure for `IsTop T`. -/
@[expose]
public def checkIsTop : DartType → Bool
  | .nullable T => checkIsTop T || checkIsObject T
  | .dynamic => true
  | .void => true
  | .futureOr T => checkIsTop T
  | _ => false

/-- `IsTop T` holds iff `checkIsTop T = true` (`IsTop T ↔ checkIsTop T = true`). -/
public theorem isTop_iff_check (T : DartType) : IsTop T ↔ checkIsTop T = true := by
  match T with
  | .dynamic => exact ⟨fun _ => rfl, fun _ => .dynamic⟩
  | .void => exact ⟨fun _ => rfl, fun _ => .void⟩
  | .futureOr T' =>
    have ih := isTop_iff_check T'
    exact ⟨fun h => by cases h with | futureOr hT => exact ih.1 hT, fun h => .futureOr (ih.2 h)⟩
  | .nullable T' =>
    have ih := isTop_iff_check T'
    constructor
    · intro h
      cases h with
      | nullableTop hT => simp [checkIsTop, ih.1 hT]
      | nullableObject hO => simp [checkIsTop, (isObject_iff_check T').1 hO]
    · intro h
      simp only [checkIsTop, Bool.or_eq_true] at h
      rcases h with ht | ho
      · exact .nullableTop (ih.2 ht)
      · exact .nullableObject ((isObject_iff_check T').2 ho)
  | .Never | .Null | .Object | .Function | .Record | .fvar _ | .bvar _ _ | .promoted _ _
  | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    exact ⟨(fun h => nomatch h), fun h => by simp [checkIsTop] at h⟩

/-- Decidability of `IsTop T`, computed via `checkIsTop`. -/
public instance instDecidableIsTop (T : DartType) : Decidable (IsTop T) :=
  if h : checkIsTop T = true then
    isTrue ((isTop_iff_check T).2 h)
  else
    isFalse fun ht => h ((isTop_iff_check T).1 ht)

/--
Boolean decision procedure for `IsBottom env T`, using `env.headDepth T` as an internal step bound
so `decide` reduces it directly in the Lean kernel.
-/
@[expose]
public def checkIsBottom (env : TypeEnv) (T : DartType) : Bool :=
  go (env.headDepth T) T
where
  /-- Strips outer `promoted` wrappers (`X & S ↦ S`). -/
  stripPromoted : DartType → DartType
    | .promoted _ S => stripPromoted S
    | T => T

  /-- Structurally recursive worker for `checkIsBottom`, bounded by `steps` variable lookups. -/
  go : Nat → DartType → Bool
    | steps, T =>
      match steps, stripPromoted T with
      | _, .Never => true
      | steps + 1, .fvar id => go steps (env.boundOf id)
      | _, _ => false

/--
If `stripPromoted T` is a bottom type in `env` (`h`), then `T` is a bottom type (`IsBottom env T`).
-/
private theorem isBottom_of_stripPromoted (env : TypeEnv) (T : DartType)
    (h : IsBottom env (checkIsBottom.stripPromoted T)) : IsBottom env T := by
  match T with
  | .promoted _ S => exact .promoted (isBottom_of_stripPromoted env S h)
  | .dynamic | .void | .Never | .Null | .Object | .Function | .Record | .nullable _ | .futureOr _
  | .fvar _ | .bvar _ _ | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    exact h

/--
If `IsBottom env T` holds (`h`) and `steps` is at least `env.headDepth T` (`hsteps`), then
`checkIsBottom.go env steps T = true`.
-/
private theorem checkIsBottom_go_of_isBottom (env : TypeEnv) {T : DartType} (h : IsBottom env T)
    (steps : Nat) (hsteps : env.headDepth T ≤ steps) :
    checkIsBottom.go env steps T = true := by
  induction h generalizing steps with
  | never =>
    cases steps <;> rfl
  | promoted _ ih =>
    have h' := ih steps hsteps
    unfold checkIsBottom.go at h' ⊢
    simpa [checkIsBottom.stripPromoted] using h'
  | @fvar varId _ ih =>
    have hlt := env.headDepth_boundOf_lt varId
    cases steps with
    | zero =>
      simp only [TypeEnv.headDepth] at hsteps
      omega
    | succ steps' =>
      exact ih steps' (by omega)

/--
If `checkIsBottom.go env steps T = true` (`h`), then `IsBottom env T`.
-/
private theorem isBottom_of_checkIsBottom_go (env : TypeEnv) (steps : Nat) (T : DartType)
    (h : checkIsBottom.go env steps T = true) : IsBottom env T := by
  induction steps generalizing T with
  | zero =>
    unfold checkIsBottom.go at h
    cases hsp : checkIsBottom.stripPromoted T <;> simp only [hsp] at h
    case Never => exact isBottom_of_stripPromoted env T (hsp ▸ .never)
    all_goals cases h
  | succ steps ih =>
    unfold checkIsBottom.go at h
    cases hsp : checkIsBottom.stripPromoted T <;> simp only [hsp] at h
    case Never => exact isBottom_of_stripPromoted env T (hsp ▸ .never)
    case fvar varId => exact isBottom_of_stripPromoted env T (hsp ▸ .fvar (ih _ h))
    all_goals cases h

/--
`IsBottom env T` holds iff `checkIsBottom env T = true`
(`IsBottom env T ↔ checkIsBottom env T = true`).
-/
public theorem isBottom_iff_check (env : TypeEnv) (T : DartType) :
    IsBottom env T ↔ checkIsBottom env T = true :=
  ⟨fun h => checkIsBottom_go_of_isBottom env h (env.headDepth T) (Nat.le_refl _),
   fun h => isBottom_of_checkIsBottom_go env (env.headDepth T) T h⟩

/-- Decidability of `IsBottom env T`, computed via `checkIsBottom`. -/
public instance instDecidableIsBottom (env : TypeEnv) (T : DartType) :
    Decidable (IsBottom env T) :=
  if h : checkIsBottom env T = true then
    isTrue ((isBottom_iff_check env T).2 h)
  else
    isFalse fun hb => h ((isBottom_iff_check env T).1 hb)

/-- Boolean decision procedure for `IsNull env T`. -/
@[expose]
public def checkIsNull (env : TypeEnv) : DartType → Bool
  | .Null => true
  | .nullable S => checkIsNull env S || checkIsBottom env S
  | _ => false

/--
`IsNull env T` holds iff `checkIsNull env T = true` (`IsNull env T ↔ checkIsNull env T = true`).
-/
public theorem isNull_iff_check (env : TypeEnv) (T : DartType) :
    IsNull env T ↔ checkIsNull env T = true := by
  match T with
  | .Null => exact ⟨fun _ => rfl, fun _ => .null⟩
  | .nullable S =>
    have ih := isNull_iff_check env S
    constructor
    · intro h
      cases h with
      | nullableNull hN => simp [checkIsNull, ih.1 hN]
      | nullableBottom hB => simp [checkIsNull, (isBottom_iff_check env S).1 hB]
    · intro h
      simp only [checkIsNull, Bool.or_eq_true] at h
      rcases h with hn | hb
      · exact .nullableNull (ih.2 hn)
      · exact .nullableBottom ((isBottom_iff_check env S).2 hb)
  | .dynamic | .void | .Never | .Object | .Function | .Record | .futureOr _ | .fvar _ | .bvar _ _
  | .promoted _ _ | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    exact ⟨(fun h => nomatch h), fun h => by simp [checkIsNull] at h⟩

/-- Decidability of `IsNull env T`, computed via `checkIsNull`. -/
public instance instDecidableIsNull (env : TypeEnv) (T : DartType) :
    Decidable (IsNull env T) :=
  if h : checkIsNull env T = true then
    isTrue ((isNull_iff_check env T).2 h)
  else
    isFalse fun hn => h ((isNull_iff_check env T).1 hn)

/-- Boolean decision procedure for `MoreTop T S`. -/
@[expose]
public def checkMoreTop : DartType → DartType → Bool
  | .void, _ => true
  | _, .void => false
  | .dynamic, _ => true
  | _, .dynamic => false
  | .Object, _ => true
  | _, .Object => false
  | .nullable T, .nullable S => checkMoreTop T S
  | _, .nullable _ => true
  | .nullable _, _ => false
  | .futureOr T, .futureOr S => checkMoreTop T S
  | _, _ => false

/--
`MoreTop T S` holds iff `checkMoreTop T S = true` (`MoreTop T S ↔ checkMoreTop T S = true`).
-/
public theorem moreTop_iff_check (T S : DartType) :
    MoreTop T S ↔ checkMoreTop T S = true := by
  fun_induction MoreTop T S <;> simp [checkMoreTop, *]

/-- Decidability of `MoreTop T S`, computed via `checkMoreTop`. -/
public instance instDecidableMoreTop (T S : DartType) : Decidable (MoreTop T S) :=
  if h : checkMoreTop T S = true then
    isTrue ((moreTop_iff_check T S).2 h)
  else
    isFalse fun hm => h ((moreTop_iff_check T S).1 hm)

/--
Boolean decision procedure for `MoreBottom env T S`, using
`max (env.headDepth T) (env.headDepth S)` as an internal step bound so `decide` reduces it directly
in the Lean kernel.
-/
@[expose]
public def checkMoreBottom (env : TypeEnv) (T S : DartType) : Bool :=
  go (max (env.headDepth T) (env.headDepth S)) T S
where
  /--
  One structural pass of `MOREBOTTOM` over `T` and `S`, delegating `(.fvar id₁, .fvar id₂)` to
  `onFvars`.
  -/
  step (onFvars : Nat → Nat → Bool) (T S : DartType) : Bool :=
    match T, S with
    | .Never, _ => true
    | _, .Never => false
    | .Null, _ => true
    | _, .Null => false
    | .nullable T', .nullable S' => step onFvars T' S'
    | _, .nullable _ => true
    | .nullable _, _ => false
    | .promoted _ T', .promoted _ S' => step onFvars T' S'
    | .promoted _ _, _ => true
    | _, .promoted _ _ => false
    | .fvar id₁, .fvar id₂ => onFvars id₁ id₂
    | _, _ => false
  termination_by structural T

  /-- Structurally recursive worker for `checkMoreBottom`, bounded by `steps` variable lookups. -/
  go : Nat → DartType → DartType → Bool
    | 0, T, S => step (fun _ _ => false) T S
    | steps + 1, T, S =>
      step (fun id₁ id₂ => go steps (env.boundOf id₁) (env.boundOf id₂)) T S

/--
For any step budget `steps` at least `max (env.headDepth T) (env.headDepth S)` (`hsteps`),
`MoreBottom env T S` holds iff `checkMoreBottom.go env steps T S = true`.
-/
private theorem moreBottom_iff_go (env : TypeEnv) (T S : DartType) (steps : Nat)
    (hsteps : max (env.headDepth T) (env.headDepth S) ≤ steps) :
    MoreBottom env T S ↔ checkMoreBottom.go env steps T S = true := by
  fun_induction MoreBottom env T S generalizing steps with
  | case1 S =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case2 T _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case3 S _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case4 T _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case5 T' S' ih =>
    simp only [TypeEnv.headDepth] at hsteps
    have h := ih steps hsteps
    cases steps <;> simpa [checkMoreBottom.go, checkMoreBottom.step] using h
  | case6 T S' _ _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case7 T' S _ _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case8 v₁ T' v₂ S' ih =>
    simp only [TypeEnv.headDepth] at hsteps
    have h := ih steps hsteps
    cases steps <;> simpa [checkMoreBottom.go, checkMoreBottom.step] using h
  | case9 v T' S _ _ _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case10 T v S' _ _ _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]
  | case11 id₁ id₂ ih =>
    have h₁ := env.headDepth_boundOf_lt id₁
    have h₂ := env.headDepth_boundOf_lt id₂
    cases steps with
    | zero =>
      simp only [TypeEnv.headDepth] at hsteps
      omega
    | succ steps' =>
      simp only [checkMoreBottom.go, checkMoreBottom.step]
      exact ih steps' (by omega)
  | case12 T S _ _ _ _ _ _ _ _ _ _ =>
    cases steps <;> simp [checkMoreBottom.go, checkMoreBottom.step]

/--
`MoreBottom env T S` holds iff `checkMoreBottom env T S = true`
(`MoreBottom env T S ↔ checkMoreBottom env T S = true`).
-/
public theorem moreBottom_iff_check (env : TypeEnv) (T S : DartType) :
    MoreBottom env T S ↔ checkMoreBottom env T S = true :=
  moreBottom_iff_go env T S (max (env.headDepth T) (env.headDepth S)) (Nat.le_refl _)

/-- Decidability of `MoreBottom env T S`, computed via `checkMoreBottom`. -/
public instance instDecidableMoreBottom (env : TypeEnv) (T S : DartType) :
    Decidable (MoreBottom env T S) :=
  if h : checkMoreBottom env T S = true then
    isTrue ((moreBottom_iff_check env T S).2 h)
  else
    isFalse fun hm => h ((moreBottom_iff_check env T S).1 hm)

/-! ## Unfolding lemmas for `MoreBottom` -/

/-- `MoreBottom env .Never S` always holds (`MoreBottom env .Never S`). -/
@[simp]
public theorem moreBottom_Never_left (env : TypeEnv) (S : DartType) :
    MoreBottom env .Never S := by
  simp [MoreBottom]

/-- `MoreBottom env (.nullable T) (.nullable S)` reduces to `MoreBottom env T S`. -/
@[simp]
public theorem moreBottom_nullable_nullable (env : TypeEnv) (T S : DartType) :
    MoreBottom env (.nullable T) (.nullable S) ↔ MoreBottom env T S := by
  rw [MoreBottom]

/-- `MoreBottom env (.promoted v₁ T) (.promoted v₂ S)` reduces to `MoreBottom env T S`. -/
@[simp]
public theorem moreBottom_promoted_promoted (env : TypeEnv) (v₁ v₂ : Nat) (T S : DartType) :
    MoreBottom env (.promoted v₁ T) (.promoted v₂ S) ↔ MoreBottom env T S := by
  rw [MoreBottom]

/-- `MoreBottom env (.fvar id₁) (.fvar id₂)` reduces to comparing their bounds in `env`. -/
@[simp]
public theorem moreBottom_fvar_fvar (env : TypeEnv) (id₁ id₂ : Nat) :
    MoreBottom env (.fvar id₁) (.fvar id₂) ↔
      MoreBottom env (env.boundOf id₁) (env.boundOf id₂) := by
  rw [MoreBottom]

/-! ## Pairwise disjointness of `IsTop`, `IsObject`, `IsBottom`, and `IsNull` -/

/-- No `Object` type is a top type: if `IsObject T` (`h`), then `¬ IsTop T`. -/
public theorem not_isTop_of_isObject {T : DartType} (h : IsObject T) : ¬ IsTop T := by
  induction h with
  | object => intro ht; cases ht
  | futureOr _ ih => intro ht; cases ht with | futureOr ht' => exact ih ht'

/-- No top type is a bottom type: if `IsTop T` (`h`), then `¬ IsBottom env T`. -/
public theorem not_isBottom_of_isTop (env : TypeEnv) {T : DartType} (h : IsTop T) :
    ¬ IsBottom env T := by
  cases h <;> intro hb <;> cases hb

/-- No `Object` type is a bottom type: if `IsObject T` (`h`), then `¬ IsBottom env T`. -/
public theorem not_isBottom_of_isObject (env : TypeEnv) {T : DartType} (h : IsObject T) :
    ¬ IsBottom env T := by
  cases h <;> intro hb <;> cases hb

/-- No `Null` type is a bottom type: if `IsNull env T` (`h`), then `¬ IsBottom env T`. -/
public theorem not_isBottom_of_isNull (env : TypeEnv) {T : DartType} (h : IsNull env T) :
    ¬ IsBottom env T := by
  cases h <;> intro hb <;> cases hb

/-- No `Object` type is a `Null` type: if `IsObject T` (`h`), then `¬ IsNull env T`. -/
public theorem not_isNull_of_isObject (env : TypeEnv) {T : DartType} (h : IsObject T) :
    ¬ IsNull env T := by
  cases h <;> intro hn <;> cases hn

/-- No top type is a `Null` type: if `IsTop T` (`h`), then `¬ IsNull env T`. -/
public theorem not_isNull_of_isTop (env : TypeEnv) {T : DartType} (h : IsTop T) :
    ¬ IsNull env T := by
  induction h with
  | dynamic | void | futureOr _ => intro hn; cases hn
  | nullableTop hT ih =>
    intro hn
    cases hn with
    | nullableNull hn' => exact ih hn'
    | nullableBottom hb' => exact not_isBottom_of_isTop env hT hb'
  | nullableObject hO =>
    intro hn
    cases hn with
    | nullableNull hn' => exact not_isNull_of_isObject env hO hn'
    | nullableBottom hb' => exact not_isBottom_of_isObject env hO hb'

end DartType
end DartLang
