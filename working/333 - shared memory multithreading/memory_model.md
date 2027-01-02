# Memory Model

We want Dart's memory model to be simple to reason about while providing enough
flexibility to allow hardware-specific optimizations. We define our memory model
in terms of what developers can and can't expect and what compilers can and
can't do.

> [!NOTE]
>
> We avoid giving a formalized definition of the memory model in terms of the
> _happens-before_ relation. This can be done when this proposal is fully ready.

## Storage

Following the Dart VM's lingo we use _machine word_ or simply _word_ to refer to a
pointer-sized value.

_Location_ is a specific spot in memory where data is stored.

_Reference location_ is a location representing a Dart variable or an element of
a built-in non-growable `List` and containing a reference to a Dart object.
Normally reference locations are word sized, but on 64-bit platforms reference
locations can be _compressed_, in which case they occupy a half-word instead.
Whether or not compression is used depends on the configuration of the
underlying Dart VM runtime: if it is disabled then the _compressed reference
size_ is equal to the word size, if it is enabled then the _compressed reference
size_ is a half-word.

Reference locations do not _alias_, that is, any reference location which is
currently in use corresponds to a specific _Dart location_: a variable or an
element of a built-in non-growable `List`. Underlying memory locations can be
reused - but this is unobservable to the Dart program.

> [!NOTE]
>
> We ignore built-in growable `List` objects in this specification because they
> can be implemented in pure Dart:
>
> ```dart
> final class _GrowableList<T> implements List<T> {
>   int _length;
>   List<T?> _storage;
> }
> ```

While all Dart variables are supposed to store references, not all variables are
actually represented using _reference locations_. Implementations are allowed to
select a different storage representation if the loss of reference identity is
unobservable. This optimization is called _unboxing_: effectively inlining the
contents of a referenced object into the object which "references" it, instead
of placing these contents into the heap and storing a reference pointing to that
location. Specifically, implementations prefer to unbox `int`, `double` and SIMD
values and can potentially unbox `Record` values. Developers have no visibility
into the unboxing decisions beyond inspecting compiler output.

## Alignment

The underlying storage for all heap-allocated variables (i.e. instance, static,
top-level and captured local variables) and elements of built-in non-growable
`List`s is guaranteed to be aligned to the compressed reference size. Note that
this implies that certain variables (e.g. variables containing unboxed `double`
and SIMD values) can be misaligned with respect to their storage size.

## Atomicity

We say that a memory operation is _atomic_ if it executes as a single
indivisible step. If a location is only accessed atomically then every atomic
load will observe the full value stored by some atomic store.

Correctly aligned locations which are word sized or smaller are guaranteed to be
accessed atomically.

Specifically this means that reference locations are guaranteed to be accessed
atomically. A load of a reference location will always produce a valid reference
which was previously stored into it by some store into the _same Dart location_.
A load of a reference location always produces a value consistent with the
static type of the corresponding Dart location.

Unboxed locations do not guarantee atomic access. This means that a load of an
unboxed `int`, `double`, SIMD or `Record` value can produce a _torn_ value
combined from multiple different stores. Developers must use the appropriate
`Atomic` wrappers for variables which contain such values and are accessed
without explicit synchronization. For SIMD and `Record` values developers would
need to wrap these into user-defined classes and use `AtomicRef` or locking as
appropriate to guarantee atomicity.

## Object Construction

An isolate which obtains a reference to an object always observes correctly
initialized fields and elements. This guarantee applies to instances of
regular Dart classes, elements of built-in non-growable `List`s,
zero-initialized `TypedData` objects, `Record`s, closure contexts,
and `Atomic*` instances.

Implementation-wise this implies a _store-store_ fence between the last
initializer and the constructor body. However, the compiler is free to elide and
coalesce these fences as long as it can guarantee the invariant above. Thus
constructor invocations do **not** impose any ordering constraints on the
surrounding memory operations and developers **must not** assume that every
constructor invocation implies such a fence.

## Lazy & Late initialization

`late final` variables provide a **weak one-time initialization guarantee**: if
multiple isolates attempt to initialize the same `late final` variable, then
only a single isolate will succeed and all isolates which lost the race will
throw `LateInitializationError`. This behavior applies to instance and
local variables as well as `shared` top-level and static variables without
initializers.

> [!IMPORTANT]
>
> This means that a racy load of a `late final x = e` variable can cause
> `LateInitializationError`.

Implementation-wise initialization will use an atomic _compare-and-swap_
operation. Developers must not rely on access to `late final` instance
variables to create specific ordering constraints.

Static and top-level `shared` variables with initializers provide a **strong
one-time initialization guarantee** for practical reasons - this makes writing
code with global caches significantly simpler: if multiple isolates concurrently
access the same uninitialized `shared` variable then only one of them
initializes it and the rest wait for initialization to complete.

> [!NOTE]
>
> A weak guarantee for static and top-level `shared` variables would invalidate
> certain otherwise entirely valid patterns and make programming harder than it
> should be. Consider:
>
> ```dart
> // top-level
> shared final _lock = Lock();
> shared final _cache = ...;
>
> void useCache() {
>   _lock.withLock(() {  // This can throw LateInitializationError.
>     _cache.use();
>   });
> }
> ```
>
> The semantics is also similar across languages: Java gives a strong guarantee,
> C++ gives a strong guarantee for function-level statics.

No special guarantees are provided for non-`final` `late` variables.

(Issue [4860](https://github.com/dart-lang/language/issues/4860) is tracking
the discussion of semantics.)

## Memory Order

All memory operations have an associated _order_. The compiler is free to move
and coalesce memory operations as long as it respects restrictions imposed by
memory order. The compiler must also guarantee that the underlying hardware
executes operations in a way that is consistent with their memory order.

| order                     | APPLICABLE TO                               | CONSTRAINTS                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| ------------------------- | ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| _unordered_               | any operation                               | none, but atomic operations are still coherent. See [Coherence and Progress](#coherence-and-progress) below.                                                                                                                                                                                                                                                                                                                                                                       |
| _acquire_                 | _loads_                                     | No subsequent memory operation on shared memory in the isolate can be reordered before such _load_. Imposes cross-isolate ordering constraints if it observes a _release store_. See [Acquire-Release](#acquire-release) below                                                                                                                                                                                                                                                               |
| _release_                 | _stores_                                    | No preceding memory operation on shared memory in the isolate can be reordered after such _store_. Imposes cross-isolate ordering constraints if it is observed by an _acquire load_. See [Acquire-Release](#acquire-release) below.                                                                                                                                                                                                                                                         |
| _sequentially consistent_ | Loads, stores, load-modify-store operations | If operation is a _load_ - it is an _acquire load_. If operation is a _store_ - it is a _release store_. If operation is a load-modify-store then it is both an _acquire load_ and a _release store_. Failed _sequentially consistent_ compare-and-swap (CAS) operations guarantee _acquire memory_ order. In addition to that all isolates must observe effects of sequentially consistent atomics in the same order. See [Sequential Consistency](#sequential-consistency) below |

Loads from and stores to Dart variables are _unordered_. Operations performed
via atomic APIs (`dart:concurrent`) can carry more specific ordering.

> [!NOTE]
>
> `AtomicX.load(order: .unordered)` / `AtomicX.store(value, order: .unordered)`
> guarantee _atomicity_ and _coherence_ of the operation, but do not guarantee
> any ordering with respect to operations on other locations.

> [!NOTE]
>
> To keep things simpler in the initial release we exclude acquire-release order
> for RMW operations and do not allow specifying different _success_ and
> _failure_ memory orders for CAS.

### Coherence and Progress

All atomic operations on the same location, regardless of their memory order,
are _coherent_: there is a single total order of all stores to that location
(its _modification order_) and all isolates observe these stores consistently
with it. In other words, once an isolate has observed (or performed) a store to
an atomic location, its subsequent atomic loads of the same location can't
observe a store which precedes it in the modification order.

For example,

```dart
void isolateA(AtomicInt32 x) {
  x.store(1, order: .unordered);
  x.store(2, order: .unordered);
}

void isolateB(AtomicInt32 x) {
  final r1 = x.load(order: .unordered);
  final r2 = x.load(order: .unordered);
  print('$r1 $r2');
}
```

Assuming `x` is initially `0`, **B** can print `0 0`, `0 1`, `0 2`, `1 1`,
`1 2` or `2 2`, but never `2 1`, `2 0` or `1 0`.

Loads from and stores to Dart variables are not required to be coherent.

An atomic store must become visible to atomic loads of the same location
performed by other isolates within a finite amount of time. In particular, the
compiler must not hoist an atomic load out of a loop or coalesce an unbounded
number of atomic loads into one.

> [!NOTE]
>
> Coherence comes for free on all hardware Dart targets: x86, ARM and RISC-V
> all keep accesses to the same address coherent. It only restricts the
> compiler: it can't reorder two atomic operations on the same location or
> reuse a stale value after a newer one was observed. Coalescing adjacent
> atomic loads of the same location is still allowed.

### Acquire-Release

If an **acquire load** executed in isolate **A** observes a **release store**
executed in isolate **B**, then all preceding stores observable in **B** should
also be observable by **A**. In other words, loads in **A** after the **acquire
load** must see the effects of all stores which occurred in **B** or are
observable in **B** before the **release store** (assuming no interfering stores
from other isolates).

For example,

```dart
class O {
  final ready = AtomicInt32(0);
  int value = 0;
}

void isolateB(O o, int value) {
  o.value = value;
  o.ready.store(1, order: .release);
}

void isolateA(O o) {
  while (o.ready.load(order: .acquire) != 1);
  print(o.value);
}
```

`o.value` in **A** is guaranteed to be _exactly_ the value stored by **B**.

### Sequential Consistency

Isolates must observe effects of all sequentially consistent operations in the
same order. Consider the following example:

```dart
class O {
  final a = AtomicInt32(0);
  final b = AtomicInt32(0);
}

final bool seqCst = false;
final StoreMemoryOrder storeOrder =
  seqCst ? .sequentiallyConsistent : .release;
final LoadMemoryOrder loadOrder =
  seqCst ? .sequentiallyConsistent : .acquire;


void isolateA(O o) {
  o.a.store(1, order: storeOrder);
}

void isolateB(O o) {
  o.b.store(1, order: storeOrder);
}

void isolateC(O o) {
  // Load a, then b
  final a = o.a.load(order: loadOrder);
  final b = o.b.load(order: loadOrder);
  print(outcome(a, b));
}

void isolateD(O o) {
  // Load b, then a
  final b = o.b.load(order: loadOrder);
  final a = o.a.load(order: loadOrder);
  print(outcome(a, b));
}

String outcome(int a, int b) {
  return switch ((a, b)) {
    (0, 0) => 'neither',
    (1, 0) => 'A before B',
    (0, 1) => 'B before A',
    (1, 1) => 'both',
  };
}
```

With sequential consistency (`seqCst = true`), effects of stores performed by
**A** and **B** are ordered: either **A** performs the store before **B** or the
other way around. So **C** and **D** can only see consistent outcomes: if one
sees **A before B** (or **B before A**) then the other sees the same outcome or
**neither** or **both**. It is impossible for one to see **A before B** and the
other to see **B before A**.

With release-acquire ordering (`seqCst = false`), **C** and **D** are allowed to
disagree on the order in which stores in **A** and **B** succeed, meaning that
one can see **A before B** while the other one will see **B before A**.

### `dart:ffi`

Atomic operations performed through a `Pointer` have effects equivalent to the
corresponding C11 `<atomic>` functions with matching memory order:

* `store` is equivalent to `atomic_store_explicit`;
* `load` is equivalent to `atomic_load_explicit`;
* `compareAndSwap` is equivalent to `atomic_compare_exchange_weak` and so on.

`unordered`, `acquire`, `release`, `sequentiallyConsistent` memory orders
correspond to `memory_order_relaxed`, `memory_order_acquire`,
`memory_order_release` and `memory_order_seq_cst` respectively.

## Core Library Memory Order Effects

Certain core library operations impose ordering constraints similar to
pairs of sequentially consistent atomic loads and stores:

- Release of a lock and subsequent acquisition of the same lock. This includes
  acquisition via `Lock.tryAcquire` or implicit release and re-acquisition
  inside `Condition.wait`.
- Sending and receiving a message over a `SendPort`/`ReceivePort` pair.
- `Isolate.spawn`/`Isolate.run` and the start of the new isolate.
- Completing a `Future` and invoking its listeners.
- Adding events to or closing a `StreamController` and invoking `Stream`
  callbacks.
- `shared` variable initialization and subsequent loads.

## Legal and Illegal Optimizations

The compiler is not allowed to introduce speculative stores which were not
present in the original program and can be observed by concurrently executing
isolates.

The compiler is free to reorder, remove and coalesce memory operations as long
as it respects [Memory Order](#memory-order) constraints. Specifically this
means that the compiler can move, remove and coalesce unordered memory
operations as long as there is no interfering ordered memory operation, atomic
operations remain [coherent](#coherence-and-progress) and the rest of the Dart
semantics is otherwise respected.

Constraints outlined in this document do not apply if the compiler can prove
that a location is only accessible by a single isolate. In this case it can perform
transformations which are otherwise illegal, e.g. ignore memory ordering
constraints, introduce speculative stores, remove stores altogether, etc.

## Other languages

The table below provides an overview of memory models for some widely used
languages.

| Language   | Memory Model                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| C#         | Language specification itself (ECMA-334) does not describe any memory model. Instead the memory model is given in Common Language Infrastructure (ECMA-335, section _I.12.6 Memory model and optimizations_). ECMA-335 memory model is relatively weak and CLR provides stronger guarantees documented [here](https://github.com/dotnet/runtime/blob/main/docs/design/specs/Memory-model.md). See [dotnet/runtime#63474](https://github.com/dotnet/runtime/issues/63474) and [dotnet/runtime#75790](https://github.com/dotnet/runtime/pull/75790) for some additional context. |
| JavaScript | Memory model is documented in [ECMA-262 section 13.0 _Memory Model_](https://262.ecma-international.org/13.0/#sec-memory-model). This memory model is fairly straightforward: it guarantees sequential consistency for atomic operations, while leaving other operations unordered.                                                                                                                                                                                                                                                                                            |
| Wasm GC    | Memory model for shared-everything-threads is proposed in [A Formal Account of the Wasm 3.0 Concurrency](https://dl.acm.org/doi/10.1145/3839465).                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Java       | Given in [Java Language Specification (JLS) section 17.4](https://docs.oracle.com/javase/specs/jls/se19/html/jls-17.html#jls-17.4)                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Kotlin     | Not documented. Kotlin/JVM effectively inherits Java's memory model. Kotlin/Native - does not have a specified memory model, but likely follows JVM's one as well.                                                                                                                                                                                                                                                                                                                                                                                                             |
| C++        | Given in the section [Multi-threaded executions and data races](https://eel.is/c++draft/intro.multithread) of the standard (since C++11). Notably very fine grained                                                                                                                                                                                                                                                                                                                                                                                                            |
| Rust       | No official memory model according to [reference](https://doc.rust-lang.org/reference/memory-model.html), however it is documented to "[blatantly inherit C++20 memory model](https://doc.rust-lang.org/nomicon/atomics.html)"                                                                                                                                                                                                                                                                                                                                                 |
| Swift      | Defined to be consistent with C/C++. See [SE-0282](https://github.com/apple/swift-evolution/blob/main/proposals/0282-atomics.md)                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| Go         | Given [here](https://go.dev/ref/mem): race free programs have sequential consistency, programs with races still have some non-deterministic but well-defined behavior.                                                                                                                                                                                                                                                                                                                                                                                                         |
