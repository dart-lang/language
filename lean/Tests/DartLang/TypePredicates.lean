module
import DartLang.TypePredicates

/-!
# Tests of the syntactic type predicates
-/

namespace DartLang

-- Environment with:
--   X0 extends Never
--   X1 extends X0
--   X2 extends Object
--   X3 extends Comparable<X3>  (F-bounded)
private def testEnv : TypeEnv :=
  ⟨[.Never, .fvar 0, .Object, .interface 0 [.fvar 3]], by decide⟩

-- `IsObject`
example : DartType.Object.IsObject := by decide
example : (DartType.futureOr .Object).IsObject := by decide
example : (DartType.futureOr (.futureOr .Object)).IsObject := by decide
example : ¬ (DartType.futureOr .dynamic).IsObject := by decide
example : ¬ (DartType.futureOr (.nullable .Object)).IsObject := by decide
example : ¬ (DartType.nullable .Object).IsObject := by decide
example : ¬ DartType.dynamic.IsObject := by decide
example : ¬ (DartType.interface 0 []).IsObject := by decide

-- `IsTop`
example : DartType.dynamic.IsTop := by decide
example : DartType.void.IsTop := by decide
example : (DartType.nullable .Object).IsTop := by decide
example : (DartType.futureOr .dynamic).IsTop := by decide
example : (DartType.nullable (.futureOr .Object)).IsTop := by decide
example : (DartType.nullable (.futureOr .dynamic)).IsTop := by decide
example : (DartType.nullable (.nullable .Object)).IsTop := by decide
example : ¬ (DartType.futureOr .Object).IsTop := by decide
example : ¬ (DartType.nullable .Null).IsTop := by decide
example : ¬ DartType.Object.IsTop := by decide
example : ¬ DartType.Null.IsTop := by decide
example : ¬ (DartType.fvar 0).IsTop := by decide

-- `IsBottom`
example : DartType.IsBottom testEnv .Never := by decide
example : DartType.IsBottom testEnv (.fvar 0) := by decide
example : DartType.IsBottom testEnv (.fvar 1) := by decide
example : DartType.IsBottom testEnv (.promoted 2 .Never) := by decide
example : DartType.IsBottom testEnv (.promoted 2 (.fvar 1)) := by decide
example : ¬ DartType.IsBottom testEnv (.fvar 2) := by decide
example : ¬ DartType.IsBottom testEnv (.fvar 3) := by decide
example : ¬ DartType.IsBottom testEnv .Null := by decide
example : ¬ DartType.IsBottom testEnv (.nullable .Never) := by decide

-- `IsNull`
example : DartType.IsNull testEnv .Null := by decide
example : DartType.IsNull testEnv (.nullable .Null) := by decide
example : DartType.IsNull testEnv (.nullable .Never) := by decide
example : DartType.IsNull testEnv (.nullable (.fvar 0)) := by decide
example : DartType.IsNull testEnv (.nullable (.fvar 1)) := by decide
example : DartType.IsNull testEnv (.nullable (.nullable (.fvar 0))) := by decide
example : DartType.IsNull testEnv (.nullable (.promoted 2 .Never)) := by decide
example : ¬ DartType.IsNull testEnv (.nullable (.fvar 2)) := by decide
example : ¬ DartType.IsNull testEnv .Never := by decide
example : ¬ DartType.IsNull testEnv (.nullable .Object) := by decide

-- `MoreTop`
example : DartType.MoreTop .void .dynamic := by decide
example : ¬ DartType.MoreTop .dynamic .void := by decide
example : DartType.MoreTop .dynamic (.nullable .Object) := by decide
example : ¬ DartType.MoreTop (.nullable .Object) .dynamic := by decide
example : DartType.MoreTop .Object (.futureOr .Object) := by decide
example : ¬ DartType.MoreTop (.futureOr .Object) .Object := by decide
example : DartType.MoreTop (.nullable .Object) (.nullable (.futureOr .Object)) := by decide
example : ¬ DartType.MoreTop (.nullable (.futureOr .Object)) (.nullable .Object) := by decide
example : DartType.MoreTop (.futureOr .dynamic) (.nullable .Object) := by decide
example : ¬ DartType.MoreTop (.nullable .Object) (.futureOr .dynamic) := by decide
example : DartType.MoreTop (.futureOr .void) (.futureOr .dynamic) := by decide
example : ¬ DartType.MoreTop (.futureOr .dynamic) (.futureOr .void) := by decide
example : ¬ DartType.MoreTop .Never .Null := by decide

-- `MoreBottom`
example : DartType.MoreBottom testEnv .Never .Null := by decide
example : ¬ DartType.MoreBottom testEnv .Null .Never := by decide
example : DartType.MoreBottom testEnv .Never (.fvar 0) := by decide
example : ¬ DartType.MoreBottom testEnv (.fvar 0) .Never := by decide
example : DartType.MoreBottom testEnv .Null (.nullable .Never) := by decide
example : ¬ DartType.MoreBottom testEnv (.nullable .Never) .Null := by decide
example : DartType.MoreBottom testEnv (.nullable .Never) (.nullable (.fvar 0)) := by decide
example : ¬ DartType.MoreBottom testEnv (.nullable (.fvar 0)) (.nullable .Never) := by decide
example : DartType.MoreBottom testEnv (.nullable (.fvar 0)) (.nullable (.fvar 1)) := by decide
example : DartType.MoreBottom testEnv (.fvar 0) (.nullable .Never) := by decide
example : ¬ DartType.MoreBottom testEnv (.nullable .Never) (.fvar 0) := by decide
example : DartType.MoreBottom testEnv (.promoted 2 .Never) (.promoted 2 (.fvar 0)) := by decide
example : ¬ DartType.MoreBottom testEnv (.promoted 2 (.fvar 0)) (.promoted 2 .Never) := by decide
example : DartType.MoreBottom testEnv (.promoted 2 .Never) (.fvar 0) := by decide
example : ¬ DartType.MoreBottom testEnv (.fvar 0) (.promoted 2 .Never) := by decide
example : DartType.MoreBottom testEnv (.fvar 0) (.fvar 1) := by decide
example : ¬ DartType.MoreBottom testEnv (.fvar 1) (.fvar 0) := by decide
example : ¬ DartType.MoreBottom testEnv .Object .Object := by decide

end DartLang
