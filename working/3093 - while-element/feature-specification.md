# While Elements

Author: Sam Rawlins

Status: Proposed

Version: 1.0

Specification for issue
[#3093](https://github.com/dart-lang/language/issues/3093), extending collection
literals (lists, sets, and maps) with `while` control-flow elements, including
both standard/classic/Boolean `while` elements (that use a Boolean-typed
condition) and `while-case` elements as specified in [While-case
Statements][while-case]
([#2536](https://github.com/dart-lang/language/issues/2536)).

[while-case]: https://github.com/dart-lang/language/blob/main/working/2536%20-%20while-case/feature-specification.md

## Motivation

Dart's [control-flow collections][] allow `if` and `for` (and, since Dart 3.0,
[if-case and pattern-for][patterns]) directly inside list, set, and map
literals. These elements let developers build collections declaratively without
hoisting a mutable variable into a following statement, and allow upwards and
downwards type inference to flow across the whole literal.

[control-flow collections]: https://github.com/dart-lang/language/blob/main/accepted/2.3/unified-collections/feature-specification.md
[patterns]: https://github.com/dart-lang/language/blob/main/accepted/3.0/patterns/feature-specification.md

However, `while` is missing from collection elements. Today, expressing a
`while` loop inside a collection literal requires some kind of alternate:

1. **Using a C-style `for` element** with empty initializer and updater
   clauses:

   ```dart
   final objects = [
     for (; reader.remainingBytes > 0;) reader.readStruct(),
   ];
   ```

   This is fairly obscure, and does not work at all for `while-case` loops.

2. **Hoisting an imperative loop** out of the collection literal:

   ```dart
   final items = <Item>[];
   while (queue.removeFirstOrNull() case var item?) {
     items.add(process(item));
   }
   ```

   This forces an explicit type argument on the empty collection (to avoid an
   implicit `dynamic` type argument), breaks top-down expression structure, and
   prevents nested declarative composition with surrounding elements.

With `while` elements, both Boolean loops and `while-case` loops work naturally
inside list, set, and map literals:

* Reading until a condition becomes false:

  ```dart
  final objects = [
    while (reader.remainingBytes > 0) reader.read(),
  ];
  ```

* Consuming an `Iterator` or `StreamIterator`:

  ```dart
  final evens = [
    while (iterator.moveNext())
      if (iterator.current case int n when n.isEven) n,
  ];

  final events = [
    while (await streamIterator.moveNext()) streamIterator.current,
  ];
  ```

* Draining a queue or producer with `while-case`:

  ```dart
  final items = [
    while (queue.removeFirstOrNull() case var item?) process(item),
  ];
  ```

* Building a map from a `while-case` stream of pairs or tokens:

  ```dart
  final lexemes = {
    while (lexer.next() case Token(:var kind, :var lexeme)
        when kind != TokenKind.eof)
      kind: lexeme,
  };
  ```

* Composing with spreads and null-aware elements:

  ```dart
  final flattened = [
    while (nextBatch() case var batch?) ...batch,
  ];
  ```

### Non-goals

* **`do-while` elements**: Collection elements of the form
  `do element while (expression)` (and `do-while-case` elements) are excluded
  from this specification. See [Alternatives
  considered](#alternatives-considered) for a discussion of syntax and
  variable-binding considerations.

### Feature matrix

Excluding do-while brings to mind: what is the feature matrix in the Dart
language for various control-flow constructs?

|----------------------------|----|----------|------------------|---------------|
|                            | If | For loop | While loop       | Do-while loop |
| Boolean condition          | ✅ | ✅       | ✅               | ✅            |
| Pattern-matching condition | ✅ | ❌       | Working proposal | ❌            |
| Statement                  | ✅ | ✅       | ✅               | ✅            |
| Collection element         | ✅ | ✅       | This proposal    | ❌            |

This proposal and the preceding while-case proposal work to complete the 'While
loop' column in this feature matrix. They specifically exclude adding 'Do-while
loop' syntax anywhere.

(The conditional expression and try/on/catch/finally statement are excluded
here, as control-flow constructs, but there are also requests to allow each of
those to use pattern-matching.)

### Design choices

I'll note for the busy reader that this spec is not very creative and not many
choices were necessary. This spec leans hevily on the existing Paterns spec,
the Unified Collections spec, and the working While-case Statement spec. The
only non-obvious choices (in my opinion) concern do-while, and are found in the
"Alternatives considered" section.

## Syntax

This specification builds on the `element` grammar (including null-aware
elements) and the `whileCondition` rule introduced by
[While-case Statements][while-case].

```bnf
element ::= expressionElement
          | mapElement
          | nullAwareExpressionElement
          | nullAwareMapElement
          | spreadElement
          | ifElement
          | forElement
          | whileElement

whileElement ::= whileCondition element
```

Where `whileCondition` and `guardedPattern` are:

```bnf
whileCondition ::= 'while' '(' expression ( 'case' guardedPattern )? ')'
guardedPattern ::= pattern ( 'when' expression )?
```

When `whileCondition` has no `case guardedPattern`, the `whileElement` is
referred to as a **Boolean while element**. When `whileCondition` contains
`case guardedPattern`, the `whileElement` is referred to as a **while-case
element**.

### Leaf elements

We extend the recursive definition of *leaf elements* from
[Unified Collections][control-flow collections]:

* If `element` is a `whileElement`, then its leaf elements are the leaf
  elements of its body `element`.

All other cases, `ifElement`, `forElement`, `expressionElement`, `mapElement`,
`nullAwareExpressionElement`, `nullAwareMapElement`, and `spreadElement`, are
unchanged.

### Nesting and precedence

Like `forElement`, a `whileElement` wraps a single body `element`. It nests
cleanly with all other collection elements:

* In `[if (a) while (b) c else d]`, `while (b) c` is the "then" element of
  `if (a)`, so `else d` attaches to `if (a)`.
* In `[while (a) if (b) c else d]`, `if (b) c else d` is the body element of
  `while (a)`.
* In `[if (a) while (b) if (c) d else e]`, the existing dangling-`else` rule
  attaches `else e` to the innermost `if (c)`.
* In `{while (c) k: v}`, the `whileCondition` terminates at `')'`, so `k: v` is
  parsed as the `mapElement` body.
* Null-aware and spread body elements such as `[while (c) ?next()]` and
  `[while (c) ...nextBatch()]` parse as `whileElement` wrapping
  `nullAwareExpressionElement` or `spreadElement`, respectively.

## Static semantics

### Disambiguating sets and maps

Set and map literal disambiguation uses *leaf elements* and element type
inference as defined in [Unified Collections][control-flow collections]. Because
a `whileElement`'s *leaf elements* are those of its body `element`:

* `{while (c) 'a': 1}` has leaf element `'a': 1` (`mapElement`), so it is
  unambiguously a map literal.
* `{while (c) 1}` has leaf element `1` (`expressionElement`), so it is
  unambiguously a set literal.
* `{while (c) ...m}` (with no leaf elements) is disambiguated via type inference
  on its body spread element `...m`, just like `{for (;;) ...m}`.
* `{while (c) if (d) 'a': 1 else 2}` is a compile-time error because its leaf
  elements contain both a `mapElement` and an `expressionElement`.

### Pattern context

In a while-case element `while (e case p) elem` or
`while (e case p when g) elem`, the pattern `p` and all of its subpatterns occur
in a **matching context** (refutable context), identical to `while-case`
statements and `if-case` elements. Any pattern form permitted in a matching
context is allowed, subject to the existing compile-time rules in the
[Patterns specification][patterns].

### Type inference and type checking

#### Boolean while elements

Given a Boolean while element `while (c) elem`:

1. Condition (`c`): Analyze `c` with context type schema `bool`. It is a
   **compile-time error** if the static type of `c` is not assignable to `bool`.
2. Body (`elem`): Infer and check `elem` using the surrounding collection's
   element/entry downwards context (see [Element type
   inference](#element-type-inference) below).

#### While-case elements

Given a while-case element `while (e case p) elem` or
`while (e case p when g) elem`:

1. Scrutinee expression (`e`): Analyze `e` with unknown context type schema `_`.
   * As in `while-case` statements and `if-case` elements, the pattern's context
     type schema is *not* used for downwards inference on `e`, and no implicit
     coercions or casts from `dynamic` are inserted on `e`.
   * Unlike a Boolean while element, `e` is *not* required to have type `bool`
     (and may have any static type, including `void`).
   * Let `M` be the static type of `e`.
2. Pattern (`p`): Type check `p` and infer types for any unannotated pattern
   variables declared in `p` using `M` as the matched value type, following the
   matching-context rules in the [Patterns specification][patterns].
3. Guard (`g`): If a `when g` clause is present, analyze `g` with context type
   schema `bool`. It is a **compile-time error** if the static type of `g` is
   not assignable to `bool`.
4. Body (`elem`): Infer and check `elem` using the surrounding collection's
   element/entry downwards context (see
   [Element type inference](#element-type-inference) below).

#### Element type inference

Downwards and upwards inference across a `whileElement` with body `elem` behaves
identically to a `forElement`:

* In a `listLiteral` with downwards element context `P` (where `P` is `_` if
  unconstrained):
  * Infer `elem` with list element context `P`.
  * The inferred list element type of the `whileElement` is the inferred list
    element type of `elem`.
* In a `setOrMapLiteral` with collection context `P` (where `P` is `_`,
  `Set<Ps>`, or `Map<Pk, Pv>`):
  * Infer `elem` in context `P`.
  * If `elem` has inferred set element type `S`, then the `whileElement` has
    inferred set element type `S`.
  * If `elem` has inferred key type `K` and value type `V`, then the
    `whileElement` has inferred key type `K` and value type `V`.
  * (As with `ifElement` and `forElement`, both may apply simultaneously when
    `elem` involves a `dynamic` spread.)

All existing collection element compile-time errors (such as a `mapElement`
inside a list literal, or a leaf/spread element whose static type is not
assignable to the collection's element, key, or value type) apply to `elem`
through this procedure.

### Scoping and mutability

For a **Boolean while element** `while (c) elem`, `c` and `elem` are resolved in
the enclosing scope; `while (c)` introduces no variable declarations of its own
(though `elem` may contain closures, `for` elements, `if-case` elements, or
nested `while-case` elements that introduce their own scopes).

For a **while-case element** `while (e case p when g) elem`, scoping mirrors
`while-case` statements and `if-case` elements:

1. The scrutinee expression `e` is resolved in the scope enclosing the
   while-case element. Variables declared by `p` are **not** in scope in `e`.
2. The `guardedPattern` introduces a new **case scope** whose enclosing scope is
   the scope surrounding the while-case element. Every variable in the
   **pattern variable set** of `p` (as defined in the Patterns specification) is
   declared in this case scope.
   * As in `while-case`, `if-case`, and `switch`, variables declared in `p` are
     in scope across the entire pattern, so it is a compile-time error for a
     relational or constant subpattern inside `p` to refer to a name bound
     anywhere in `p` before it is initialized.
3. If a `when g` guard clause is present:
   * `g` is resolved in the case scope, after all variables declared by `p` have
     been initialized.
   * It is a **compile-time error** for `g` to contain an assignment to any
     variable declared in `p` (including inside function literals nested within
     `g`).
4. The body `elem` is resolved in a new local scope whose enclosing scope is the
   case scope.
   * Variables declared in `p` without `final` are mutable and may be assigned
     inside `elem` (for example, via assignment expressions such as `x = ...` or
     `++x`).
5. **Per-iteration bindings**: Each evaluation of the loop condition creates a
   fresh instance of the case scope and fresh bindings for the pattern variables
   declared in `p`:
   * A closure created in `g` and a closure created in `elem` during the *same*
     iteration capture the *same* variable binding (so mutations to that variable
     in `elem` are observed by the closure created in `g` on that iteration).
   * Closures created on *different* iterations capture *distinct* variable
     bindings:

     ```dart
     var closures = [while (next() case var x?) () => x];
     // Each closure captures the distinct `x` from its iteration.
     ```

### Flow analysis

Given a Boolean while element `while (c) elem` or a while-case element
`while (e case p) elem` / `while (e case p when g) elem`, flow analysis mirrors
`while` and `while-case` statements directly, simplified by the absence of
`break` and `continue` targets:

1. Loop entry (`conditionBegin`): Before analyzing `c` (for Boolean `while`) or
   `e` (for `while-case`), flow analysis performs the standard loop-entry split
   and conservative join over all variables assigned or write-captured anywhere
   within the loop condition (`c`, or `e`, `p`, and `g`) or the body `elem`.
   * *Note that expressions in `c`, `e`, `g`, and `elem` can assign or
     write-capture outer local variables (via assignments, compound assignments,
     increment/decrement operators, or closures).*
   * This demotes any outer promotions on those variables that could be
     invalidated by a subsequent iteration, and marks any outer variables
     assigned within the loop as *not definitely unassigned* so that assigning to
     an unassigned `final` local variable inside a `while` element is a
     compile-time error.
2. Condition / scrutinee, pattern, and guard:
   * Boolean while element (`while (c) elem`): Analyze `c`. The flow state
     entering `elem` is `c.ifTrue`, and the loop's condition-exit flow state is
     `c.ifFalse`.
   * While-case element (`while (e case p when g) elem`): Analyze `e`, and
     analyze `p` against `e` as the scrutinee (promoting `e` in the matched
     and/or unmatched flow states as applicable, and initializing all variables
     in `p`'s pattern variable set as definitely assigned in the matched state).
     * If `when g` is present, analyze `g` starting from the pattern-matched
       flow state. The flow state entering `elem` is `g.ifTrue`, and the loop's
       condition-exit flow state is the join of the pattern-unmatched flow state
       and `g.ifFalse`.
     * If no guard is present, the flow state entering `elem` is the
       pattern-matched flow state, and the condition-exit flow state is the
       pattern-unmatched flow state.
3. Body (`elem`): Analyze `elem` starting from the body-entry flow state
   computed in step 2.
   * Because collection elements have no `break` or `continue` targeting the
     `whileElement`, normal completion of `elem` loops back to step 1 (whose
     write effects were already accounted for conservatively).
4. Loop exit (`end`): The flow state immediately following the `whileElement` is
   the condition-exit flow state from step 2 (with the loop split popped),
   inheriting tested types ("types of interest") from the flow state at the end
   of `elem` (`inheritTested`), just as a `while` statement does.

*Notable consequences of these rules:*

* Promotion inside the body: In `[while (x != null) x.length]` or
  `[while (next() case int? x when x != null) x + 1]`, `x` is promoted inside
  the body element.
* Post-loop promotion by refutation: In
  `[while (x == null) x = next(), x.length]` or
  `[while (x case null) x = next(), x.length]` (where `x` is a promotable local
  variable of type `T?`), `x` is promoted to `T` in subsequent elements of the
  collection literal and in statements following the collection literal
  (assuming the literal is reached normally), because the only way to exit the
  `whileElement` is for the condition to evaluate to `false` or the pattern
  match to fail.
* Closure demotion across `g` and `elem`: If a mutable pattern variable `x`
  declared in `p` is promoted (in `p` or `g`) and is assigned in `elem`, that
  promotion is discarded inside any closure in `g` or `elem`.
* Infinite loops and reachability: If the condition-exit flow state is
  unreachable, for example `[while (true) next(), after]` or
  `[while (next() case var x) x, after]`, then any subsequent elements in the
  collection literal and code following the collection literal are
  **unreachable** and receive dead-code warnings (and an enclosing function with
  a non-nullable return type does not require a `return` after an
  unconditionally looping collection literal, matching `[for (;;) 1]`).
  Conversely, `[while (false) elem]` makes `elem` unreachable (producing a
  dead-code warning on `elem`) while leaving elements after the `whileElement`
  reachable.

### Exhaustiveness and warnings

* Like `if-case` elements and `while-case` statements, a while-case element is
  not required to be exhaustive, even when the matched value type is an
  always-exhaustive type (such as `bool` or a `sealed` class).
* All existing static warnings for patterns, collection elements, and dead code
  apply directly to `while` and `while-case` elements.

### Constant collections

Like `forElement`, a `whileElement` is never a constant element or a
potentially constant element. It is a **compile-time error** for a
`whileElement` to appear anywhere inside a constant collection literal (`const`
list, set, or map literal, or a collection literal occurring in a constant
context).

## Dynamic semantics

We extend the "To evaluate a collection `element`" procedure from
[Unified Collections][control-flow collections] (as already extended by
[Patterns][patterns] for `if-case` elements) with the following cases for
`whileElement`:

1. Else, if `element` is a **Boolean `whileElement`** `while (c) elem`:

   1. Loop:

      1. Evaluate `c` to a value `condition`.
      2. If `condition` is `true`:
         1. Evaluate `elem` using the collection element evaluation procedure
            (appending any yielded values or entries to *result*).
         2. Continue the loop.
      3. Else, if `condition` is `false`, exit the loop.
      4. Else, throw a runtime `TypeError`. *This can happen when the static
         type of `c` is `dynamic`.*

2. Else, if `element` is a **while-case element** `while (e case p) elem` or
   `while (e case p when g) elem`:

   1. Loop:

      1. Evaluate `e` to a value `v`.
      2. Create a fresh case scope for this iteration and match `p` against `v`
         in that scope. This includes the invocation cache, which is not to be
         shared across iterations of the loop.
      3. If the match fails, exit the loop.
      4. Otherwise, the match succeeded and bound any pattern variables declared
         in `p` within this iteration's case scope:
         1. If a guard clause `when g` is present:
            1. Evaluate `g` in this iteration's case scope to a value `b`. If
               `b` is not a `bool`, throw a runtime `TypeError`. *This can happen
               when the static type of `g` is `dynamic`.*
            2. If `b` is `false`, exit the loop.
         2. Evaluate `elem` using the collection element evaluation procedure in
            a fresh local scope enclosed by this iteration's case scope
            (appending any yielded values or entries to *result*).
         3. Continue the loop.

If evaluating `c`, `e`, `p`, `g`, or `elem` throws an exception (or completes
abruptly via an `await` failure in an `async` function), evaluation of the
`whileElement` and the enclosing collection literal terminates immediately with
that error.

### Equivalence to statement-level loops

Inside a list, set, or map literal, evaluating a `whileElement` produces the
same sequence of yielded values or entries (and has the same per-iteration
variable capture and flow-analysis behavior, modulo the absence of `break` and
`continue`) as executing the corresponding statement-level `while` or
`while-case` loop:

```dart
whileCondition {
  // Evaluate `elem` and yield each produced value/entry into *result*.
}
```

And for a Boolean `whileElement`, `while (c) elem` has identical runtime
behavior to `for (; c;) elem`.

## Alternatives considered

### Including `do-while` elements

We considered also supporting `do-while` elements in collection literals, such as
`do element while (expression)` or a delimited variant. While `do-while` loops
are occasionally useful when at least one element must always be generated before
checking the termination condition, we chose to exclude `do-while` elements from
this specification for two main reasons: syntax and readability concerns and
variable-binding restrictions under `while-case`.

#### Syntax considerations

Two primary syntactic forms were considered (originally discussed on
[#3093](https://github.com/dart-lang/language/issues/3093)):

1. **Undelimited body: `do element while (expression)`**

   Mirroring `do statement while (expression);` without the trailing semicolon:

   ```dart
   final items = [
     do nextItem() while (hasMore()),
   ];
   ```

   * **Grammatical ambiguity analysis**: One concern raised on #3093 was whether
     nested `do` and `while` elements without `{ ... }` delimiters could be
     gramatically ambiguous. For example, consider:

     ```dart
     [do while (x > 0) while (x > 0) x-- while (x > 0)]
     ```

     or `[do if (a) b while (c)]`.

     In fact, `do element while (expression)` is **unambiguous** in Dart's
     grammar:
     * `while` is a reserved word, so no `expression`, `mapElement`,
       `spreadElement`, `nullAwareExpressionElement`, or `nullAwareMapElement`
       can consume a trailing `while (...)`.
     * Sequential elements are separated by `,`, so a trailing `while (...)`
       cannot be mistaken for the start of a following `whileElement` (such as
       `[do a while (c1), while (c2) b]`).
     * Unlike `if`/`else`, where `else` is optional and requires a dangling-`else`
       disambiguation rule, every `do` requires a matching trailing `while (...)`
       while every `whileElement` has its `while (...)` in prefix position. Each
       trailing `while (...)` therefore pairs deterministically with the
       innermost open `do`, like balanced parentheses:
       * `do do a while (c1) while (c2)` parses as `do (do a while (c1)) while (c2)`.
       * `do while (c1) a while (c2)` parses as `do (while (c1) a) while (c2)`.
       * `do if (c1) a while (c2)` parses `if (c1) a` as the body element (since
         the next token is `while`, not `else`) and pairs `while (c2)` with
         `do`.

   * **Readability**: Despite being context-free unambiguous, the lack of
     `{ ... }` delimiters around the body and `;` after `while (...)` makes
     nested forms like `do while (a) b while (c)` or `do if (a) b while (c)`
     difficult for humans to visually parse, and makes it harder to tell at a
     glance where a `do` element ends in multi-line formatted code.

2. **Parenthesized body: `do (element) while (expression)`**

   Suggested on #3093 to make the body boundaries visually explicit. However,
   parentheses in Dart already delimit parenthesized expressions and record
   literals, causing direct syntactic and conceptual collisions:
   * In a map literal, `{do (k: v) while (cond)}` collides with a record
     literal containing a named field `(k: v)`.
   * With spread or null-aware elements, `do (...xs) while (cond)` or
     `do (?x) while (cond)` would place non-expression element syntax inside
     parentheses, requiring special-case parsing rules.
   * Using braces (`do { element } while (cond)`) instead of parentheses would
     collide with set and map literals.

#### Variable-binding considerations (`do-while-case` elements)

Extending `do-while` elements with `case` pattern matching (`do element while
(e case p when g)`) runs into the same fundamental semantic issue analyzed for
`do-while-case` statements in [While-Case Statements][while-case]:

In a `do-while` construct, the body `element` is evaluated **before** the
`while` condition is evaluated for the first time. Consequently, any pattern
variables declared in `p` cannot have matched values during the first execution
of `element`.

As documented in [While-case Statements][while-case], the considered alternate
designs have significant drawbacks:

* **Bind `p`'s variables only in `when g` (not in `element`)**: This would
  allow the loop termination check to destructure and guard on a value.
  However, it still creates an exception to the rule that `case p` binds
  variables for its body, and removes the primary motivation for pattern
  matching in a collection loop (emitting destructured data into the
  collection).
* **Disallow variable-binding patterns in `do-while-case`**: Complicates the
  language's pattern-context rules by introducing a special matching context
  where variable patterns are forbidden.
* **Default-initialize pattern variables to `null` on the first iteration**:
  Incompatible with non-nullable pattern variable types, surprising, and
  complex.

Because `do-while-case` elements would either be disallowed outright or severely
restricted compared to `while-case` elements, and because `do-while` loops in
collection literals are far rarer than pre-checked `while` loops, `do-while`
elements are omitted from this proposal. If sufficient demand arises later,
Boolean `do element while (expression)` could still be considered independently.

## Changelog

### 1.0

* Initial specification for `while` and `while-case` collection elements.
