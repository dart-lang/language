# Flow Analysis for Non-nullability

paulberry@google.com, leafp@google.com

This is roughly based on the proposal discussed in
https://docs.google.com/document/d/11Xs0b4bzH6DwDlcJMUcbx4BpvEKGz8MVuJWEfo_mirE/edit.

**Status**: Draft.

## CHANGELOG

2026.12.04
  - Use named-field construction, field access, and `.with(...)` functional
    update notation for `PromotionModel` and `FlowModel`, and named parameters
    for `conservativeJoin`.
  - Use set notation consistently for `tested` and for the variable sets passed
    to `conservativeJoin`, and standardize references to `FlowModel.reachable`.

2026.10.28
  - Specify local variable declarations without initializers, and blocks.
  - Clarify that `promotionInfo` may retain entries for variables that have gone
    out of scope.

2026.10.04
  - Specify the existing behavior of flow analysis for closures (function
    expressions, local function declarations, and `late` variable
    initializers), `await` expressions, and `yield` and `yield*` statements,
    including the known unsoundness described in
    https://github.com/dart-lang/language/issues/4779, and the further
    unsoundness that shared-memory multithreading would introduce
    (https://github.com/dart-lang/language/issues/4778).
  - Update the description of `for (x in E)` loops to match the existing
    behavior, in which the implicit assignment to `x` is not part of the loop's
    conservative join (see https://github.com/dart-lang/sdk/issues/42653).
  - Rename `capturedIn` to `writeCapturedIn`, to make clear that it only
    includes variables that are assigned inside closures, not variables that
    are merely read.
  - Correct the description of `for`-`in` loops to pop the reachability stack
    entry they push (`unsplit`), and to coerce the element type when assigning
    to the loop variable. Correct the definition of `writeCapturedIn` to include
    assignments in `late` variable initializers.
  - Explain why the cases of a `switch` statement are considered recurrent.
  - Document three known soundness bugs in the existing behavior:
    `for (x in E)` loops ignore `break` statements
    (https://github.com/dart-lang/sdk/issues/64465), `await for` loops don't
    discard promotions in closures
    (https://github.com/dart-lang/sdk/issues/64466), and the initializer of a
    non-`final` `late` variable can run re-entrantly and overwrite a promoted
    value (https://github.com/dart-lang/language/issues/4795).

2020.06.29
  - Fix handling of variables that are write captured in loops, switch
    statements, and try-blocks (such variables should be conservatively assumed
    to be captured).

2020.06.02
  - Specify the interaction between downwards inference and promotion/demotion.

2020.01.16
  - Modify `restrictV` to make a variable definitely assigned in a try block or
    a finally block definitely assigned after the block.
  - Clarify that initialization promotion does not apply to formal parameters.

## Summary

This defines the local analysis (within function and method bodies) that
underlies type promotion, definite assignment analysis, and reachability
analysis.

## Motivation

The Dart language spec requires type promotion analysis to determine when a
local variable is known to have a more specific type than its declared type.  We
believe additional enhancement is necessary to support NNBD (“non-nullability by
default”) including but not limited to
the
[Enhanced Type Promotion]( https://github.com/dart-lang/language/blob/master/working/enhanced-type-promotion/feature-specification.md) proposal
(see [tracking issue](https://github.com/dart-lang/language/issues/81)).

For example, we should be able to handle these situations:

```dart
int stringLength1(String? stringOrNull) {
  return stringOrNull.length; // error stringOrNull may be null
}

int stringLength2(String? stringOrNull) {
  if (stringOrNull != null) return stringOrNull.length; // ok
  return 0;
}
```

The language spec also requires a small amount of reachability analysis,
to ensure control flow does not reach the end of a switch case.
To support NNBD a more complete form of reachability analysis is necessary to detect
when control flow “falls through” to the end of a function body and an implicit `return null;`,
which would be an error in a function with a non-nullable return type.
This would include but not be limited to the existing
[Define 'statically known to not complete normally'](https://github.com/dart-lang/language/issues/139)
proposal.

For example, we should correctly detect this error situation:

```dart
int stringLength3(String? stringOrNull) {
  if (stringOrNull != null) return stringOrNull.length;
} // error implied null return value

int stringLength4(String? stringOrNull) {
  if (stringOrNull != null) {
    return stringOrNull.length;
  } else {
    return 0;
  }
} // ok!
```

Finally, to support NNBD, we believe definite assignment analysis should be
added to the spec, so that a user is not required to initialize non-nullable
local variables if it can be proven that they will be assigned a non-null value
before being read.


## Terminology and Notation

We use the generic term *node* to denote an expression, statement, top level
function, method, constructor, or field.  We assume that all nodes are labelled
uniquely in some unspecified fashion such that mappings can be maintained from
nodes to the results of flow analysis.

The flow analysis assumes that the set of variables which are assigned in any
given node has been pre-computed, and can be queried by a predicate **Assigned**
such that for a node `N` and a variable `v`, **Assigned**(`N`, `v`) is true iff
`N` syntactically contains an assignment to `v` (regardless of reachability of
that assignment).

### Basic data structures


- Maps
  - We use the notation `{x: PM1, y: PM2}` to denote a map associating the
    key `x` with the value `PM1`, and the key `y` with the value `PM2`.
  - We use the notation `PI[x -> PM]` to denote the map which maps every key
    in `PI` to its corresponding value in `PI` except `x`, which is mapped to
    `PM` in the new map (regardless of any value associated with it in `PI`).

- Lists
  - We use the notation `[a, b]` to denote a list containing elements `a` and
    `b`.
  - We use the notation `l₁ ++ l₂` to denote the concatenation of lists.

    _For example, `l ++ [a]` means the list beginning with all the elements of
    `l` and followed by `a`._
  - We use the notation `l.length` to denote the number of elements in a
    list. If `l` is a list `v₀, ..., vₙ₋₁`, then `l.length = n`. _Length
    satisfies that `[].length = 0`, `[v].length = 1`, and `(l₁ ++ l₂).length =
    l₁.length + l₂.length`._
  - We use the notation `l[k]` for a single element of a list where `k` is an
    integer so that if `l = [v₀, ... vₙ₋₁]`, and `0 ≤ k < n`, then `l[k] =
    vₖ`. _This operation satisfies that `(l₁ ++ l₂)[k]` is `l₁[k]` if `0 ≤ k <
    l₁.length` and `l₂[k - l₁.length]` if `l₁.length ≤ k < l₁.length +
    l₂.length`._
  - We use the notation `subseq(l₁, l₂)` to denote that `l₁` is a subsequence of
    `l₂`. That is, `l₁ = [l₂[k₀], l₂[k₁], ... l₂[kₙ₋₁]]` for some `k₀ < k₁ <
    ... < kₙ₋₁`. _Note that subsequences need not be contiguous._

- Stacks
  - We use the notation `push(s, x)` to mean pushing `x` onto the top of the
    stack `s`.
  - We use the notation `pop(s)` to mean the stack that results from removing
    the top element of `s`.  If `s` is empty, the result is undefined.
  - We use the notation `top(s)` to mean the top element of the stack `s`.  If
    `s` is empty, the result is undefined.
  - Informally, we also use `t ++ [a]` to describe a stack `s` such that
    `top(s)` is `a` and `pop(s)` is `t`.

- Sets
  - We use the notation `{a, b}` to denote a set containing elements `a` and
    `b`, and `{}` to denote the empty set.
  - We use the notation `s₁ ∪ s₂`, `s₁ ∩ s₂`, and `s₁ ∖ s₂` to denote set
    union, intersection, and difference, respectively.

- Structures
  - For a named structure `S` with fields `f₁, ..., fₙ`, we use the notation
    `S(f₁: v₁, ..., fₙ: vₙ)` to construct an instance whose field `fᵢ` has
    value `vᵢ`.
  - We use the notation `x.f` to access the value of field `f` of a structure
    `x`.
  - We use the notation `x.with(f₁: v₁, ..., fₖ: vₖ)` to denote a copy of
    structure `x` in which each listed field `fᵢ` is replaced with `vᵢ` and all
    other fields keep their values from `x`.

### Strict subtyping

A type `T` is said to be a _strict subtype_ of `U` (denoted `T <<: U`), iff `T
<: U` and not `U <: T`.

The strict subtyping relation is irreflexive (`¬ T <<: T`), asymmetric (`¬(T <<:
U ∧ U <<: T)`), and transitive (`T <<: U ∧ U <<: V ⇒ T <<: V`).

### Promotion chains

A list of types `c` is called a _promotion chain_ iff, for all
`0 ≤ i < c.length - 1`, `c[i + 1] <<: c[i]`.

_We will use promotion chains to represent the state of a variable that has been
promoted zero or more times (e.g. via an `is` test). We require `c[i + 1] <<:
c[i]` to ensure that each successive promotion is a refinement of the previous
one, which helps make the promotion behavior predictable._

Equivalently, `c` is a promotion chain iff, for all `0 ≤ i < j < c.length`,
`c[j] <<: c[i]`. This follows from transitivity of `<<:`.

Consequently, any subsequence of a promotion chain is also a promotion
chain. _This fact will be used to prove that the `join` operation (defined
below) produces a valid promotion chain._

A promotion chain `c` is said to be _strictly bounded by_ `T` iff `[T]++c` is
also a promotion chain.

#### Joining of promotion chains

The _join of promotion chains_ `c₁` and `c₂`, denoted `join(c₁, c₂)`, is the
greatest common subsequence of `c₁` and `c₂`.

_Note: because all types in a promotion chain are ordered by strict subtyping
(`<<:`), any types shared between `c₁` and `c₂` must appear in the exact same
relative order in both chains. Therefore, the greatest common subsequence is
unique (and contains all types present in both chains)._

_Since `join(c₁, c₂)` is a subsequence of `c₁`, it is a promotion chain._

_We will use the join operation to combine the promotion chains at the point
where two separate control flow paths rejoin (e.g., at the end of an `if`
statement). Informally, the join keeps exactly those promotions that are present
on both conrol flow paths._

The `join` relation is idempotent, commutative, and associative.

_See https://github.com/dart-lang/language/issues/4757 for the discussion that
motivated this definition._

### Models

A *promotion model* is a structure `PromotionModel` representing what is
statically known to the flow analysis about the state of a variable at a given
point in the source code, with the following fields:

- `declaredType` is the type assigned to the variable at its declaration site
  (either explicitly or by type inference).

- `promotionChain` is the variable's promotion chain. This is a list of types
  that the variable has been promoted to, with the final type in the list being
  the current promoted type of the variable. It is always strictly bounded by
  `declaredType`.

- `tested` is a set of types which are considered "of interest" for the purposes
  of promotion, generally because the variable in question has been tested
  against the type on some path in some way.

- `assigned` is a boolean value indicating whether the variable has definitely
  been assigned at the given point in the source code.  When `assigned` is
  true, we say that the variable is _definitely assigned_ at that point.

- `unassigned` is a boolean value indicating whether the variable has
  definitely not been assigned at the given point in the source code.  When
  `unassigned` is true, we say that the variable is _definitely unassigned_ at
  that point.  (Note that a variable cannot be both definitely assigned and
  definitely unassigned at any location).

- `writeCaptured` is a boolean value indicating whether a closure or an unevaluated
  late variable initializer might exist at the given point in the source code,
  which could potentially write to the variable.  Note that for purposes of
  write captures performed by a late variable initializer, we only consider
  variable writes performed within the initializer expression itself; a late
  variable initializer is not per se considered to write to the late variable
  itself.

A *flow model* is a structure `FlowModel` representing what is statically known
to flow analysis about the state of the program at a given point in the source
code, with the following fields:

- `reachable` is a stack of boolean values modeling the reachability of the
  given point in the source code.  The `i`th element of the stack (counting from
  the top of the stack) encodes whether the `i-1`th enclosing control flow split
  is reachable from the `ith` enclosing control flow split (or when `i` is 0,
  whether the current program point is reachable from the enclosing control flow
  split).  So if the bottom element of `reachable` is `false`, then the current
  program point is definitively known by flow analysis to be unreachable from
  the first enclosing control flow split.  If it is `true`, then the analysis
  cannot eliminate the possibility that the given point may be reached by some
  path.  Each other element of the stack models the same property, starting from
  some control flow split between the start of the program and the current node,
  and treating the entry to the program as the initial control flow split.  The
  true reachability of the current program point then is the conjunction of the
  elements of the `reachable` stack, since each element of the stack models the
  reachability of one control flow split from its enclosing control flow split.

- `promotionInfo` is a mapping from variables to their associated *promotion
  model*s. It has an entry for every variable in scope at the given point. _It
  may also have entries for variables that have gone out of scope (see
  **Block**, below), but nothing can refer to those variables, so they don't
  affect the analysis._

The following functions associate flow models to nodes:

- `before(N)`, where `N` is a statement or expression, represents the *flow
  model* just prior to execution of `N`.

- `after(N)`, where `N` is a statement or expression, represents the *flow
  model* just after execution of `N`, assuming that `N` completes normally
  (i.e. does not throw an exception or perform a jump such as `return`, `break`,
  or `continue`).

- `true(E)`, where `E` is an expression, represents the *flow model* just after
  execution of `E`, assuming that `E` completes normally and evaluates to `true`.

- `false(E)`, where `E` is an expression, represents the *flow model* just after
  execution of `E`, assuming that `E` completes normally and evaluates to `false`.

- `assignedIn(S)`, where `S` is a `do`, `for`, `switch`, or `while` statement,
  or a `for` element in a collection, represents the set of variables assigned
  to in the recurrent part of `S`, not counting initializations of variables at
  their declaration sites.  The "recurrent" part of `S` is defined as:
  - If `S` is a `do` or `while` statement, the entire statement `S`.
  - If `S` is a `for` statement or a `for` element in a collection, whose
    `forLoopParts` take the form of a traditional for loop, all of `S` except
    the `forInitializerStatement`.
  - If `S` is a `for` statement or a `for` element in a collection, whose
    `forLoopParts` take the form of a for-in loop, the body of `S`.  A loop of
    the form `for (var x in ...) ...` is not considered to assign to `x`
    (because `var x in ...` is considered an initialization of `x` at its
    declaration site). In a loop `S` of the form `for (x in ...) ...` (where
    `x` is declared elsewhere in the function), the implicit assignment to `x`
    is not considered part of the body, so it doesn't contribute to
    `assignedIn(S)`; instead, it is accounted for separately at the start of
    each iteration (see **for each statement** below). _It does contribute to
    `assignedIn` of any enclosing statement whose recurrent part contains `S`.
    And if the body itself assigns to `x`, then `x` is in `assignedIn(S)`._
  - If `S` is a `switch` statement, all of `S` except the switch `expression`.
    _The cases of a `switch` statement are considered recurrent because a
    `continue` statement can transfer control to a labeled case. Accordingly,
    `assignedIn(S)` and `writeCapturedIn(S)` are only used for a `switch`
    statement whose cases include a label (see **switch statement** below)._

- `writeCapturedIn(S)`, where `S` is a `do`, `for`, `switch`, or `while`
  statement, represents the union of `assignedIn(C)` over all closures `C` (see
  below) in the recurrent part of `S`, where the "recurrent" part of `S` is
  defined as in `assignedIn`, above.

Note that `true` and `false` are defined for all expressions regardless of their
static types.

A *closure* is a function expression, a local function declaration, or the
initializer expression of a `late` local variable. _A `late` variable
initializer is treated as a closure because it is not evaluated when the
declaration is reached, but at some later time, when the variable is first
read; in effect, `late x = E;` behaves like `var x = LAZY_MAGIC(() => E);`,
where `LAZY_MAGIC` creates a thunk that is evaluated on first read._ The *body*
of a closure is the function body (for a function expression or local function
declaration) or the initializer expression itself (for a `late` variable
initializer).

The *flow analysis root* is the top level function, method, constructor, or
field declaration being analyzed (see [Flow analysis](#flow-analysis)). The
following sets are defined for closures and flow analysis roots:

- `assignedIn(C)`, where `C` is a closure, represents the set of variables
  declared outside of `C` that are assigned to anywhere inside `C` (including
  inside closures nested in `C`), not counting initializations of variables at
  their declaration sites.

- `readIn(C)`, where `C` is a closure, represents the set of variables declared
  outside of `C` that are read anywhere inside `C` (including inside closures
  nested in `C`).

- `assignedAnywhere` represents the set of variables assigned to anywhere in
  the flow analysis root (including inside closures), not counting
  initializations of variables at their declaration sites. _This set includes
  a variable `x` that is assigned only by the implicit assignment in a loop `S`
  of the form `for (x in ...) ...`, even though that assignment doesn't
  contribute to `assignedIn(S)`._

- `writeCapturedAnywhere` represents the set of variables `v` such that `v` is
  in `assignedIn(C)` for some closure `C` in the flow analysis root. _In other
  words, it is the set of variables that are assigned inside a closure in which
  they are not declared._

We also make use of the following auxiliary functions:

- `joinPM(PM1, PM2)`, where `PM1` and `PM2` are promotion models, represents the
  union of two promotion models. It is defined as `PromotionModel(declaredType:
  d, promotionChain: p, tested: s, assigned: a, unassigned: u, writeCaptured:
  c)` where:
  - `d = PM1.declaredType = PM2.declaredType`
    - Note that all models must agree on the declared type of a variable.
  - `p = join(PM1.promotionChain, PM2.promotionChain)`
  - `s = PM1.tested ∪ PM2.tested`
    - The set of tested types is the union of the tested types on either path.
  - `a = PM1.assigned && PM2.assigned`
    - A variable is definitely assigned in the join of two models iff it is
      definitely assigned in both.
  - `u = PM1.unassigned && PM2.unassigned`
    - A variable is definitely unassigned in the join of two models iff it is
      definitely unassigned in both.
  - `c = PM1.writeCaptured || PM2.writeCaptured`
    - A variable is write captured in the join of two models iff it is write
      captured in either.

- `split(M)`, where `M` is a flow model, produces a flow model for program nodes
  inside of a control flow split. It is defined as `M.with(reachable:
  push(M.reachable, true))`.

- `unsplit(M)`, where `M` is a flow model whose `M.reachable` is of the form `s
  ++ [n1, n0]`, is defined as `M.with(reachable: s ++ [n0 && n1])`. This
  collapses the top two elements of `M.reachable` into a single boolean which
  conservatively summarizes the reachability information present in `M`.

- `unsplitTo(r0, M)` is defined recursively as follows:
  - If `r0` and `M.reachable` have the same length, then `unsplitTo(r0, M) = M`.
  - Otherwise, `unsplitTo(r0, M) = unsplitTo(r0, unsplit(M))`.
  - _In other words, the effect of `unsplitTo(r0, M)` is to perform `unsplit()`
    on `M` exactly the number of times necessary to cause the length of
    `M.reachable` to match that of `r0`._

- `join(M1, M2)`, where `M1` and `M2` are flow models, represents the union of
  two flow models. It is defined as `FlowModel(reachable: r, promotionInfo: PI)`
  where:
  - `pop(M1.reachable) = pop(M2.reachable) = r0` for some `r0`
  - `r = push(r0, top(M1.reachable) || top(M2.reachable))`
  - `PI` is the map which maps each variable `v` in the domain of both
    `M1.promotionInfo` and `M2.promotionInfo` to `joinPM(M1.promotionInfo(v),
    M2.promotionInfo(v))`. Note that any variable which is in the domain of only
    one of the two is dropped, since it is no longer in scope.

  _We expect the `join` and `joinPM` combinators to be commutative and
  associative, but we don't rely on this for the soundness of the algorithm._

  For brevity, we will sometimes extend `join` to more than two arguments in the
  obvious way.  For example, `join(M1, M2, M3)` represents `join(join(M1, M2),
  M3)`, and `join(S)`, where S is a set of models, denotes the result of folding
  all models in S together using `join`.

  Simiarly, if L is a non-empty list of flow models, `join(...L)` represents the
  result of folding the list using `join`.

- `rebasePromotedTypes(basePromotions, newPromotions)`, where `basePromotions`
  and `newPromotions` are promotion chains, computes a promotion chain
  containing promotions from both `basePromotions` and `newPromotions`,
  discarding promotions if necessary to avoid violating the promotion chain
  requirement. It is defined as follows:
  - If `basePromotions` is empty, then `rebasePromotedTypes(basePromotions,
    newPromotions) = newPromotions`.
  - Otherwise:
    - Let `T2` be the last type in `basePromotions`.
    - Let `newPromotions'` be a promotion chain obtained by deleting any
      elements `T` from `newPromotions` that do not satisfy `T <: T2`.
    - Let `rebasePromotedTypes(basePromotions, newPromotions) =
      basePromotions ++ newPromotions'`.

  _The reason `rebasePromotedTypes` is asymmetric is that it is used in
  asymmetric situations. For example, when analyzing a `try`/`finally`
  statement, `basePromotions` contains the promotions from the end of the `try`
  block and `newPromotions` contains the promotions from the end of the
  `finally` block. Hence, to compute the promotion chain after the
  `try`/`finally` block, the promotions from `basePromotions` should be applied
  first, followed by any promotions from `newPromotions` that do not violate the
  promotion chain requirement._

- `attachFinally(afterTry, beforeFinally, afterFinally)`, where `afterTry`,
  `beforeFinally`, and `afterFinally` are flow models, represents the state of
  the program after a `try/finally` statement, where `afterTry` is the state
  after the `try` block, `beforeFinally` is the state before the `finally`
  block, and `afterFinally` is the state after the `finally` block. It is
  defined as `FlowModel(reachable: r, promotionInfo: PI)`, where:
  - Let `r` be defined as follows:
    - If `top(afterFinally.reachable)` is `true`, then let `r =
      afterTry.reachable`. _If the `finally` block does not unconditionally
      exit, then the reachability behavior of the `try/finally` statement as a
      whole is the same as that of the `try` block._
    - Otherwise, let `r = push(pop(afterTry.reachable), false)`. _If the
      `finally` block unconditionally exits, then the `try/finally` statement as
      a whole unconditionally exits._
  - Let `PI` be the map which maps each variable `v` in the domain of either
    `afterTry.promotionInfo` or `afterFinally.promotionInfo` as follows:
    - If `v` is in the domain of `afterTry.promotionInfo` but not
      `afterFinally.promotionInfo`, then `PI(v) = afterTry.promotionInfo(v)`.
    - If `v` is in the domain of `afterFinally.promotionInfo` but not
      `afterTry.promotionInfo`, then `PI(v) = afterFinally.promotionInfo(v)`.
    - If `v` is in the domain of both `afterTry.promotionInfo` and
      `afterFinally.promotionInfo`, then `PI(v) =
      attachFinallyPM(afterTry.promotionInfo(v),
      beforeFinally.promotionInfo(v), afterFinally.promotionInfo(v))`. _Note
      that if `v` is in the domain of both `afterTry.promotionInfo` and
      `afterFinally.promotionInfo`, it must have been declared before the
      `try/finally` statement, therefore it must also be in the domain of
      `beforeFinally.promotionInfo`._

- `attachFinallyPM(afterTry, beforeFinally, afterFinally)`, where `afterTry`,
  `beforeFinally`, and `afterFinally` are promotion models, represents the state
  of a promotion model after a `try/finally` statement, where `afterTry` is the
  state after the `try` block, `beforeFinally` is the state before the `finally`
  block, and `afterFinally` is the state after the `finally` block. It is
  defined as `PromotionModel(declaredType: d, promotionChain: p, tested: s,
  assigned: a, unassigned: u, writeCaptured: c)`, where:
  - Let `d = afterFinally.declaredType`. _A variable's declared type cannot
    change. Therefore, `afterTry.declaredType = beforeFinally.declaredType =
    afterFinally.declaredType`, so it is safe to simply pick
    `afterFinally.declaredType`._
  - Let `p` be determined as follows:
    - If the variable's value might have been changed by the `finally` block
      (_TODO(paulberry): specify precisely how this is determined_), then `p =
      afterFinally.promotionChain`. _Promotions from the `try` block aren't
      necessarily valid, so only promotions from the `finally` block are kept._
    - Otherwise, `p = rebasePromotedTypes(afterTry.promotionChain,
      afterFinally.promotionChain)`.
  - Let `s = afterFinally.tested`. _The `finally` block inherited all tests from
    the `try` block, so `afterFinally.tested` contains all relevant tested
    types._
  - Let `a = afterTry.assigned || afterFinally.assigned`. _The variable is
    definitely assigned if it was definitely assigned in either the `try` or the
    `finally` block._
  - Let `u = afterFinally.unassigned`. _The `finally` block inherited the
    `unassigned` state from the `try` block, so `afterFinally.unassigned`
    already accounts for assignments in both the `try` and `finally` blocks._
  - Let `c = afterFinally.writeCaptured`. _The `finally` block inherited the
    `writeCaptured` state from the `try` block, so `afterFinally.writeCaptured`
    already accounts for write captures in both the `try` and `finally` blocks._

- `unreachable(M)` represents the model corresponding to a program location
  which is unreachable, but is otherwise modeled by flow model `M`. It is
  defined as `M.with(reachable: push(pop(M.reachable), false))`.

- `conservativeJoin(M, written: written, writeCaptured: writeCaptured)`
  represents a conservative approximation of the flow model that could result
  from joining `M` with a model in which variables in `written` might have been
  written to and variables in `writeCaptured` might have been write-captured.
  It is defined as `M.with(promotionInfo: PI)` where `PI` is the map such that,
  for each variable `v` in the domain of `M.promotionInfo`:
  - Let `PM0 = M.promotionInfo(v)`.
  - If `writeCaptured` contains `v`, then `PI(v) = PM0.with(promotionChain: [],
    unassigned: false, writeCaptured: true)`.
  - Otherwise, if `written` contains `v`, then `PI(v) = PM0.with(promotionChain:
    [], unassigned: false)`.
  - Otherwise, `PI(v) = PM0`.

- `inheritTestedPM(PM1, PM2)`, where `PM1` and `PM2` are promotion models,
  represents a modification of `PM1` to include any additional types of interest
  from `PM2`. It is defined as `PM1.with(tested: PM1.tested ∪ PM2.tested)`.

- `inheritTested(M1, M2)`, where `M1` and `M2` are flow models, represents a
  modification of `M1` to include any additional types of interest from `M2`. It
  is defined as `M1.with(promotionInfo: PI)` where `PI` is the map which maps
  each variable `v` in the domain of both `M1.promotionInfo` and
  `M2.promotionInfo` to `inheritTestedPM(M1.promotionInfo(v),
  M2.promotionInfo(v))`, and maps each variable in the domain of
  `M1.promotionInfo` but not `M2.promotionInfo` to `M1.promotionInfo(v)`.


### Promotion

Promotion policy is defined by the following operations on flow models.

We say that the **current type** of a variable `x` in promotion model `PM` is
`S` where:
  - `PM.promotionChain = l ++ [S]`, or (`PM.promotionChain = []` and
    `PM.declaredType = S`).

Policy:
  - We say that at type `T` is a type of interest for a variable `x` in a set of
    tested types `tested` if `tested` contains a type `S` such that `T` is `S`,
    or `T` is **NonNull(`S`)**.

  - We say that a variable `x` is promotable via type test with type `T` given
    promotion model `PM` if
    - `PM.writeCaptured` is `false`
    - and `S` is the current type of `x` in `PM`
    - and not `S <: T`
    - and `T <: S` or (`S` is `X extends R` and `T <: R`) or (`S` is `X & R` and
      `T <: R`)

Definitions:

- `demote(promotionChain, written)`, is a subsequence of `promotionChain` which
  contains every element `T` where `written <: T`. _In effect, this removes any
  type promotions that are no longer valid after the assignment of a value of
  type `written`._
  - _Note that if `promotionChain` is strictly bounded by `T`, it follows that
    `demote(promotionChain, written)` is also strictly bounded by `T`._

- `toi_promote(declared, promotionChain, tested, written)`, where `declared` and
  `written` are types satisfying `written <: declared`, `promotionChain` is
  strictly bounded by `declared`, and all types `T` in `promotionChain` satisfy
  `written <: T`, is the promotion chain `newPromotionChain`, defined as
  follows. _("toi" stands for "type of interest".)_
  - Let `provisionalType` be the last type in `promotionChain`, or `declared` if
    `promotionChain` is empty. _(This is the type of the variable after
    demotions, but before type of interest promotion.)_
    - _Since the last type in a promotion chain is a subtype of all the others,
      it follows that all types `T` in `promotionChain` satisfy `provisionalType
      <: T`._
  - If `written` and `provisionalType` are the same type, then
    `newPromotionChain` is `promotionChain`. _(No type of interest promotion is
    necessary in this case.)_
  - Otherwise _(when `written` is not `provisionalType`)_, let `p1` be a set
    containing the following types:
    - **NonNull**(`declared`), if it is not the same as `declared`.
    - For each type `T` in the `tested` set:
      - `T`
      - **NonNull**(`T`)

    _The types in `p1` are known as the types of interest._
  - Let `p2` be the set `p1 ∖ { provisionalType }` _(where `∖` denotes set
    difference)_.
  - If the `written` type is in `p2` then `newPromotionChain` is
    `promotionChain ++ [written]`. _Writing a value whose static type is a
    type of interest promotes to that type._
    - _By precondition, `written <: declared` and `written <: T` for all types
      in `promotionChain`. Therefore, `newPromotionChain` satisfies the
      definition of a promotion chain, and is strictly bounded by `declared`._
  - Otherwise _(when `written` is not in `p2`)_:
    - Let `p3` be the set of all types `T` in `p2` such that `written <: T <:
      provisionalType`.
    - If `p3` contains exactly one type `T` that is a subtype of all the others,
      then `promoted` is `promotionChain ++ [T]`. _Writing a value whose static
      type is a subtype of a type of interest promotes to that type of interest,
      provided there is a single "best" type of interest available to promote
      to._
      - _Since `T <: provisionalType <: declared`, and all types `U` in
        `promotionChain` satisfy `provisionalType <: U`, it follows that all
        types `U` in `promotionChain` satisfy `T <: U`. Therefore
        `newPromotionChain` satisfies the definition of a promotion chain, and
        is strictly bounded by `declared`._
    - Otherwise, `newPromotionChain` is `promotionChain`. _If there is no single
      "best" type of interest to promote to, then no type of interest promotion
      is done._

- `assign(x, E, M)` where `x` is a local variable, `E` is an expression of
  inferred type `T` (which must be a subtype of `x`'s declared type), and `M` is
  the flow model for `E`, is defined to be `M.with(promotionInfo:
  M.promotionInfo[x -> PM])` where:
  - Let `PM0 = M.promotionInfo(x)`.
  - If `PM0.writeCaptured` is `true`, then:
    - `PM = PM0.with(assigned: true, unassigned: false)`.
  - Otherwise:
    - Let `written = T`.
    - Let `promotionChain' = demote(PM0.promotionChain, written)`.
    - Let `promotionChain'' = toi_promote(PM0.declaredType, promotionChain',
      PM0.tested, written)`.
      - _The preconditions for `toi_promote` are satisfied because:_
        - _`demote` deletes any elements from `PM0.promotionChain` that do not
          satisfy `written <: T`, therefore every element of `promotionChain'`
          satisfies `written <: T`._
        - _`written = T` and `T` is a subtype of `x`'s declared type, therefore
          `written <: PM0.declaredType`._
    - Then `PM = PM0.with(promotionChain: promotionChain'', assigned: true,
      unassigned: false)`.

- `stripParens(E1)`, where `E1` is an expression, is the result of stripping
  outer parentheses from the expression `E1`.  It is defined to be the
  expression `E3`, where:
  - If `E1` is a parenthesized expression of the form `(E2)`, then `E3` =
    `stripParens(E2)`.
  - Otherwise, `E3` = `E1`.

- `equivalentToNull(T)`, where `T` is a type, indicates whether `T` is
  equivalent to the `Null` type.  It is defined to be true if `T <: Null` and
  `Null <: T`; otherwise false.

- `promote(E, T, M)` where `E` is an expression, `T` is a type which it may be
  promoted to, and `M` is the flow model in which to promote, is defined to be
  `M3`, where:
  - If `stripParens(E)` is not a promotion target, then `M3` = `M`
  - If `stripParens(E)` is a promotion target `x`, then
    - Let `PM = M.promotionInfo(x)`
    - If `x` is not promotable via type test to `T` given `PM`, then `M3` = `M`
    - Else
      - Let `S` be the current type of `x` in `PM`
      - If `T <: S` then let `T1` = `T`
      - Else if `S` is `X extends R` then let `T1` = `X & T`
      - Else If `S` is `X & R` then let `T1` = `X & T`
      - Else `x` is not promotable (shouldn't happen since we checked above)
      - Let `PM2 = PM.with(promotionChain: PM.promotionChain ++ [T1], tested:
        PM.tested ∪ {T})`
      - Let `M2 = M.with(promotionInfo: M.promotionInfo[x -> PM2])`
      - If `T1 <: Never` then `M3` = `unreachable(M2)`, otherwise `M3` = `M2`
- `promoteToNonNull(E, M)` where `E` is an expression and `M` is a flow model is
  defined to be `promote(E, T, M)` where `T0` is the type of `E`, and `T` is
  **NonNull(`T0`)**.
- `factor(T, S)` where `T` and `S` are types defines the "remainder" of `T` when
  `S` has been removed from consideration by an instance check.  It is defined
  as follows:
  - If `T <: S` then `Never`
  - Else if `T` is `R?` and `Null <: S` then `factor(R, S)`
  - Else if `T` is `R?` then `factor(R, S)?`
  - Else if `T` is `R*` and `Null <: S` then `factor(R, S)`
  - Else if `T` is `R*` then `factor(R, S)*`
  - Else if `T` is `FutureOr<R>` and `Future<R> <: S` then `factor(R, S)`
  - Else if `T` is `FutureOr<R>` and `R <: S` then `factor(Future<R>, S)`
  - Else `T`

#### Interactions between downwards inference and promotion

Given an assignment (or composite assignment) `x = E` where `x` has current type
`S` (possibly the result of promotion), inference and promotion interact as
follows.
  - Inference for `E` is done as usual, using `S` as the downwards typing
    context.  All reference to `x` within `E` are treated as having type `S` as
    usual.
  - Let `T` be the resulting inferred type of `E`.
  - The assignment is treated as an assignment of an expression of type `T` to a
    variable of type `S`, with the usual promotion, demotion and errors applied.

## Flow analysis

The flow model pass is initiated by visiting the top level function, method,
constructor, or field declaration to be analyzed.

### Expressions

Analysis of an expression `N` assumes that `before(N)` has been computed, and
uses it to derive `after(N)`, `true(N)`, and `false(N)`.

If `N` is an expression, and the following rules specify the values to be
assigned to `true(N)` and `false(N)`, but do not specify the value for
`after(N)`, then it is by default assigned as follows:
  - `after(N) = join(true(N), false(N))`.

If `N` is an expression, and the following rules specify the value to be
assigned to `after(N)`, but do not specify values for `true(N)` and `false(N)`,
then they are all assigned the same value as `after(N)`.


- **Variable or getter**: If `N` is an expression of the form `x`
  where the type of `x` is `T` then:
  - If `T <: Never` then:
    - Let `after(N) = unreachable(before(N))`.
  - Otherwise:
    - Let `after(N) = before(N)`.

- **True literal**: If `N` is the literal `true`, then:
  - Let `true(N) = before(N)`.
  - Let `false(N) = unreachable(before(N))`.

- **False literal**: If `N` is the literal `false`, then:
  - Let `true(N) = unreachable(before(N))`.
  - Let `false(N) = before(N)`.

- TODO(paulberry): list, map, and set literals.

- **other literal**: If `N` is some other literal than the above, then:
  - Let `after(N) = before(N)`.

- **throw**: If `N` is a throw expression of the form `throw E1`, then:
  - Let `before(E1) = before(N)`.
  - Let `after(N) = unreachable(after(E1))`

- **Local-variable assignment**: If `N` is an expression of the form `x = E1`
  where `x` is a local variable, then:
  - Let `before(E1) = before(N)`.
  - Let `E1'` be the result of applying type coercion to `E1`, to coerce it to
    the declared type of `x`.
  - Let `after(N) = assign(x, E1', after(E1))`.
    - _Since type coercion to type `T` produces an expression whose static type
      is a subtype of `T`, the precondition of `assign` is satisfied, namely
      that the static type of `E1'` must be a subtype of `x`'s declared type._

- **operator==** If `N` is an expression of the form `E1 == E2`, where the
  static type of `E1` is `T1` and the static type of `E2` is `T2`, then:
  - Let `before(E1) = before(N)`.
  - Let `before(E2) = after(E1)`.
  - If `equivalentToNull(T1)` and `equivalentToNull(T2)`, then:
    - Let `true(N) = after(E2)`.
    - Let `false(N) = unreachable(after(E2))`.
  - Otherwise, if `equivalentToNull(T1)` and `T2` is non-nullable, or
    `equivalentToNull(T2)` and `T1` is non-nullable, then:
    - Let `after(N) = after(E2)`.
    - *Note that now that Dart no longer supports unsound null safety mode, it
      would be sound (and probably preferable) to let `true(N) =
      unreachable(after(E2))` and `false(N) = after(E2)`. This improvement is
      being contemplated as part of
      https://github.com/dart-lang/language/issues/3100.*
  - Otherwise, if `stripParens(E1)` is a `null` literal, then:
    - Let `true(N) = after(E2)`.
    - Let `false(N) = promoteToNonNull(E2, after(E2))`.
  - Otherwise, if `stripParens(E2)` is a `null` literal, then:
    - Let `true(N) = after(E1)`.
    - Let `false(N) = promoteToNonNull(E1, after(E2))`.
  - Otherwise:
    - Let `after(N) = after(E2)`.

  Note that it is tempting to generalize the two `null` literal cases to apply
  to any expression whose type is `Null`, but this would be unsound in cases
  where `E2` assigns to `x`.  (Consider, for example, `(int? x) => x == (x =
  null) ? true : x.isEven`, which tries to call `null.isEven` in the event of a
  non-null input).

- **operator!=** If `N` is an expression of the form `E1 != E2`, it is treated
  as equivalent to the expression `!(E1 == E2)`.

- **instance check** If `N` is an expression of the form `E1 is S` where the
  static type of `E1` is `T` then:
  - Let `before(E1) = before(N)`
  - If `T` is a bottom type, then:
    - Let `true(N) = unreachable(after(E1))`.
    - Let `false(N) = after(E1)`.
  - Otherwise:
    - Let `true(N) = promote(E1, S, after(E1))`
    - Let `false(N) = promote(E1, factor(T, S), after(E1))`

- **negated instance check** If `N` is an expression of the form `E1 is! S`
  where the static type of `E1` is `T` then:
  - Let `before(E1) = before(N)`
  - If `T` is a bottom type, then:
    - Let `true(N) = after(E1)`.
    - Let `false(N) = unreachable(after(E1))`.
  - Otherwise:
    - Let `true(N) = promote(E1, factor(T, S), after(E1))`
    - Let `false(N) = promote(E1, S, after(E1))`

  _Note that flow analysis treats `E1 is! S` the same as the equivalent
  expression `!(E1 is S)`._

- **type cast** If `N` is an expression of the form `E1 as S` where the
  static type of `E1` is `T` then:
  - Let `before(E1) = before(N)`
  - Let `after(N) = promote(E1, S, after(E1))`

- **Conditional expression**: If `N` is a conditional expression of the form `E1
  ? E2 : E3`, then:
  - Let `before(E1) = split(before(N))`.
  - Let `before(E2) = true(E1)`.
  - Let `before(E3) = false(E1)`.
  - Let `after(N) = unsplit(join(after(E2), after(E3)))`.
  - Let `true(N) = unsplit(join(true(E2), true(E3)))`.
  - Let `false(N) = unsplit(join(false(E2), false(E3)))`.

- **If-null**: If `N` is an if-null expression of the form `E1 ?? E2`, where the
  type of `E1` is `T1`, then:
  - Let `before(E1) = before(N)`.
  - Let `M0 = split(after(E1))`.
  - Let `M1 = promoteToNonNull(E1, M0)`.
  - Let `M1'` be defined as follows:
    - If the static type of `E1` is a subtype of `Null` but not a subtype of
      `Object` _(meaning it's `Null` or an equivalent type)_, let `M1' =
      unreachable(M1)`.
    - Otherwise, let `M1' = M1`.
  - Let `before(E2)` be defined as follows:
    - If the static type of `L1` is a non-nullable type, let `before(E2) =
      unreachable(M0)`.
    - Otherwise, let `before(E2) = M0`.
  - Let `after(N) = unsplit(join(after(E2), M1'))`.

- **Shortcut and**: If `N` is a shortcut "and" expression of the form `E1 && E2`,
  then:
  - Let `before(E1) = split(before(N))`.
  - Let `before(E2) = true(E1)`.
  - Let `true(N) = unsplit(true(E2))`.
  - Let `false(N) = unsplit(join(false(E1), false(E2)))`.

- **Shortcut or**: If `N` is a shortcut "or" expression of the form `E1 || E2`,
  then:
  - Let `before(E1) = split(before(N))`.
  - Let `before(E2) = false(E1)`.
  - Let `false(N) = unsplit(false(E2))`.
  - Let `true(N) = unsplit(join(true(E1), true(E2)))`.

- **Binary operator**: All binary operators other than `==`, `&&`, `||`, and
  `??`are handled as calls to the appropriate `operator` method.

- **Null check operator**: If `N` is an expression of the form `E!`, then:
  - Let `before(E) = before(N)`.
  - Let `after(N) = promoteToNonNull(E, after(E))`.

- **Method invocation**: If `N` is an expression of the form `E1.m1(E2)`, then:
  - Let `before(E1) = before(N)`
  - Let `before(E2) = after(E1)`
  - Let `T` be the static return type of the invocation
  - If `T <: Never` then:
    - Let `after(N) = unreachable(after(E2))`.
  - Otherwise:
    - Let `after(N) = after(E2)`.

  TODO(paulberry): handle `E1.m1(E2, E3, ...)`.

TODO: Add missing expressions, handle cascades and left-hand sides accurately

### Statements

- **Expression statement**: If `N` is an expression statement of the form `E` then:
  - Let `before(E) = before(N)`.
  - Let `after(N) = after(E)`.

- **Local variable declaration**: If `N` is a declaration of a single local
  variable `x` with declared type `T` and no initializer expression (for
  example, `T x;`, `final T x;`, or `var x;`, in which case `T` is `dynamic`),
  then:
  - Let `PM = PromotionModel(declaredType: T, promotionChain: [], tested: {},
    assigned: false, unassigned: true, writeCaptured: false)`.
  - Let `after(N) = before(N).with(promotionInfo: before(N).promotionInfo[x ->
    PM])`.

  _The new variable starts out unpromoted, with no types of interest,
  definitely unassigned, and not write captured. If an enclosing scope declares
  a variable with the same name, `x` is nevertheless a different variable, so
  the outer variable's promotion model is unaffected (it simply cannot be
  referenced by name until `x` goes out of scope)._

  _A declaration that declares more than one variable is treated as a sequence
  of declarations, each declaring one of the variables (see **Closures and
  suspensions**, below)._

  TODO(paulberry): handle declarations with initializers.

- **Block**: If `N` is a block of the form `{ S₁ S₂ ... Sₙ }`, then:
  - If `n = 0`, let `after(N) = before(N)`.
  - Otherwise:
    - Let `before(S₁) = before(N)`.
    - For each `i` such that `1 ≤ i < n`, let `before(Sᵢ₊₁) = after(Sᵢ)`.
    - Let `after(N) = after(Sₙ)`.

  _The variables declared in the block go out of scope at its end. Their
  promotion models remain in `after(N)`, but nothing after the block can refer
  to them._

- **Break statement**: If `N` is a statement of the form `break [L];`, then:

  - Let `after(N) = unreachable(before(N))`.

- **Continue statement**: If `N` is a statement of the form `continue [L];` then:

  - Let `after(N) = unreachable(before(N))`.

- **Return statement with value**: If `N` is a statement of the form `return
  E1;` then:
  - Let `before(E) = before(N)`.
  - Let `after(N) = unreachable(after(E))`;

- **Return statement without value**: If `N` is a statement of the form
  `return;` then:
  - Let `after(N) = unreachable(before(N))`;

- **Conditional statement**: If `N` is a conditional statement of the form `if
  (E) S1 else S2` then:
  - Let `before(E) = split(before(N))`.
  - Let `before(S1) = true(E)`.
  - Let `before(S2) = false(E)`.
  - Let `after(N) = unsplit(join(after(S1), after(S2)))`.

- **while statement**: If `N` is a while statement of the form `while
  (E) S` then:
  - Let `before(E) = conservativeJoin(split(before(N)), written: assignedIn(N),
    writeCaptured: writeCapturedIn(N))`.
  - Let `before(S) = true(E)`.
  - Let `r = before(E).reachable`.
  - Let `breakModels` be a list whose first element is `false(E)`, and whose
    remaining elements are `unsplitTo(r, before(B))` for each `break` statement
    `B` that targets `N`.
  - Let `after(N) = inheritTested(unsplit(join(...breakModels)), after(S))`.

- **for statement**: If `N` is a for statement of the form `for (D; [C]; U) S`,
  then:
  - Let `before(D) = before(N)`.
  - Let `M0 = conservativeJoin(split(after(D)), written: assignedIn(N'),
    writeCaptured: writeCapturedIn(N'))`, where `N'` represents the portion of
    the for statement that excludes `D`.
  - Let `before(S)` be defined as follows:
    - If the condition `C` is present, then:
      - Let `before(C) = M0`.
      - Let `before(S) = true(C)`.
    - Otherwise, let `before(S) = M0`.
  - Let `r = before(S).reachable`.
  - Let `continueModels` be a list whose first element is `after(S)`, and whose
    remaining elements are `unsplitTo(r, before(C))` for each `continue`
    statement `C` that targets `N`.
  - Let `before(U) = join(...continueModels)`.
  - Let `M1` be defined as follows:
    - If the condition `C` is present, then let `M1 = false(C)`.
    - Otherwise, let `M1 = unreachable(M0)`.
  - Let `breakModels` be a list whose first element is `M1`, and whose remaining
    elements are `unsplitTo(r, before(B))` for each `break` statement `B` that
    targets `N`.
  - Let `after(N) = inheritTested(unsplit(join(...breakModels)), after(U))`.

- **do while statement**: If `N` is a do while statement of the form `do S while
  (E)` then:
  - Let `before(S) = conservativeJoin(split(before(N)), written: assignedIn(N),
    writeCaptured: writeCapturedIn(N))`.
  - Let `r = before(S).reachable`.
  - Let `continueModels` be a list whose first element is `after(S)`, and whose
    remaining elements are `unsplitTo(r, before(C))` for each `continue`
    statement `C` that targets `N`.
  - Let `before(E) = join(...continueModels)`.
  - Let `breakModels` be a list whose first element is `false(E)`, and whose
    remaining elements are `unsplitTo(r, before(B))` for each `break` statement
    `B` that targets `N`.
  - Let `after(N) = unsplit(join(...breakModels))`.

- **for each statement**: If `N` is a for statement of the form `for (T X in E)
  S`, `for (var X in E) S`, or `for (X in E) S`, then:
  - Let `before(E) = before(N)`
  - Let `M0 = conservativeJoin(split(after(E)), written: assignedIn(N),
    writeCaptured: writeCapturedIn(N))`.
  - Let `before(S)` be defined as follows:
    - If `N` has the form `for (X in E) S`, where `X` is a local variable, then
      let `before(S) = assign(X, E', M0)`, where `E'` is the result of
      applying type coercion to a fictitious expression whose static type is
      the element type of the iteration, to coerce it to the declared type of
      `X`. _The implicit assignment to `X` happens at the start of each
      iteration, so it is applied after the conservative join, and it is not
      included in `assignedIn(N)` (see the definition of `assignedIn`). This
      ensures that code like `if (x is int) for (x in [0]) x.isEven;` is
      accepted. See https://github.com/dart-lang/sdk/issues/42653._
    - Otherwise, let `before(S) = M0`.
  - Let `after(N) = unsplit(join(after(S), M0))`. _Code paths that come from
    `break` statements that target `N` are not included in the join. If `N`
    does not have the form `for (X in E) S`, this is harmless: since `M0` is
    the result of a conservative join, no code path coming from a `break`
    statement that targets `N` can possibly affect the join. But if `N` has
    the form `for (X in E) S`, it is unsound: see
    https://github.com/dart-lang/sdk/issues/64465 for an explanation._

- **switch statement**: If `N` is a switch statement of the form `switch (E)
  {alternatives}` (where each `alternative` is a `switchStatementDefault` or
  `switchStatementCase` construct), then:
  - Let `before(E) = before(N)`.
  - Let `unmatched = split(after(E))`. _Note: the name `unmatched` was chosen
    because a future update is planned that will add support for patterns; in
    this update, `unmatched` will model the program's state in the event that
    the value of `E` has failed to match all of the alternatives seen so far._
  - Let `r = unmatched.reachable`.
  - Collect the `alternatives` into groups, where each alternative is in the
    same group as the following one iff its statement list is empty. _This
    grouping has the property that if any alternative matches, the set of
    statements that will be executed is the last set of statements in the
    group._
  - For each group `G` in `body`:
    - Let `S` be the set of statements in the last alternative of `G`.
    - Let `before(S)` be defined as follows:
      - If any of the alternatives in `G` contains a label, then `before(S) =
        split(conservativeJoin(unmatched, written: assignedIn(N),
        writeCaptured: writeCapturedIn(N)))`.
      - Otherwise, let `before(S) = split(unmatched)`.
  - Let `breakModels` be a list consisting of:
    - For each group `G` in `body`:
      - For each `break` statement `B` in `G` that targets `N`:
        - `unsplitTo(r, before(B))`.
      - If `after(S)` is locally reachable (where `S` be the set of statements
        in the last alternative of `G`):
        - `unsplit(after(S))`.
    - If `N` does not contain a `default:` clause, and the static type of `E` is
      not an always-exhaustive type:
      - `unmatched`
  - Let `after(N)` be defined as follows:
    - If `breakModels` is an empty list, let `after(N) = unreachable(after(E))`.
    - Otherwise, let `after(N) = unsplit(join(...breakModels))`

  TODO(paulberry): update this to account for patterns.

- **try catch**: If `N` is a try statement of the form `try B catches` then:
  - Let `before(B) = split(before(N))`.
  - For each catch block `on Ti Si` in `catches`:
    - Let `before(Si) = conservativeJoin(before(N), written: assignedIn(B),
      writeCaptured: writeCapturedIn(B))`.
  - Let `after(N) = unsplit(join(after(B), after(S0), ..., after(Sk)))`.

- **try finally**: If `N` is a try statement of the form `try B1 finally B2`
  then:
  - Let `before(B1) = before(N)`
  - Let `before(B2) = join(after(B1), conservativeJoin(before(N), written:
    assignedIn(B1), writeCaptured: writeCapturedIn(B1)))`.
  - Let `after(N) = attachFinally(after(B1), before(B2), after(B2))`.
    - _Note: as an optimization, the computation of `attachFinally` may be
      skipped in two circumstances:_
      - _If `before(B2)` and `after(B2)` are identical flow models (meaning
        nothing of consequence to flow analysis occured in `B2`), then `after(N)
        = after(B1)`._
      - _If `before(B1)`, `after(B1)`, and `before(B2)` are identical flow
        models (meaning nothing of consequence to flow analysis happened in
        `B1`), then `after(N) = after(B2)`._

- **try catch finally**: If `N` is a try statement of the form `try B1 catches
  finally B2`, then it is treated as equivalent to the statement `try { try B1
  catches } finally B2`.

### Closures and suspensions

As in the sections above, `N` denotes the expression or statement being
analyzed, and the rules specify `after(N)` in terms of `before(N)`. A local
variable declaration that declares more than one variable (for example, `late
int x = e1, y = e2;`) is treated as a sequence of declarations, each declaring
one of the variables.

The body of a closure is analyzed at the point where flow analysis visits the
closure, even though it executes later (possibly many times, or not at all).
For a local function declaration, this is the point of the declaration; for a
`late` variable initializer, it is the point of the variable declaration. For
a function expression, this is ordinarily the point where the expression
appears in the source code. However, if the function expression is a function
literal argument of an invocation (as defined in [horizontal inference][]),
then it is analyzed after the invocation's other arguments that are not
function literals, in an order determined by [horizontal inference][].

[horizontal inference]: ../../accepted/2.18/horizontal-inference/feature-specification.md

- **Closure**: If `N` is a function expression or a local function
  declaration, let `C` be `N`, and let `B` be the body of `C` (either a block
  body or an `=>` body). If `N` is a declaration of a `late` local variable
  with an initializer expression `E`, let `C` and `B` both be `E`. Then:
  - Let `M = conservativeJoin(before(N), written: {}, writeCaptured:
    assignedIn(C))`. _Once `C` has been created, it might be invoked at any
    time, and so any variable that `C` assigns to might change at any time.
    Therefore, those variables are write captured from this point on._
  - Let `before(B) = conservativeJoin(M, written: assignedAnywhere,
    writeCaptured: writeCapturedAnywhere)`.
    _Inside `C`, any variable that is assigned anywhere has its promotions
    discarded, because the assignment might have happened before `C` executes.
    But only variables that are assigned inside a closure in which they are
    not declared are write captured (and hence made ineligible for further
    promotion inside `C`). Variables that are assigned only by enclosing
    functions may still be promoted inside `C`. This is based on the
    assumption that, while `C` is executing, enclosing functions can only
    execute at points where `C` itself suspends; see **Suspensions**, below._
  - Let `after(N) = M`. _The only way `B` affects the flow model after `N` is
    through `assignedIn(C)`, which is already accounted for in `M`. The
    promotions and reachability computed while analyzing `B` don't carry
    over, because `B` does not execute at the point where `C` appears._

  _The assumption that enclosing functions can only execute while `C` is
  suspended is known to be unsound. A closure can resume an enclosing `sync*`
  function synchronously, by calling `moveNext` on its iterator, and an
  enclosing `async` function can be resumed synchronously by a sync completer.
  Either way, the enclosing function may assign to a variable while a
  promotion of it is in effect inside `C`. See
  https://github.com/dart-lang/language/issues/4779._

  _If shared-memory multithreading were added to Dart, the assumption would
  fail in a further way, because enclosing functions might then execute
  concurrently with `C`. See
  https://github.com/dart-lang/language/issues/4778._

  _The initializer of a `late` variable is an initialization, not an
  assignment, so it doesn't cause the variable to be write captured, or its
  promotions to be discarded on entry to a closure. This is unsound for a
  non-`final` `late` variable. If the variable is read while its initializer
  is executing (for example, by a closure that the initializer invokes), the
  initializer runs again, re-entrantly, and when the outer run finishes, it
  overwrites the value stored by the inner run. So a promotion based on the
  inner run's value may become invalid. See
  https://github.com/dart-lang/language/issues/4795._

- **Suspensions**: `suspend(N, M)`, where `N` is an `await` expression, a
  `yield` statement, or a `yield*` statement, and `M` is a flow model, is
  defined as follows:
  - If `N` is inside a closure, let `C` be the innermost closure containing
    `N`. Then `suspend(N, M) = conservativeJoin(M, written: readIn(C) ∩
    assignedAnywhere, writeCaptured: {})`. _While `C` is suspended, enclosing
    functions may resume executing, and they may assign to variables that `C`
    reads. Therefore, any promotions of such variables are discarded._
  - Otherwise, `suspend(N, M) = M`. _Code that is not inside any closure can
    only be affected by closures, and variables assigned in closures are
    already write captured._

  _An `await for` loop also suspends, before each iteration and before the
  loop exits, but it does not currently discard any promotions. This is
  unsound. See https://github.com/dart-lang/sdk/issues/64466._

- **Await expression**: If `N` is an expression of the form `await E1`, then:
  - Let `before(E1) = before(N)`.
  - Let `after(N) = suspend(N, after(E1))`.

- **Yield statement**: If `N` is a statement of the form `yield E1;` or `yield*
  E1;`, then:
  - Let `before(E1) = before(N)`.
  - Let `after(N) = suspend(N, after(E1))`.

## Interesting examples

```dart
void test() {
  int? a = null;
  if (false && a != null) {
    a.and(3);
  }
}
```

```dart
Object x;
if (false && x is int) {
  x.isEven
}
```
