# No Inferred Dynamic

Author: Paul Berry

Status: Draft

Version 1.6 (see [Changelog](#changelog) at end)

Experiment flag: no-inferred-dynamic

This feature removes the places where Dart's type inference produces the type
`dynamic` without being asked to. After this change:

*   When inference has to fill in a type argument and has no information to go
    on, it uses `Object?` instead of `dynamic`.
*   When a variable or parameter has no type annotation and inference has no
    way to determine its type, that's a compile-time error.
*   When a top-level function, method, or function type has no declared return
    type and override inference doesn't provide one, its return type is
    `void` (or `Object?`, for a getter or an operator).
*   Invoking an expression whose static type is `Function` is a compile-time
    error, as if `Function` had no `call` method.

A developer who actually wants dynamic dispatch says so by writing `dynamic`.

## Motivation

### Two meanings of `dynamic`

In Dart today, `dynamic` means two very different things that share one
spelling:

1.  *"I, the author, want dynamic dispatch here."* This is deliberate, local,
    and visible in the source.
2.  *"The compiler couldn't work out a type."* This is accidental, often
    distant from the place where it causes harm, and invisible in the source.

The second meaning is the problem. It turns a failure of type inference into a
silent removal of static checking, at a place the reader has no reason to look
at.

This proposal removes the second meaning. Its core rule is:

> **Type inference never introduces `dynamic`. It only propagates a `dynamic`
> that some declaration has, whether written explicitly or produced by the rules
> of an older language version.**

Propagation is still fine. If `d` has type `dynamic`, then `d.foo` and `d[0]`
have type `dynamic`, and so does a local variable initialized from them. That
`dynamic` follows from the declaration of `d`, by way of the rules for dynamic
invocations. What changes is that inference no longer *invents* `dynamic` where
nothing in the program says so.

There's one other place where Dart performs dynamic invocations without a
`dynamic` in sight: invoking an expression whose static type is `Function`,
which is treated just like invoking `dynamic`. This proposal makes that an
error too (see [Invoking `Function`](#invoking-function)), so that every
dynamic invocation can be traced to a `dynamic` in the source.

### Example: raw types silently defeat the type system

This program is accepted today:

```dart
class Box<T> {
  final T value;
  Box(this.value);
}

void printLength(Box box) {
  print(box.value.length); // (1)
}

void main() {
  printLength(Box('hello'));  // prints 5
  printLength(Box(42));       // throws NoSuchMethodError at runtime
}
```

`Box box` is a raw type, which instantiate to bound turns into `Box<dynamic>`,
so `box.value` (at (1)) has type `dynamic` and `box.value.length` isn't checked
at compile time. Nothing in the source says so.

Under this proposal, `Box` means `Box<Object?>`, and `box.value.length` is a
compile-time error. An author who really wants dynamic dispatch writes
`Box<dynamic>`; an author who wants static checking writes `Box<String>`.

### Example: a `dynamic` with nothing to blame

```dart
var x = null;   // x has type dynamic
x.anything;     // accepted
```

Nothing is missing from this declaration: it has an initializer. Inference's
obvious answer, `Null`, isn't a useful type for a variable, so it substitutes
`dynamic`, which turns off static checking. This proposal gives `x` the type of
its initializer, `Null`, instead. Since `Null` has no members other than those
of `Object`, `x.anything` is a compile-time error.

### Example: the implementations disagree

```dart
T callAndReturnFirst<T>(Iterable<T> Function() callback) => callback().first;

test(bool b, List<int> x, Set<String> y) {
  var r = callAndReturnFirst(() => b ? x : y);
  r.anything;   // analyzer: compile-time error.  CFE: accepted.
}
```

To infer `T`, Dart needs the type of the callback's body, `b ? x : y`. Its two
branches, `List<int>` and `Set<String>`, have no common supertype more specific
than `Object`. When that happens, Dart falls back to the type the context
expects for the body, which is `Iterable<T>`. But `T` is the very thing being
inferred, so at this point it's still unknown, and Dart has to fill the hole
with a top type. The specification and the analyzer fill it with `Object?`, so
`T` is `Object?` and `r.anything` is a compile-time error. The CFE, which
compiles the program for execution, fills it with `dynamic`, so `T` is
`dynamic` and the same line compiles and then throws at runtime.

A closely related case involving function literal return types is tracked as
[language#4466][]. There, neither implementation matches the specification:
both accept a program that the specification says should be rejected.

[language#4466]: https://github.com/dart-lang/language/issues/4466

So for some programs, whether `dynamic` is invented depends on which tool is
looking. This proposal settles all of these cases on `Object?`, as the type
inference specification already says for greatest closures.

### Precedent

Dart has already moved away from inventing `dynamic` several times. Most
recently, the [primary constructors][] feature gives a declaring parameter with
no type annotation and no default value the type `Object?`, and does the same
when the default value is `null`, explaining: *"Dart has traditionally assumed
the type `dynamic` in such situations. We have chosen the more strictly checked
type `Object?` instead, in order to avoid introducing run-time type checking
implicitly."* (This proposal goes further, making the first kind of parameter
an error, and giving the second type `Null`; see [Parameters](#parameters).)

[primary constructors]: ../../accepted/3.13/primary-constructors/feature-specification.md

Before that, null safety removed several places where Dart invented `dynamic`:

| Case | Before null safety | With null safety |
|---|---|---|
| `catch (e)` | `dynamic` | `Object` |
| Parameter of `operator ==` | `dynamic` | `Object` |
| Bound of a type parameter with no declared bound | `dynamic` | `Object?` |
| Function literal parameter whose context type is a subtype of `Null` | `dynamic` | `Object?` |
| Recursive call to a local function with no declared return type | `dynamic` | inference failure (as specified; see [Recursive local functions](#recursive-local-functions)) |

The third and fourth rows are the same kind of change this proposal makes
elsewhere. The fifth shows that the specification already treats a recursive
call as an inference failure rather than as a source of `dynamic` (when the
call's result type is needed for inference); this proposal goes further,
making any reference to a local function from its own body a compile-time
error unless the function has a declared return type. *(The change to type
parameter bounds didn't reach instantiate to bound, which still uses `dynamic`
for an omitted bound; see [Instantiate to bound](#instantiate-to-bound).)*

## Overview

*This section is informal. The normative rules are in
[Static semantics](#static-semantics).*

The changes follow four rules:

*   **A type argument that inference would have to invent becomes `Object?`.**
    This covers raw types (`List` means `List<Object?>`), unconstrained type
    variables in generic inference (`var l = [];` gives `List<Object?>`), and
    greatest closures.
*   **A variable or parameter whose type can't be determined is a
    compile-time error.**
    This covers variables (local, top-level, static, and instance) with no
    type and no initializer, and parameters with no type and nothing to infer
    one from, unless override inference provides a type.
*   **An omitted return type that can't be determined gets a default type.**
    It's `void` (or `Object?`, for a getter or an operator other than `[]=`),
    regardless of the body. This applies to top-level functions, methods, and
    function types, but not to function literals and local functions, whose
    return types are still inferred from their bodies. *(A local function
    whose body refers to the function itself can't have its return type
    inferred, so if it has no declared return type, that's a compile-time
    error.)*
*   **`Function` can't be invoked.** Invoking an expression whose static type
    is `Function` (as in `f()` or `f.call()`) is a compile-time error, rather
    than a dynamic invocation. A developer who wants a dynamic invocation casts
    to `dynamic`; one who knows the function's type casts to that type, or,
    better, declares it.

Why treat variables and parameters differently from return types? Filling in
`Object?` as the type of a variable or parameter is rarely what the author
wants: Dart doesn't narrow a variable's declared type when a value is assigned
to it, and most uses of an untyped parameter need something more specific.
So most such declarations would end up causing errors anyway, at their use
sites, far from the declaration. Reporting a single error at the
declaration puts the error where the fix goes (see [Variables](#variables)
and [Parameters](#parameters) for supporting data). An omitted return type is
different: `void` is what an author who omits a return type usually means,
and since the default doesn't depend on the body, a function's signature can
still be understood without reading its body. A getter or an operator exists
to produce a value, though, so `void` would make every use of it an error; in
this circumstance, `Object?` is used instead.

Some notes:

*   A variable whose initializer has type `Null` (as in `var x = null;`) gets
    type `Null`, the type of its initializer. Likewise, an untyped optional
    parameter whose default value has type `Null` (as in `[x = null]`) gets
    type `Null`.
*   As an exception to the rule for parameters, a parameter named `_` with no
    type and nothing to infer one from (as in `void f(_) {}`) gets type
    `Object?`, unless it's a declaring parameter
    (which follows the general rule for parameters). As a parameter type,
    `Object?` accepts any argument, and since such a `_` can't be referred to,
    nothing is lost.
*   A generator function literal or local function with no `yield` gets element
    type `Never`, since it produces no elements.

| Construct | Today | With this feature |
|---|---|---|
| `List x;` (raw type) | `List<dynamic>` | `List<Object?>` |
| `class D<T extends Comparable<T>> {}` then `D d;` | `D<Comparable<dynamic>>` | `D<Comparable<Object?>>` |
| `var l = [];` | `List<dynamic>` | `List<Object?>` |
| `var m = {};` | `Map<dynamic, dynamic>` | `Map<Object?, Object?>` |
| `var x;` | `dynamic` | error |
| `var x = null;` | `dynamic` | `Null` |
| `void f(x) {}` | `x` is `dynamic` | error |
| `void f(_) {}` | `_` is `dynamic` | `_` is `Object?` |
| `void f([x = 0]) {}` | `x` is `dynamic` | `x` is `int` |
| `void f([x = null]) {}` | `x` is `dynamic` | `x` is `Null` |
| `class C(var x);` (primary constructor) | `x` is `Object?` | error |
| `class C(x);` (primary constructor) | `x` is `dynamic` | error |
| `class C([var x = 0]);` (primary constructor) | `x` is `int` | `x` is `int` |
| `var g = (x) => x;` | `x` is `dynamic` | error |
| `f() {}` (top-level) | returns `dynamic` | returns `void` |
| `f() => 0;` (top-level) | returns `dynamic` | returns `void` |
| `f() { return 0; }` (top-level) | returns `dynamic` | error (returns `void`) |
| `get g => 0;` (top-level) | `dynamic` | `Object?` |
| `Function(int)` | `dynamic Function(int)` | `void Function(int)` |
| `fib(int n) => ... fib(n - 1) ...;` (local) | returns `dynamic` | error |
| `var f = () sync* {};` | `Iterable<dynamic>` (analyzer) or `Iterable<Null>` (CFE) | `Iterable<Never>` |
| `Object f() sync* { ... }` | element type `dynamic` | element type `Object?` |
| `Function f; f();` | dynamic invocation | error |

## Static semantics

The rules in this section apply to code in libraries where the feature is
enabled. See [Language versioning](#language-versioning) for how libraries with
and without the feature interact.

### Instantiate to bound

The instantiation to bound algorithm (in the language specification's section
"The Instantiation to Bound Algorithm") changes in two places:

*   When the bound of the *i*th type parameter is omitted, *S<sub>i</sub>* is
    `Object?` instead of `dynamic`. The same change applies to instantiation to
    bound of generic functions.
*   In the cycle-breaking step, occurrences of a type variable in a position
    that isn't contravariant are replaced by `Object?` instead of `dynamic`.
    Occurrences in contravariant positions are still replaced by `Never`, as
    specified by null safety. *This step applies even when every bound is
    written explicitly.*

*For example:*

```dart
class C<T> {}
class D<T extends Comparable<T>> {}
class E<T extends void Function(T)> {}

C c;  // C<Object?>             (was C<dynamic>)
D d;  // D<Comparable<Object?>> (was D<Comparable<dynamic>>)
E e;  // E<void Function(Never)> (unchanged)
```

*The type `D<Comparable<Object?>>` doesn't satisfy `D`'s declared bound, but
neither does today's `D<Comparable<dynamic>>`. Both are well-bounded because
they're super-bounded: the super-bounded check replaces covariant occurrences of
top types by `Never` before checking the bound, and `dynamic` and `Object?` are
both top types, so both types are checked as `D<Comparable<Never>>`. So every
type produced by cycle breaking that is well-bounded today remains well-bounded.
The two forms are also mutual subtypes, so they're assignable to each other and
compatible as override signatures.*

*A bound that is written as `Object` or `Object?` is unaffected:
`class F<T extends Object> {}` already instantiates to `F<Object>`, and
`class G<T extends Object?> {}` already instantiates to `G<Object?>`.*

#### Which library's rules apply

The changes above apply whenever code in a library with the feature enabled
needs instantiate to bound: for a raw type, or for type arguments that
inference fills in (see
[Unconstrained type variables](#unconstrained-type-variables)). This is the
case even if the type parameters are declared in a library without the
feature. Conversely, code in a library without the feature still gets
`dynamic` for an omitted bound and in cycle breaking, even if the type
parameters are declared in a library with the feature. For example:

```dart
// lib1.dart, language version without the feature
T make<T>() => ...;

// lib2.dart, language version with the feature
import 'lib1.dart';
var x = make();  // make<Object?>()

// lib3.dart, language version without the feature
import 'dart:async';  // dart:async has the feature
var c = Completer();  // Completer<dynamic>, as today
```

*Type arguments that aren't written belong to the code that omits them, not
to the declaration. So opting a library (including a core library) into this
feature doesn't change the type arguments filled in for its users, and code in
a library with the feature never gets `dynamic` from instantiate to bound
(unless a bound says `dynamic`), regardless of where the type parameter is
declared.*

*Only the type arguments being filled in follow the library that omits them.
A bound is part of the declaration, so it has whatever meaning it has in the
declaring library. For example, if a library without the feature declares
`class C<T extends Box> {}`, the bound of `T` is `Box<dynamic>`, and a raw `C`
in a library with the feature means `C<Box<dynamic>>`. The raw `Box` in the
bound isn't instantiated again under the rules of the library using `C`.*

#### Combined member signatures

When a class, mixin, enum, or extension type inherits more than one signature
for a generic member, the type parameters of its combined member signature
have bounds computed using `NNBD_TOP_MERGE`, where an omitted bound is treated
as `Object?` (null safety specification, "Combined member signatures"). In a
library with the feature enabled, instantiate to bound for the combined member
signature uses those bounds. *Since the feature treats an omitted bound the
same as `Object?`, it doesn't matter whether a merged bound counts as omitted,
or which of the inherited signatures comes first. The result is `dynamic` only
if every inherited signature's bound says `dynamic`. For example:*

```dart
abstract class P { T f<T>(); }
abstract class Q { T f<T extends Object?>(); }
abstract class R { T f<T extends dynamic>(); }
abstract class R2 { T f<T extends dynamic>(); }
abstract class PQ implements P, Q {}
abstract class QP implements Q, P {}
abstract class PR implements P, R {}
abstract class RR implements R, R2 {}

void test(PQ pq, QP qp, PR pr, RR rr) {
  pq.f();  // f<Object?>()
  qp.f();  // f<Object?>()
  pr.f();  // f<Object?>()
  rr.f();  // f<dynamic>()
}
```

*The specifications don't say what instantiate to bound gives for a combined
member signature in a library without the feature (see
[Specification cleanups](#specification-cleanups)). The CFE's result depends
on which inherited signature comes first, and the analyzer is being changed to
match it ([sdk CL 590576][]). In such a library, `pq.f()` is `f<dynamic>()`,
`qp.f()` is `f<Object?>()`, and `pr.f()` and `rr.f()` are `f<dynamic>()`.
This feature doesn't change that.*

[sdk CL 590576]: https://dart-review.googlesource.com/c/sdk/+/590576

### Type inference

#### Unconstrained type variables

When generic inference finishes with a type variable that has no constraints,
the variable is given the result of instantiate to bound, as today. Because of
the change above, that is now `Object?` rather than `dynamic` when the bound is
omitted.

*This covers type arguments of generic function invocations, generic
constructor invocations, and collection literals. In particular, an empty
collection literal with no useful context gets `Object?` type arguments:*

```dart
var l = [];  // List<Object?>
var s = {};  // Map<Object?, Object?>
```

*An empty `{}` with no context is disambiguated as a map literal (language
specification, "Set and Map Literal Disambiguation"), and its type arguments are
then inferred like those of any other map literal.*

*Other places that fill in missing type arguments using instantiate to bound
change in the same way, with no further rules needed:*

*   *Mixin applications: in `mixin M<T> {}` and `class C with M {}`, `M` means
    `M<Object?>` (was `M<dynamic>`), including for type parameters that mixin
    inference leaves unconstrained.*
*   *Object patterns: given `class Foo<T> { final T x; ... }`, in
    `case Foo(:var x):` where the matched value's type doesn't constrain
    `Foo`'s type argument, `Foo` means `Foo<Object?>` (was `Foo<dynamic>`). So
    the variable `x`, which takes the type of the getter `Foo<Object?>.x`, has
    type `Object?` (was `dynamic`).*
*   *Implicit instantiation of a generic function tear-off whose type arguments
    aren't constrained by the context.*

#### Greatest closure

The greatest closure of a type schema uses `Object?` as its top type, as already
specified. Implementations must use it everywhere a greatest closure is
computed, including:

*   computing the context for the returned expressions of a function literal
    from its imposed return type schema, and
*   the rule for conditional expressions, `??`, and `??=` that uses the greatest
    closure of the context type as the type of the expression when the static
    types of both operands are subtypes of it but their least upper bound is
    not.

*Today, the CFE uses `dynamic` in these places. This part of the feature is a
conformance fix: no specification text changes.*

#### Variables initialized with a `Null`-typed expression

When the type of a variable declared without a type annotation is inferred from
its initializing expression, and the inferred type of that expression is
`Null`, the variable's type is `Null`. *That is, the special case that replaces
`Null` with `dynamic` is removed, and such a variable gets the type of its
initializer, like any other variable.*

```dart
var x = null;  // Null
x = 1;         // Error: an int can't be assigned to a variable of type Null.
```

*This applies to local variables, top-level variables, and static and instance
fields. An instance variable whose type is provided by override inference gets
that type instead, as it does today; override inference takes precedence over
the initializer. An initializer of type `Never` (such as `throw 'x'`) gives the
variable type `Never`, as it does today. (The type inference specification says
that `dynamic` is used whenever the initializer's type is a subtype of `Null`,
which would include `Never`, but the implementations only do this for `Null`;
see [Specification cleanups](#specification-cleanups).)*

*A variable of type `Null` is rarely useful, since `null` is the only value
that can be assigned to it, so an author who writes `var x = null;` usually
needs to write a type instead. But such a declaration does have an initializer,
so its type isn't missing, and `Null` is simply the type of that initializer.
Giving it a type that the initializer doesn't imply (such as `Object?`), or
making it an error, would each need a special case, and would raise the
question of whether the special case applies only to the literal `null`, to
any constant expression whose value is `null`, or to any expression of type
`Null`. Such declarations appear to be rare: in a corpus of about 43 million
lines of open-source Dart code (popular pub packages and open-source Flutter
apps), there were 11 local variables declared as `var x = null;` or
`final x = null;`.*

#### Generator element types

*   If a function literal or local function is a generator, its return type is
    inferred from its body, and if its body contains no `yield` or `yield*`
    statements, then its inferred element type is `Never`, whether or not the
    end of the body is reachable. So its inferred return type is
    `Iterable<Never>` for `sync*` and `Stream<Never>` for `async*` (unless the
    context type wins, as it does today). *(In the terms of the type inference
    specification, the generator's "actual returned type" is `Never`.)*

    ```dart
    var f = () sync* {};   // Iterable<Never> Function()
    var g = () async* {};  // Stream<Never> Function()
    ```

    *A separate breaking change request, [sdk#63795][] (with specification
    change [language#4724][]), proposes the same change without language
    versioning. If that change is approved and implemented first, this rule
    and the corresponding items in [Compatibility](#compatibility),
    [Migration](#migration), [Tooling](#tooling), and
    [Specification cleanups](#specification-cleanups) won't be needed.
    Otherwise, this feature makes the change, with language versioning.*

*   When inferring the return type of a generator function literal or local
    function, a `yield* e;` statement where the static type of `e` is `Never`
    contributes `Never` to the element type. *(A `yield* e;` where `e` has type
    `dynamic` contributes `dynamic`, which is propagation and is unchanged.)*

    ```dart
    var h = () sync* { yield* (throw 'x'); };  // Iterable<Never> Function()
    ```

*   In the definition of the element type of a generator function (language
    specification, section "Functions"), when the union-free type derived from
    the declared return type is a supertype of `Object`, the element type is
    `Object?` instead of `dynamic`.

    ```dart
    Object f() sync* {
      yield 1;
    }

    void main() {
      print(f().runtimeType);
      // Today: _SyncStarIterable<dynamic>
      // With this feature: _SyncStarIterable<Object?>
      // (The exact class name varies by platform.)
      print(f() is Iterable<Object?>); // true either way
    }
    ```

*This change can't be observed at compile time, since every value can be
yielded with either element type and callers only see the declared return type.
It's only visible through `Type` objects, as above (see also
[Runtime semantics](#runtime-semantics)).*

### Declarations without a type

#### Variables

It's a compile-time error if a variable declaration (a local variable
declaration, or a top-level, static, or instance variable declaration) declares
a variable without a type annotation and without an initializing expression,
unless its type is provided by override inference.

*A type annotation isn't the only way for a variable to get a declared type: an
instance variable can inherit its type from its superinterfaces through
override inference, as `Sub.i` does below.*

*The rule applies whether the variable is declared with `var`, `final`, or
`late` (or, for a non-local variable, `abstract` or `external`). (A variable
declared with no keyword at all must have a type annotation, and a `const`
variable must have an initializer, so neither can be affected.) It applies to
each variable separately: in `var x = 1, y;`, `y` has no initializing
expression, so it's an error.*

```dart
void f() {
  var a;          // Error.
  final b;        // Error.
  late var c;     // Error.
  var d = 1, e;   // Error (for `e`).
}

var t;            // Error.

class C {
  static var s;   // Error.
  final f;        // Error.
  C(this.f);
}

abstract class A {
  abstract var j; // Error.
}

abstract class Base {
  int get i;
}

class Sub extends Base {
  var i;          // OK: type int, from override inference.
  Sub(this.i);
}
```

*Variables that get their types from an enclosing construct aren't variable
declarations in this sense, and are unaffected: a `for`-`in` loop variable is
initialized from the elements of the iterable; a `catch` clause's exception
variable gets the type in its `on` clause (or `Object`, if there's no `on`
clause), and its stack trace variable gets type `StackTrace`; and a pattern
variable gets its type from the matched value. (A pattern variable declaration
such as `var (x, y) = (1, 0);` always has an initializer.)*

*The rationale for making these declarations errors is that reporting the
error at the declaration puts the error where the fix goes. Data from
open-source code suggests that giving such a variable type `Object?` instead
would usually just move the error to its usage sites (for example, as an error
about a member that doesn't exist on `Object?`), far from the declaration.
Among 275 such local variables, collected from popular pub packages and
open-source Flutter apps, 56 (20%) would have compiled without errors with type
`Object?`, and 7 more were unused or in code that isn't meant to compile. Each
of the remaining 212 (77%) would have caused errors elsewhere, and in each
case, the appropriate fix was to add a type at the declaration: a specific type
in 190 cases, `dynamic` in 20, and a nullable type or `num` in 2. Top-level
variables and fields with no type and no initializer are rare in null-safe
code, but the picture is similar: among 154 such declarations in null-safe
open-source code, about 68% would have caused errors elsewhere with type
`Object?`, nearly all of them fixed by writing a specific type at the
declaration.*

*Kotlin, Swift, and C# also reject a local variable declaration with no type
and no initializer, although they accept one with a type and no initializer
(checking that the variable is assigned before it's read).*

*A field initialized by a constructor, as in `class C { final f; C(this.f); }`
above, is an error for the same reason as a declaring parameter of a primary
constructor with no type, as in `class C(final f);` (see
[Parameters](#parameters)).*

#### Parameters

A formal parameter with no type annotation gets its type from the first of the
following that applies:

1.  Override inference.
2.  For an initializing formal (`this.x`) or a super parameter (`super.x`), the
    corresponding field or super constructor parameter.
3.  For a parameter of a function literal whose context type is a function type
    with a corresponding parameter, that corresponding parameter.
4.  **New:** if the parameter is optional and has a default value, the default
    value. Its type is the static type of the default value expression,
    inferred in the empty context.
5.  **New:** if the parameter's name is the wildcard `_` and it isn't a
    declaring parameter, `Object?`. *(A declaring parameter named `_` declares
    a field or representation variable named `_`, which can be read, so it's
    treated like any other declaring parameter.)*

If none of these applies, it's a compile-time error.

*Item 4 is the rule the primary constructors feature already uses for
declaring parameters, extended to all parameters, except that a default value
of type `Null` gives the parameter type `Null` rather than `Object?`, for
consistency with [variables initialized with a `Null`-typed
expression](#variables-initialized-with-a-null-typed-expression). A
parameter's default value is part of its function's signature, not its body,
so this doesn't make a signature depend on a body.*

*This applies to parameters of functions, methods, constructors, setters,
operators, and function literals, and to the parameters inside old-style
function-typed parameters and typedefs. For an old-style function-typed
parameter itself, such as `void f(callback())` or `void f(_())`, the optional
type written before the name is its return type, so a missing one is covered
by [Return types](#return-types) rather than by this rule.*

*Some consequences:*

*   *An untyped optional parameter with a default value gets its type from the
    default value, and one with no default value (and no type from anywhere
    else) is an error. This applies to declaring parameters of primary
    constructors too, where it changes the rules of the primary constructors
    feature in two ways: a declaring parameter with no default value becomes
    an error, where that feature gives it type `Object?`, and one whose
    default value has type `Null` gets type `Null`, where that feature gives
    it type `Object?`.*

    ```dart
    void f([x = 0]) {}        // OK: x is int (today: dynamic).
    void g({y = null}) {}     // OK: y is Null (today: dynamic).
    void h([z]) {}            // Error (today: z is dynamic).
    void i(_) {}              // OK: _ is Object? (today: dynamic).
    class C(var x);           // Error (today: x is Object?).
    class D([var x = 0]);     // OK: x is int, as today.
    class E([var x = null]);  // OK: x is Null (today: Object?).
    class F(x);               // Error (today: x is dynamic).
    class G(var _);           // Error (today: the field `_` is Object?).
    extension type H(x);      // Error (today: x is Object?).
    ```

    *A parameter of type `Null` is rarely useful, since the only argument it
    accepts is `null`. But it follows from treating a default value of `null`
    like any other default value.*

*   *A function literal with no context, or whose context type isn't a function
    type (such as `Function` or `Object`), can't have untyped parameters,
    except optional ones with default values, and ones named `_`:*

    ```dart
    var g = (x) => x;        // Error.
    var h = (int x) => x;    // OK.
    var i = ([x = 0]) => x;  // OK: x is int, from the default value.
    var j = (_) => 0;        // OK: _ is Object?.
    ```

*   *Likewise, a function literal with extra optional parameters (beyond its
    context function type) can't leave them untyped, unless they have default
    values or are named `_`.*

    ```dart
    void f(void Function(int) callback) {}

    f((a, [b]) {});     // Error: `b` has no corresponding context parameter.
    f((a, {b}) {});     // Error: same reason.
    f((a, [b = 0]) {}); // OK: `b` is int, from the default value.
    f((a, [_]) {});     // OK: `_` is Object?.
    ```

*   *And a method that adds a parameter (beyond the parameters in the combined
    member signature of the members it overrides) can't leave that parameter
    untyped, unless it has a default value or is named `_`. (Today such a
    parameter gets type `dynamic`.)*

    ```dart
    abstract class A {
      void m(int x);
    }

    class B extends A {
      void m(x, [y]) {}      // Error: `y` has no type. (`x` is int.)
    }

    class C extends A {
      void m(x, [y = '']) {} // OK: `y` is String. (`x` is int.)
    }
    ```

*   *Unlike the existing `inference_failure_on_untyped_parameter` diagnostic,
    this rule doesn't exempt parameters that the body never refers to. A
    parameter's type is part of its function's signature, so it can't depend on
    the body.*

*   *The error handlers taken by `Future.catchError`, `Future.then`'s `onError`,
    and `Stream.listen`'s `onError` are declared with type `Function`, so their
    parameters must be typed, unless they're named `_` (as in
    `future.catchError((_) { ... })`), in which case they get type `Object?`.
    See [Compatibility](#compatibility).*

*The rationale is the same as for [variables](#variables): giving such a
parameter type `Object?` would usually just move the error to its uses. In a
sample of untyped parameters with nothing to infer a type from, about 60% to
75% of those whose type matters (that is, excluding unused parameters) would
have caused errors with type `Object?`, and more than 90% of those errors were
fixed by writing a specific type on the parameter. (The sample consisted of 200
such parameters from Google's internal codebase, and about 200 from popular pub
packages and open-source Flutter apps.)*

#### Return types

If any of the following has no declared return type and its return type isn't
provided by override inference, its return type is `void`:

*   a top-level function, a static method, or an instance method that isn't
    an operator,
*   an old-style function-typed formal parameter (`void f(callback())`),
*   a function type written with `Function` (`Function(int)`), or
*   an old-style typedef (`typedef F(int x);`).

*The body isn't consulted, so a function's signature never depends on its
body. A block body containing `return e;` is therefore an error (unless `e`
has type `void`, `dynamic`, or `Null`), and so is a generator, since a
generator can't have return type `void`. In both cases, the author needs to
write the return type. An `async` function gets return type `void` too, not
`Future<void>`.*

If a top-level, static, or instance getter, or an operator other than `[]=`,
has no declared return type and its return type isn't provided by override
inference, its return type is `Object?`.

*A getter or an operator exists to produce a value, so `void` would make every
use of it an error (including, for an operator such as `+`, a compound
assignment such as `a += b`). (`operator ==` gets return type `bool` from
`Object` by override inference.)*

*Setters and `operator []=` aren't affected: when their return type is omitted
it's already `void`. Function literals and local functions aren't affected:
their return types are inferred from their bodies (but see
[Recursive local functions](#recursive-local-functions)).*

```dart
f() {}                    // Returns void.
g() => 1;                 // Returns void.
h() { return 1; }         // Error: can't return a value from a void function.
i() async {}              // Returns void.
j() sync* {}              // Error: a generator can't return void.
get k => 1;               // k has type Object?.
void l(callback()) {}     // callback has type void Function().
typedef F(int x);         // F is void Function(int).
typedef G = Function();   // G is void Function().

class C {
  operator [](int i) => i;   // Returns Object?.
  operator +(C other) => this; // Returns Object?.
}

void main() {
  local() => 1;           // Returns int, inferred from the body.
}
```

*`main` isn't special: `main() {}` and `main() async {}` both have return
type `void`.*

#### Recursive local functions

It's a compile-time error if a local function declaration has no declared
return type and its body refers to the function itself (by calling it or by
tearing it off).

```dart
void main() {
  fib(int n) => n < 2 ? n : fib(n - 1) + fib(n - 2); // Error.

  int fib2(int n) => n < 2 ? n : fib2(n - 1) + fib2(n - 2); // OK.

  visit(Node? node) {     // Error.
    if (node == null) return;
    visit(node.left);
    print(node.value);
    visit(node.right);
  }

  void visit2(Node? node) { // OK.
    if (node == null) return;
    visit2(node.left);
    print(node.value);
    visit2(node.right);
  }
}
```

*The type inference specification already says that, with null safety, a
recursive call whose result type is needed for inference is an inference
failure. Neither implementation does this today: both give the recursive call
type `dynamic`, and that `dynamic` becomes the function's inferred return type
whenever the call's result is returned. This rule replaces the inference
failure with a simple syntactic rule, and makes it an error, for consistency
with the rules for variables and parameters.*

*This makes a local function declaration behave like a top-level variable,
static field, or `late` instance field initialized with a function literal: in
`final f = (int n) => ... f(n - 1) ...;`, `f` is already an error when it has
no declared type, because its type depends on itself. In both cases, the fix
is to declare the type, after which the recursion is fine. It also means that
adding a recursive call to the body of a local function with no declared
return type causes an error at the declaration. (We considered making such a
function's return type `void`, but then adding a recursive call would silently
change the function's return type from the type inferred from its body to
`void`. We also considered making every local function with no declared return
type return `void`, as for top-level functions, but that would break far more
code, since today a non-recursive local function's return type is inferred
precisely from its body, without inventing `dynamic`.)*

#### Augmenting declarations

The rules in this section apply to introductory declarations. An augmenting
declaration that omits a type gets it from the declaration it augments, as
specified by the [augmentations][] feature, so it isn't affected. An
augmentation can't supply the introductory declaration's type, so an
introductory variable or parameter whose type can't be determined is still an
error, and an introductory declaration whose return type can't be determined
gets the default type described above, even if it's augmented (except that
an optional parameter's type can be inferred from a default value supplied by
an augmentation, as described below):

```dart
get x;                      // Type Object?: no declared type.
augment final x = 42;       // OK: x has type Object?.

f();                        // Returns void: no declared return type.
augment f() { return 42; }  // Error: f returns void.
```

*Augmentations are merged before type inference fills in the omitted types of
the introductory declaration, though (but see
[Open questions](#open-questions)). So when an augmentation supplies the
default value of an optional parameter whose introductory declaration has no
type and no default value, the parameter's type is inferred from that default
value, as described in [Parameters](#parameters):*

```dart
void f([x]);                // x has type int, from the augmentation.
augment void f([x = 0]) {}
```

[augmentations]: ../augmentations/feature-specification.md

### Invoking `Function`

In a library with the feature enabled, the type `Function` behaves as if it
had no member named `call`. The language specification has several rules that
treat a `Function` bounded type (`Function`, or a type variable or promoted
type variable whose bound is `Function` bounded) as if it had such a member.
In such a library, they don't apply:

*   **Function invocation** ("Binding Actuals to Formals"): it's a
    compile-time error to invoke an expression whose static type is `Function`
    bounded, as in `f(args)`, or a getter or field whose type is `Function`
    bounded, as in `o.callback(args)` (and likewise for `super.callback(args)`,
    `C.callback(args)`, and `E(o).callback(args)`), rather than performing a
    dynamic invocation.
*   **Ordinary method invocation** ("Ordinary Invocation"): it's a
    compile-time error to invoke a method named `call` on a receiver whose
    static type is `Function` bounded, as in `f.call(args)` or
    `f?.call(args)`.
*   **Method extraction** ("Getter Access and Method Extraction"): it's a
    compile-time error to tear off `call` from a receiver whose static type is
    `Function` bounded, as in `f.call` or `f?.call`. Since an object pattern
    reads its fields using property extraction, this also makes an object
    pattern such as `Function(:var call)` an error.
*   **Extensions** ("Applicability of an Extension" and "The call Member of an
    Extension"): a `Function` bounded type is no longer considered to have a
    member named `call`. So an extension that declares a member named `call`
    can apply to a receiver whose static type is `Function` bounded, as it can
    for any other type with no member named `call`, and then the errors above
    don't occur. For example, with `extension E on Object { void call(int x)
    {} }` in scope, `f(1)` and `f.call(1)` invoke `E.call`.

*The same applies when the receiver's static type is `Function?` (or another
nullable `Function` bounded type), whether the access is null-aware or not:
`Function` has no `call` member to look up.*

```dart
class C {
  void call(int x) {}
}

void f(Function g, Function? n, void Function(int) h, Object? o) {
  g(1);                         // Error.
  g.call(1);                    // Error.
  var c = g.call;               // Error.
  n?.call(1);                   // Error.
  n!(1);                        // Error.
  var d = n?.call;              // Error.
  if (o case Function(:var call)) {} // Error.
  (g as dynamic)(1);            // OK: an explicit dynamic invocation.
  (g as void Function(int))(1); // OK: a cast to a function type.
  h(1);                         // OK: h has a function type.
  Function.apply(g, [1]);       // OK: Function.apply takes a Function.
  if (o is Function) {}         // OK.
  Function k = C();             // OK: implicitly tears off C.call.
}
```

*Today, invoking a `Function` is a dynamic invocation: its arguments are only
checked at runtime, just as for `dynamic`. But nothing in the source says so,
and the type `Function` is often written where a specific function type was
intended (for example, a callback that's always called with no arguments).
Making the invocation an error means that every dynamic invocation in a
library with the feature enabled can be traced to a type that is, or was cast
to, `dynamic`. It also makes `Function` a tag interface for function types,
just as `Record` is for record types: a supertype of all function types, with
only the members of `Object`.*

*Tearing off `f.call` can't cause a dynamic invocation by itself (it just
evaluates to `f`), but we're making it an error too, so that `Function`
consistently has no `call` member.*

*This also resolves a concern about least upper bounds. When two function
types have different shapes (for example, different numbers of positional
parameters), their least upper bound is `Function`, so today inference can
produce an expression that can be invoked with no compile-time checking:*

```dart
void f(bool b) {
  var g = b ? (int x) => x : () => '';  // g has type Function.
  g(1, 2, 3);  // Today: accepted, throws at runtime. With this feature: error.
}
```

*With this feature, the least upper bound is still `Function`, but such an
expression can no longer be invoked without casting to `dynamic`.*

### What doesn't change

*   **Explicit `dynamic`** keeps its meaning, and so does everything derived from
    it: member accesses, calls, and index operations on `dynamic` still have
    type `dynamic`.
*   **`for`-`in` over a `dynamic` iterable.** The language specification says
    that when the static type of the iterable is a top type, the loop treats it
    as `Iterable<dynamic>`. But it's a compile-time error unless that type is
    assignable to `Iterable<dynamic>`, so the only valid case is iterating a
    `dynamic` value. Giving the loop variable type `dynamic` then is a
    deliberate choice that follows from the iterable being `dynamic`, not an
    invented `dynamic` (the author has said "trust me", and the elements are
    trusted the same way). It's unchanged.

    ```dart
    for (var item in decoded['items']) {  // decoded is dynamic
      print(item['name']);                // item is dynamic, as today
    }
    ```

*   **Override inference failures.** When override inference can't combine the
    signatures of the overridden members, implementations give the missing types
    `dynamic` today, but always together with a compile-time error. That's error
    recovery, unchanged by this feature.
*   **Bottom types** produced by instantiate to bound in contravariant positions
    stay `Never`.
*   **Type parameter bounds for subtyping.** An omitted bound already means
    `Object?` for bounds checking and subtyping. Only instantiate to bound used
    `dynamic`, and that's what changes.

## Runtime semantics

This feature adds no new runtime behavior. But because some inferred types
change, some reified types change too:

```dart
List x = [];   // a List<Object?> at runtime (was List<dynamic>)
Object f() sync* { yield 1; }  // returns an Iterable<Object?> (was Iterable<dynamic>)
g() {}         // tears off as a void Function() (was dynamic Function())
```

Where a reified type changes only by replacing `dynamic` with another top type
(`Object?` or `void`), as in the examples above, `is` and `as` checks behave
the same either way, since the two types are mutual subtypes. The difference
can only be observed through `Type` objects, for example obtained using
`runtimeType`, and inspected using `==` or `toString()`.

When a dynamic invocation of a generic function omits the type arguments,
they're filled in using instantiate to bound, under the rules of the library
declaring the type parameters rather than the invoking library. *This is an
exception to the rule in
[Which library's rules apply](#which-librarys-rules-apply): a dynamic
invocation has no static type arguments to fill in at compile time, so the
invoking library's rules can't be applied.* So if the type parameters are
declared in a library with the feature enabled, the type arguments are
affected by both of the feature's changes to instantiate to bound (see
[Instantiate to bound](#instantiate-to-bound)): an omitted bound gives
`Object?` (was `dynamic`), and so does cycle breaking, for a bound that refers
to a type parameter (as in `T extends Comparable<T>`). For example:

```dart
List<T> f<T>() => <T>[];  // in a library with the feature enabled

void g(dynamic h) {
  print(h().runtimeType);   // g(f) prints List<Object?> (was List<dynamic>)
}
```

This applies to generic functions, methods (including inherited ones and
`call` methods), and function literals, however they're invoked dynamically
(including through a static type of `Function` in a library without the
feature, and using `Function.apply`). For a torn-off generic constructor, the
type parameters in question are those of the class, extension type, or
typedef, as appropriate. For a `noSuchMethod` forwarder, the type parameters
in question are those of the member signature it implements, so the type
arguments are filled in under the rules of the library declaring that member.
If the forwarder implements a combined member signature, which has no single
declaration, they're filled in under the rules of the library containing the
class or enum that induces the combined member signature (see
[Combined member signatures](#combined-member-signatures)).

Some changes make a reified type more specific, though, and those can also
change the outcome of `is` and `as` checks, and of dynamic invocations:

*   **Parameter types inferred from default values.** Given `void f([x = 0])`,
    `f` has runtime type `void Function([int])` (was
    `void Function([dynamic])`), so `f is void Function([String])` is now
    false, and a dynamic invocation `(f as dynamic)('a')` now throws.
    Similarly, given `void g([x = null])`, `g` has runtime type
    `void Function([Null])`, so `(g as dynamic)(1)` now throws.
*   **Variables initialized with `null`.** Given `class C { var x = null; }`
    (or `class C([var x = null]);`), the setter for `x` now accepts only
    `null`, so a dynamic assignment `(c as dynamic).x = 1` now throws.
*   **Generators with no `yield`.** Given `var f = () sync* {};`, `f()` is now
    an `Iterable<Never>` (the CFE gives `Iterable<Null>` today), so
    `f() is Iterable<int>` is now true.
*   **Function literals in a function type context with an omitted return
    type.** A function literal whose context return type is `void` gets
    inferred return type `void`. So now that `Function()` means
    `void Function()`, a function literal passed to it is inferred
    differently:

    ```dart
    void g(Function() callback) {
      print(callback is int Function());
    }

    void main() {
      g(() => 1);  // Today: prints true. With this feature: prints false.
    }
    ```

The runtime type of a torn-off method's parameters follows the method's
declaration. *Today the language specification says that a parameter with no
type annotation has runtime type `dynamic` in the torn-off function, which
doesn't account for override inference. The implementations already use the
inferred type, and the specification text should be updated (see
[Specification cleanups](#specification-cleanups)).*

## Language versioning

This feature is a breaking change, so it's language versioned. The rules above
apply to declarations and expressions in libraries whose language version has
the feature enabled. This section describes what happens when those libraries
interact with libraries that have earlier language versions.

**Each declaration has one type, determined by the language version of the
library that declares it.** Every reader sees that type, regardless of its own
language version. Likewise, the type of an expression is determined by the
rules of the library containing it, including any type arguments filled in by
instantiate to bound or by inference (see
[Which library's rules apply](#which-librarys-rules-apply)).

```dart
// lib1.dart, language version without the feature
List x = [];

// lib2.dart, language version without the feature
import 'lib1.dart';
void f() {
  x[0].foo;   // OK: x is List<dynamic>.
}

// lib3.dart, language version with the feature
import 'lib1.dart';
void f() {
  x[0].foo;   // OK: x is List<dynamic>, its declared type.
}

// lib1b.dart, language version with the feature
List x = [];

// lib2b.dart, language version without the feature
import 'lib1b.dart';
void f() {
  x[0].foo;   // Error: x is List<Object?>.
}
```

*This is how earlier changes to inference have worked. For example, a library
on language version 2.17, before horizontal inference, sees the type of
`var f = [1, 2].fold(0, (a, b) => a + b);` declared in a newer library as `int`,
even though the same initializer inferred in the 2.17 library would be an
error.*

*Similarly, the rule in [Invoking `Function`](#invoking-function) follows the
library containing the invocation. Invoking a `Function`-typed declaration
is an error in a library with the feature enabled, wherever the declaration
is, and it's still allowed in a library without the feature.*

*Because the migration (see [Migration](#migration)) makes every affected type
explicit before the language version is bumped, opting a library into this
feature doesn't change any type its users see. Its users are only affected if
its author later changes a declaration's type, for example from `List<dynamic>`
to `List`, which is an ordinary API change. The one exception is dynamic
invocations: at runtime, a dynamic invocation of one of the library's generic
functions that omits the type arguments may get `Object?` instead of `dynamic`
(see [Runtime semantics](#runtime-semantics)).*

*A class on an older language version that overrides a member declared in a
library with the feature enabled gets that member's types through override
inference, as usual. For example, an untyped parameter in the override may get
type `Object?`.*

*Since each declaration has one type, which every library sees, mixing
libraries on different language versions raises no soundness questions.*

## Compatibility

Moving a library to a language version that has this feature can break code in
that library in these ways:

*   Code that relied on `dynamic` produced by instantiate to bound, by
    unconstrained inference, or by a greatest closure, now sees `Object?`, so
    member accesses and calls that were dynamically dispatched become
    compile-time errors.
*   Variables with no type and no initializer, and parameters with no type and
    nothing to infer one from, become compile-time errors.
*   Omitted return types that can't be inferred (other than those of recursive
    local functions, which become errors) change from `dynamic` to
    `void` (or `Object?`, for getters and operators), so code that relied on
    `dynamic` becomes a compile-time error. For example, the result of a
    function with no declared return type can't be used, a block body of such
    a function can't contain `return e;`, and an `async` function with no
    declared return type can't be awaited.
*   Untyped variables whose initializer has type `Null` (as in
    `var x = null;`) change from `dynamic` to `Null`, so assigning any other
    value to them becomes a compile-time error.
*   Untyped optional parameters with a default value change from `dynamic` to
    the default value's type, so code that relied on `dynamic` (for example,
    assigning a `String` to a parameter whose default is `0`) becomes a
    compile-time error. If the default value has type `Null`, the parameter's
    type becomes `Null`, so passing any other argument becomes a compile-time
    error.
*   Recursive local functions with no declared return type become
    compile-time errors.
*   Invoking an expression whose static type is `Function` becomes a
    compile-time error (see [Invoking `Function`](#invoking-function)).

Some specific cases are worth calling out:

*   **Extension members.** Extension members never apply to a receiver whose
    static type is `dynamic`, but an extension on `dynamic`, on `Object?`, or
    on a type variable (as in `extension<T> on T`) does apply to a receiver of
    type `Object?`. So when a receiver's type changes from `dynamic` to
    `Object?`, a member access that used to be dynamically dispatched may
    resolve to an extension member instead. If the object also has an instance
    member with the same name, this silently changes behavior, with no
    compile-time error:

    ```dart
    extension E on Object? {
      String foo() => 'extension';
    }

    class C {
      String foo() => 'instance';
    }

    void main() {
      List l = [C()];
      print(l[0].foo());
      // Today: 'instance' (l is List<dynamic>; dynamic dispatch)
      // With this feature: 'extension' (l is List<Object?>)
    }
    ```

    The migration (see [Migration](#migration)) preserves the old behavior,
    since it makes the `dynamic` explicit.

    Similarly, an extension that declares a member named `call` and applies
    to `Function` (for example, an extension on `Object`) never applies to a
    receiver of type `Function` today, but does with this feature (see
    [Invoking `Function`](#invoking-function)). So invoking a `Function`
    could silently start invoking the extension's `call` instead of
    performing a dynamic invocation. The migration prevents this too, since
    it casts such invocations to `dynamic`. Extensions declaring `call` on
    `Function`, `Object`, or `Object?` are expected to be very rare.

*   **Error handlers taking `Function`.** The parameter of `Future.catchError`,
    the `onError` parameter of `Future.then`, and the `onError` parameter of
    `Stream.listen`
    are declared with type `Function`, because a handler may take either one
    argument or two. So a handler like `future.catchError((e) { ... })` has no
    context for its parameter types, and its untyped parameters become errors
    (unless they're named `_`).
    They need to be typed, as in `(FormatException e) { ... }` or
    `(Object e, StackTrace s) { ... }`. This pattern is common, so it's likely
    to be a significant source of errors from the parameter rule.
*   **Primary constructors.** A declaring parameter with no type annotation, no
    type from override inference, and no default value becomes an error, even
    though today it has type `Object?` rather than `dynamic`. One whose default
    value is `null` gets type `Null`, where today it has type `Object?`.
*   **`main`.** `main() {}` and `main() async {}` now have return type `void`.
    Code that uses the result of calling `main` breaks. In particular, test
    runners sometimes write `await other_test.main();`, which becomes an error
    if `other_test.main` is `async` with no declared return type, because the
    awaited expression has type `void`.
*   **Generators with no `yield`.** A generator function literal or local
    function with no `yield` now has element type `Never`, so code that relies
    on a different element type for its result can break. For example, given
    `var l = (() sync* {})().toList();`, `l.add(null)` compiles today (the
    analyzer infers `List<dynamic>` and the CFE `List<Null>`) but is a
    compile-time error with this feature. Such code should be rare. *(The change
    to generators declared to return a supertype of `Object` can't break code at
    compile time; see [Runtime semantics](#runtime-semantics).)*
*   **`Type` objects as map keys.** Although `dynamic` and `Object?` are mutual
    subtypes, the `Type` objects for two types that differ only in `dynamic`
    versus `Object?` aren't equal: for example, on the Dart VM, a `Type` object
    for `C<dynamic>` isn't `==` to one for `C<Object?>`. So code that uses
    `Type` objects as map keys can fail to find an entry, if the code that adds
    the entry and the code that looks it up reify different type arguments.
    This can't happen as a direct result of a migration that makes every
    `dynamic` explicit (though it can if the migration uses one of the
    shortcuts described in [Migration](#migration)). But it can happen later,
    during an incremental migration, if a raw type is written (or the
    migration's `<dynamic>` is removed) in a library that has the feature
    enabled, while a library that hasn't been migrated, or that still says
    `<dynamic>`, refers to the same type. Examples of code that is exposed to
    this include dependency injection frameworks that key providers by `Type`
    literals, and mocking libraries that keep a registry of values keyed by
    type (such as `package:mockito`'s `provideDummy`, which stores dummy value
    builders in a `Map<Type, ...>` and looks them up using a type argument).
    See also [Open questions](#open-questions).

## Migration

*This section is not normative.*

The intended migration is `dart migrate`, which enables a set of lints and
applies their quick fixes *before* the project's language version is bumped.
Each lint runs under the old language version and finds the places where
inference (or, for invocations of `Function`, invocation) *will* behave
differently once the feature is enabled; each fix makes the old behavior
explicit, usually by inserting `dynamic`. After that, bumping the language
version changes nothing.

Under this approach, a site where the feature reports an error costs the same
to migrate as a site where it changes a type (to `Object?`, `void`, `Null`,
or a default value's type): both are fixed by writing the type the
declaration has today (usually `dynamic`, but `Object?` for an untyped
declaring parameter of a primary constructor).

The migration uses a new set of lints, written for this purpose, rather than
the existing diagnostics that detect similar cases (listed in the table below
for reference). Changing what the existing diagnostics report, or which fixes
they offer, would be a breaking change for the projects that already enable
them. The migration lints only report in libraries where the feature isn't
enabled; in a library where it is enabled, there's nothing left to migrate, so
they report nothing. Being new, they can also cover cases that the existing
diagnostics don't. For example, `strict-raw-types` doesn't flag a raw type
used as a type literal (`var t = List;`) or in a type test (`o is List`), but
both change meaning under this feature.

| Change | Similar existing diagnostic | Fix |
|---|---|---|
| Raw types (including in `with` clauses, type literals, and type tests) | `strict-raw-types` (except type literals and type tests) | `List` → `List<dynamic>` |
| Object patterns with an unconstrained type argument (`case Foo(:var x):`) | none | `Foo` → `Foo<dynamic>` |
| Unconstrained generic inference, empty collection literals | `inference_failure_on_function_invocation`, `inference_failure_on_generic_invocation`, `inference_failure_on_instance_creation`, `inference_failure_on_collection_literal` | add explicit type arguments |
| Variables with no type and no initializer | `inference_failure_on_uninitialized_variable` | add `dynamic` |
| Untyped parameters (other than declaring parameters) | `inference_failure_on_untyped_parameter` (note: the lint currently skips unused parameters) | add `dynamic` |
| Untyped optional parameters with a default value (other than declaring parameters) | `inference_failure_on_untyped_parameter` | add `dynamic` |
| Untyped declaring parameters of primary constructors with no default value, or with a default value of type `Null` | none | add `Object?` (their current type) |
| Omitted return types | `inference_failure_on_function_return_type` | add `dynamic` |
| `var x = null;` | none | `dynamic x = null;` |
| Extra optional closure parameters | none | add `dynamic` |
| Recursive local functions | none for local functions | add the return type the function has today (inferred from its body, with the recursive calls typed as `dynamic`) |
| Greatest closure (function literal returns) | none | add explicit types |
| Generators with no `yield` (function literals and local functions) | none | local functions: add a return type such as `Iterable<dynamic>`; function literals can't declare a return type, so they need an explicit context type or manual attention |
| Invocations of an expression whose static type is `Function` bounded (including type variables bounded by `Function`, invocations through `call`, and tear-offs of `call`), and object patterns that read `call` from a `Function` bounded type | `avoid_dynamic_calls` (which also flags invocations of `dynamic`) | invocations: add `as dynamic`, as in `(f as dynamic)(args)`, or `(f as dynamic)?.call(args)` to keep null-shorting (see below for a better fix); tear-offs of `f.call` or `f?.call`: remove `.call` or `?.call`, which gives the same value and static type; object patterns such as `Function(:var call)`: manual attention (for example, bind the matched value itself) |

None of the existing diagnostics has a quick fix today, so all the fixes need
to be written. Fixes that would insert `Object?` (which some existing tools do
when adding a type annotation) aren't semantics-preserving where the current
type is `dynamic`; the migration must insert `dynamic` there.

Three cases don't need migration, or can't be migrated:

*   The greatest-closure change for conditional expressions, `??`, and `??=`
    only changes what the CFE does. The analyzer already uses `Object?`, so any
    affected code already shows an analyzer error.
*   The element type of a generator declared to return a supertype of `Object`
    can't be observed at compile time; only the reified type argument changes.
*   The type arguments filled in for a dynamic invocation of a generic function
    declared in the library (see [Runtime semantics](#runtime-semantics)) can
    only be observed at runtime. Preserving them would mean changing the
    function's declared bounds (for example, to `extends dynamic`), which
    would change its API, so the migration leaves them alone.

As indicated in the table above, one case can't always be migrated
mechanically: a generator function literal with no `yield`, such as
`() sync* {}`. A function literal can't declare a return type, so its old
element type can only be preserved by giving it an explicit context type (for
example, `Iterable<dynamic> Function() f = () sync* {};`) or by adjusting the
code that uses its result by hand. Because such generators, and code that
depends on their element type, should be rare, this is expected to be
acceptable.

Some fixes can do better than inserting `dynamic`:

*   **`main`:** a top-level function named `main` with no declared return type
    and no `return e;` statements can be left alone, whether or not it's
    `async`: its return type becomes `void`, rather than `dynamic`. *This isn't
    semantics-preserving: code that calls `main` and uses its result would
    break (see [Compatibility](#compatibility)). We expect such code to be
    rare.*
*   **Error handlers:** a fix can insert `Object e` (and `StackTrace s`) rather
    than `dynamic e` when the handler body doesn't rely on `e` being `dynamic`.
    For `Future.catchError`, a fix could instead convert the call to use the
    `Future.onError` extension method. Its handler parameter has the function
    type `FutureOr<T> Function(E, StackTrace)` rather than `Function`, so the
    handler's parameters get useful types from the context. For example,
    `future.catchError((e) { ... })` could become
    `future.onError<Object>((e, _) { ... })`. Some caveats:
    *   The handler must take two parameters, so a one-parameter handler needs
        a stack trace parameter added (as with `_` above).
    *   The handler's return type is checked against `FutureOr<T>` at compile
        time, rather than at runtime, so a handler that returns a value of the
        wrong type (including a block body that can complete without returning
        a value, when `T` isn't nullable) becomes a compile-time error.
    *   The `onError` parameters of `Future.then` and `Stream.listen` have no
        equivalent.
*   **Invocations of `Function`:** instead of inserting `as dynamic`, a fix can
    change the `Function`-typed declaration's type to a specific function
    type, when it can verify that the change preserves the program's
    behavior. That requires that:
    *   the declaration is only visible in the library (usually a local
        variable or a private declaration);
    *   every value that can flow into it has a more specific function type,
        and every use of it is compatible with that type; and
    *   the change doesn't affect any other inferred or reified type in the
        library. For example, if the value is put into a list literal with no
        context type, the list's reified type argument would change, so the
        fix must either leave the declaration alone or also give the list an
        explicit type argument.

    In a sample of Google's internal code, the first two conditions held for
    about a third of the sites where a specific function type would fit.

Inserting `dynamic` everywhere is conservative. In many places, changing a
type from `dynamic` to `Object?` would make no difference (for example, a raw
`List` whose elements are only passed along), so the raw type could be left
alone and simply take on its new meaning. A migration that inserts `dynamic`
only where it matters would have to check, for each site, whether the new
rules cause a compile-time error, resolve a member access differently (see
the extension members case in [Compatibility](#compatibility)), or change a
reified type argument. Writing and maintaining a dedicated tool to do that
would probably cost more than it's worth for this migration. However, the
author has recently started investigating how difficult it would be to add
"what if" functionality to the analyzer, allowing lints to speculatively
re-analyze statements and function bodies under changed circumstances. If
those investigations pan out, it might be possible to write a migration lint
that inserts `dynamic` only where it matters, without too high a maintenance
burden. Even then, this would only apply to declarations that aren't visible
outside their library, since changing the type of a public declaration
changes what other libraries see (see
[Language versioning](#language-versioning)).

Even without "what if" analysis, there are two ways to avoid inserting
`dynamic` in some common cases:

*   **Discarded results.** Some invocations can be recognized as safe to leave
    alone just by looking at the invocation and the declaration it invokes.
    For example, a type parameter that only appears in the return type doesn't
    matter if the return value is discarded. Similarly, a type parameter that
    only appears in the types of optional parameters doesn't matter if no
    arguments are passed for them. `Future.delayed(duration)` is a common case
    of both: `T` appears only in the return type `Future<T>` and in the
    omitted callback parameter, and the result is usually discarded (as in
    `await Future.delayed(duration);`).
*   **Classes designed to be used raw.** Some generic classes are meant to be
    used without type arguments. (The analyzer lets such a class be annotated
    with `@optionalTypeArgs`, from `package:meta`, so that `strict-raw-types`
    doesn't flag raw uses of it.) If such a class's type parameter has no
    bound, its author can change the declaration from `class C<T>` to
    `class C<T extends Object?>` before migrating. Raw uses of `C` then mean
    `C<Object?>` under the old rules as well as the new ones, so the migration
    has nothing to insert at those uses. *This is a far less invasive
    migration than inserting `<dynamic>` at every raw use, since only the
    declaration has to change. (The change takes effect immediately, in every
    library that uses `C` raw, so those uses still need to be checked, but
    they don't need to be edited.)*

Another possibility is a **public-API-only** mode, in which the migration
inserts `dynamic` only where a type is part of the library's public API: the
signatures of declarations visible outside the library (parameter types,
return types, field and top-level variable types, supertypes, type parameter
bounds, and typedefs), including types that are inferred for public
declarations (such as a public `var items = [];`). Inside the library (in
function bodies, local variables, and private declarations), types would be
allowed to change from `dynamic` to `Object?`, `void`, `Null`, or a default
value's type, and the developer would take responsibility for checking and
fixing the effects of those changes. (Untyped variables and parameters inside
the library whose types can't be determined, and recursive local functions
with no declared return type, would still need types written, since they
become errors.) This protects against the most expensive mistake,
silently changing a type that other libraries see, while avoiding most of the
churn of inserting `dynamic` everywhere. Open questions for this mode include
whether the unit of migration is the library or the package (declarations in a
package's `lib/src/` that aren't exported are only visible within the
package), and how to warn about places inside the library whose meaning
changes without a compile-time error (such as the extension members case in
[Compatibility](#compatibility)).

If an author bumps a library's language version without running the
migration, most untyped variables and parameters, and recursive local
functions with no declared return type, become errors, which point to the
places that need attention. But the other changes don't necessarily
cause errors in the library itself: raw types and other invented type
arguments becoming `Object?`; omitted return types becoming `void` or
`Object?`; untyped variables whose initializer has type `Null`, and untyped
optional parameters with a default value, getting the type of the initializer
or default value; and untyped `_` parameters becoming `Object?`.
The types of its declarations can change silently, while code in other
libraries that relied on `dynamic` breaks, or silently changes behavior (see
the extension members case in [Compatibility](#compatibility)).

## Tooling

*This section is not normative.*

*   **Analyzer options.** The `strict-raw-types` and `strict-inference`
    analyzer modes flag places where Dart invents `dynamic`. In a library where
    the feature is enabled, those places don't exist: a raw type or an
    unconstrained type argument means `Object?`, an untyped variable or
    parameter whose type can't be determined is a compile-time error, and an
    omitted return type gets a default type (or, for a recursive local
    function, is a compile-time error).
    So in such a library, the analyzer shouldn't report the diagnostics
    associated with these modes (`strict_raw_type` and the
    `inference_failure_on_*` diagnostics), even if the modes are enabled in
    `analysis_options.yaml`.

    *Some of this follows from what the diagnostics already check: for
    example, `strict_raw_type` is only reported when instantiate to bound
    produces `dynamic`. But some of the `inference_failure_on_*` diagnostics
    (such as `inference_failure_on_function_invocation`) are reported whenever
    inference leaves a type argument unconstrained, whatever type fills it in,
    so they need an explicit change.*

    *This supports the following workflow. A developer runs `dart migrate`,
    which changes `void f(List items)` to `void f(List<dynamic> items)`. After
    the library's language version is bumped, they decide that `List<Object?>`
    is what they want, and delete `<dynamic>`. The result means what they
    intend, so it shouldn't be flagged, even if their `analysis_options.yaml`
    still enables `strict-raw-types`.*

    Once the feature is enabled by default, and the `analysis_options.yaml`
    files in the ecosystem have been cleaned up, `strict-raw-types` and
    `strict-inference` can be deprecated.
*   **`avoid_init_to_null`.** This lint flags `var x = null;` and suggests
    removing `= null`. With the feature enabled, that would turn a declaration
    of type `Null` into an error (for a variable, or for an optional parameter
    whose default value is `null`), or, for a parameter named `_` (as in
    `void f([_ = null]) {}`), change its type from `Null` to `Object?`. So the
    lint shouldn't fire on declarations with no type annotation when the
    feature is enabled, unless their type comes from somewhere other than the
    initializer or default value (override inference, or a function literal's
    context), in which case removing `= null` doesn't change it. *A better fix
    for such a declaration may be to replace `var` with a type, or to remove
    `= null` and add a type; this is to be investigated during
    implementation.*
*   **Implementation notes.**
    *   The shared front-end code passes a `topType` parameter when computing
        greatest closures, solely so that the analyzer and the CFE can use
        different top types. When the feature is enabled, both the analyzer and
        the CFE will use `Object?`.
    *   The analyzer returns `Map<dynamic, dynamic>` directly for an empty `{}`
        with no context, without going through inference, so that code needs to
        change too.
    *   For a generator with no `yield` and no context, the analyzer infers
        element type `dynamic` and the CFE infers `Null` (or `Never` when the end
        of the body is unreachable). Both change to `Never`.
    *   Separately from this feature, the analyzer used to ignore a `yield* e;`
        statement when `e` has type `dynamic` or `Never`, so it inferred
        `Iterable<int>` for `() sync* { yield 1; yield* d; }` where the CFE
        inferred `Iterable<dynamic>`. This has been fixed in the analyzer to
        match the CFE ([sdk#64825][]), so `yield* (throw 'x')` alone now gives
        `Never` in both tools.

[sdk#64825]: https://github.com/dart-lang/sdk/issues/64825
[sdk#63795]: https://github.com/dart-lang/sdk/issues/63795
[language#4724]: https://github.com/dart-lang/language/pull/4724

## Specification cleanups

While making the changes above, the following stale text in the language
specification should also be fixed. None of these items changes the meaning of
the specification as it's implemented today.

*   "Type dynamic": the statements that declarations with no type annotation have
    type `dynamic` and that omitted type arguments default to `dynamic` predate
    instantiate to bound and type inference.
*   "Parameterized Types": the statement that an omitted bound is `dynamic`
    conflicts with the section "Generics" and with null safety, where an
    omitted bound is `Object?`.
*   "The Instantiation to Bound Algorithm": the cycle-breaking and substitution
    steps still say to substitute `Null` in contravariant positions; null safety
    changed this to `Never`.
*   "Try": the desugaring still uses `on dynamic catch`, which null safety
    changed to `Object`.
*   "Instance Method Closurization" and "Super Closurization": a parameter with
    no type annotation is said to have runtime type `dynamic`, which ignores
    override inference; covariant parameters are said to have runtime type
    `Object`, which should be `Object?`.
*   "For-in": "a top type" can be reworded as "`dynamic`", since the other top
    types are already errors there.
*   "Overview": the statement that omitted type annotations are "generally
    filled in with the type `dynamic`" predates instantiate to bound and type
    inference, and should be updated to describe them instead.
*   "Combined Member Signatures" (and the null safety specification's
    corresponding section): the specifications don't say what instantiate to
    bound gives for the type parameters of a combined member signature (see
    [Combined member signatures](#combined-member-signatures)). For libraries
    without this feature, the behavior of the implementations should be
    specified ([language#4876][]).

[language#4876]: https://github.com/dart-lang/language/issues/4876

The following items in the language specification need to change to match the
new behavior:

*   "Type FutureOr": the name `FutureOr` used as an expression is said to denote
    a `Type` object for `FutureOr<dynamic>`. With the feature enabled it should
    be `FutureOr<Object?>`, matching how other raw types used as expressions are
    handled by instantiate to bound.
*   "Lists" and "Set and Map Literal Inference": with an unconstrained context,
    the inferred element (or key and value) type of a collection literal is
    specified as the least upper bound of the element types, which doesn't
    cover a literal with no elements. These sections should say that such a
    literal gets `Object?` type arguments (or defer to generic inference and
    instantiate to bound, which gives the same result).
*   "Binding Actuals to Formals", "Ordinary Invocation", and "Getter Access and
    Method Extraction": the rules that treat a `Function` bounded receiver like
    `dynamic` for invocations and for `call` should apply only in libraries
    without the feature (see [Invoking `Function`](#invoking-function)).
*   "Applicability of an Extension" and "The call Member of an Extension": the
    rules that consider `Function` to have a member named `call` should apply
    only in libraries without the feature. (Both say "the type `Function`",
    but the implementations treat a type variable bounded by `Function` the
    same way; with the feature, neither has a member named `call`.)

The type inference specification (`resources/type-system/inference.md`) needs
these updates to match:

*   The rules that give `dynamic` to untyped function literal parameters with
    no context, or with no corresponding parameter in the context, should
    follow [Parameters](#parameters) (usually making them errors).
*   The rule that gives `dynamic` to a parameter with no corresponding
    parameter in the combined member signature should follow
    [Parameters](#parameters).
*   The rule that gives `dynamic` to an untyped variable with no initializer
    should make it an error, unless override inference provides a type (see
    [Variables](#variables)).
*   The rule for a variable whose initializer has type `Null` should be
    removed, so that such a variable gets type `Null`. (It currently says "a
    subtype of `Null`", which would include `Never`, although the
    implementations only apply the rule to `Null`.)
*   The rule that gives `dynamic` to omitted return types should give `void`,
    or `Object?` for getters and operators other than `[]=` (see
    [Return types](#return-types)).
*   It should describe inferring an untyped optional parameter's type from its
    default value, giving an untyped `_` parameter (other than a declaring
    parameter) with no other source of a type the type `Object?`, and making
    any other untyped parameter with no other source of a type an error.
*   Its description of recursive local functions should say that the rule in
    [Recursive local functions](#recursive-local-functions) applies, making
    it a compile-time error when the function has no declared return type.
*   Its rule for the initial value of `T` when computing the actual returned
    type of a block body sets `T` to `Null` if the end of the block is
    reachable, without excluding generators. For a `sync*` or `async*`
    function literal or local function, `T` should start as `Never` whether
    or not the end of the block is reachable, matching
    [Generator element types](#generator-element-types). (As written, the rule
    would also give `() sync* { yield 1; }` element type `int?`; both
    implementations already give `int`.) *([language#4724][] makes this
    change.)*
*   Its rule for `yield* e;` in function literal return type inference only
    covers an `e` whose type has `Iterable<E>` (or `Stream<E>`) as a
    superinterface. It should say that an `e` of type `dynamic` contributes
    `dynamic`, and an `e` of type `Never` contributes `Never`.

The [primary constructors][] feature specification gives an untyped
declaring parameter type `Object?` when it has no default value, or when its
default value has type `Null`. With this feature enabled, the first becomes an
error and the second gets type `Null` (see [Parameters](#parameters)), so that
specification's rules should note that they apply only to libraries where this
feature isn't enabled.

## Possible extensions

*This section is not normative. It describes two related changes that could be
made together with this feature, or later. Neither is part of this proposal.*

### Requiring `override` for override inference

Under this proposal, a member with missing types still gets them from override
inference, with nothing in its declaration to say so:

```dart
abstract class A {
  void m(int x);
}

class B extends A {
  void m(x) {}  // x is int, from A.m.
}
```

A reader of `B` can't tell whether `x` has a type without looking at `B`'s
supertypes. An extension could limit override inference to members marked with
an `override` keyword, as proposed in [language#1610][] (see
`working/1610 - override/proposal.md`). A member without the keyword would then
fall under this proposal's rules for declarations without a type, so in
`void m(x) {}` above, `x` would be an error, whereas in
`override void m(x) {}`, `x` would have type `int`.

[language#1610]: https://github.com/dart-lang/language/issues/1610

Considerations:

*   **Dependency.** The `override` keyword proposal hasn't been accepted, so
    this extension can't happen until it is.
*   **Breaking change.** Every override that relies on override inference and
    lacks the keyword would break. The `override` proposal itself notes that
    requiring the keyword in order to get the supertype's signature would be
    breaking, and it was later revised so that omitting `override` isn't an
    error (only a spurious `override` is). The migration would need to add
    the keyword wherever override inference is used, and could also convert
    existing `@override` annotations to the keyword. Adding it to every
    override, even unannotated ones, would match what users might expect, but
    could break packages that support a range of dependency versions: a member
    that overrides something under one version of a dependency might not under
    another, and a spurious `override` is an error.
*   **Fields with initializers.** Today, override inference takes precedence
    over an initializer. In this example, `x` has type `num`, not `int`:

    ```dart
    abstract class Base {
      num get x;
      set x(num v);
    }

    class Sub extends Base {
      var x = 0;  // x is num, from override inference.
    }
    ```

    If override inference required the keyword, `var x = 0;` without
    `override` would get type `int` from its initializer, and its implicit
    setter would no longer be a valid override of `set x(num v)`. The extension
    would need to decide whether that's acceptable, or whether fields need
    different treatment.

### Raw types as `_` in downwards contexts

Under this proposal, a raw type means instantiate to bound, so `List` means
`List<Object?>`:

```dart
List x = [3];  // x is List<Object?>, holding an <Object?>[3].
```

That's safe, but probably not what the author meant. An extension could treat
a raw type that's used as the declared type of a variable with an initializer
as having `_` (an unknown type to be inferred) for each missing type argument.
The initializer would then be inferred in the context `List<_>`, and the type
arguments would come from it:

```dart
List x = [3];  // Inferred as List<int> x = <int>[3];
```

With this extension, a raw type in such a position would give the precise
type, rather than a safe but uninformative one.

Considerations:

*   **Which positions.** It only makes sense where there's an expression to
    infer from, like a variable's initializer. A parameter type (`void f(List
    x)`) or a return type has nothing to infer from, and inferring a return
    type from the body would make a function's signature depend on its body.
    Those raw types would still mean instantiate to bound.
*   **Timing.** Shipping this extension together with this feature means
    affected code is migrated once. Shipping it later would be a second
    breaking change, because types that this feature makes `Object?` would
    become more specific, so for example `List x = [3]; x.add('a');` would
    break.
*   **`is` and `as`.** A similar affordance could apply to type tests and
    casts:

    ```dart
    Iterable<int> it = ...;
    if (it is List) ...  // Could promote `it` to List<int>.
    it as List;          // Could cast to List<int>.
    ```

    Today, `it is List` doesn't promote `it` at all, because `List` means
    `List<dynamic>`, which isn't a subtype of `Iterable<int>`. This variant
    needs different machinery, because there's no downwards inference
    involved: the type arguments would have to be computed from the static
    type of `it`, so that `it is List` succeeds exactly when `it is List<int>`
    does. Object patterns already do something similar: in
    `if (it case List())`, the pattern's type is inferred as `List<int>`. (By
    contrast, a raw type in a declared-variable pattern, as in
    `if (it case List l)`, means instantiate to bound.)

## Open questions

*   **Breakage measurements.** How much code does each part of this change
    affect? Counts should be attributed to root causes rather than raw
    diagnostics, and the error handler case should be counted separately.
*   **Augmentations and type inference.** This proposal assumes that
    augmentations are merged before type inference fills in the omitted types
    of the introductory declaration (as described in the augmentations
    feature specification), so a parameter's type can be inferred from a
    default value supplied by an augmentation. An alternative view is that
    the introductory declaration is inferred on its own, and augmenting
    declarations must then match it. Which model is intended, and what does
    it imply for parameters, fields, and top-level variables whose types are
    omitted?
*   **Normalizing `dynamic` and `Object?` at runtime.** Should `Type` objects
    for types that differ only in `dynamic` versus `Object?` be equal, so that,
    for example, the `Type` objects for `List<dynamic>` and `List<Object?>` are
    `==` and have the same `hashCode`? That would remove the hazard for
    `Type`-keyed maps described in [Compatibility](#compatibility), and it's
    arguably what users would expect, since the two types are mutual subtypes
    and behave the same in `is` and `as` checks. It could be done by
    normalizing reified types (replacing `dynamic`, and perhaps `void`, with
    `Object?`), or only in `Type.operator ==` and `Type.hashCode`. But either
    way, it would change runtime behavior for all code, regardless of language
    version, so it would need its own breaking change review, and it would
    need to be implemented on every platform.
*   **Core libraries.** Some declarations in the core libraries introduce
    `dynamic` into user code. For example, several members in `dart:async`
    (such as `StreamConsumer.close`) are declared to return a raw `Future`,
    and `jsonDecode` in `dart:convert` returns `dynamic`. When the core
    libraries are opted into this feature, the raw types would change meaning
    (from `Future<dynamic>` to `Future<Object?>`) unless they're migrated to
    `Future<dynamic>`. Should the core libraries be migrated mechanically,
    preserving their current types, or should some of these declarations be
    changed alongside this feature (for example, to `Future<void>`, or to
    return `Object?`), each of which would be a breaking change of its own?
    *(Separately, some core library code invokes `Function`-typed values
    internally; for example, `dart:async` invokes the error handlers passed
    to `Future.catchError` and `Stream.listen`. Those invocations will need
    casts when the core libraries are opted in, but that's internal to the
    core libraries and doesn't affect users.)*

## Changelog

### 1.6

-   Specify that instantiate to bound follows the language version of the
    library containing the code that needs it, not the library declaring
    the type parameters, and that a dynamic invocation follows the
    declaring library.
-   Specify instantiate to bound for the type parameters of combined member
    signatures, and add the missing pre-feature specification of them to
    Specification cleanups.
-   Note in Language versioning and Migration that opting a library in can
    change the type arguments filled in for dynamic invocations of its
    generic functions.
-   Make invoking an expression whose static type is `Function` (including
    through `call`, and tearing off `call`) a compile-time error, as if
    `Function` had no `call` method; an extension's `call` member can then
    apply to it. Update Motivation, Overview, Language versioning,
    Compatibility, Migration, and Specification cleanups to match.
-   Remove the open question about least upper bounds that produce
    `Function`, which this resolves.

### 1.5

-   Make variables and parameters whose types can't be determined
    compile-time errors, rather than giving them type `Object?`. This
    covers top-level variables and fields with no type and no initializer
    (as well as local variables, as before), and parameters with no type
    and nothing to infer one from, including declaring parameters of
    primary constructors. Untyped parameters named `_` (other than
    declaring parameters) still get type `Object?`.
-   Give a variable whose initializer has type `Null`, and an untyped
    optional parameter whose default value has type `Null`, type `Null`
    instead of `Object?`.
-   Keep `void` (or `Object?` for getters and operators) as the default
    for omitted return types (other than those of recursive local
    functions; see below).
-   Make a local function with no declared return type whose body refers
    to the function itself a compile-time error, rather than giving it
    return type `void`, for consistency with function literals used as
    initializers (whose types can't depend on themselves) and to avoid a
    recursive call silently changing a local function's return type.
-   Update Overview, Compatibility, Migration, Tooling, and Specification
    cleanups to match, and add data from open-source code and Google's
    internal codebase to the rationale for parameters and fields.
-   Remove the open questions about variables initialized with `null`
    and about top-level variables and fields with no type and no
    initializer, which have been resolved.
-   Expand the open question about least upper bounds that produce
    `Function`, describing the order dependence when one of the types is
    `Function`, making `Function` non-callable, and a warning alternative.

### 1.4

-   Use default types instead of errors for declarations whose types can't
    be determined: `Object?` for parameters (including declaring
    parameters of primary constructors, as today) and for top-level
    variables and fields with no initializer; `void` for omitted return
    types (including `async` functions, function types, old-style
    typedefs, and recursive local functions); and `Object?` for the
    return types of getters and operators other than `[]=`.
-   Keep local variable declarations with no type and no initializer as
    errors, with a rationale based on data from open-source code, and
    state that `var x = null;` getting type `Object?` is deliberate.
-   Update Compatibility, Migration (including `main`, converting
    `Future.catchError` calls to `Future.onError`, and a possible
    public-API-only migration mode), Tooling, and Specification cleanups
    to match.
-   Correct Runtime semantics, which said that changed reified types can
    only be observed through `Type` objects.
-   Specify that a parameter's type can be inferred from a default value
    supplied by an augmentation.
-   Remove the open questions about inferring parameter types from
    default values, primary constructors, and defaults instead of errors,
    which have been resolved, and add an open question about least upper
    bounds that produce `Function`.
-   Add open questions about variables initialized with `null`, top-level
    variables and fields with no type and no initializer, and how
    augmentations interact with type inference.

### 1.3

-   Specify that the `strict-raw-types` and `strict-inference` analyzer
    modes don't report in libraries with the feature enabled, and when
    they can be deprecated.
-   Specify that the migration uses a new set of lints rather than the
    existing diagnostics.
-   Describe two ways for the migration to avoid inserting `dynamic`:
    invocations whose results are discarded, and adding `extends Object?`
    to classes designed to be used raw.
-   Note the hazard for maps keyed by `Type` objects during an incremental
    migration.
-   Add open questions about normalizing `dynamic` and `Object?` at
    runtime, and about changing core library declarations.
-   Add the default bound of type parameters to the precedents, and use
    `on Object?` in the extension example.

### 1.2

-   Add an open question about defaults instead of errors (such as `void`
    for omitted return types).
-   Specify that the rules for declarations without a type apply to
    introductory declarations, not augmenting declarations.
-   Clarify wording in several places, including the types of `catch`
    clause variables, which variables a declaration needs a type for, and
    why `for`-`in` over `dynamic` keeps `dynamic`.

### 1.1

-   Note that an extension can start applying to a receiver whose type
    changes from `dynamic` to `Object?`, silently changing behavior.
-   Describe inserting `dynamic` only where it matters as a possible
    refinement of the migration.
-   Point to [sdk#63795][], which proposes the change to generators with no
    `yield` separately.
-   Note that [sdk#64825][] has been fixed.

### 1.0

-   Initial version.
