# Shared Memory Multithreading for Dart

Dart's concurrency model is based on _isolates_. Each isolate has its own memory
and its own thread of control. Isolates communicate via message passing and do not
share any mutable state. See [Isolates](./isolates.md) for a high-level overview
of the existing model and [Map of the Territory](./map_of_the_territory.md) for
an overview of concurrency models used by other popular programming languages.

We propose to allow sharing mutable Dart objects between isolates within isolate
groups while keeping the rest of the isolate model unchanged: each isolate
will have its own copy of non-[`shared`](#shared-static-and-top-level-variables)
top-level and static variables as well as its own message queue and event loop.

There is no accidental sharing in this proposal - a programmer makes a conscious
decision to share a mutable object between isolates and as such the programmer
is responsible for the consequences of their actions.

## Motivation

This proposal tries to address two long-standing gaps which separate Dart from
other more low-level languages:

- Dart developers should be able to utilize multicore capabilities without
  hitting limitations of the isolate model. (See
  [Parallelizing work-loads using isolates](./isolates.md#parallelizing-work-loads-using-isolates))
- Interoperability between Dart and native platforms (C/C++, Objective-C/Swift,
  Java/Kotlin) requires aligning concurrency models between the Dart world and
  the native world. The misalignment is not an issue when invoking simple native
  synchronous APIs from Dart, but it becomes a complication when native code
  wants to call back into Dart on an arbitrary thread.

Preliminary experiments show that it is possible to significantly improve the
performance of Dart's own tools like the analyzer by allowing them to shard
their work across multiple cores while keeping a single (mutable) copy of
various data structures. This sort of scaling is impossible to
achieve otherwise.

This proposal does not directly address the interoperability use case (see
[Isolates and Interoperability](./isolates.md#isolates-and-interoperability) for
additional details), but we believe it is an important first step towards
simplifying our interoperability story as it enables direct,
synchronous-if-needed, guaranteed zero-copy communication between concurrent
isolates.

## Web compatibility

Dart currently does not support `dart:isolate` APIs on the Web either when
compiling to JavaScript or when targeting Wasm and there are no active plans to
support these APIs. Thus this proposal does not directly affect Dart-for-Web
implementations in any way today: Isolate APIs are inaccessible, the `shared`
modifier can simply be ignored by the compiler and `dart:concurrent` APIs have
naive implementations which perform no actual locking.

If Dart-for-Web were to support `dart:isolate` APIs, then when compiling to
JavaScript or to Wasm without shared-everything-threads we would not be able to
support non-copying versions of message passing beyond sharing
`SharedArrayBuffer`-backed typed lists.

Wasm GC has a
[shared-everything-threads](https://github.com/WebAssembly/shared-everything-threads)
proposal under design and a prototype of it exists in V8. This extension is
expressive enough to allow implementing everything described in our proposal -
which means that the Dart-to-Wasm compiler could target it.

Additionally there is a Stage 2 TC39 proposal
[JavaScript Structs: Fixed Layout Objects and Some Synchronization Primitives](https://github.com/tc39/proposal-structs)
which introduces the concept of a _struct_ - a fixed-shape mutable object which
can be shared between different workers. Unfortunately structs can't have any
methods associated with them, which makes structs unsuitable for representing
arbitrary Dart classes. This proposal seems to have stalled and has seen no
updates since December 2024.

## Safety Guarantees

Allowing developers to mutate Dart objects concurrently means allowing them to
create _data-races_. Informally speaking, a data-race is a situation where a
store into some location executes concurrently with another access to the same
location, at least one of these accesses is non-atomic, and there is no inherent
ordering between these two operations created by synchronizing operations in
the program.

Dart will provide the following guarantees:

1. No pure Dart program (i.e. one which does not use `dart:ffi`) can violate
   heap soundness or crash the runtime. Even in a program with data races, loads
   from typed locations must always produce values consistent with the
   location's static type. An isolate which obtains a reference to an object always
   observes correctly initialized fields and elements.

2. Accessing Dart fields and `List` elements containing references is always
   _tear-free_: any load observes the result of a single specific store.
   Accessing `int`, `double`, SIMD and `Record` values can tear - these can be
   stored as values rather than references, and can be too big or misaligned,
   which makes it too expensive to guarantee tear-free accesses.

3. Any possible execution of a data-race free Dart program which only uses
   sequentially consistent atomics can be explained as an interleaving of
   operations from different isolates. In other words, data-race free Dart
   programs which synchronize using sequentially consistent atomics (or
   equivalent mechanisms like locks, message passing, etc.) have sequentially
   consistent behavior.

See [memory model](./memory_model.md) for a detailed description of the memory
model and guarantees.

> [!NOTE]
>
> Flow analysis currently assumes a single-threaded execution model.
>
> Specifically, inside a closure or late initializer, it assumes that enclosing
> functions cannot execute statements concurrently, except at explicit "suspend"
> points. This allows some promotions that wouldn't be sound in a full
> shared-memory threading model.
>
> We will be updating flow analysis to disallow such promotions. See [#4778] for
> more details.

## `shared` static and top-level variables

To facilitate sharing data between isolates in a group (e.g. creating shared
caches) we introduce `shared` static and top-level variables: these variables
are not bound to an isolate and are instead shared between all isolates in a
group.

```dart
shared final counter = AtomicInt32();

void main() async {
  // All 10 isolates are updating the same counter.
  await Future.wait(List.generate(10, (i) =>
    Isolate.run(() {
      while (true) {
        counter.add(1);
      }
    })));
}
```

For practical reasons, lazy initialization of `shared` variables is guaranteed
to be multiple-isolate-safe without additional locking: if multiple isolates
reach the same uninitialized variable at the same time, only one of them will
execute the initializer and the others will wait. If the initializing isolate
succeeds, all waiting isolates resume and use the value produced by that
isolate. If the initializing isolate throws an exception, the waiting isolates
will race to retry initialization. This repeats until one of the isolates
succeeds or all of them have failed.

> [!NOTE]
>
> Cyclic initialization (isolate A initializes `x`, which loads `y`, while
> isolate B initializes `y`, which loads `x`) should result in a cyclic
> initialization error being thrown in all waiting isolates, rather than in a
> deadlock.

Stores to non-final `shared` variables (and loads racing with them) require
proper synchronization.

> [!NOTE]
>
> Racy accesses to `shared` variables are _safe_ but non-deterministic. The
> initializer executes in the isolate which wins the race, so the computed value
> might end up isolate specific, e.g. if it is computed from non-`shared` state:
>
> ```dart
> shared final String whoWonTheRace = Isolate.current.debugName;
> ```

### Syntax

- `shared` is a contextual keyword available starting from TBD language
  version.
- Can occur on any static or top-level variable, but only on those.
- `shared` always comes before `static`, `late` and `final`.
- It is invalid with `const` and `external`.

## Core Libraries

Explicitly mutable core classes are not guaranteed to have well-defined behavior
when used in a program without explicit synchronization, unless otherwise
specified in their documentation. Concurrently mutating instances of these
classes can leave them in an invalid state. Examples of such classes include
built-in collections like `Map` and `List` or helper classes like
`StringBuffer`. It is a programming error to share them between isolates
without proper synchronization. Note that even if a core class ends up in an
invalid state, that state should not lead to violations of heap soundness: e.g.
evaluating `List<E> l = ...; l[i]` should either produce an exception or a value
whose runtime type is a subtype of `E` and was previously stored into `l`.

Core classes which look immutable to the developer but contain mutable state as
an implementation detail will be updated to make them safe to share. For example, `Uri` lazily computes and caches some of its components.

The following libraries have no API changes: `dart:collection`, `dart:convert`,
`dart:developer`, `dart:math`.

### `dart:async`

Each non-root `Zone` is bound to the isolate which created it. Trying to use a
`Zone` created in one isolate from a different isolate is an error, e.g. binding
a callback to a `Zone` and invoking it in another isolate will throw an error.

`Timer` instances are safe to pass and use across different isolates.

Built-in implementations of non-synchronous `Future` and `Completer` are safe to
pass between isolates and to use concurrently from different isolates without
additional locking. A synchronous completer (`Completer.sync`) and the
corresponding `Future` can only be used in the isolate where they were created:
trying to complete such a completer or to attach a listener in a different
isolate will throw. Completing a `Future` will invoke all listeners attached to
the `Future` in the isolates which registered them. This makes `Future` a built-in safe
way to share computation results between isolates without requiring users to
reach for new tools.

**TODO**: Define how cross-isolate futures interact with error zones.

Built-in implementations of non-synchronous `Stream` and `StreamController` are
safe to pass between isolates and use concurrently from different isolates
without additional locking. Callbacks registered on `Stream` (`onData`,
`onError`, `onDone`) and `StreamController` (`onListen`, `onPause`, `onResume`,
`onCancel`) are invoked in the isolate which registered them. Synchronous
controllers (`StreamController.sync`) and the corresponding streams can only be
used in the isolate which created them.

**TODO**: Discuss with Lasse if these behaviors are okay - it means that
registering a listener or pausing a subscription becomes an asynchronous
operation, which is not what is expected. An alternative is to say that these
callbacks are invoked in an arbitrary isolate, but it more or less implies that
these will throw (because they are usually `Zone` bound and using `Zone` across
isolates is an error). Maybe we want to have a special `Zone` which is not bound
to any isolate and use it as a marker for working with streams which we want to
pass to other isolates?

Cross-isolate callbacks registered on `Future` and `Stream` keep the receiving
isolate alive. This is different from how these behave within a single isolate.

This program currently exits with an error:

```dart
import 'dart:isolate';
import 'dart:async';

void main() async {
  await Isolate.run(() async {
    final completer = Completer();
    await completer.future;
  });
  // throws: Computation ended without result
}
```

But this program will keep running forever:

```dart
void main() async {
  final completer = Completer();

  await Isolate.run(() async {
    await completer.future;
  }, share: true);
}
```

### `dart:concurrent`

A new library for synchronization primitives and atomics.

```dart
// dart:concurrent

/// Non-reentrant lock.
@vmIsolateNonCopyable
final class Lock {
  external void acquire();
  external bool tryAcquire({Duration? timeout});
  external void release();

  external R withLock<R>(R action());
}

@vmIsolateNonCopyable
final class Condition {
  external bool wait(Lock lock, {Duration? timeout});
  external void notify();
  external void notifyAll();
}

enum LoadMemoryOrder {
  /// No ordering constraints.
  unordered,

  /// No memory operations which follow this load in the program can be
  /// reordered before this load.
  acquire,

  /// No memory operations which follow this load in the program can be
  /// reordered before this load.
  ///
  /// Effects of all sequentially consistent atomic operations are seen
  /// consistently by all isolates.
  sequentiallyConsistent
}

enum StoreMemoryOrder {
  /// No ordering constraints.
  unordered,

  /// No memory operations which precede this store in the program can be
  /// reordered after this store.
  release,

  /// No memory operations which precede this store in the program can be
  /// reordered after this store.
  ///
  /// Effects of all sequentially consistent atomic operations are seen
  /// consistently by all isolates.
  sequentiallyConsistent
}

enum LoadModifyStoreMemoryOrder {
  /// No ordering constraints.
  unordered,

  /// This is both a [LoadMemoryOrder.acquire] load and a
  /// [StoreMemoryOrder.release] store.
  ///
  /// Effects of all sequentially consistent atomic operations are seen
  /// consistently by all isolates.
  sequentiallyConsistent
}

/// A reference to a value which can be accessed atomically.
///
/// Atomic operations can be used for low-level synchronization between
/// concurrently executing isolates as they form synchronization edges between
/// events occurring in the program.
///
/// `AtomicRef` can't be used with instances of [int], [double], record values,
/// SIMD values from [dart:typed_data] or `Pointer<T>` from [dart:ffi], because
/// these redefine identity. Any attempt to pass one of those to an
/// `AtomicRef` method will cause an [ArgumentError].
///
/// For [int] and [double] values use [AtomicInt64], [AtomicInt32] or
/// [AtomicFloat64] instead.
///
/// Record and SIMD values need to be wrapped into proper classes or
/// protected by coarser-grained locking.
@vmIsolateNonCopyable
final class AtomicRef<T> {
  external factory AtomicRef(T initialValue);

  /// Atomically updates the current value to `newValue`.
  external void store(T newValue, {StoreMemoryOrder order = .sequentiallyConsistent});

  /// Atomically loads the current value.
  external T load({LoadMemoryOrder order = .sequentiallyConsistent});

  /// Atomically replaces the current value with `desired`.
  ///
  /// Returns the value before it was replaced.
  external T swap(T desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Atomically swaps the current value with `desired` if it is identical to `expected`.
  ///
  /// Returns `(true, expected)` if the swap happened and `(false, currentValue)`
  /// otherwise.
  ///
  /// Note: the swap can spuriously fail with `(false, expected)`, i.e. the
  /// current value matches `expected` but we failed to atomically swap it.
  ///
  /// A failed swap with [LoadModifyStoreMemoryOrder.sequentiallyConsistent] order
  /// only guarantees the [LoadMemoryOrder.acquire] ordering constraint.
  external (bool, T) compareAndSwap(T expected, T desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});
}

/// A 64-bit integer value which can be accessed atomically.
@vmIsolateNonCopyable
final class AtomicInt64 {
  external factory AtomicInt64([int initialValue = 0]);

  /// Same as [AtomicRef.store]
  external void store(int newValue, {StoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.load]
  external int load({LoadMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.swap]
  external int swap(int desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.compareAndSwap]
  external (bool, int) compareAndSwap(int expected, int desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic addition.
  ///
  /// Returns the value before modification.
  external int add(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic subtraction.
  ///
  /// Returns the value before modification.
  external int sub(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise and.
  ///
  /// Returns the value before modification.
  external int bitwiseAnd(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise or.
  ///
  /// Returns the value before modification.
  external int bitwiseOr(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise xor.
  ///
  /// Returns the value before modification.
  external int bitwiseXor(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});
}

/// A 32-bit signed integer value which can be accessed atomically.
///
/// All operations are performed as 32-bit operations with wrap-around:
/// all 64-bit `int` arguments are silently truncated to 32 bits. Return
/// values are sign-extended into 64-bit `int` values.
@vmIsolateNonCopyable
final class AtomicInt32 {
  external factory AtomicInt32([int initialValue = 0]);

  /// Same as [AtomicRef.store]
  external void store(int newValue, {StoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.load]
  external int load({LoadMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.swap]
  external int swap(int desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.compareAndSwap]
  external (bool, int) compareAndSwap(int expected, int desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic addition.
  ///
  /// Returns the value before modification.
  external int add(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic subtraction.
  ///
  /// Returns the value before modification.
  external int sub(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise and.
  ///
  /// Returns the value before modification.
  external int bitwiseAnd(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise or.
  ///
  /// Returns the value before modification.
  external int bitwiseOr(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Performs an atomic bitwise xor.
  ///
  /// Returns the value before modification.
  external int bitwiseXor(int v, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});
}

/// A 32-bit unsigned integer value which can be accessed atomically.
///
/// All operations are performed as 32-bit operations with wrap-around:
/// all 64-bit `int` arguments are silently truncated to 32 bits. Return
/// values are zero-extended into 64-bit `int` values.
@vmIsolateNonCopyable
final class AtomicUint32 {
  // Same methods as AtomicInt32
}

/// A 64-bit double precision floating point value which can be accessed
/// atomically.
@vmIsolateNonCopyable
final class AtomicFloat64 {
  external factory AtomicFloat64([double initialValue = 0.0]);

  /// Same as [AtomicRef.store]
  external void store(double newValue, {StoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.load]
  external double load({LoadMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.swap]
  external double swap(double desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});

  /// Atomically swaps the current value with `desired` if it is bitwise identical to `expected`.
  ///
  /// Returns `(true, expected)` if the swap happened and `(false, currentValue)`
  /// otherwise.
  external (bool, double) compareAndSwap(double expected, double desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});
}

/// A 32-bit single precision floating point value which can be accessed
/// atomically.
@vmIsolateNonCopyable
final class AtomicFloat32 {
  // Has the same methods as [AtomicFloat64]
}

extension AtomicListElement<T> on List<T> {
  /// Obtain an atomic view of a specific element in a fixed-length [List].
  ///
  /// Throws [ArgumentError] if `this` is not a fixed-length mutable built-in
  /// [List] instance or if `T` is an `int`, `double`, SIMD or record type.
  external AtomicRef<T> atomicAt(int index);
}
```

**TODO**: `Lock` and `Condition` semantics are underspecified. What happens on
a reentrant `acquire` (deadlock or throw?), on `release` by an isolate which
does not hold the lock, or when an isolate holding the lock exits or is killed?
Is ownership tracked per isolate or per thread? Does `tryAcquire()` without
`timeout` fail immediately? What does `Condition.wait` return (presumably
`false` on timeout) and are spurious wakeups allowed? Also `withLock` with an
`async` action releases the lock before the returned future completes, which is
an easy mistake to make - worth at least a doc comment, maybe a lint. It might
also be worth saying something about blocking `acquire`/`wait` on isolates
which drive UI (e.g. Flutter's main isolate).

> [!IMPORTANT]
>
> If a final `Atomic*` field never leaks its identity (e.g. it is
> initialized to a fresh instance of `Atomic*` in the constructor and all
> accesses to the field are in the form of `a.atomicField.atomicMethod(...)`)
> then it is reasonable to expect that `atomicField` will be unboxed in the
> object. Unfortunately the language does not currently provide us with tools to
> express this sort of guarantee. See [Designing Atomics API](atomics.md) for a
> detailed discussion.

### `dart:core`

Default implementations of `List`, `Map`, `Set`, `Finalizer` and `Expando` are
updated to remove any optimizations which are unsafe in a racy program and can
lead to a violation of heap soundness.

`RegExp`, `Uri` and `DateTime` are made safe to share between isolates.

Currently `Finalizer` objects are isolate bound: their `callback`s are always
scheduled on the event loop of the isolate which created the `Finalizer`. This
behavior makes it unsafe to share objects with finalizers attached to them
between isolates. If the isolate which originally created the finalizer exits,
the callback will never fire and associated resources will leak.

To address this gap we introduce a `Finalizer` variant which can outlive the
isolate which originally created it:

```dart
abstract final class Finalizer<T> {
  /// Creates a finalizer with the given finalization callback.
  ///
  /// Unlike [Finalizer.new] this creates a finalizer which can outlive
  /// the isolate which originally created it.
  ///
  /// Normally, `callback` is scheduled for execution on the event loop
  /// of the isolate which originally created this finalizer. However, if
  /// the creating isolate ceases to exist, the shared [Finalizer] will pick
  /// an arbitrary isolate in the same isolate group and will schedule
  /// [callback] execution on the event loop of that isolate.
  ///
  /// Unlike [Finalizer.new] this constructor does not bind `callback`
  /// to the current [Zone] at the moment of registration because doing so
  /// would prevent scheduling it on other isolates.
  external factory Finalizer.shared(void Function(T) callback);
}
```

### `dart:ffi`

The API surface should be expanded to expose atomic loads and stores via pointers
and fields of structs.

```dart
// Added to dart:ffi
extension AtomicFromPointerI32 on Pointer<Int32> {
  /// Obtain an atomic view of the value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicInt32 get atomic;
}

extension AtomicFromPointerU32 on Pointer<Uint32> {
  /// Obtain an atomic view of the value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicUint32 get atomic;
}

extension AtomicFromPointerI64 on Pointer<Int64> {
  /// Obtain an atomic view of the value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicInt64 get atomic;
}

extension AtomicFromPointerU64 on Pointer<Uint64> {
  /// Obtain an atomic view of the value.
  ///
  /// Note: the value is viewed as a 64-bit signed integer value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicInt64 get atomic;
}

extension AtomicFromPointerFloat32 on Pointer<Float32> {
  /// Obtain an atomic view of the value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicFloat32 get atomic;
}

extension AtomicFromPointerFloat64 on Pointer<Float64> {
  /// Obtain an atomic view of the value.
  ///
  /// Throws [ArgumentError] if the [address] of the pointer is not properly
  /// aligned.
  external AtomicFloat64 get atomic;
}

/// A pointer value residing in native memory which can be accessed atomically.
///
/// The address at which the pointer value resides must be properly aligned,
/// which is validated when [AtomicPointer] is constructed.
final class AtomicPointer<T extends NativeType> {
  external factory AtomicPointer._();

  /// Same as [AtomicRef.store]
  external void store(Pointer<T> newValue, {StoreMemoryOrder order = .sequentiallyConsistent});

  /// Same as [AtomicRef.load]
  external Pointer<T> load({LoadMemoryOrder order = .sequentiallyConsistent});

  /// Atomically swaps the current value with `desired` if it is equal to `expected`.
  ///
  /// Returns `(true, expected)` if the swap happened and `(false, currentValue)`
  /// otherwise.
  external (bool, Pointer<T>) compareAndSwap(Pointer<T> expected, Pointer<T> desired, {LoadModifyStoreMemoryOrder order = .sequentiallyConsistent});
}


extension AtomicFromPointerPointer<T extends NativeType> on Pointer<Pointer<T>> {
  external AtomicPointer<T> get atomic;
}

// The following becomes valid.
final class Foo extends Struct {
   @Int32()
   external final AtomicInt32 foo;

   @Int64()
   external final AtomicInt64 bar;

   external final AtomicPointer<X> baz;
}
```

> [!NOTE]
>
> `NativeFinalizer` is isolate group bound already, so we don't need to update
> it in the same way as `Finalizer`.

### `dart:io`

It should be safe to share any `dart:io` objects between isolates (e.g. allocate
a socket in one isolate and give it to another isolate). This means native objects
do not get disposed automatically when the isolate that created them shuts down.

### `dart:isolate`

We will update `dart:isolate` documentation to introduce the concept of an
_isolate group_ and make it clear when isolates belong to the same group and
when they do not.

`SendPort` API will be updated to allow sending an object without copying it:

```dart
class SendPort {
  /// Sends an asynchronous [message] through this send port, to its
  /// corresponding [ReceivePort].
  ///
  /// # Sending an object as a reference (`share: true`)
  ///
  /// If `share` is `true` the [message] object is sent to the receiver as a
  /// reference without copying. If the sender and the receiver isolates do
  /// not belong to the same group then sending [message] without copying
  /// is not possible and an [ArgumentError] exception is thrown.
  ///
  /// There are no restrictions on which objects can be sent as a reference,
  /// but not all objects can be safely used concurrently from multiple
  /// isolates.
  ///
  /// # Sending an object as a copy (`share: false`, default)
  ///
  /// If the sending and receiving isolates do not share the same code
  /// (an isolate created using [Isolate.spawnUri] does not share the code
  /// of the isolate that spawned it), the transitive object graph of [message]
  /// can **only** contain the following kinds of objects:
  ///
  ///   - `null`
  ///   - `true` and `false`
  ///   - Instances of [int], [double], [String]
  ///   - Instances created through list, map and set literals
  ///   - Instances created by constructors of:
  ///     - [List], [Map], [LinkedHashMap], [Set] and [LinkedHashSet]
  ///     - [TransferableTypedData]
  ///     - [Capability]
  ///   - [SendPort] instances from [ReceivePort.sendPort] or
  ///     [RawReceivePort.sendPort] where the receive ports are created
  ///     using those classes' constructors.
  ///   - Instances of [Type] representing one of the types mentioned above,
  ///     `Object`, `dynamic`, `void` and `Never` as well as nullable variants
  ///     of all these types. For generic types type arguments must be sendable
  ///     types for the whole type to be sendable.
  ///
  /// If the sender and receiver isolates share the same code (e.g. isolates
  /// created via [Isolate.spawn]), the transitive object graph of [message] can
  /// contain any object, with the following exceptions:
  ///
  ///   - Objects with native resources (subclasses of e.g.
  ///     `NativeFieldWrapperClass1`). A [Socket] object for example refers
  ///     internally to objects that have native resources attached and can
  ///     therefore not be sent.
  ///   - [ReceivePort]
  ///   - [DynamicLibrary]
  ///   - [Finalizable]
  ///   - [Finalizer]
  ///   - [NativeFinalizer]
  ///   - [UserTag]
  ///   - `MirrorReference`
  ///
  /// Instances of classes that either themselves are marked with
  /// `@pragma('vm:isolate-non-copyable')`, or are subtypes of such classes
  /// (through `extends`, `with`, `implements` or mixin `on` clauses), cannot
  /// be sent through the ports, unless they are constants (see below).
  /// This includes the following `dart:async` classes and their subtypes:
  ///
  ///   - [Completer]
  ///   - [Future]
  ///   - [Stream]
  ///   - [Timer]
  ///   - [Zone]
  ///
  /// Constant objects can always be sent between isolates that share code,
  /// regardless of their type. Constants are shared rather than copied, so
  /// the restrictions above do not apply to them. This includes constant
  /// instances of classes that are marked as non-copyable, and of their
  /// subtypes. For example, [Zone.root] is a constant and can be sent,
  /// while any other zone, such as one created by [runZoned],
  /// [runZonedGuarded] or [Zone.fork], cannot. As a result, an object that
  /// stores [Zone.current] can be sent if it was created in the root zone,
  /// but not if it was created inside a custom zone (for example, inside a
  /// `package:test` test body).
  ///
  /// Apart from those exceptions any object can be sent. Objects that are
  /// identified as immutable (e.g. strings) will be shared whereas all other
  /// objects will be copied.
  void send(Object? message, {bool share = false});
}
```

`ReceivePort` is isolate bound and its methods will throw if they are called
from an isolate which does not own the underlying port.

> [!NOTE]
>
> As part of this change we should also rename `vm:isolate-unsendable` to
> `vm:isolate-non-copyable` to align it with changes to `SendPort.send`.

A similar update will be done for the `Isolate.spawn` and `Isolate.run` APIs:

```dart
class Isolate {
  /// ...
  /// If `share` is `true` then `entryPoint` and `message` are shared with the
  /// spawned isolate without copying. See [SendPort.send].
  /// ...
  static Future<Isolate> spawn<T>(
    void entryPoint( T message ),
    T message, {
    // ...
    @Since.new("...") bool share = false,
    // ...
  });

  /// ...
  /// If `share` is `true` then `computation` is shared with the spawned
  /// isolate without copying and its result or an exception it throws is
  /// passed back to the current isolate without copying. See [SendPort.send].
  /// ...
  static Future<R> run<R>(
    FutureOr<R> computation(), {
    String? debugName,
    @Since.new("...") bool share = false,
  });
}
```

**TODO**: Figure out what to do with `Isolate.exit`.

### `dart:typed_data`

The API surface is expanded to support atomic operations on elements of typed
data.

```dart
// Added to dart:typed_data or dart:concurrent

extension AtomicElementInt32List on Int32List {
  /// Obtain an atomic view of a specific element in an [Int32List].
  external AtomicInt32 atomicAt(int index);
}

extension AtomicElementUint32List on Uint32List {
  /// Obtain an atomic view of a specific element in a [Uint32List].
  external AtomicUint32 atomicAt(int index);
}

extension AtomicElementInt64List on Int64List {
  /// Obtain an atomic view of a specific element in an [Int64List].
  external AtomicInt64 atomicAt(int index);
}

extension AtomicElementUint64List on Uint64List {
  /// Obtain an atomic view of a specific element in a [Uint64List].
  ///
  /// Note: the value is viewed as a 64-bit signed integer value.
  external AtomicInt64 atomicAt(int index);
}

extension AtomicElementFloat32List on Float32List {
  /// Obtain an atomic view of a specific element in a [Float32List].
  external AtomicFloat32 atomicAt(int index);
}

extension AtomicElementFloat64List on Float64List {
  /// Obtain an atomic view of a specific element in a [Float64List].
  external AtomicFloat64 atomicAt(int index);
}
```

**TODO**: Figure out if `ByteData` needs atomic accessors.

[#4778]: https://github.com/dart-lang/language/issues/4778
