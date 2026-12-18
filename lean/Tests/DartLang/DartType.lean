module
import DartLang.DartType
meta import DartLang.DartType

/-!
# Tests of `DartType` and `TypeEnv`
-/

namespace DartLang

-- Unnormalized nullable forms remain distinct syntactically.
example : DartType.nullable .Null ≠ .Null := by decide
example : DartType.nullable .Never ≠ .Null := by decide
example : DartType.nullable (.nullable .Object) ≠ .nullable .Object := by decide
example : DartType.nullable (.futureOr .dynamic) ≠ .futureOr .dynamic := by decide

-- Pretty-printing (`toDart`) covers primitives, unnormalized `?`, `FutureOr`, variables,
-- promotions, generic interface/extension types, generic functions, records, and fallbacks.
#guard (DartType.nullable .Null).toDart == "Null?"
#guard (DartType.nullable (.futureOr .dynamic)).toDart == "FutureOr<dynamic>?"
#guard (DartType.promoted 0 .Never).toDart [] ["X"] == "X & Never"
#guard (DartType.nullable (.promoted 0 .Never)).toDart [] ["X"] == "(X & Never)?"
#guard (DartType.interface 0 [.interface 1 []]).toDart ["List", "int"] == "List<int>"

-- Fallback display names and `ToString`.
#guard toString (DartType.interface 3 [.interface 2 [.fvar 1]]) == "C#3<C#2<X1>>"
#guard (DartType.bvar 0 1).toDart == "bvar(0,1)"

-- Generic function type with an F-bound:
-- `T Function<T extends Comparable<T>>(T, {required int n})`.
#guard (DartType.function [.interface 0 [.bvar 0 0]] [.bvar 0 0]
    (.named [⟨"n", .interface 1 [], true⟩]) (.bvar 0 0)).toDart ["Comparable", "int"] ==
    "T0_0 Function<T0_0 extends Comparable<T0_0>>(T0_0, {required int n})"

-- Nested generic function type: binders get distinct level names (`T0_0`, `T1_0`) and inner
-- references resolve outward without shadowing.
#guard (DartType.function [.nullable .Object]
    [.function [.bvar 1 0] [.bvar 1 0, .bvar 0 0] (.positional []) .void]
    (.positional []) .void).toDart ==
    "void Function<T0_0 extends Object?>(void Function<T1_0 extends T0_0>(T0_0, T1_0))"

-- Non-generic function type inside a generic function does not increment binder depth.
#guard (DartType.function [.nullable .Object]
    [.function [] [.bvar 0 0] (.positional []) .void]
    (.positional []) .void).toDart ==
    "void Function<T0_0 extends Object?>(void Function(T0_0))"

-- Non-generic function types: optional positional, non-required named, and nullable function type
-- (written `void Function()?` without parentheses in Dart).
#guard (DartType.function [] [.interface 0 []] (.positional [.interface 1 []]) .void).toDart
    ["int", "String"] == "void Function(int, [String])"
#guard (DartType.function [] [] (.named [⟨"n", .interface 0 [], false⟩]) .void).toDart
    ["int"] == "void Function({int n})"
#guard (DartType.nullable (.function [] [] (.positional []) .void)).toDart == "void Function()?"

-- Records: empty, single-element positional (with trailing comma), multi-element positional,
-- named-only, and mixed positional + named.
#guard (DartType.record [] []).toDart == "()"
#guard (DartType.record [.interface 0 []] []).toDart ["int"] == "(int,)"
#guard (DartType.record [.interface 0 [], .interface 1 []] []).toDart ["int", "String"] ==
    "(int, String)"
#guard (DartType.record [] [⟨"a", .interface 0 []⟩]).toDart ["int"] == "({int a})"
#guard (DartType.record [.interface 0 []] [⟨"a", .interface 1 []⟩]).toDart ["int", "String"] ==
    "(int, {String a})"

-- `openType`: non-generic `.function []` inside a generic binder does not shift `depth`.
example : (DartType.function [] [.bvar 0 0] (.positional []) .void).openType 0 [.interface 0 []] =
    .function [] [.interface 0 []] (.positional []) .void := by decide

-- `openType`: instantiating an inner generic function inside an outer binder, then opening the
-- outer binder (`void Function<U>(void Function<T>(U, T))`).
private def instantiatedInner : DartType :=
  let innerParams := [DartType.bvar 1 0, .bvar 0 0].map (DartType.openType 0 [.interface 0 []])
  .function [] innerParams (.positional []) .void

example : instantiatedInner.openType 0 [.interface 1 []] =
    .function [] [.interface 1 [], .interface 0 []] (.positional []) .void := by decide

-- `openType`: opening a nested generic function type substitutes outer `bvar`s in `bounds`,
-- `req`, `extra` (positional and named), and `ret`, while preserving inner `bvar`s.
private def nestedGenericFn : DartType :=
  .function [.bvar 1 0] [.bvar 0 0, .bvar 1 0]
    (.named [⟨"k", .bvar 1 1, false⟩]) (.nullable (.bvar 1 0))

example : nestedGenericFn.openType 0 [.fvar 7, .fvar 8] =
    .function [.fvar 7] [.bvar 0 0, .fvar 7]
      (.named [⟨"k", .fvar 8, false⟩]) (.nullable (.fvar 7)) := by decide

-- `openType`: optional positional `extra`, `futureOr`, `promoted`, `interface`, and `record`,
-- plus multi-argument `index > 0` and out-of-range `index`.
example : (DartType.function [] [] (.positional [.bvar 0 1]) (.futureOr (.bvar 0 0))).openType 0
    [.Object, .Null] =
    .function [] [] (.positional [.Null]) (.futureOr .Object) := by decide
example : (DartType.promoted 0 (.bvar 0 0)).openType 0 [.Object] =
    .promoted 0 .Object := by decide
example : (DartType.record [.interface 0 [.bvar 0 0]] [⟨"x", .interface 1 [.bvar 0 1]⟩]).openType 0
    [.Object, .Null] =
    .record [.interface 0 [.Object]] [⟨"x", .interface 1 [.Null]⟩] := by decide
example : (DartType.bvar 0 2).openType 0 [.Object, .Null] = .bvar 0 2 := by decide

-- `openType`: a `bvar` past the opened depth decrements its scope.
example : (DartType.bvar 2 1).openType 0 [.fvar 7] = .bvar 1 1 := by decide

-- `openType`: doc-comment example substituting `Object` for `U` in
-- `void Function<T>(void Function<U>(void Function<V>(T, U, V)))`.
example :
    (DartType.function [.nullable .Object] [.bvar 2 0, .bvar 1 0, .bvar 0 0]
      (.positional []) .void).openType 0 [.Object] =
    .function [.nullable .Object] [.bvar 1 0, .Object, .bvar 0 0] (.positional []) .void := by
  decide

-- `subst` replaces free type variables while preserving bound ones.
example : (DartType.interface 0 [.fvar 0, .bvar 0 0]).subst (fun _ => .Object) =
    .interface 0 [.Object, .bvar 0 0] := by decide
example :
    (DartType.function [.fvar 0] [.bvar 0 0, .fvar 1] (.named [⟨"k", .fvar 0, true⟩])
      (.nullable (.fvar 1))).subst (fun n => if n == 0 then .Object else .Null) =
    .function [.Object] [.bvar 0 0, .Null] (.named [⟨"k", .Object, true⟩]) (.nullable .Null) := by
  decide
example :
    (DartType.function [] [.fvar 0] (.positional [.fvar 1, .bvar 0 0]) (.fvar 0)).subst
      (fun n => if n == 0 then .Object else .Null) =
    .function [] [.Object] (.positional [.Null, .bvar 0 0]) .Object := by decide
example :
    (DartType.record [.fvar 0, .bvar 0 0] [⟨"a", .fvar 1⟩]).subst
      (fun n => if n == 0 then .Object else .Null) =
    .record [.Object, .bvar 0 0] [⟨"a", .Null⟩] := by decide

-- `subst` on `.promoted`: renames when mapped to `.fvar`, and returns `f varId` on non-`fvar`
-- (matching CFE and analyzer).
example : (DartType.promoted 0 (.fvar 1)).subst (fun n => .fvar (n + 10)) =
    .promoted 10 (.fvar 11) := by decide
example : (DartType.promoted 0 .Object).subst (fun _ => .Never) = .Never := by decide
example : (DartType.promoted 0 .Object).subst (fun _ => .promoted 1 .Never) =
    .promoted 1 .Never := by decide

-- `TypeEnv.noBareVarCycles` accepts acyclic chains, `promoted` bounds, and F-bounds (including
-- `FutureOr`), and rejects direct cycles through `fvar`, `nullable`, and `promoted`.
example : TypeEnv.noBareVarCycles [.fvar 1, .Never] := by decide
example : TypeEnv.noBareVarCycles [.promoted 2 (.fvar 1), .Never] := by decide
example : TypeEnv.noBareVarCycles [.interface 0 [.fvar 0]] := by decide
example : TypeEnv.noBareVarCycles [.futureOr (.fvar 0)] := by decide
example : ¬ TypeEnv.noBareVarCycles [.fvar 0] := by decide
example : ¬ TypeEnv.noBareVarCycles [.nullable (.fvar 0)] := by decide
example : ¬ TypeEnv.noBareVarCycles [.promoted 1 (.fvar 0)] := by decide
example : ¬ TypeEnv.noBareVarCycles [.fvar 1, .nullable (.fvar 0)] := by decide

-- `TypeEnv.varDepth`, `boundOf`, and `headDepth`, including out-of-range variable IDs.
private def chainEnv : TypeEnv := ⟨[.fvar 1, .nullable (.fvar 2), .Never], by decide⟩
example : chainEnv.varDepth 0 = 2 := by decide
example : chainEnv.varDepth 1 = 1 := by decide
example : chainEnv.varDepth 2 = 0 := by decide
example : chainEnv.varDepth 99 = 0 := by decide
example : chainEnv.boundOf 99 = .nullable .Object := by decide
example : chainEnv.headDepth (.nullable (.promoted 5 (.fvar 0))) = 3 := by decide
example : chainEnv.headDepth .Object = 0 := by decide

end DartLang
