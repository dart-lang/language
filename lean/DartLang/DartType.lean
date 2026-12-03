module

/-!
# Unindexed Dart 3 type syntax

This module defines an unindexed syntactic representation of Dart 3 types (`DartType`), together
with an ambient type-variable environment (`TypeEnv`), bound-variable instantiation (`openType`),
free-variable substitution (`subst`), and a pretty-printer. Legacy (`*`) types from pre-Dart-3
mixed-mode code are omitted.

## Design choices

- **Unnormalized `?`**: nullability is a standalone unary constructor (`DartType.nullable`) rather
  than a boolean flag baked into selected constructors. This allows unnormalized types such as
  `Null?`, `Never?`, `FutureOr<dynamic>?`, `T??`, and `(X extends Never)?` to be written directly,
  which is required when stating and reasoning about Dart's type-system specification predicates
  (`TOP`, `OBJECT`, `BOTTOM`, `NULL`, `MORETOP`, `MOREBOTTOM`, `NORM`, `UP`, and `DOWN`).
- **Unindexed syntax**: `DartType` does not take a class hierarchy parameter. Classes, mixins,
  enums, and extension types are all represented uniformly as `interface id args` identified by
  `Nat` indices, so generic hierarchies can themselves store super-interface types containing
  `DartType` without circularity.
- **Locally nameless type variables**: ambient/free type variables are `fvar varId`, whose declared
  upper bounds live in a `TypeEnv`. Type parameters bound by a generic function type are represented
  by `bvar scope index` (de Bruijn scope depth and parameter index within that binder group), so
  alpha-equivalent generic function types are syntactically equal. Promoted type variables `X & T`
  are `promoted varId bound`, where `varId` indexes the same `TypeEnv` as `fvar`.
- **Canonical parameter/field groups**: a function type cannot have both optional positional and
  named parameters, so the optional part is an `ExtraParams`. Following the Dart specification,
  named parameters and named record fields are assumed to be stored in a canonical sorted order by
  name, and an empty optional parameter group uses `ExtraParams.positional []`.
- **Acyclic bare variable bounds (`TypeEnv`)**: Dart permits F-bounded type parameters such as
  `X extends Comparable<X>`, while forbidding direct cycles through `extends` or `?` such as
  `X extends X` or `X extends Y?`, `Y extends X`. `TypeEnv` enforces this via `noBareVarCycles`,
  which gives every free variable a finite chain depth (`varDepth`) so syntactic predicates that
  follow type-variable bounds terminate without a fuel parameter.
-/

namespace DartLang

/--
A named parameter of a Dart function type, parameterized by the type representation `α` so that
`DartType` does not need a mutual inductive definition.
-/
public structure NamedParam (α : Type) where
  /-- The parameter's name. -/
  name : String
  /-- The parameter's type. -/
  type : α
  /-- Whether the parameter is marked `required`. -/
  isRequired : Bool
  deriving Repr, DecidableEq

/--
The optional parameter group of a Dart function type: either optional positional parameters
`[T₁, …, Tₙ]` (with `[]` meaning no optional or named parameters) or named parameters
`{p₁, …, pₘ}` (canonically non-empty and sorted by name).
-/
public inductive ExtraParams (α : Type) where
  /-- Optional positional parameters (`[]` represents no optional or named parameters). -/
  | positional (params : List α)
  /-- Named parameters (canonically non-empty and sorted by name). -/
  | named (params : List (NamedParam α))
  deriving Repr, DecidableEq

/-- A named field of a Dart record type. -/
public structure RecordField (α : Type) where
  /-- The field's name. -/
  name : String
  /-- The field's type. -/
  type : α
  deriving Repr, DecidableEq

/--
Unindexed syntax for Dart 3 types (omitting pre-Dart-3 legacy `*` types).

`nullable` is a standalone constructor so unnormalized types can be written directly. Free type
variables (`fvar`) get their bounds from a `TypeEnv`; bound type variables inside generic function
types use locally nameless indices (`bvar scope index`), where `scope = 0` refers to the innermost
enclosing generic `function` binder (with non-empty `typeParamBounds`) and `index` selects the
type parameter within its `typeParamBounds`.
-/
public inductive DartType where
  /-- The `dynamic` top type. -/
  | dynamic
  /-- The `void` top type. -/
  | void
  /-- The uninhabited bottom type `Never`. -/
  | Never
  /-- The `Null` type (the type of `null`). -/
  | Null
  /-- The non-nullable `Object` type. -/
  | Object
  /-- The built-in `Function` supertype of all function types. -/
  | Function
  /-- The built-in `Record` supertype of all record types. -/
  | Record
  /-- A nullable type `T?` (not automatically normalized). -/
  | nullable (inner : DartType)
  /-- The `FutureOr<T>` union type. -/
  | futureOr (inner : DartType)
  /--
  A free (ambient) type variable `X`, where `varId` indexes its upper bound in a `TypeEnv`.
  -/
  | fvar (varId : Nat)
  /--
  A type variable bound by an enclosing generic function type: `scope` counts enclosing generic
  `function` binders (those with non-empty `typeParamBounds`) outward from `0`, and `index`
  indexes into that binder's `typeParamBounds`.
  -/
  | bvar (scope : Nat) (index : Nat)
  /--
  A promoted (intersection) type variable `X & T` (static only), where `varId` names `X` and
  indexes the same `TypeEnv` as `DartType.fvar`.
  -/
  | promoted (varId : Nat) (bound : DartType)
  /--
  An interface or extension type `C<T₁, …, Tₙ>`, where the declaration (class, mixin, enum, or
  extension type) is identified by `id`.
  -/
  | interface (id : Nat) (args : List DartType)
  /--
  A (possibly generic) function type:
  `ret Function<X₀ extends B₀, …, Xₖ extends Bₖ>(req₀, …, reqₙ, extra)`.
  The bounds `typeParamBounds` are themselves in scope of the binders `<X₀, …, Xₖ>` (so F-bounds
  like `<X extends Comparable<X>>` refer to `X` as `bvar 0 0`).
  -/
  | function (typeParamBounds : List DartType) (requiredPos : List DartType)
      (extra : ExtraParams DartType) (ret : DartType)
  /-- A record type `(T₁, …, Tₙ, {S₁ d₁, …, Sₘ dₘ})`. -/
  | record (positional : List DartType) (named : List (RecordField DartType))
  deriving Repr

namespace DartType

/-- Structural boolean equality on `DartType`. -/
@[expose]
public def beq (T₁ T₂ : DartType) : Bool :=
  match T₁, T₂ with
  | .dynamic, .dynamic => true
  | .void, .void => true
  | .Never, .Never => true
  | .Null, .Null => true
  | .Object, .Object => true
  | .Function, .Function => true
  | .Record, .Record => true
  | .nullable T₁, .nullable T₂ => beq T₁ T₂
  | .futureOr T₁, .futureOr T₂ => beq T₁ T₂
  | .fvar id₁, .fvar id₂ => id₁ == id₂
  | .bvar s₁ i₁, .bvar s₂ i₂ => s₁ == s₂ && i₁ == i₂
  | .promoted v₁ b₁, .promoted v₂ b₂ => v₁ == v₂ && beq b₁ b₂
  | .interface c₁ a₁, .interface c₂ a₂ => c₁ == c₂ && beqList a₁ a₂
  | .function b₁ r₁ e₁ ret₁, .function b₂ r₂ e₂ ret₂ =>
    beqList b₁ b₂ && beqList r₁ r₂ && beqExtraParams e₁ e₂ && beq ret₁ ret₂
  | .record p₁ n₁, .record p₂ n₂ => beqList p₁ p₂ && beqRecordFields n₁ n₂
  | _, _ => false
termination_by structural T₁
where
  /-- Structural boolean equality on lists of `DartType`. -/
  beqList (Ts₁ Ts₂ : List DartType) : Bool :=
    match Ts₁, Ts₂ with
    | [], [] => true
    | T₁ :: Ts₁, T₂ :: Ts₂ => beq T₁ T₂ && beqList Ts₁ Ts₂
    | _, _ => false
  termination_by structural Ts₁

  /-- Structural boolean equality on lists of named function parameters. -/
  beqNamedParams (ps₁ ps₂ : List (NamedParam DartType)) : Bool :=
    match ps₁, ps₂ with
    | [], [] => true
    | ⟨n₁, t₁, r₁⟩ :: ps₁, ⟨n₂, t₂, r₂⟩ :: ps₂ =>
      n₁ == n₂ && beq t₁ t₂ && r₁ == r₂ && beqNamedParams ps₁ ps₂
    | _, _ => false
  termination_by structural ps₁

  /-- Structural boolean equality on `ExtraParams`. -/
  beqExtraParams (e₁ e₂ : ExtraParams DartType) : Bool :=
    match e₁, e₂ with
    | .positional ps₁, .positional ps₂ => beqList ps₁ ps₂
    | .named ps₁, .named ps₂ => beqNamedParams ps₁ ps₂
    | _, _ => false
  termination_by structural e₁

  /-- Structural boolean equality on lists of named record fields. -/
  beqRecordFields (fs₁ fs₂ : List (RecordField DartType)) : Bool :=
    match fs₁, fs₂ with
    | [], [] => true
    | ⟨n₁, t₁⟩ :: fs₁, ⟨n₂, t₂⟩ :: fs₂ =>
      n₁ == n₂ && beq t₁ t₂ && beqRecordFields fs₁ fs₂
    | _, _ => false
  termination_by structural fs₁

/-- Structural boolean equality `beq` is reflexive (`T.beq T = true`). -/
public theorem beq_refl (T : DartType) : T.beq T = true := by
  match T with
  | .dynamic | .void | .Never | .Null | .Object | .Function | .Record => rfl
  | .nullable T' => exact beq_refl T'
  | .futureOr T' => exact beq_refl T'
  | .fvar _ => simp [beq]
  | .bvar _ _ => simp [beq]
  | .promoted _ b => simp [beq, beq_refl b]
  | .interface _ args => simp [beq, beqList_refl args]
  | .function bounds req extra ret =>
    simp [beq, beqList_refl bounds, beqList_refl req, beqExtraParams_refl extra, beq_refl ret]
  | .record pos named => simp [beq, beqList_refl pos, beqRecordFields_refl named]
where
  beqList_refl : ∀ Ts : List DartType, beq.beqList Ts Ts = true
    | [] => rfl
    | T :: Ts => by simp [beq.beqList, beq_refl T, beqList_refl Ts]

  beqNamedParams_refl : ∀ ps : List (NamedParam DartType), beq.beqNamedParams ps ps = true
    | [] => rfl
    | p :: ps => by simp [beq.beqNamedParams, beq_refl p.type, beqNamedParams_refl ps]

  beqExtraParams_refl : ∀ extra : ExtraParams DartType, beq.beqExtraParams extra extra = true
    | .positional ps => beqList_refl ps
    | .named ps => beqNamedParams_refl ps

  beqRecordFields_refl : ∀ fs : List (RecordField DartType), beq.beqRecordFields fs fs = true
    | [] => rfl
    | f :: fs => by simp [beq.beqRecordFields, beq_refl f.type, beqRecordFields_refl fs]

/-- Types that `beq` says are equal (`h`) are equal (`T₁ = T₂`). -/
public theorem eq_of_beq {T₁ T₂ : DartType} (h : T₁.beq T₂ = true) : T₁ = T₂ := by
  revert h
  cases T₁ <;> cases T₂ <;> simp [beq]
  case nullable.nullable S₁ S₂ => exact fun h => eq_of_beq h
  case futureOr.futureOr S₁ S₂ => exact fun h => eq_of_beq h
  case promoted.promoted v₁ b₁ v₂ b₂ => exact fun hv hb => ⟨hv, eq_of_beq hb⟩
  case interface.interface c₁ a₁ c₂ a₂ => exact fun hc ha => ⟨hc, eq_of_beqList ha⟩
  case function.function b₁ r₁ e₁ ret₁ b₂ r₂ e₂ ret₂ =>
    exact fun hb hr he hret =>
      ⟨eq_of_beqList hb, eq_of_beqList hr, eq_of_beqExtraParams he, eq_of_beq hret⟩
  case record.record p₁ n₁ p₂ n₂ =>
    exact fun hp hn => ⟨eq_of_beqList hp, eq_of_beqRecordFields hn⟩
where
  eq_of_beqList : ∀ {Ts₁ Ts₂ : List DartType}, beq.beqList Ts₁ Ts₂ = true → Ts₁ = Ts₂
    | [], [], _ => rfl
    | _ :: _, [], h => by simp [beq.beqList] at h
    | [], _ :: _, h => by simp [beq.beqList] at h
    | T₁ :: Ts₁, T₂ :: Ts₂, h => by
      simp only [beq.beqList, Bool.and_eq_true] at h
      rw [eq_of_beq h.1, eq_of_beqList h.2]

  eq_of_beqNamedParams :
      ∀ {ps₁ ps₂ : List (NamedParam DartType)}, beq.beqNamedParams ps₁ ps₂ = true → ps₁ = ps₂
    | [], [], _ => rfl
    | _ :: _, [], h => by simp [beq.beqNamedParams] at h
    | [], _ :: _, h => by simp [beq.beqNamedParams] at h
    | ⟨n₁, t₁, r₁⟩ :: ps₁, ⟨n₂, t₂, r₂⟩ :: ps₂, h => by
      simp only [beq.beqNamedParams, Bool.and_eq_true, beq_iff_eq] at h
      rcases h with ⟨⟨⟨hn, ht⟩, hr⟩, hps⟩
      rw [hn, eq_of_beq ht, hr, eq_of_beqNamedParams hps]

  eq_of_beqExtraParams :
      ∀ {e₁ e₂ : ExtraParams DartType}, beq.beqExtraParams e₁ e₂ = true → e₁ = e₂
    | .positional ps₁, .positional ps₂, h => congrArg ExtraParams.positional (eq_of_beqList h)
    | .named ps₁, .named ps₂, h => congrArg ExtraParams.named (eq_of_beqNamedParams h)
    | .positional _, .named _, h => by simp [beq.beqExtraParams] at h
    | .named _, .positional _, h => by simp [beq.beqExtraParams] at h

  eq_of_beqRecordFields :
      ∀ {fs₁ fs₂ : List (RecordField DartType)}, beq.beqRecordFields fs₁ fs₂ = true → fs₁ = fs₂
    | [], [], _ => rfl
    | _ :: _, [], h => by simp [beq.beqRecordFields] at h
    | [], _ :: _, h => by simp [beq.beqRecordFields] at h
    | ⟨n₁, t₁⟩ :: fs₁, ⟨n₂, t₂⟩ :: fs₂, h => by
      simp only [beq.beqRecordFields, Bool.and_eq_true, beq_iff_eq] at h
      rcases h with ⟨⟨hn, ht⟩, hfs⟩
      rw [hn, eq_of_beq ht, eq_of_beqRecordFields hfs]

/-- Structural boolean equality on `DartType`. -/
public instance instBEq : BEq DartType := ⟨beq⟩

/-- `BEq` on `DartType` agrees with propositional equality (`=`). -/
public instance instLawfulBEq : LawfulBEq DartType where
  eq_of_beq h := eq_of_beq h
  rfl {T} := beq_refl T

/-- Decidable equality on `DartType`, derived from `beq` and `LawfulBEq`. -/
public instance instDecidableEq : DecidableEq DartType := fun T₁ T₂ =>
  if h : T₁.beq T₂ = true then
    isTrue (eq_of_beq h)
  else
    isFalse fun heq => h (heq ▸ beq_refl T₁)

/-- Default `DartType` value (`Never`). -/
public instance instInhabited : Inhabited DartType := ⟨.Never⟩

/--
Recursively walks `typ`, replacing each `bvar depth index` with `args[index]` (or leaving it
unchanged if `index` is out of range). This function is called when substituting actual types for
the bound type parameters of an enclosing generic `function` type, so it also subtracts `1` from
any `bvar` whose `scope` is greater than `depth` (ensuring those `bvar`s continue to refer to the
same outer binder after the substituted binder is removed) and leaves `bvar`s with `scope < depth`
unchanged.

When descending into a generic `function` type (one with non-empty `typeParamBounds`), `depth`
increases by `1` across its bounds, parameters, and return type; non-generic `function` types
(`typeParamBounds = []`) do not bind any type variables and leave `depth` unchanged. Each element
of `args` is assumed to contain no `bvar`s.

For example, consider the type:
```
void Function<T>(void Function<U>(void Function<V>(T, U, V)))
```
This is represented as:
```
.function [.nullable .Object] [
  .function [.nullable .Object] [
    .function [.nullable .Object] [.bvar 2 0, .bvar 1 0, .bvar 0 0] (.positional []) .void
  ] (.positional []) .void
] (.positional []) .void
```
To substitute `Object` for `U`, the caller strips `<U>`'s type-parameter list (making it `[]`) and
applies `openType 0 [.Object]` to `<U>`'s body components (in particular its parameter
`void Function<V>(T, U, V)`). Descending into `<V>` increments `depth` from `0` to `1`, so inside
`<V>` the parameters are transformed as:
- `.bvar 2 0` (`scope > 1`) ==> `.bvar 1 0`
- `.bvar 1 0` (`scope = 1`) ==> `.Object`
- `.bvar 0 0` (`scope < 1`) ==> `.bvar 0 0`

Reassembling the outer type gives:
```
void Function<T>(void Function(void Function<V>(T, Object, V)))
```
which is represented as:
```
.function [.nullable .Object] [
  .function [] [
    .function [.nullable .Object] [.bvar 1 0, .Object, .bvar 0 0] (.positional []) .void
  ] (.positional []) .void
] (.positional []) .void
```
-/
@[expose]
public def openType (depth : Nat) (args : List DartType) (typ : DartType) : DartType :=
  match typ with
  | .dynamic => .dynamic
  | .void => .void
  | .Never => .Never
  | .Null => .Null
  | .Object => .Object
  | .Function => .Function
  | .Record => .Record
  | .nullable T => .nullable (openType depth args T)
  | .futureOr T => .futureOr (openType depth args T)
  | .fvar id => .fvar id
  | .bvar scope index =>
    if scope == depth then
      args.getD index (.bvar scope index)
    else if scope > depth then
      .bvar (scope - 1) index
    else
      .bvar scope index
  | .promoted varId bound => .promoted varId (openType depth args bound)
  | .interface cls targs => .interface cls (openTypeList depth args targs)
  | .function bounds req extra ret =>
    let d := if bounds.isEmpty then depth else depth + 1
    .function (openTypeList d args bounds) (openTypeList d args req)
      (openExtraParams d args extra) (openType d args ret)
  | .record pos named =>
    .record (openTypeList depth args pos) (openRecordFields depth args named)
where
  /-- Applies `openType depth args` to each type in a list. -/
  openTypeList (depth : Nat) (args : List DartType) : List DartType → List DartType
    | [] => []
    | T :: Ts => openType depth args T :: openTypeList depth args Ts

  /-- Applies `openType depth args` to each named parameter's type. -/
  openNamedParams (depth : Nat) (args : List DartType) :
      List (NamedParam DartType) → List (NamedParam DartType)
    | [] => []
    | p :: ps => { p with type := openType depth args p.type } :: openNamedParams depth args ps

  /-- Applies `openType depth args` to an `ExtraParams` group. -/
  openExtraParams (depth : Nat) (args : List DartType) :
      ExtraParams DartType → ExtraParams DartType
    | .positional ps => .positional (openTypeList depth args ps)
    | .named ps => .named (openNamedParams depth args ps)

  /-- Applies `openType depth args` to each named record field's type. -/
  openRecordFields (depth : Nat) (args : List DartType) :
      List (RecordField DartType) → List (RecordField DartType)
    | [] => []
    | fld :: flds =>
      { fld with type := openType depth args fld.type } :: openRecordFields depth args flds

/--
Simultaneous substitution of free type variables (`fvar varId ↦ f varId`).

For a promoted type `promoted varId bound`, if `f varId` is a free variable `fvar varId'`, it
becomes `promoted varId' (subst f bound)`. Otherwise it returns `f varId`. This matches the Dart
CFE and analyzer: for example, when substituting `num` for `X` in the type `X & int`, the result
is `num`. Note that this non-`fvar` branch is a lossy syntactic fallback—because Dart only has
variable-rooted intersections `X & T`, no purely syntactic total substitution can preserve both
`X & T <: X` and `X & T <: T` when replacing `X` with a non-variable. In well-formed Dart types,
promoted types appear only at top level (never inside bounds, signatures, or type arguments), so
substitution over declarations and signatures does not encounter this fallback.
-/
@[expose]
public def subst (f : Nat → DartType) : DartType → DartType
  | .dynamic => .dynamic
  | .void => .void
  | .Never => .Never
  | .Null => .Null
  | .Object => .Object
  | .Function => .Function
  | .Record => .Record
  | .nullable T => .nullable (subst f T)
  | .futureOr T => .futureOr (subst f T)
  | .fvar varId => f varId
  | .bvar scope index => .bvar scope index
  | .promoted varId bound =>
    match f varId with
    | .fvar varId' => .promoted varId' (subst f bound)
    | other => other
  | .interface cls targs => .interface cls (substList f targs)
  | .function bounds req extra ret =>
    .function (substList f bounds) (substList f req) (substExtraParams f extra) (subst f ret)
  | .record pos named => .record (substList f pos) (substRecordFields f named)
where
  /-- Applies `subst f` to each type in a list. -/
  substList (f : Nat → DartType) : List DartType → List DartType
    | [] => []
    | T :: Ts => subst f T :: substList f Ts

  /-- Applies `subst f` to each named parameter's type. -/
  substNamedParams (f : Nat → DartType) :
      List (NamedParam DartType) → List (NamedParam DartType)
    | [] => []
    | p :: ps => { p with type := subst f p.type } :: substNamedParams f ps

  /-- Applies `subst f` to an `ExtraParams` group. -/
  substExtraParams (f : Nat → DartType) : ExtraParams DartType → ExtraParams DartType
    | .positional ps => .positional (substList f ps)
    | .named ps => .named (substNamedParams f ps)

  /-- Applies `subst f` to each named record field's type. -/
  substRecordFields (f : Nat → DartType) :
      List (RecordField DartType) → List (RecordField DartType)
    | [] => []
    | fld :: flds => { fld with type := subst f fld.type } :: substRecordFields f flds

/--
Substituting every free variable with itself leaves `T` unchanged (`T.subst .fvar = T`).
-/
public theorem subst_fvar (T : DartType) : T.subst .fvar = T := by
  match T with
  | .dynamic | .void | .Never | .Null | .Object | .Function | .Record
  | .fvar _ | .bvar _ _ => rfl
  | .nullable T' => simp [subst, subst_fvar T']
  | .futureOr T' => simp [subst, subst_fvar T']
  | .promoted _ bound => simp [subst, subst_fvar bound]
  | .interface _ targs => simp [subst, substList_fvar targs]
  | .function bounds req extra ret =>
    simp [subst, substList_fvar bounds, substList_fvar req, substExtraParams_fvar extra,
      subst_fvar ret]
  | .record pos named => simp [subst, substList_fvar pos, substRecordFields_fvar named]
where
  substList_fvar : ∀ Ts : List DartType, subst.substList .fvar Ts = Ts
    | [] => rfl
    | T :: Ts => by simp [subst.substList, subst_fvar T, substList_fvar Ts]

  substNamedParams_fvar :
      ∀ ps : List (NamedParam DartType), subst.substNamedParams .fvar ps = ps
    | [] => rfl
    | p :: ps => by simp [subst.substNamedParams, subst_fvar p.type, substNamedParams_fvar ps]

  substExtraParams_fvar : ∀ extra : ExtraParams DartType, subst.substExtraParams .fvar extra = extra
    | .positional ps => by simp [subst.substExtraParams, substList_fvar ps]
    | .named ps => by simp [subst.substExtraParams, substNamedParams_fvar ps]

  substRecordFields_fvar :
      ∀ flds : List (RecordField DartType), subst.substRecordFields .fvar flds = flds
    | [] => rfl
    | fld :: flds => by
      simp [subst.substRecordFields, subst_fvar fld.type, substRecordFields_fvar flds]

/--
Formats `T` in Dart-like syntax, using optional display-name tables for interface/extension types
(`typeNames`) and free type variables (`varNames`). Missing names fall back to `C#<id>` and
`X<id>`.

Generic function binders are numbered outward-in as `T<level>_<index>` (`T0_0`, `T1_0`, …), so
nested generic function types never shadow outer binder names. Dangling bound variables (where
`scope ≥ binderDepth`) print as `bvar(<scope>,<index>)`.
-/
public def toDart (typeNames : List String := []) (varNames : List String := [])
    (T : DartType) : String :=
  go 0 T
where
  /-- Joins a list of strings with `", "`. -/
  joinComma : List String → String
    | [] => ""
    | [s] => s
    | s :: ss => s ++ ", " ++ joinComma ss

  /-- Formats `T` at enclosing generic-binder depth `binderDepth`. -/
  go (binderDepth : Nat) : DartType → String
    | .dynamic => "dynamic"
    | .void => "void"
    | .Never => "Never"
    | .Null => "Null"
    | .Object => "Object"
    | .Function => "Function"
    | .Record => "Record"
    | .nullable T =>
      match T with
      | .promoted _ _ => s!"({go binderDepth T})?"
      | _ => s!"{go binderDepth T}?"
    | .futureOr T => s!"FutureOr<{go binderDepth T}>"
    | .fvar varId => varNames.getD varId s!"X{varId}"
    | .bvar scope index =>
      if scope < binderDepth then
        s!"T{binderDepth - 1 - scope}_{index}"
      else
        s!"bvar({scope},{index})"
    | .promoted varId bound =>
      s!"{varNames.getD varId s!"X{varId}"} & {go binderDepth bound}"
    | .interface id targs =>
      let name := typeNames.getD id s!"C#{id}"
      if targs.isEmpty then name
      else s!"{name}<{joinComma (goList binderDepth targs)}>"
    | .function bounds req extra ret =>
      let d := if bounds.isEmpty then binderDepth else binderDepth + 1
      let retStr := go d ret
      let tparamsStr :=
        if bounds.isEmpty then ""
        else
          let parts := goBounds binderDepth d 0 bounds
          s!"<{joinComma parts}>"
      let reqParts := goList d req
      let extraPart := goExtraParams d extra
      let allParams := match extraPart with
        | none => reqParts
        | some s => reqParts ++ [s]
      s!"{retStr} Function{tparamsStr}({joinComma allParams})"
    | .record pos named =>
      let posParts := goList binderDepth pos
      let namedParts := goRecordFields binderDepth named
      if named.isEmpty then
        match posParts with
        | [p] => s!"({p},)"
        | _ => s!"({joinComma posParts})"
      else
        let namedGroup := "{" ++ joinComma namedParts ++ "}"
        s!"({joinComma (posParts ++ [namedGroup])})"

  /-- Formats a list of types at `binderDepth`. -/
  goList (binderDepth : Nat) : List DartType → List String
    | [] => []
    | T :: Ts => go binderDepth T :: goList binderDepth Ts

  /-- Formats generic function type-parameter bounds for binder level `level` at body depth `d`. -/
  goBounds (level d idx : Nat) : List DartType → List String
    | [] => []
    | B :: Bs => s!"T{level}_{idx} extends {go d B}" :: goBounds level d (idx + 1) Bs

  /-- Formats named parameters of a function type at `binderDepth`. -/
  goNamedParams (binderDepth : Nat) : List (NamedParam DartType) → List String
    | [] => []
    | p :: ps =>
      let reqPrefix := if p.isRequired then "required " else ""
      s!"{reqPrefix}{go binderDepth p.type} {p.name}" :: goNamedParams binderDepth ps

  /-- Formats an `ExtraParams` group at `binderDepth`, or returns `none` if it is empty. -/
  goExtraParams (binderDepth : Nat) : ExtraParams DartType → Option String
    | .positional [] => none
    | .positional ps => some ("[" ++ joinComma (goList binderDepth ps) ++ "]")
    | .named [] => none
    | .named ps => some ("{" ++ joinComma (goNamedParams binderDepth ps) ++ "}")

  /-- Formats named fields of a record type at `binderDepth`. -/
  goRecordFields (binderDepth : Nat) : List (RecordField DartType) → List String
    | [] => []
    | fld :: flds => s!"{go binderDepth fld.type} {fld.name}" :: goRecordFields binderDepth flds

/-- Default `ToString` instance for `DartType`, using numeric fallback names. -/
public instance instToString : ToString DartType := ⟨toDart [] []⟩

/--
If `T` reduces (by stripping outer `nullable` and `promoted` wrappers) to a free type variable
`fvar id`, returns `some id`; otherwise returns `none`.

This identifies direct type-variable bound chains (such as `X extends Y`, `X extends Y?`, or
`X extends (Y & Z)`) that syntactic predicates like `BOTTOM` and `MOREBOTTOM` follow when
looking up variable bounds. An F-bound such as `X extends Comparable<X>` returns `none`, so
F-bounds are allowed by `TypeEnv.noBareVarCycles`.
-/
@[expose]
public def boundTarget? : DartType → Option Nat
  | .fvar id => some id
  | .promoted _ T => boundTarget? T
  | .nullable T => boundTarget? T
  | _ => none

end DartType

namespace TypeEnv

/--
Asserts that `bounds` contains no cycle of bare (possibly nullable or promoted) type-variable
bounds: there is no non-empty sequence `cycle 0, ..., cycle (len - 1)` where each variable's
declared upper bound in `bounds` targets the next variable in the cycle (wrapping around modulo
`len`) via `DartType.boundTarget?`. F-bounds such as `X extends Comparable<X>` have
`boundTarget? = none` and are allowed.
-/
@[expose]
public def noBareVarCycles (bounds : List DartType) : Prop :=
  ¬ ∃ (len : Nat) (cycle : Nat → Nat),
    0 < len ∧
    ∀ i, i < len →
      (bounds.getD (cycle i) (.nullable .Object)).boundTarget? =
        some (cycle ((i + 1) % len))

end TypeEnv

/--
An ambient type-variable environment mapping each free type variable `fvar varId` to its declared
upper bound (`bounds[varId]`, defaulting to `Object?` when `varId` is out of range).
Well-formedness (`wf`) rules out direct type-variable bound cycles while still allowing F-bounds.
-/
public structure TypeEnv where
  /-- Upper bounds of ambient free type variables, indexed by variable ID. -/
  bounds : List DartType
  /-- No bare type-variable bound chain cycles (typically proved with `by decide`). -/
  wf : TypeEnv.noBareVarCycles bounds

namespace TypeEnv

/--
Counts how many `DartType.boundTarget?` steps from free variable `id` reach a non-variable bound
within `fuel` steps, given upper-bound list `bounds` (out-of-range variables default to `Object?`).
Returns `some k` on termination, or `none` if `fuel` runs out first.
-/
@[expose]
public def stepsToNonVar (bounds : List DartType) : Nat → Nat → Option Nat
  | 0, _ => none
  | fuel + 1, id =>
    match (bounds.getD id (.nullable .Object)).boundTarget? with
    | none => some 0
    | some next => (stepsToNonVar bounds fuel next).map (· + 1)

/--
If `stepsToNonVar` terminates with `d` using `fuel` steps (`h`), it gives the same answer with
`fuel + 1` steps (`stepsToNonVar bounds (fuel + 1) id = some d`).
-/
public theorem stepsToNonVar_mono {bounds : List DartType} {fuel id d : Nat}
    (h : stepsToNonVar bounds fuel id = some d) :
    stepsToNonVar bounds (fuel + 1) id = some d := by
  induction fuel generalizing id d with
  | zero => simp [stepsToNonVar] at h
  | succ fuel ih =>
    unfold stepsToNonVar at h ⊢
    cases ht : (bounds.getD id (.nullable .Object)).boundTarget? with
    | none => simp only [ht] at h ⊢; exact h
    | some next =>
      simp only [ht, Option.map_eq_some_iff] at h ⊢
      rcases h with ⟨d', hd', rfl⟩
      exact ⟨d', ih hd', rfl⟩

/--
Boolean decision procedure for `noBareVarCycles bounds`: checks that every declared variable
`id < bounds.length` reaches a non-variable bound within `bounds.length + 1` steps.
-/
@[expose]
public def checkNoBareVarCycles (bounds : List DartType) : Bool :=
  (List.range bounds.length).all fun id => (stepsToNonVar bounds (bounds.length + 1) id).isSome

/--
If `id`'s declared upper bound in `bounds` targets `next` (`h`), then `id < bounds.length`
(out-of-range IDs default to `Object?`, whose `boundTarget?` is `none`).
-/
private theorem lt_length_of_boundTarget_some {bounds : List DartType} {id next : Nat}
    (h : (bounds.getD id (.nullable .Object)).boundTarget? = some next) :
    id < bounds.length := by
  by_cases hlt : id < bounds.length
  · exact hlt
  · have hge : bounds.length ≤ id := Nat.le_of_not_lt hlt
    have hget : bounds.getD id (.nullable .Object) = .nullable .Object := by
      simp [List.getD_eq_getElem?_getD, List.getElem?_eq_none hge]
    rw [hget] at h
    cases h

/--
Any variable on a bare-variable bound cycle (`hlen`, `hcycle`) never terminates under
`stepsToNonVar` for any `fuel` (`stepsToNonVar bounds fuel (cycle i) = none` for `hi : i < len`).
-/
private theorem stepsToNonVar_eq_none_of_cycle {bounds : List DartType} {len : Nat}
    {cycle : Nat → Nat} (hlen : 0 < len)
    (hcycle : ∀ i, i < len →
      (bounds.getD (cycle i) (.nullable .Object)).boundTarget? =
        some (cycle ((i + 1) % len)))
    (fuel i : Nat) (hi : i < len) :
    stepsToNonVar bounds fuel (cycle i) = none := by
  induction fuel generalizing i with
  | zero => rfl
  | succ fuel ih =>
    simp only [stepsToNonVar, hcycle i hi, ih ((i + 1) % len) (Nat.mod_lt _ hlen),
      Option.map_none]

/--
If `stepsToNonVar bounds (bounds.length + 1) id` terminates for every declared variable
`id < bounds.length` (`h`), then `bounds` has no bare-variable bound cycles
(`noBareVarCycles bounds`).
-/
public theorem noBareVarCycles_of_forall_isSome {bounds : List DartType}
    (h : ∀ id, id < bounds.length → (stepsToNonVar bounds (bounds.length + 1) id).isSome = true) :
    noBareVarCycles bounds := by
  rintro ⟨len, cycle, hlen, hcycle⟩
  have hlt : cycle 0 < bounds.length := lt_length_of_boundTarget_some (hcycle 0 hlen)
  have hsome := h (cycle 0) hlt
  have hnone := stepsToNonVar_eq_none_of_cycle hlen hcycle (bounds.length + 1) 0 hlen
  simp [hnone] at hsome

/--
If `stepsToNonVar bounds fuel id = none` (`h`), then there is a chain `path` of `fuel` consecutive
`boundTarget?` steps starting at `path 0 = id`.
-/
private theorem chain_of_stepsToNonVar_eq_none {bounds : List DartType} (fuel id : Nat)
    (h : stepsToNonVar bounds fuel id = none) :
    ∃ path : Nat → Nat, path 0 = id ∧
      ∀ i, i < fuel →
        (bounds.getD (path i) (.nullable .Object)).boundTarget? = some (path (i + 1)) := by
  induction fuel generalizing id with
  | zero =>
    exact ⟨fun _ => id, rfl, fun i hi => absurd hi (Nat.not_lt_zero i)⟩
  | succ fuel ih =>
    unfold stepsToNonVar at h
    cases ht : (bounds.getD id (.nullable .Object)).boundTarget? with
    | none => simp only [ht] at h; cases h
    | some next =>
      simp only [ht, Option.map_eq_none_iff] at h
      rcases ih next h with ⟨path', h0, hsteps⟩
      refine ⟨fun k => match k with | 0 => id | k + 1 => path' k, rfl, ?_⟩
      intro i hi
      cases i with
      | zero => simpa [h0] using ht
      | succ k => exact hsteps k (Nat.lt_of_succ_lt_succ hi)

/--
Pigeonhole principle on `Nat`: any function `f` mapping `0 .. n` into `0 .. n - 1` (`hf`) repeats
some value (`∃ i j, i < j ∧ j ≤ n ∧ f i = f j`).
-/
private theorem pigeonhole_nat (n : Nat) (f : Nat → Nat) (hf : ∀ i, i ≤ n → f i < n) :
    ∃ i j, i < j ∧ j ≤ n ∧ f i = f j := by
  induction n generalizing f with
  | zero =>
    have := hf 0 (Nat.le_refl 0)
    omega
  | succ n ih =>
    by_cases hhit : ∃ k, k ≤ n + 1 ∧ f k = n
    · rcases hhit with ⟨k, hk, hfk⟩
      by_cases hsecond : ∃ m, m ≤ n + 1 ∧ m ≠ k ∧ f m = n
      · rcases hsecond with ⟨m, hm, hne, hfm⟩
        by_cases hkm : k < m
        · exact ⟨k, m, hkm, hm, by rw [hfk, hfm]⟩
        · exact ⟨m, k, by omega, hk, by rw [hfm, hfk]⟩
      · let g : Nat → Nat := fun i => if i < k then f i else f (i + 1)
        have hg : ∀ i, i ≤ n → g i < n := by
          intro i hi
          dsimp [g]
          split
          · rename_i hik
            have hlt := hf i (by omega)
            have hne : f i ≠ n := fun heq => hsecond ⟨i, by omega, by omega, heq⟩
            omega
          · rename_i hik
            have hlt := hf (i + 1) (by omega)
            have hne : f (i + 1) ≠ n := fun heq => hsecond ⟨i + 1, by omega, by omega, heq⟩
            omega
        rcases ih g hg with ⟨i, j, hij, hjn, hgij⟩
        let idx : Nat → Nat := fun x => if x < k then x else x + 1
        refine ⟨idx i, idx j, ?_, ?_, ?_⟩
        · dsimp [idx]; split <;> split <;> omega
        · dsimp [idx]; split <;> omega
        · dsimp [idx, g] at hgij ⊢
          split <;> split <;> simp_all
    · have hf' : ∀ i, i ≤ n → f i < n := by
        intro i hi
        have hlt := hf i (by omega)
        have hne : f i ≠ n := fun heq => hhit ⟨i, by omega, heq⟩
        omega
      rcases ih f hf' with ⟨i, j, hij, hjn, hfij⟩
      exact ⟨i, j, hij, by omega, hfij⟩

/--
If `bounds` has no bare-variable bound cycles (`hwf`), then `stepsToNonVar` terminates for every
variable `id` within `bounds.length + 1` steps
(`(stepsToNonVar bounds (bounds.length + 1) id).isSome = true`).
-/
public theorem stepsToNonVar_isSome_of_noBareVarCycles {bounds : List DartType}
    (hwf : noBareVarCycles bounds) (id : Nat) :
    (stepsToNonVar bounds (bounds.length + 1) id).isSome = true := by
  cases hstep : stepsToNonVar bounds (bounds.length + 1) id with
  | some _ => rfl
  | none =>
    exfalso
    rcases chain_of_stepsToNonVar_eq_none (bounds.length + 1) id hstep with ⟨path, _, hsteps⟩
    have hlt : ∀ i, i ≤ bounds.length → path i < bounds.length := fun i hi =>
      lt_length_of_boundTarget_some (hsteps i (Nat.lt_succ_of_le hi))
    rcases pigeonhole_nat bounds.length path hlt with ⟨i, j, hij, hjb, hpeq⟩
    apply hwf
    refine ⟨j - i, fun k => path (i + k), by omega, ?_⟩
    intro k hk
    have hstepk := hsteps (i + k) (by omega)
    by_cases hlast : k + 1 < j - i
    · have hmod : (k + 1) % (j - i) = k + 1 := Nat.mod_eq_of_lt hlast
      rw [hmod]
      simpa [Nat.add_assoc] using hstepk
    · have hEq : k + 1 = j - i := by omega
      have hmod : (k + 1) % (j - i) = 0 := by rw [hEq, Nat.mod_self]
      have hij' : i + k + 1 = j := by omega
      dsimp only
      rw [hmod, Nat.add_zero, hpeq, ← hij']
      exact hstepk

/--
`noBareVarCycles bounds` holds if and only if the boolean checker `checkNoBareVarCycles bounds`
returns `true` (`noBareVarCycles bounds ↔ checkNoBareVarCycles bounds = true`).
-/
public theorem noBareVarCycles_iff_check (bounds : List DartType) :
    noBareVarCycles bounds ↔ checkNoBareVarCycles bounds = true := by
  constructor
  · intro hwf
    unfold checkNoBareVarCycles
    rw [List.all_eq_true]
    intro id _
    exact stepsToNonVar_isSome_of_noBareVarCycles hwf id
  · intro hchk
    unfold checkNoBareVarCycles at hchk
    rw [List.all_eq_true] at hchk
    exact noBareVarCycles_of_forall_isSome fun id hlt => hchk id (List.mem_range.2 hlt)

/-- Decidability of `noBareVarCycles bounds`, computed via `checkNoBareVarCycles`. -/
public instance instDecidableNoBareVarCycles (bounds : List DartType) :
    Decidable (noBareVarCycles bounds) :=
  if h : checkNoBareVarCycles bounds = true then
    isTrue ((noBareVarCycles_iff_check bounds).2 h)
  else
    isFalse fun hwf => h ((noBareVarCycles_iff_check bounds).1 hwf)

/-- The empty type-variable environment, where every unbound variable defaults to `Object?`. -/
@[expose]
public def empty : TypeEnv where
  bounds := []
  wf := by decide

/-- The declared upper bound of free variable `id` in `env` (`Object?` if out of range). -/
@[expose]
public def boundOf (env : TypeEnv) (id : Nat) : DartType :=
  env.bounds.getD id (.nullable .Object)

/--
In a well-formed environment `env`, `stepsToNonVar` always terminates for every variable `id`
within `env.bounds.length + 1` steps (`(stepsToNonVar env.bounds (env.bounds.length + 1) id).isSome
= true`).
-/
public theorem stepsToNonVar_isSome (env : TypeEnv) (id : Nat) :
    (stepsToNonVar env.bounds (env.bounds.length + 1) id).isSome = true :=
  stepsToNonVar_isSome_of_noBareVarCycles env.wf id

/--
The length of the `boundTarget?` chain starting from free variable `id` in `env`. Used as a
termination measure for syntactic predicates that follow type-variable bounds.
-/
@[expose]
public def varDepth (env : TypeEnv) (id : Nat) : Nat :=
  (stepsToNonVar env.bounds (env.bounds.length + 1) id).getD 0

/--
Following a `boundTarget?` step in `env` strictly decreases `varDepth`: if `env.boundOf id` targets
`next` (`h`), then `env.varDepth next < env.varDepth id`.
-/
public theorem varDepth_boundTarget_lt (env : TypeEnv) {id next : Nat}
    (h : (env.boundOf id).boundTarget? = some next) :
    env.varDepth next < env.varDepth id := by
  have hsome := stepsToNonVar_isSome env id
  cases hstep : stepsToNonVar env.bounds (env.bounds.length + 1) id with
  | none => simp [hstep] at hsome
  | some k =>
    unfold boundOf at h
    have hstep' := hstep
    unfold stepsToNonVar at hstep'
    simp only [h, Option.map_eq_some_iff] at hstep'
    rcases hstep' with ⟨d, hd, rfl⟩
    have hnext : stepsToNonVar env.bounds (env.bounds.length + 1) next = some d :=
      stepsToNonVar_mono hd
    simp only [varDepth, hstep, hnext, Option.getD_some]
    omega

/--
The bound-chain depth of `T` in `env`, stripping outer `nullable` and `promoted` wrappers:
`varDepth env id + 1` when the head is `fvar id`, and `0` otherwise.
-/
@[expose]
public def headDepth (env : TypeEnv) : DartType → Nat
  | .fvar id => env.varDepth id + 1
  | .promoted _ T => headDepth env T
  | .nullable T => headDepth env T
  | _ => 0

/--
If `T.boundTarget? = none` (`h`), then `env.headDepth T = 0`.
-/
public theorem headDepth_eq_zero_of_boundTarget_none (env : TypeEnv) {T : DartType}
    (h : T.boundTarget? = none) : env.headDepth T = 0 := by
  match T with
  | .fvar _ => simp [DartType.boundTarget?] at h
  | .promoted _ T' => exact headDepth_eq_zero_of_boundTarget_none env (T := T') h
  | .nullable T' => exact headDepth_eq_zero_of_boundTarget_none env (T := T') h
  | .dynamic | .void | .Never | .Null | .Object | .Function | .Record
  | .futureOr _ | .bvar _ _ | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    rfl

/--
If `T.boundTarget? = some next` (`h`), then `env.headDepth T = env.varDepth next + 1`.
-/
public theorem headDepth_eq_of_boundTarget_some (env : TypeEnv) {T : DartType} {next : Nat}
    (h : T.boundTarget? = some next) : env.headDepth T = env.varDepth next + 1 := by
  match T with
  | .fvar id =>
    simp only [DartType.boundTarget?, Option.some.injEq] at h
    subst h
    rfl
  | .promoted _ T' => exact headDepth_eq_of_boundTarget_some env (T := T') h
  | .nullable T' => exact headDepth_eq_of_boundTarget_some env (T := T') h
  | .dynamic | .void | .Never | .Null | .Object | .Function | .Record
  | .futureOr _ | .bvar _ _ | .interface _ _ | .function _ _ _ _ | .record _ _ =>
    simp [DartType.boundTarget?] at h

/--
Looking up the bound of free variable `id` in `env` strictly decreases `headDepth`
(`env.headDepth (env.boundOf id) < env.headDepth (.fvar id)`).
-/
public theorem headDepth_boundOf_lt (env : TypeEnv) (id : Nat) :
    env.headDepth (env.boundOf id) < env.headDepth (.fvar id) := by
  cases h : (env.boundOf id).boundTarget? with
  | none =>
    rw [headDepth_eq_zero_of_boundTarget_none env h]
    simp [headDepth]
  | some next =>
    rw [headDepth_eq_of_boundTarget_some env h]
    have hlt := varDepth_boundTarget_lt env h
    simp only [headDepth]
    omega

end TypeEnv
end DartLang
