# Conditional Parts

Author: Erik Ernst

Status: Draft

Version: 1.2

Experiment flag: conditional-parts

This document specifies _conditional parts_, a feature that extends `part`
directives with configurable URIs so that different compilation
environments can select different part files for inclusion in a library _L_,
while guaranteeing that the choice of conditional part file has no effect
on the static analysis of the unconditional files of _L_ or of any library
that imports _L_.

This specification builds on [Parts with Imports][] and [Augmentations][].

[Parts with Imports]: ../../accepted/future-releases/parts-with-imports/feature-specification.md
[Augmentations]: ../augmentations/feature-specification.md

Similar ideas have been discussed in the language team for a while. For
example, [Sealed Parts][] is a proposal where private declarations in the
sealed parts are not exposed to the parent library. The proposal in this
document uses a different approach in that private declarations in
conditional parts are available to the enclosing library, but it is
enforced that they do not influence the unconditional files of the library
or downstream code by putting restrictions on the code in conditional part
files. This allows the compilation to
proceed in exactly the same manner as with regular part files when the
choice of which alternative to use has been made.

[Sealed Parts]: https://github.com/dart-lang/language/issues/3810

Another proposal is [Patch files using augmentation parts][], where
a part is marked as being an `augment part` and constrained in ways
that are similar to the constraints in the proposal in this document,
though in a much less complete form than this document. Another
difference is that this proposal allows several kinds of introductory
declarations with a public name in conditional parts, aided by
soundness restrictions.

[Patch files using augmentation parts]: https://github.com/dart-lang/language/issues/4568

## Introduction

Dart supports platform-dependent libraries through configurable URIs in `import`
and `export` directives. For example:

```dart
import 'socket_default.dart'
    if (dart.library.io) 'socket_io.dart'
    if (dart.library.js_interop) 'socket_js.dart';
```

Conditional imports can be used when platform-specific code can live in
separate libraries with public APIs. However, the static analysis of a
library that conditionally imports another library depends on a huge number
of details in the conditionally imported declarations, including
potentially every declaration in the transitively imported libraries from
there. There is no notion of a library signature, and this implies that
there is no way to ensure once and for all that the static analysis
succeeds for every possible choice at any given conditional import. The
only way it can be known that a program with conditional imports has no
compile-time errors (or other statically detected issues) is by repeating
the entire analysis of the program with every possible combination of
conditional import choices.

The main purpose of the conditional parts feature is to decouple a library
_L_ from the material that it obtains by means of a conditional part
directive choosing one of the parts _P1_ .. _Pk_, in the sense that the
static analysis of the unconditional files of _L_ or of any library or part
that imports _L_ yields the same outcome no matter which part _Pj_ is
chosen. This is achieved by specifying conditional part files such that it
is a compile-time error for them to contain anything that violates this
property.

This leads to two forms of static analysis for programs that use conditional
parts:

- _Environment-free static analysis_ analyzes the unconditional files of a
  library and any libraries that import it without assuming any compilation
  environment: conditional `part` directives are ignored, and the
  `concrete` modifier indicates whether an incomplete instance member or
  generative constructor is implemented in a conditional part rather than
  abstract or implicitly completed. For example, the Dart analyzer and IDE
  tools can perform environment-free static analysis to check that all
  configurations will work.
- _Environment-based static analysis_ assumes a particular compilation
  environment, so each conditional `part` directive in the program selects a
  known part file, which is included together with its sub-parts and
  analyzed just like a regular (non-conditional) part. For example, the
  CFE performs environment-based static analysis during compilation.

When every conditional part file satisfies the restrictions specified in
this document, environment-free static analysis and environment-based static
analysis yield the same outcome for the unconditional files of _L_ and for
any library that imports _L_.

A `part` directive can now use the same configurable URI syntax as a
conditional `import` or `export` directive to select a platform-specific
part file, while compile-time restrictions on conditional part files ensure
that the choice has no effect on the static analysis of the unconditional
files of the library or of downstream code. The configurable URI
syntax is generalized slightly, such that the "default" URI (at the front)
is optional; it is a compile-time error if no default is specified and no
configuration URI can be selected.

Consider a library that exposes a platform-specific logger and an extensible
`Channel` class:

```dart
// Library file "channel.dart".
part 'channel_default.dart'
    if (dart.library.io) 'channel_io.dart'
    if (dart.library.js_interop) 'channel_js.dart';

void logMessage(String message);

abstract class Channel {
  final String _name;

  Channel(this._name);

  factory Channel.open(String name) => _openChannel(name);

  // Abstract method: concrete subclasses must implement it, and
  // `super.send...` is a compile-time error.
  void send(String payload);

  // Implemented in a conditional part: subclasses inherit a concrete
  // implementation, and `super.close` is allowed.
  concrete void close();
}

Channel _openChannel(String name);

class BufferedChannel extends Channel {
  final List<String> _buffer = [];

  BufferedChannel(super.name);

  @override
  void send(String payload) {
    _buffer.add(payload);
  }

  @override
  void close() {
    _buffer.clear();
    super.close(); // OK: `Channel.close` is `concrete`.
  }
}
```

Each conditional part file uses a standard `part of` directive pointing
back to `'channel.dart'`, thus unambiguously pairing up these two files,
and uses `import` directives, `augment` declarations, and private helper
declarations to fill in the platform-specific implementations:

```dart
// Part file "channel_io.dart".
part of 'channel.dart';

import 'dart:io';

augment void logMessage(String message) {
  stdout.writeln(message);
  _flushStdout();
}

void _flushStdout() {
  // Platform-specific private helper local to "channel_io.dart".
}

augment abstract class Channel {
  int _closeCount = 0;

  augment void close() {
    _closeCount++;
    stdout.writeln('Closing $_name: $_closeCount');
  }
}

class _IoChannel extends Channel {
  _IoChannel(super.name);

  @override
  void send(String payload) {
    stdout.writeln('[$_name] $payload');
  }
}

augment Channel _openChannel(String name) => _IoChannel(name);
```

```dart
// Part file "channel_js.dart".
part of 'channel.dart';

import 'dart:js_interop';

@JS('console.log')
external void _consoleLog(String message);

augment void logMessage(String message) => _consoleLog(message);

augment abstract class Channel {
  augment void close() {
    logMessage('Closing $_name');
  }
}

class _JsChannel extends Channel {
  _JsChannel(super.name);

  @override
  void send(String payload) {
    logMessage('[$_name] $payload');
  }
}

augment Channel _openChannel(String name) => _JsChannel(name);
```

```dart
// Part file "channel_default.dart".
part of 'channel.dart';

Never _unsupported(String member) =>
    throw UnsupportedError('$member is not supported on this platform');

augment void logMessage(String message) => _unsupported('logMessage');

augment abstract class Channel {
  augment void close() => _unsupported('Channel.close');
}

augment Channel _openChannel(String name) =>
    _unsupported('Channel.open');
```

Notice two central properties illustrated by this example:

1. **Environment-free and environment-based static analysis**:
   Environment-based static analysis (and subsequent code generation) must
   read the conditional part selected by the compilation environment in
   order to check completeness and emit code. By contrast, environment-free
   static analysis of `channel.dart` (and of any library that imports
   `channel.dart`) ignores the conditional `part` directive and does not
   depend on any conditional part. For example, the analyzer can perform
   environment-free static analysis when summarizing `channel.dart` for
   client libraries. To preserve this property, a conditional part file
   is subject to several constraints: It cannot contain `export`
   directives, introduction of public declarations is constrained,
   superinterfaces (`extends`, `on`, `with`, or `implements`) or enum
   entries cannot be added by declarations augmenting declarations in
   unconditional files, direct subtypes cannot be added to `sealed` types
   declared in unconditional files, formal parameter default values cannot
   be specified in augmenting declarations, and augmenting declarations in
   conditional part files can only complete unconditional instance members
   or constructors that are marked `concrete` or are non-`const` `factory`
   constructors.

2. **The `concrete` modifier**: In `abstract class Channel`, both `send`
   and `close` are written without a body in `channel.dart`. Without an
   explicit distinction in `channel.dart`, environment-free static analysis
   could not tell whether `super.close()` in `BufferedChannel` is valid or
   a compile-time error, nor whether a concrete subclass of `Channel`
   inherits an implementation of `close`. Marking `concrete void close();`
   in `channel.dart` declares that `close` is an implemented member for
   which a completing augmentation must exist. Consequently, `super.close()`
   is valid, subclasses inherit `close` as concrete, and a compile-time
   error occurs during environment-based static analysis for any compilation
   environment whose selected conditional part fails to complete
   `Channel.close`. Conversely, an incomplete instance member without
   `concrete` such as `send` cannot be completed in a conditional part and
   remains an ordinary abstract member if it is not completed in an
   unconditional file. Similarly, marking an incomplete non-`const`
   generative constructor with `concrete` indicates that its initializer
   list, redirection, and/or body will be supplied by an augmentation rather
   than implicitly defaulting to an empty initializer list and empty body,
   whereas an incomplete generative constructor without `concrete` cannot be
   completed in a conditional part.

   *One might think that abstractness control on constructors is
   superfluous. However, a constructor which is introduced in unconditional
   code may be generative with no initializer list and no body. Some
   instance variables may then be left uninitialized according to
   unconditional code. This causes the unconditional code to have a
   compile-time error. But we can make it `concrete` and check that the
   missing initializer list elements are added in an augmentation in the
   conditional code, for each choice of part file specified by the
   conditional part directive.*

## Specification

### Syntax

The word `concrete` is added as a built-in identifier.

The grammar of part directives (from [Parts with Imports][]) and member
declarations (from [Augmentations][] and [Primary Constructors][]) is modified
as follows:

[Primary Constructors]: ../../accepted/3.13/primary-constructors/feature-specification.md

```ebnf
<partDirective> ::= // Modified rule.
    <metadata> 'part' <configurableUri> ';'

<declaration> ::= // Modified rule: allow 'concrete'.
    ...
  | ('external' | 'concrete') <constructorSignature> ';'
  | ('external' 'static'? | 'static' | 'concrete')? <getterSignature> ';'
  | ('external' 'static'? | 'static' | 'concrete')? <setterSignature> ';'
  | ('external' 'static'? | 'static' | 'concrete')? <functionSignature> ';'
  | ('external' | 'concrete')? <operatorSignature> ';'
  | ...
  ;

<configurableUri> ::= // Modified rule.
    <uri>? <configurationUri>*;
```

It is a **compile-time error** for a conditional import or export directive
if the initial `<uri>` of the `<configurableUri>` is omitted. *We might
choose to lift this restriction, but that would be a generalization of
configurable imports and exports with no particular relation to conditional
parts, and this should be discussed and designed separately.*

For easy reference, the above grammar rules rely on the following existing
grammar rules:

```ebnf
<configurationUri> ::=
    'if' '(' <uriTest> ')' <uri>;

<uriTest> ::=
    <dottedIdentifierList> ('==' <stringLiteral>)?;

<partHeader> ::= // Existing rule from Parts with Imports.
    <metadata> 'part' 'of' <uri> ';';

<partDeclaration> ::= // Existing rule from Parts with Imports.
    <partHeader> <importOrExport>* <partDirective>*
    (<metadata> <topLevelDeclaration>)* <EOF>;
```

A conditional part file uses the same `<partDeclaration>` syntax as any
other part file. *However, it is much more restricted when it comes to
non-syntax compile-time errors, which are specified below.*

### Static semantics

#### Unconditional files and conditional part files

A `<partDirective>` of the form `<metadata> 'part' <uri> ';'` *(with zero
`<configurationUri>` clauses)* is an _unconditional part directive_. A
`<partDirective>` with one or more `<configurationUri>` clauses is a
_conditional part directive_.

*As specified for configurable URIs in the language specification, it is a
compile-time error if any string literal occurring as a `<uri>` or in a
`<uriTest>` of a `<partDirective>` contains a string interpolation.*

*In a given compilation environment, the `<configurableUri>` of a
`<partDirective>` specifies a URI U using the same URI selection rules as
`import` and `export` directives: the default `<uri>`, if present, is
chosen unless one or more `<configurationUri>` tests evaluate to true in
the compilation environment, in which case the `<uri>` of the first such
`<configurationUri>` in source order is chosen.*

For any Dart file *F* *(either the library file of a library or a part file)*,
the _unconditional subtree_ of *F* is *F* together with every part file
reachable from *F* through one or more *unconditional* `part` directives.

For a library *L* with library file *F*<sub>0</sub>:

- The _unconditional files_ of *L* are the files in the unconditional subtree
  of *F*<sub>0</sub>.

- A _conditional part file_ of *L* (in a given compilation environment) is any
  part file of *L* that is not an unconditional file of *L*.

  *Equivalently, a part file of *L* is a conditional part file if and only
  if the path of `part` directives from *F*<sub>0</sub> to that file
  contains at least one conditional `part` directive. Every sub-part
  included by a conditional part file, whether unconditionally or
  conditionally, is therefore also a conditional part file.*

We say that a Dart file *F* _includes_ the part file *P* denoted by the URI *U*
specified by a `<partDirective>` in *F* (resolved relative to the URI of *F*).

- It is a **compile-time error** if a `<configurableUri>` is empty, or
  *(during environment-based static analysis)* it has no `<uri>` at the
  front and none of the `<configurationUri>` clauses is selected.

- It is a **compile-time error** if *P* does not parse as a `<partDeclaration>`,
  or if the `<uri>` in the leading `<partHeader>` (`part of <uri>;`) of *P*,
  resolved relative to *U*, does not denote *F*.

- It is a **compile-time error** if the unconditional files of a library
  *L* together contain more than one conditional `part` directive, or if
  the unconditional subtree of a part file *P* included by a conditional
  `part` directive contains more than one conditional `part` directive.
  *Hence, conditional `part` directives can be nested, forming a tree of
  conditional choices, while avoiding combinations of independent
  conditional `part` directives in the same library. In any compilation
  environment, the selected conditional parts form a single chain of
  unconditional subtrees ending at a leaf subtree with no conditional
  `part` directive.*

- All part-tree well-formedness rules from [Parts with Imports][] apply to the
  tree of included part files of a library *L*: it is a **compile-time error**
  if the *includes* relation has a cycle, if a part file is included more than
  once in the same library or across libraries in the same program, or if any
  included part file does not have the same language version, language-version
  override marker status, and enclosing package as its parent file.
  
  *The package restriction may need to be lifted in order to support
  dynamic libraries. This topic is not covered in this document.*

Finally, we reduce the support for private property promotions: a private
instance variable or private getter whose introductory declaration occurs
in the unconditional files of a library with a conditional `part`
directive is not promotable. *This does not affect representation
variables of `extension type` declarations, which use static dispatch and
cannot be overridden.*

#### Environment-free and environment-based static analysis

Static analysis of a program containing conditional `part` directives takes
one of two forms:

- _Environment-based static analysis_ assumes a particular compilation
  environment _E_. In _E_, every `<configurableUri>` in the program
  *(including every conditional `part` directive)* selects a single URI
  according to the configurable URI selection rules. For each library _L_,
  starting from the unconditional files *L*<sub>*u*</sub> of _L_, if the
  current unconditional subtree contains a conditional `part` directive,
  the part file denoted by its selected URI and its unconditional subtree
  are included in _L_, repeating recursively until an unconditional subtree
  with no conditional `part` directive is reached. Library _L_ is then analyzed just as if every
  included conditional `part` directive had been replaced by an
  unconditional `part` directive specifying that same selected URI, with
  the additional compile-time errors specified in 'The `concrete` modifier'
  and 'Restrictions on conditional part files' enforced.

  *For example, a compiler such as the CFE performs environment-based static
  analysis for a target compilation environment before code generation.*

- _Environment-free static analysis_ does not assume a compilation
  environment. When performing environment-free static analysis of the
  unconditional files *L*<sub>*u*</sub> of a library *L*, or of any library
  that imports or exports *L*, every conditional `part` directive *(if any)*
  in *L*<sub>*u*</sub> is ignored *(that is, treated as if it were not
  present)*. Whether an incomplete instance member or generative constructor
  in *L*<sub>*u*</sub> is abstract, implicitly completed, or implemented by
  an augmentation is determined solely from unconditional completeness and
  the `concrete` modifier, as specified in 'The `concrete` modifier' below.

  Completeness of declarations in *L*<sub>*u*</sub> that cannot be completed
  in a conditional part *(such as `const` constructors and `enum`
  declarations having at least one entry)* is checked during
  environment-free static analysis. If *L*<sub>*u*</sub> contains a
  conditional `part` directive, completeness of declarations that may be
  completed in a conditional part *(top-level, `static`, `extension`,
  `extension type`, non-constant `factory`, and `concrete` declarations)* is
  not checked during environment-free static analysis of *L*<sub>*u*</sub>;
  if *L*<sub>*u*</sub> contains no conditional `part` directive,
  completeness of all declarations in *L*<sub>*u*</sub> is checked as usual.

When performing static analysis of a conditional part file _P_ itself, a
leaf configuration containing _P_ is selected: walking `part of` directives
from _P_ up to the library file uniquely determines the selected branch of
every ancestor conditional `part` directive; if the unconditional subtree
containing _P_ itself contains a conditional `part` directive, a branch is
also chosen recursively at that directive *(and any nested conditional
`part` directives below it)* until a leaf unconditional subtree is reached.
The unconditional subtrees along the resulting chain are treated as present
together with *L*<sub>*u*</sub>, while all other branches of those
conditional `part` directives are treated as if they were not present. All
completeness checks and all restrictions on conditional part files apply to
the included conditional part files. *In other words, static analysis of a
conditional part file is an environment-based static analysis of the
library assuming a compilation environment that selects a leaf
configuration containing this part file. For a leaf conditional part file,
that configuration is unique; for an intermediate conditional part file
whose unconditional subtree contains a nested conditional `part` directive,
static analysis may depend on which leaf branch beneath it is chosen, so
verifying it across all environments analyzes each leaf configuration
beneath it.*

#### The `concrete` modifier

The modifier `concrete` can be placed on an incomplete introductory
declaration of an instance member (method, getter, setter, or operator) or
of a non-constant generative constructor. It indicates that the declaration
is implemented by an augmenting declaration and must be complete once all
augmentations have been applied.

*A useful intuition about this modifier is that it implies that there must
be a complete augmenting declaration elsewhere (typically in a conditional
part), and optionally some incomplete augmenting declarations (anywhere).
This perspective also motivates the choice to make it an error to mark a
declaration `concrete` if it is impossible to have such augmenting
declarations.*

It is a **compile-time error** if:

- An augmenting declaration *(a declaration with the modifier `augment`)*
  also has the modifier `concrete`. *Only an introductory declaration can
  be marked `concrete`.*

- A constructor declaration with the modifier `concrete` is complete. *That
  is, its formal parameter list contains an initializing formal parameter
  `this.x` or a super parameter `super.x`, or it has a body or an
  initializer list*.

- An instance member declaration with the modifier `concrete` is complete.
  *That is, the declaration is a non-abstract variable, or it is not a
  variable and it has a body.*

- A `mixin class` or `enum` declaration contains a constructor declaration
  with the modifier `concrete`. *A `mixin class` cannot declare non-trivial
  generative constructors, and generative constructors of an `enum` must be
  constant, hence none of them can have a complete augmenting declaration in
  a conditional part.*

- An `extension type` or `extension` declaration has an introductory
  instance member declaration with the modifier `concrete`. *Extension and
  extension type instance members cannot be abstract.*

- A declaration with the modifier `concrete` is not complete after all
  augmentations in the library including those in the included conditional
  part files have been applied, during environment-based static analysis
  *(or of the unconditional files when they contain no conditional `part`
  directive)*. In particular, unlike an unmarked incomplete generative
  constructor, a `concrete` generative constructor is not implicitly
  completed with the minimal initializer list `super()` and an empty body.

During environment-free static analysis of a class, mixin, mixin class,
enum, or extension type declaration *D* *(both when analyzing the
unconditional files of the library and when analyzing any library that
imports it)*, the conditional `part` directive *(if any)* is ignored,
relying entirely on unconditional completeness and on the modifier
`concrete`:

- If *D* is not an extension type, an instance member declaration of *D*
  whose introductory declaration has the modifier `concrete` (or which is
  completed by an augmentation in the unconditional files of the library)
  is considered to be a concrete member declaration of *D*:
  - It satisfies the interface of *D* when checking that a concrete class
    or enum implements all members of its interface.
  - Subclasses of *D* inherit a concrete implementation of the member,
    including for `noSuchMethod` forwarder checks.
  - Super-invocations (`super.m(...)`, `super.m`, `super.m = e`, and
    super-operator invocations) targeting the member are permitted, subject
    to the usual signature checks.

- If *D* is not an `extension type`, an incomplete instance member of *D*
  whose introductory declaration does not have the modifier `concrete`, and
  which is not completed by an augmentation in the unconditional files of
  the library, is an abstract member of *D*. *Because a conditional part
  cannot complete such a member, its abstractness does not depend on which
  conditional part is selected.*

- A generative constructor of *D* whose introductory declaration has the
  modifier `concrete` (and is not completed in the unconditional files of
  the library) is treated during environment-free static analysis as a
  complete generative constructor. It is assumed that it initializes every
  instance variable of the enclosing membered declaration that needs to be
  initialized, invokes a valid superclass constructor when required, and
  redirects to another constructor of *D* when *D* has a primary
  constructor. *An unmarked incomplete generative constructor cannot be
  completed in a conditional part, so it is implicitly completed with an
  empty initializer list and empty body, and errors may be reported for
  missining initialization of instance variables etc, as usual.*

#### Restrictions on conditional part files

*The intention is that it is a compile-time error for a conditional part
file to contain any directive or declaration that can cause
environment-based static analysis of the unconditional files of the
containing library, or of any library importing the containing library, to
differ from environment-free static analysis.*

We say that an augmenting declaration *D* _augments an unconditional
declaration_ if the introductory declaration with the same name as *D* in
the augmentation context of *D* occurs in an unconditional file.
*The declaration which is augmented by *D* according to [Augmentations][]
can itself be an augmenting declaration in a conditional part. The rules
below refer to the introductory declaration, such that they also apply
when conditional part files contain several augmenting declarations of the
same declaration.*

- **Export**: It is a **compile-time error** for a conditional part to
  contain an `export` directive.

- **Introduce top-level public**: It is a **compile-time error** for a
  conditional part to contain an introductory top-level declaration with a
  public name.

- **Default value, super-parameter**: It is a **compile-time error** for an
  augmenting declaration in a conditional part that augments a declaration
  in an unconditional file to specify a default value for an optional
  formal parameter, or (for a generative constructor) to declare an
  optional formal parameter as a super-parameter (`super.p`).

- **Superinterface**: It is a **compile-time error** for an augmenting type
  introducing declaration in a conditional part that augments an
  unconditional declaration to have an `extends`, `on`, `with`, or
  `implements` clause.

- **Sealed**: It is a **compile-time error** for a type introducing
  declaration in a conditional part, whether introductory or augmenting, to
  have a `sealed` class or a `sealed` mixin declared in an unconditional
  file as a direct superinterface, or as a direct superinterface of a mixin
  application introduced by the declaration *(that is, as the superclass or
  an applied list of mixins in a `with` clause)*.

- **Enum entry**: It is a **compile-time error** for an augmenting
  `enum` declaration in a conditional part that augments an unconditional
  declaration to declare any enum entries.

- **Eliminate default constructor**: It is a **compile-time error** for
  an augmenting declaration _D_ of a `class`, `mixin class`, or `enum` in a
  conditional part that augments an unconditional declaration to contain an
  introductory constructor declaration if _D_ does not explicitly declare
  any constructor in an unconditional file. *This would eliminate the
  default constructor, which can break downstream code.*

- **Introduce public member**: It is a **compile-time error** for an
  augmenting membered declaration _D_ in a conditional part that augments
  an unconditional declaration to contain an introductory member or
  constructor declaration _D_<sub>m</sub> with a public name _n_, which
  includes a constructor whose uniform name is `new`, except for the
  following case:

  _D_<sub>m</sub> is an instance member declaration, and all of the
  following conditions hold:
  - _D_ is an `enum` or `class` declaration which is not a `mixin class`.
  - _n_ is not `==`, `hashCode`, or `noSuchMethod`.
  - _D_ inherits a declared concrete implementation of _n_ *(not an
    implicitly induced `noSuchMethod` forwarder)* in the unconditional
    files, and _D_<sub>m</sub> is complete after all augmentations in the
    included conditional part files have been applied. _D_<sub>m</sub> has
    the same member signature as said inherited implementation, and as the
    combined member signature of the same name in the direct
    superinterfaces of _D_. *The inherited implementation must be a valid
    implementation of n in D.*
  - No top-level declaration, import prefix, or imported declaration with
    the basename of _n_ is in scope at an unconditional declaration of _D_,
    and no unconditional declaration of _D_ has the basename of _n_ as the
    name of _D_ or as the name of a type parameter, constructor, static
    member, or enum entry.
    *This prevents shadowing n in member bodies of D and prevents name
    collisions with declarations of D in unconditional files.*

  *In other words, a conditional part can override an inherited public
  instance member of a class or an enum when the override changes neither
  the interface of D nor the abstractness of the member.*

- **Introduce incomplete member**: It is a **compile-time error** for an
  augmenting declaration in a conditional part that augments an
  unconditional declaration to contain an introductory instance member
  declaration that is not complete after all augmentations in the included
  conditional part files have been applied.  *The conditional code cannot
  add an obligation to implement a member, private or public, to be
  fulfilled by code in unconditional files, or at some other location in
  downstream code.*

  *Note that for downstream code in other libraries, an unimplemented
  private member in an `abstract` class does not cause a compile-time
  error in concrete subclasses in other libraries. We still maintain this
  error in order to avoid the situation where a noSuchMethod thrower
  is implicitly generated in such subclasses.*

- **Introduce private member**: It is a **compile-time error** for an
  augmenting declaration _D_ in a conditional part that augments an
  unconditional declaration to contain an introductory private instance
  member declaration with name _n_ unless one of the following conditions
  holds:
  - _D_ is not an `extension type` nor a `mixin`, _D_ inherits a declared
    concrete implementation of _n_ *(not an implicitly induced
    `noSuchMethod` forwarder)* in the unconditional files, no top-level
    declaration or import prefix with the basename of _n_ is in scope at
    an unconditional declaration of _D_, and no unconditional declaration of
    _D_ has the basename of _n_ as the name of _D_ or as the name of a type
    parameter, constructor, static member, or enum entry.
    *The last two requirements ensure that an unqualified occurrence of the
    name in a member of an unconditional declaration of _D_ has the same
    meaning whether or not the conditional part is included, and that _n_
    does not collide with declarations of _D_ in unconditional files.*
  - Neither _D_ nor any subtype of _D_ in the library has a public name or
    is aliased by a `typedef` with a public name in the library, no
    identifier whose basename is the basename of _n_ occurs in an
    unconditional file, and no concrete class or enum in an unconditional
    file without a non-trivial `noSuchMethod` has _D_ as a superinterface
    without having _D_ as a superclass or as a mixin applied to itself or a
    superclass.
  - _D_ is not a `mixin` or `mixin class`, no identifier whose basename is
    the basename of _n_ occurs in an unconditional file, no concrete class
    or enum in an unconditional file without a non-trivial `noSuchMethod`
    has _D_ as a superinterface without having _D_ as a superclass, and no
    augmenting declaration in a conditional part that augments an
    unconditional declaration of a type other than _D_ contains an
    introductory instance member declaration with the same basename as _n_.
    *In other words, a conditional part can add a private instance member
    with a fresh name to a single type declared in an unconditional file,
    provided no concrete unconditional class or enum implements _D_ without
    inheriting from _D_. Introductory type declarations in conditional part
    files can override it.*

- **Introduce extension member**: It is a **compile-time error** for an
  `extension` declaration in a conditional part *(whether introductory or
  augmenting)* to contain an introductory instance member declaration whose
  name is public, or whose name is private and has the same basename as a
  name occurring in an unconditional file in the file tree of the enclosing
  library.  *Note that all operators and `call` have public names. Hence no
  member introduced by an `extension` declaration in a conditional part can
  match any implicit extension member resolution in an unconditional file
  (including property accesses, method invocations, operator invocations,
  function expression invocations of `call`, object patterns, and
  relational patterns). This avoids type-based applicability analysis over
  unconditional files while still allowing private helper extensions local
  to a conditional part. A simpler, less expressive alternative is to make
  every introductory `extension` declaration in a conditional part a
  compile-time error.*

- **Add instance variable**: It is a **compile-time error** for an
  augmenting declaration of a type _D_ in a conditional part that augments
  an unconditional declaration to declare a non-`abstract`, non-`external`
  instance variable if:
  - _D_ is a `mixin`, a `mixin class`, or declares a `const` generative
    constructor, or
  - the variable is not `late`, has no initializing expression, is `final`
    or has a potentially non-nullable type, and it is not the case that _D_
    explicitly declares at least one non-redirecting generative constructor
    in an unconditional file and every such constructor has the modifier
    `concrete`.
  *A `mixin` or `mixin class` with an instance variable cannot be mixed
  into a class with a `const` constructor, adding an instance variable
  to a type with a `const` generative constructor can affect constant
  evaluation in downstream code (any constant-valued field can be expressed
  as a getter or `static const` variable instead), and adding an
  uninitialized `final` or potentially non-nullable instance variable when
  _D_ has non-`concrete` or implicit generative constructors (or no
  generative constructors at all) would cause initialization errors in the
  unconditional files.*

- **Introduce private**: It is a **compile-time error** for a conditional
  part to contain an introductory declaration _D_ whose name _n_ is
  private, unless one of the following conditions hold:
  - No name whose basename is the basename of _n_ occurs in an
    unconditional file in the file tree of the enclosing library.
  - The declaration _D_ is an overriding declaration with the same member
    signature as the combined member signature _s_ of the same name in the
    direct superinterfaces of the enclosing type-introducing declaration
    _D_<sub>t</sub>. Moreover, if _D_<sub>t</sub> inherits an
    implementation of _n_ then it must have the same signature as _D_, and
    _D_ must be complete after all augmentations in the included
    conditional part files have been applied.

- **Disruptive completion**: It is a **compile-time error** for an
  augmenting declaration in a conditional part that augments an
  unconditional declaration _D_ to be complete *(including a non-`abstract`
  augmenting variable declaration completing an introductory getter or
  setter)* if:
  - _D_ is an instance member declaration of a `class`, `mixin`,
    `mixin class`, or `enum` whose introductory declaration does not have
    the modifier `concrete`, or
  - _D_ is a constructor declaration whose introductory declaration neither
    has the modifier `concrete` nor is a non-`const` `factory` constructor,
    or the augmenting declaration is a redirecting `factory` constructor.
  *Consequently, an unmarked incomplete instance member in an unconditional
  file remains abstract in every configuration, an unmarked incomplete
  generative constructor remains implicitly completed, no `const`
  constructor (generative or `factory`) can be completed in a conditional
  part, and a non-`const` `factory` constructor must be completed with a
  non-redirecting body rather than a redirection (so optional parameter
  default-value checks on the unconditional files do not depend on whether
  a conditional part redirects). Top-level, `static`, `extension`,
  `extension type`, and non-`const` `factory` declarations cannot be
  abstract and may be completed in a conditional part without `concrete`.*

- **Calling super**: It is a **compile-time error** for an augmenting
  `mixin` declaration in a conditional part that augments an unconditional
  declaration to contain a super-invocation of a member named _n_, unless a
  declaration of that mixin in an unconditional file contains a
  super-invocation of a member named _n_.  *For example, `super.m()` and
  `super.m` invoke the member named `m`, `super.m = e` invokes the member
  named `m=`, and `super + e` invokes the member named `+`. This ensures
  that the set of super-invoked members of a mixin is determined by the
  unconditional files, such that the requirements on the superclass in a
  mixin application do not depend on a conditional part. A simpler, less
  expressive alternative is to make every super-invocation in such an
  augmenting `mixin` declaration a compile-time error. A `mixin class`
  needs no such rule because its superclass is `Object`, and every
  superclass in a mixin application has a concrete implementation of each
  member of `Object`.*

- **Load-bearing metadata**: It is a **tool specific compile-time error**
  for an augmenting declaration in a conditional part that augments an
  unconditional declaration to have the modifier `external`, or to have a
  metadata annotation that affects static checking or compilation of
  declarations outside the conditional part *(such as `dart:js_interop` or
  `dart:ffi` annotations, including `@JS`, `@staticInterop`, and
  `@Native`)*.  *For example, completing an unconditional top-level
  function with `@JS('console.log') augment external void logMessage(String
  message);` causes a compile-time error in downstream code that tears off
  `logMessage` when compiling to JS, and adding `@JS() @staticInterop` to
  `augment class A {}` rejects non-`@staticInterop` subtypes of `A` in
  importing libraries. The `external` or interop-annotated declaration can
  instead be kept private in the conditional part and called from a regular
  augmenting declaration.*

#### Modular static analysis

Let *L* be a library and let *L*<sub>*u*</sub> be the set of unconditional files
of *L*.

- Environment-free static analysis of libraries that import *L*: Because no
  valid conditional part file of *L* can change *L*'s exported namespace,
  public type hierarchy, `sealed` subtype sets, public member signatures,
  abstract-versus-concrete member status, default parameter values, enum
  entries, or constant expressions, environment-free static analysis of any
  library *L'* that imports or exports *L* yields the same outcome as
  environment-based static analysis of *L'* for any compilation environment
  in which *L* has no compile-time errors. *Thus, a tool such as the Dart
  analyzer can ignore the conditional `part` directive (if any) in
  L<sub>u</sub> when summarizing L and analyzing L'.*

- Environment-free static analysis of *L*<sub>*u*</sub>: Because no
  reference in *L*<sub>*u*</sub> can resolve to an introductory private
  declaration in a conditional part file, and no introductory private
  declaration in a conditional part file can conflict with, shadow, or add
  abstract members or `sealed` subtypes to declarations in
  *L*<sub>*u*</sub>, all identifier resolution, property promotability, type
  inference, type checking, override checking, super-invocation checking,
  switch exhaustiveness checking, and constant evaluation in
  *L*<sub>*u*</sub> are completely determined by environment-free static
  analysis of *L*<sub>*u*</sub> alone, and agree with environment-based
  static analysis for every compilation environment in which *L* has no
  compile-time errors.

- Environment-based static analysis of *L*: With a given compilation
  environment, environment-based static analysis resolves each reached
  conditional `part` directive *(if any)* to a single URI, recursively
  determining the complete tree of files of *L*. It checks the directives,
  introductory private declarations, and augmenting declarations of the
  included conditional part files against *L*<sub>*u*</sub>, applies all
  augmentations in augmentation application order, and verifies that every
  declaration requiring completion *(top-level, `static`, `extension`,
  `extension type`, non-constant `factory`, `concrete`, and introductory
  member declarations in conditional parts)* is complete.

  *This process is identical to analyzing and compiling L after replacing
  each included conditional `part` directive in L (if any) with the
  unconditional (regular) `part` directive specifying the same choice of
  part file, as performed for instance by the CFE. Because each
  unconditional subtree has at most one conditional `part` directive, every
  valid configuration of L corresponds to a single leaf in the tree of
  conditional choices; consequently, performing environment-free static
  analysis of L and environment-based static analysis for each reachable
  branch (covering every reachable leaf configuration) suffices to verify
  that downstream code will not break for any valid compilation
  environment.*

### Dynamic semantics

In a given compilation environment, each `<partDirective>` specifies a single
part file URI as defined by its `<configurableUri>`. Once the resulting tree of
part files of the library has been selected and all augmentations have been
applied in augmentation application order to produce combined semantic
declarations, the dynamic semantics of the library are identical to those
specified by [Parts with Imports][] and [Augmentations][].

### Language versioning

This feature is language versioned.

*Enabling this feature makes `concrete` a built-in identifier, which is a
breaking syntactic change for pre-feature code that uses `concrete` as a type
name or import prefix.*

As required by [Parts with Imports][], every part file of a library,
including every conditional part file, must have the same language version
as its parent file.

### Discussion

#### Use a different word than `concrete`

Lots of possible choices. However, none of the reserved or built-in
identifiers seem to be a very good match.

The patch mechanism uses `external`, which is somewhat confusing
conceptually, but seems to work fine in the context of patching.

#### Make `concrete` a regular identifier

We could avoid making `concrete` a built-in identifier (it would then be a
`<typeIdentifier>`). This would allow us to avoid a (probably tiny) amount
of breakage in existing code.

On the other hand, this might give rise to less informative diagnostics in
case of syntax errors around the word `concrete`.

#### Drop the support for the `concrete` modifier entirely

Instead of requiring `concrete` to complete an unconditional instance
member in a conditional part, we could drop `concrete` entirely and treat
every incomplete instance member in a library with a conditional part as
having undetermined abstractness. This would avoid a certain amount of
syntactic complexity, since developers wouldn't have to learn or place the
`concrete` keyword.

However, undetermined abstractness requires a set of special cross-library
constraints on subclasses, super-invocations, mixin applications,
`noSuchMethod` forwarders, `Enum` subtypes, and private name collisions,
making every super-invocation targeting such a member a compile-time error
and turning every ordinary abstract member in a library into one with
undetermined abstractness as soon as a conditional `part` directive is
added.

#### Require `concrete` on all conditionally completed declarations

This specification requires `concrete` on unconditional instance members
and generative constructors completed in a conditional part. Declarations
that cannot be abstract (such as top-level, `static`, `extension`, and
`extension type` members) are required to be completed without `concrete`,
and it is a **compile-time error** to have it.

We could go further and require `concrete` on all incomplete declarations
completed in a conditional part (or even in any augmentation), and make it
an error for an unmarked incomplete declaration to be completed anywhere.
That would make conditional completion syntactically uniform across all
declaration kinds at the cost of extra `concrete` modifiers on declarations
that are already unambiguously non-abstract.

#### Restrict parts such that a conditional part is the only part directive

This specification allows at most one conditional `part` directive in each
unconditional subtree *(both in the unconditional files of a library and in
the unconditional subtree of each conditional part branch)*, alongside any
number of unconditional `part` directives. Conditional `part` directives
can therefore be nested—for example, a `dart:io` conditional part can
import `dart:io`, share common implementation code, and use a nested
conditional `part` directive to choose between OS-specific sub-parts—while
keeping the number of distinct library configurations equal to the number
of leaf branches rather than combinatorial.

We could go even further and disallow nested conditional `part` directives
or require that a conditional `part` directive must be the _only_ `part`
directive in the library, though unconditional `part` directives and nested
conditional `part` directives do not introduce combinations of independent
choices and are straightforward to keep. Conversely, allowing multiple
independent conditional `part` directives in the same unconditional subtree
would create a combinatorial explosion in completeness checking and would
break standalone analysis of a single leaf branch (for example, two
independent conditional parts could each introduce the same fresh private
instance member on two different classes and conflict only when both are
selected together).

#### Variable declarations and `concrete`

The grammar allows `concrete` on incomplete getters and setters (`concrete int
get x;`, `concrete set x(int value);`), rather than on variable declarations. A
variable declaration without `abstract` *(such as `int? x;` or `final int x;`)*
already declares a complete variable with backing storage, while `concrete
abstract int x;` would juxtapose apparently contradictory modifiers. Under
[Augmentations][], explicit getter and setter declarations `concrete int get x;`
and `concrete set x(int value);` can still be completed either by augmenting
getters and setters or by an augmenting variable declaration `augment int x =
0;` (subject to the restrictions on augmenting instance variables above).

In other words, this proposal avoids `concrete abstract` variable
declarations because they may seem contradictory, but the same thing can be
expressed using an abstract `concrete` getter declaration and possibly an
abstract `concrete` setter declaration.

#### Standalone analysis of unselected conditional part files

In an IDE, a developer may open a conditional part file *P* *(such as
`channel_js.dart`)* that is not selected by the tool's default compilation
environment. Because each part file starts with `part of <uri>;`, the tool
can follow `part of` directives transitively up to the library file,
verifying at each step that the parent file contains a `<partDirective>`
whose `<configurableUri>` lists a URI resolving to the child, and
identifying the selected branch at every ancestor conditional `part`
directive. If *P* belongs to a leaf unconditional subtree *(one containing
no conditional `part` directive)*, this uniquely determines a complete
configuration of the library without loading or resolving conditional part
files for other branches. If *P* belongs to an intermediate unconditional
subtree that contains a nested conditional `part` directive, static
analysis of *P* also requires choosing a leaf branch beneath it *(or
analyzing each leaf branch beneath it)*, because the decoupling
restrictions apply relative to the unconditional files of the library
rather than inductively between parent and child conditional parts.

### AI disclosure

The compile-time error specifications in this document (in particular, the ones
restricting the code in conditional part files) were developed in a series of
steps where various AI agents were asked to find violations of the core property
of this proposal, namely, that the static analysis of a library that contains
conditional parts does not depend on which part file is chosen as the meaning of
any given conditional part directive. The agents proposed error specifications
and created example programs (shown in the appendix below) to illustrate the
specific kind of violation of this "does not depend" property that the given
error prevents. AI agents were also used to find inconsistencies and mistakes in
the document.

### Appendix: Justification of the restrictions on conditional part files

This appendix revisits each error specification in the section
'Restrictions on conditional part files'. For each of them it shows the
error specification *(without its commentary)*, an example which is
accepted if that error specification is removed, and an explanation of how
the example then allows the choice of conditional part to influence the
static analysis of code outside the conditional parts.

Every example uses the following four files:

```dart
// Library file 'l.dart'.
part 'p1.dart'
    if (useP2 == 'true') 'p2.dart';

// Followed by the declarations shown as "In 'l.dart'".
```

```dart
// Part file 'p1.dart', selected by default.
part of 'l.dart';

// Followed by the declarations shown as "In 'p1.dart'".
```

```dart
// Part file 'p2.dart', selected when `useP2` is 'true'.
part of 'l.dart';

// Followed by the declarations shown as "In 'p2.dart'".
```

```dart
// Library file 'main.dart'.
import 'l.dart';

// Followed by the declarations shown as "In 'main.dart'".
```

A part file which is not shown in an example contains no declarations.

In each example, `p1.dart` satisfies every rule, and `p2.dart` violates the
rule under consideration and no other rule. Without that rule, `l.dart` has
no compile-time errors with `p1.dart` and no compile-time errors with
`p2.dart`, but the static analysis of `main.dart` depends on which part is
selected. *The rule 'Introduce incomplete member' is an exception, as
explained below, and several secondary conditions noted in the explanations
likewise protect the unconditional files of `l.dart` itself.*

#### Export

> It is a **compile-time error** for a conditional part to contain an
> `export` directive.

```dart
// Library file 'extra.dart'.
int extraValue = 42;

// In 'p2.dart'.
export 'extra.dart';

// In 'main.dart'.
int useExtra() => extraValue;
```

When `p2.dart` is selected, the exported namespace of `l.dart` contains
`extraValue`, and `useExtra` has no errors. When `p1.dart` is selected,
`extraValue` is an undefined name in `main.dart`.

#### Introduce top-level public

> It is a **compile-time error** for a conditional part to contain an
> introductory top-level declaration with a public name.

```dart
// In 'p2.dart'.
int publicHelper() => 1;

// In 'main.dart'.
int usePublicHelper() => publicHelper();
```

`publicHelper` is exported by `l.dart` only when `p2.dart` is selected.
Hence `usePublicHelper` has no errors with `p2.dart`, and it invokes an
undefined function with `p1.dart`.

#### Default value, super-parameter

> It is a **compile-time error** for an augmenting declaration in a
> conditional part that augments a declaration in an unconditional file to
> specify a default value for an optional formal parameter, or (for a
> generative constructor) to declare an optional formal parameter as a
> super-parameter (`super.p`).

```dart
// In 'l.dart'.
class Parent {
  final int? value;
  concrete Parent([int? value]);
}

// In 'p1.dart'.
augment class Parent {
  augment Parent([this.value]);
}

// In 'p2.dart'.
augment class Parent {
  augment Parent([this.value = 0]);
}

// In 'main.dart'.
class Child extends Parent {
  Child([int super.value]);
}
```

The super-parameter `int super.value` in `Child` specifies no default
value, so it obtains the default value of the corresponding parameter of
`Parent`, if that value has the type `int`. When `p2.dart` is selected, the
default value is `0`, and `Child` has no errors. When `p1.dart` is
selected, the default value is `null`, and `Child` has a compile-time error
because an optional parameter of type `int` has no default value.

The same difference arises with a super-parameter. Assume that `Parent`
has a superclass `GrandParent` whose constructor has the parameter list
`([this.value = 0])`, `p1.dart` contains
`augment Parent([int? value]) : super(value);`, and `p2.dart` contains
`augment Parent([super.value]);`. In this case the parameter of `Parent`
has the default value `0` with `p2.dart`, and `null` with `p1.dart`.

For top-level functions, `factory` constructors, and member declarations,
default values are disallowed so that unconditional files can be analyzed
without inspecting conditional parts: if `l.dart` declares a class
`Service` with `concrete void run([int timeout]);`, a `factory`
constructor `factory Service([int timeout]);`, or a top-level function
`void run([int timeout]);`, then allowing `p2.dart` to specify a default
value `= 10` while `p1.dart` omits it would make the missing-default-value
error depend on which part is selected.

#### Superinterface

> It is a **compile-time error** for an augmenting type introducing
> declaration in a conditional part that augments an unconditional
> declaration to have an `extends`, `on`, `with`, or `implements` clause.

```dart
// In 'l.dart'.
abstract interface class Printable {}

class Item {}

// In 'p2.dart'.
augment class Item implements Printable {}

// In 'main.dart'.
Printable asPrintable(Item item) => item;
```

`Item` is a subtype of `Printable` only when `p2.dart` is selected. Hence
`asPrintable` has no errors with `p2.dart`, and it has a compile-time error
with `p1.dart`.

#### Sealed

> It is a **compile-time error** for a type introducing declaration in a
> conditional part, whether introductory or augmenting, to have a `sealed`
> class or a `sealed` mixin declared in an unconditional file as a direct
> superinterface, or as a direct superinterface of a mixin application
> introduced by the declaration *(that is, as the superclass or an applied
> list of mixins in a `with` clause)*.

```dart
// In 'l.dart'.
sealed class Response {}

class Ok extends Response {}

// In 'p2.dart'.
class _Pending extends Response {}

// In 'main.dart'.
int statusCode(Response response) => switch (response) {
  Ok() => 200,
};
```

When `p1.dart` is selected, `Ok` is the only direct subtype of `Response`,
and the switch expression is exhaustive. When `p2.dart` is selected,
`_Pending` is another direct subtype of `Response`, and the switch
expression has a compile-time error because it is not exhaustive. Moreover,
`main.dart` cannot denote `_Pending` in a case. The same issue occurs when
`p2.dart` declares `mixin _M {}` and `class _Pending extends Response with
_M {}`, where `Response` is a direct superinterface of the anonymous mixin
application `Response with _M`.

#### Enum entry

> It is a **compile-time error** for an augmenting `enum` declaration in a
> conditional part that augments an unconditional declaration to declare
> any enum entries.

```dart
// In 'l.dart'.
enum Mode { fast }

// In 'p2.dart'.
augment enum Mode { _slow }

// In 'main.dart'.
int speed(Mode mode) => switch (mode) {
  Mode.fast => 100,
};
```

When `p1.dart` is selected, `Mode.fast` is the only value of `Mode`, and
the switch expression is exhaustive. When `p2.dart` is selected, `Mode` has
a second value, and the switch expression has a compile-time error because
it is not exhaustive. The entry has a private name in order to show that
the rule is needed for every entry. A public entry `slow` would in addition
make the expression `Mode.slow` in `main.dart` correct with `p2.dart` only.

#### Eliminate default constructor

> It is a **compile-time error** for an augmenting declaration _D_ of a
> `class`, `mixin class`, or `enum` in a conditional part that augments an
> unconditional declaration to contain an introductory constructor
> declaration if _D_ does not explicitly declare any constructor in an
> unconditional file.

```dart
// In 'l.dart'.
class Widget {}

// In 'p2.dart'.
augment class Widget {
  Widget._internal();
}

// In 'main.dart'.
Widget makeWidget() => Widget();
```

When `p1.dart` is selected, `Widget` declares no constructors, so it has a
default constructor, and `makeWidget` has no errors. When `p2.dart` is
selected, `Widget` declares a constructor, so it has no default
constructor, and `Widget()` is a compile-time error.

#### Introduce member

> It is a **compile-time error** for an augmenting membered declaration _D_
> in a conditional part that augments an unconditional declaration to
> contain an introductory member or constructor declaration
> _D_<sub>m</sub> with a public name _n_, which includes a constructor
> whose uniform name is `new`, except for the following case:
>
> _D_<sub>m</sub> is an instance member declaration, and all of the
> following conditions hold:
> - _D_ is an `enum` or `class` declaration which is not a `mixin class`.
> - _n_ is not `==`, `hashCode`, or `noSuchMethod`.
> - _D_ inherits a declared concrete implementation of _n_ *(not an
>   implicitly induced `noSuchMethod` forwarder)* in the unconditional
>   files, and _D_<sub>m</sub> is complete after all augmentations in the
>   included conditional part files have been applied. _D_<sub>m</sub> has
>   the same member signature as said inherited implementation, and as the
>   combined member signature of the same name in the direct
>   superinterfaces of _D_.
> - No top-level declaration, import prefix, or imported declaration with
>   the basename of _n_ is in scope at an unconditional declaration of _D_,
>   and no unconditional declaration of _D_ has the basename of _n_ as the
>   name of _D_ or as the name of a type parameter, constructor, static
>   member, or enum entry.

```dart
// In 'l.dart'.
class Box {}

// In 'p2.dart'.
augment class Box {
  int unwrap() => 0;
}

// In 'main.dart'.
int useBox() => Box().unwrap();
```

The interface of `Box` has a member named `unwrap` only when `p2.dart` is
selected. Hence `useBox` has no errors with `p2.dart`, and it has a
compile-time error with `p1.dart`. The same holds for a public constructor
such as `Box.named();` in a class that already declares a constructor in
`l.dart` (with an invocation `Box.named()` in `main.dart`), and for an
augmenting `extension` introducing a public `static` member such as
`static int helper() => 1;` (with `E.helper()` in `main.dart`).

The rule has an exception for a declaration that overrides an inherited
concrete member of a class or an enum without changing its member
signature. The requirements of the exception are needed for the following
reasons:

- A `mixin` and a `mixin class` are excluded because the implementation
  which is overridden is not known when they are applied as mixins. Assume
  that `l.dart` declares `class A { void foo() {} }` and `mixin M on A {}`,
  and `p2.dart` adds `void foo() {}` to `M`. Moreover, `main.dart` declares
  `abstract class S implements A {}` and `class C extends S with M {}`. In
  this case `C` has no errors with `p2.dart`, and it has a compile-time
  error with `p1.dart` because it does not implement `foo`. Similarly, if
  `l.dart` declares `mixin class M {}`, `p2.dart` adds
  `@override String toString() => 'M';` to `M`, and `main.dart` declares
  `class S { @override String toString({int radix = 10}) => 'S'; }` and
  `class C extends S with M {}`, then `C` has no errors with `p1.dart` and
  has an invalid-override error with `p2.dart`.

- `operator ==`, `hashCode`, and `noSuchMethod` are excluded because a
  declaration that overrides the implementation in `Object` changes
  whether the instances of _D_ have primitive equality, respectively
  whether _D_ has a non-trivial `noSuchMethod`.

- The inherited implementation must be a declared concrete implementation
  rather than an implicitly induced `noSuchMethod` forwarder. Assume that
  `l.dart` declares `abstract interface class I { void foo(int x); }`,
  `class S implements I { @override dynamic noSuchMethod(Invocation i) => null; }`,
  and `class D extends S {}`, `p2.dart` adds `void foo(int x) {}` to `D`,
  and `main.dart` declares `abstract interface class J { void foo([int x]); }`
  and `class Sub extends D implements J {}`. With `p1.dart`, `Sub` induces
  a `noSuchMethod` forwarder for `foo` without error; with `p2.dart`, `Sub`
  inherits the declared method `D.foo`, which is not a valid override of
  `J.foo` and cannot be overridden by a `noSuchMethod` forwarder.

- The member signature must be the same as the combined member signature
  in the direct superinterfaces of _D_ so that the interface of _D_ does
  not change, and the same as the signature of the inherited implementation
  because a super-invocation in a subclass of _D_ is checked against the
  declaration that it invokes.

- The last condition is concerned with lexical scopes and name collisions
  in `l.dart`. Assume that `l.dart` imports `dart:math`, a class `S`
  declares `num max(num a, num b) => a;`, and `class D extends S` declares
  `late final x = max(1, 2);`. An inherited member is not in the lexical
  scope of the body of `D`, so `max` denotes the imported function, and
  `D.x` has the inferred type `int`. If `p2.dart` adds an overriding
  declaration of `max` to `D` then `max` denotes that instance member, and
  `D.x` has the inferred type `num`. Hence, `int useX(D d) => d.x;` in
  `main.dart` has a compile-time error with `p2.dart` only. Similarly, if
  `l.dart` declares `class S { void T() {} }` and
  `class D<T> extends S {}` (or `class S { int get D => 1; }` and
  `class D extends S {}`), then `l.dart` has no errors with `p1.dart`,
  whereas adding an overriding member with that name to `D` in `p2.dart`
  causes a name-collision compile-time error in `l.dart`.

#### Introduce incomplete member

> It is a **compile-time error** for an augmenting declaration in a
> conditional part that augments an unconditional declaration to contain
> an introductory instance member declaration that is not complete after
> all augmentations in the included conditional part files have been
> applied.

```dart
// In 'l.dart'.
abstract class Shape {}

class Circle extends Shape {}

// In 'p2.dart'.
augment abstract class Shape {
  void _draw();
}
```

This rule differs from the other rules: It protects the unconditional files
of the same library, and the example is not free of errors without it. If
the rule is removed then `p2.dart` violates no rule about conditional
parts. However, `Circle` is then a concrete class which does not implement
`Shape._draw`. `Circle` is correct according to the unconditional files, so
this is a compile-time error in `l.dart` which only exists when `p2.dart`
is selected. In other words, `l.dart` could not be analyzed without
inspecting its conditional parts. With the rule, the error is reported in
`p2.dart`. A library that imports `l.dart` is not affected: A concrete
subclass of `Shape` in another library is not required to implement a
private member of `l.dart`.

#### Introduce private member

> It is a **compile-time error** for an augmenting declaration _D_ in a
> conditional part that augments an unconditional declaration to contain an
> introductory private instance member declaration with name _n_ unless one
> of the following conditions holds:
> - _D_ is not an `extension type` nor a `mixin`, _D_ inherits a declared
>   concrete implementation of _n_ *(not an implicitly induced
>   `noSuchMethod` forwarder)* in the unconditional files, no top-level
>   declaration or import prefix with the basename of _n_ is in scope at
>   an unconditional declaration of _D_, and no unconditional declaration of
>   _D_ has the basename of _n_ as the name of _D_ or as the name of a type
>   parameter, constructor, static member, or enum entry.
> - Neither _D_ nor any subtype of _D_ in the library has a public name or
>   is aliased by a `typedef` with a public name in the library, no
>   identifier whose basename is the basename of _n_ occurs in an
>   unconditional file, and no concrete class or enum in an unconditional
>   file without a non-trivial `noSuchMethod` has _D_ as a superinterface
>   without having _D_ as a superclass or as a mixin applied to itself or a
>   superclass.
> - _D_ is not a `mixin` or `mixin class`, no identifier whose basename is
>   the basename of _n_ occurs in an unconditional file, no concrete class
>   or enum in an unconditional file without a non-trivial `noSuchMethod`
>   has _D_ as a superinterface without having _D_ as a superclass, and no
>   augmenting declaration in a conditional part that augments an
>   unconditional declaration of a type other than _D_ contains an
>   introductory instance member declaration with the same basename as _n_.

```dart
// In 'l.dart'.
class Reader {}

class Writer {}

// In 'p2.dart'.
augment class Reader {
  int _position(int offset) => offset;
}

augment class Writer {
  String _position(String label) => label;
}

// In 'main.dart'.
class ReadWriter extends Reader implements Writer {}
```

None of the three conditions holds for `_position`: `Reader` and `Writer`
are public, they do not inherit a member named `_position`, and both of
them receive a member with that name. When `p1.dart` is selected,
`ReadWriter` has no errors. When `p2.dart` is selected, `ReadWriter` has
two superinterfaces that declare `_position` with signatures that have no
combined member signature, which is a compile-time error. `ReadWriter`
cannot resolve the conflict by declaring a member named `_position`
because that name is private to `l.dart`.

The conditions contain further requirements because a single added member
can be sufficient to cause an error in `l.dart` or in another library:

- An `extension type` cannot rely on the first condition. Assume that
  `l.dart` declares `class A { void _m() {} }` and
  `extension type E(A a) implements A {}`, and `p2.dart` adds
  `void _m() {}` to `E`. In this case
  `extension type F(E e) implements E, A {}` in `main.dart` has a conflict
  between the extension type member `E._m` and the non-extension member
  `A._m`.

- A `mixin` cannot rely on the first or the third condition, and a
  `mixin class` cannot rely on the third condition. Assume that `p2.dart`
  adds `void _m() {}` to a mixin `M` which is declared in `l.dart`. In
  this case `class Base with M {}` followed by
  `class Derived extends Base with M {}` in `main.dart` has a private name
  collision in the mixin application `Base with M`.

- The first condition requires a declared concrete implementation rather
  than an implicitly induced `noSuchMethod` forwarder, for the same reason
  as in 'Introduce member' above: if `l.dart` declares
  `abstract interface class _I { void _foo(int x); }`,
  `class _S implements _I { @override dynamic noSuchMethod(Invocation i) => null; }`,
  `class _D extends _S {}`,
  `abstract interface class _J { void _foo([int? x]); }`, and
  `class _Sub extends _D implements _J {}`, then adding
  `void _foo(int x) {}` to `_D` in `p2.dart` causes a compile-time error
  on `_Sub` in `l.dart` with `p2.dart` only.

- The first condition requires that no top-level declaration or import
  prefix with the same basename is in scope, and that no unconditional
  declaration of _D_ uses the basename for _D_ itself or for a type
  parameter, constructor, static member, or enum entry. Assume that
  `l.dart` declares `int _helper() => 1;`,
  `class S { String _helper() => 's'; }`, and
  `class D extends S { late final x = _helper(); }`. An inherited member is
  not in the lexical scope of the body of `D`, so `_helper()` invokes the
  top-level function, and `D.x` has the inferred type `int`. If `p2.dart`
  adds `String _helper() => 'd';` to `D` then `_helper()` invokes that
  instance method, and `D.x` has the inferred type `String`. Hence,
  `int useX(D d) => d.x;` in `main.dart` has a compile-time error with
  `p2.dart` only. Similarly, if `l.dart` declares
  `class _S { void _T() {} }` and `class _D<_T> extends _S {}`, then adding
  `void _T() {}` to `_D` in `p2.dart` causes a name-collision compile-time
  error in `l.dart` with `p2.dart` only.

- The second and third conditions forbid any concrete class or enum in an
  unconditional file without a non-trivial `noSuchMethod` from having _D_
  as a superinterface without inheriting from _D_. Assume that `l.dart`
  declares `class A {}` and `class B implements A {}`, and `p2.dart` adds
  `void _secret() {}` to `A`. With `p1.dart`, `B` has no errors; with
  `p2.dart`, `A._secret` is in `B`'s interface without being inherited by
  `B`, causing a missing-implementation compile-time error on `B` in
  `l.dart`.

#### Introduce extension member

> It is a **compile-time error** for an `extension` declaration in a
> conditional part *(whether introductory or augmenting)* to contain an
> introductory instance member declaration whose name is public, or whose
> name is private and has the same basename as a name occurring in an
> unconditional file in the file tree of the enclosing library.

```dart
// In 'l.dart'.
extension ObjectTag on Object {
  num get tag => 1.5;
}

final taggedValue = 'hello'.tag;

// In 'p2.dart'.
extension _StringTag on String {
  int get tag => 1;
}

// In 'main.dart'.
int useTagged() => taggedValue;
```

When `p1.dart` is selected, `'hello'.tag` invokes `ObjectTag.tag`, so
`taggedValue` has the inferred type `num`, and `useTagged` has a
compile-time error. When `p2.dart` is selected, `_StringTag` is more
specific than `ObjectTag`, `'hello'.tag` invokes `_StringTag.tag`, so
`taggedValue` has the inferred type `int`, and `useTagged` has no errors.
The same issue arises when the unconditional file resolves an extension
implicitly via an object pattern (`switch ('hello') { String(:final tag) =>
tag }`), a function expression invocation (`'hello'()`), an operator
expression (`box + 1`), or a relational pattern, when both extensions
declare a private member `_tag` whose basename occurs in `l.dart`, or when
`p2.dart` declares an empty `extension _StringTag on String {}` and adds
`int get tag => 1;` in `augment extension _StringTag`.

#### Add instance variable

> It is a **compile-time error** for an augmenting declaration of a type _D_
> in a conditional part that augments an unconditional declaration to
> declare a non-`abstract`, non-`external` instance variable if:
> - _D_ is a `mixin`, a `mixin class`, or declares a `const` generative
>   constructor, or
> - the variable is not `late`, has no initializing expression, is `final`
>   or has a potentially non-nullable type, and it is not the case that _D_
>   explicitly declares at least one non-redirecting generative constructor
>   in an unconditional file and every such constructor has the modifier
>   `concrete`.

```dart
// In 'l.dart'.
mixin Counter {
  concrete int get count;
}

class Box<T> {
  const Box();
}

// In 'p1.dart'.
augment mixin Counter {
  augment int get count => 0;
}

// In 'p2.dart'.
const dynamic _zero = 0;

augment mixin Counter {
  augment final int count = 0;
}

augment class Box<T> {
  final T _default = _zero;
}

// In 'main.dart'.
class Tally with Counter {
  const Tally();
}

const box = Box<String>();
```

The constructor `const Tally()` invokes a forwarding constructor of the
mixin application `Object with Counter`, and that constructor is constant
only if `Counter` declares no instance variables (the same applies when
applying a `mixin class`). When `p1.dart` is selected, `Counter` declares
no instance variables, and `Tally` has no errors. When `p2.dart` is
selected, `Counter` declares the instance variable `count`, and
`const Tally()` is a compile-time error.

For `Box`, `_default` satisfies the rule 'Introduce private member' because
`Box` is not a `mixin` or `mixin class`, `_default` does not occur in
`l.dart`, and no other augmented type declares `_default`. Moreover,
`_zero` is a constant expression of type `dynamic`, so without this rule
`l.dart` has no compile-time errors with either `p1.dart` or `p2.dart`.
When `p1.dart` is selected, `Box<String>()` is a constant expression. When
`p2.dart` is selected, evaluating `Box<String>()` attempts to initialize
`_default` of type `String` with `0`, which fails and causes a compile-time
error in `main.dart`.

The second condition protects the unconditional files of the same library:
if `l.dart` declares `class C { C() {} }` and `p2.dart` declares
`augment class C { int _count; }`, then `_count` is uninitialized in `C()`,
causing a compile-time error in `l.dart` only when `p2.dart` is selected.
With the second condition, the error is reported in `p2.dart` unless every
non-redirecting generative constructor of `C` in `l.dart` is marked
`concrete` so that `p2.dart` can initialize `_count` in its augmenting
constructor declarations.

#### Private

> It is a **compile-time error** for a conditional part to contain an
> introductory declaration _D_ whose name _n_ is private, unless one of the
> following conditions hold:
> - No name whose basename is the basename of _n_ occurs in an
>   unconditional file in the file tree of the enclosing library.
> - The declaration _D_ is an overriding declaration with the same
>   member signature as the combined member signature _s_ of the same name
>   in the direct superinterfaces of the enclosing type-introducing
>   declaration _D_<sub>t</sub>. Moreover, if _D_<sub>t</sub> inherits an
>   implementation of _n_ then it must have the same signature as _D_, and
>   _D_ must be complete after all augmentations in the included
>   conditional part files have been applied.

```dart
// In 'l.dart'.
class A {
  int _value() => 1;
}

class B extends A {
  late final x = _value();
}

// In 'p2.dart'.
String _value() => 'two';

// In 'main.dart'.
int useX(B b) => b.x;
```

The name `_value` occurs in `l.dart`, and the declaration in `p2.dart` is
not an overriding declaration. When `p1.dart` is selected, `_value()` in
`B` invokes the inherited method `A._value`, so `B.x` has the inferred type
`int`, and `useX` has no errors. When `p2.dart` is selected, the lexical
lookup of `_value` in the body of `B` finds the top-level function, so
`B.x` has the inferred type `String`, and `useX` has a compile-time error.

The rule has an exception for an overriding private declaration, whose
requirements are needed for the following reasons:

- The declaration _D_ must have the same member signature as the combined
  member signature _s_ in the direct superinterfaces of _D_<sub>t</sub>.
  Assume that `l.dart` declares `class A { num _value() => 1.5; }`,
  `class B extends A {}`, and `final x = B()._value();`, and `p2.dart`
  declares `augment class B { @override int _value() => 1; }`. This
  satisfies the rule 'Introduce private member' because `B` inherits
  concrete `A._value` and no top-level `_value` is in scope. However, `x`
  has the inferred type `num` with `p1.dart` and `int` with `p2.dart`, so
  `int useX() => x;` in `main.dart` has a compile-time error with `p1.dart`
  only.

- If _D_<sub>t</sub> inherits an implementation of _n_ then it must have
  the same signature as _D_. Assume that `l.dart` declares
  `class A { num _value() => 1.5; }`,
  `abstract interface class I { int _value(); }`,
  `abstract class B extends A implements I {}`, and
  `class C extends B { @override int _value() => 1; late final x = super._value(); }`,
  and `p2.dart` declares
  `augment abstract class B { @override int _value() => 1; }`. Here
  `B._value` matches the combined member signature `int _value()` of `B`'s
  direct superinterfaces and satisfies the rule 'Introduce private member'.
  However, `super._value()` in `C` invokes `A._value` with `p1.dart` and
  `B._value` with `p2.dart`, so `C.x` has the inferred type `num` with
  `p1.dart` and `int` with `p2.dart`, and `int useX(C c) => c.x;` in
  `main.dart` has a compile-time error with `p1.dart` only.

- _D_ must be complete after all augmentations in the included conditional
  part files have been applied, so that an overriding declaration in a
  conditional part cannot leave the member abstract.

#### Disruptive completion

> It is a **compile-time error** for an augmenting declaration in a
> conditional part that augments an unconditional declaration _D_ to be
> complete *(including a non-`abstract` augmenting variable declaration
> completing an introductory getter or setter)* if:
> - _D_ is an instance member declaration of a `class`, `mixin`,
>   `mixin class`, or `enum` whose introductory declaration does not have
>   the modifier `concrete`, or
> - _D_ is a constructor declaration whose introductory declaration neither
>   has the modifier `concrete` nor is a non-`const` `factory` constructor,
>   or the augmenting declaration is a redirecting `factory` constructor.

```dart
// In 'l.dart'.
abstract class Middle {
  void action();
}

class Token {
  const Token(int code);
}

// In 'p2.dart'.
augment abstract class Middle {
  augment void action() {}
}

augment class Token {
  augment const Token(int code) : assert(code > 0);
}

// In 'main.dart'.
class Leaf extends Middle {}

const zero = Token(0);
```

When `p1.dart` is selected, `Middle.action` is abstract, so `Leaf` has a
compile-time error because it does not implement `action`. When `p2.dart`
is selected, `Middle.action` is concrete, so `Leaf` inherits an
implementation of `action` and has no errors. Allowing an unmarked
incomplete instance member to be completed in a conditional part would
similarly disrupt super-invocations, mixin applications with
super-invocations, `noSuchMethod` forwarders, `Enum` subtypes inheriting
`index`, private name collisions in mixin applications, and primitive
equality when completing operator `==` or `hashCode`.

For constructors, constant expressions are evaluated during static
analysis. When `p1.dart` is selected, `Token`'s constructor is implicitly
completed and `Token(0)` is a valid constant expression. When `p2.dart` is
selected, evaluating `Token(0)` fails because the assertion fails, causing
a compile-time error in `main.dart`. Similarly, completing an unmarked
non-`const` generative constructor in a conditional part would make field
initialization checks on the unconditional files depend on which
conditional part is selected, and completing an unconditional `factory`
constructor with a redirecting `factory` constructor in a conditional part
would make default-value checks on optional parameters in the unconditional
files depend on which conditional part is selected.

#### Calling super

> It is a **compile-time error** for an augmenting `mixin` declaration in a
> conditional part that augments an unconditional declaration to contain a
> super-invocation of a member named _n_, unless a declaration of that
> mixin in an unconditional file contains a super-invocation of a member
> named _n_.

```dart
// In 'l.dart'.
class Resource {
  void close() {}
}

mixin AutoFlush on Resource {
  concrete void flush();
}

// In 'p1.dart'.
augment mixin AutoFlush {
  augment void flush() {}
}

// In 'p2.dart'.
augment mixin AutoFlush {
  augment void flush() {
    super.close();
  }
}

// In 'main.dart'.
abstract class Base implements Resource {}

class Buffer extends Base with AutoFlush {
  @override
  void close() {}
}
```

A mixin application `S with M` is a compile-time error if `M` contains a
super-invocation of a member _m_ and `S` does not have a concrete
implementation of _m_. When `p1.dart` is selected, `AutoFlush` contains no
super-invocations, and `Base with AutoFlush` has no errors. When `p2.dart`
is selected, `AutoFlush` contains a super-invocation of `close`, and
`Base with AutoFlush` is a compile-time error because `Base` has no
concrete implementation of `close`. If the analysis of `main.dart` ignored
`p2.dart` then `Buffer().flush()` would invoke a member that has no
implementation.

#### Load-bearing metadata

> It is a **compile-time error** for an augmenting declaration in a
> conditional part that augments an unconditional declaration to have the
> modifier `external`, or to have a metadata annotation that affects static
> checking or compilation of declarations outside the conditional part
> *(such as `dart:js_interop` or `dart:ffi` annotations, including `@JS`,
> `@staticInterop`, and `@Native`)*.

```dart
// In 'l.dart'.
void logMessage(String message);

// In 'p1.dart'.
augment void logMessage(String message) {}

// In 'p2.dart'.
import 'dart:js_interop';

@JS('console.log')
augment external void logMessage(String message);

// In 'main.dart'.
void Function(String) tearOff() => logMessage;
```

When `p1.dart` is selected, `logMessage` is a regular Dart function and
`tearOff` compiles without error. When `p2.dart` is selected, `logMessage`
is an `external` JS interop top-level function, and tearing it off in
`main.dart` is a compile-time error when compiling to JS. Similarly, adding
`@JS() @staticInterop` to `augment class A {}` in `p2.dart` causes a
non-`@staticInterop` subtype `class B implements A {}` in `main.dart` to
fail JS compilation.

### Changelog

1.2 - November 30, 2026

* Improve on the restrictions on conditional parts.

1.1 - October 30, 2026

* Allow introductory declarations with private names in conditional part files,
  with static constraints ensuring that unconditional files and importing
  libraries remain independent of conditional parts (and disallowing `dynamic`
  access to secret private names of conditional parts).

1.0 - October 29, 2026

* First version of this document.
