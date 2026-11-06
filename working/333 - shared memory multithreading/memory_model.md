# Memory Model

We want Dart's memory model to be simple to reason about while providing enough flexibility to allow hardware specific optimizations. We define our memory model in terms of what developers can and can't expect and what compilers can and can't do.

## Storage

Following Dart VM's lingo we use _machine word_ or simply _word_ to refer to a pointer sized value.

_Location_ is an specific spot in memory or a CPU register where data is stored.

_Reference location_ is a location representing a Dart variable or an element of a built-in `List` and containing a reference to a Dart object. Normally reference locations are word sized, but on 64-bit platforms reference locations can be _compressed_ in which case they occupy a half-word instead. Whether or not compression is used depends on configuration of the underlying Dart VM runtime: if it is disabled then  _compressed reference size_ is equal to word size, if it is enabled then _compressed reference size_ is half-word.

Reference locations do not _alias_, that is any reference location which is currently in use corresponds to a specific _Dart location_: a variable or an element of a built-in non-growable `List`. Underlying memory locations can be reused - but this is unobservable to the Dart program.

While all Dart variables are supposed to store references not all variables are actually represented using _reference locations_. Implemenations are allowed to select different storage representation  if loss of reference identity is unobservable. This optimization is called _unboxing_, effectively inlining contents of a referenced object into the object which "references" it, instead of placing these contents into the heap and storing a reference pointing to that location. Specifically implementations prefer to unbox `int`, `double` and  SIMD values and can potentially unbox `Record` values. Developer has no visibility into the unboxing decisions beyond inspecting compiler output.

## Alignment

Underlying storage for all heap-allocated variables (i.e. instance, static, top-level and captured local variables) and built-in `List` elements is guaranteed to be aligned by compressed reference size. Note that this implies that certain variables (e.g. variables containing unboxed `double` and SIMD values) can be misaligned with respect their storage size.

## Atomicity

We say that a memory operation is _atomic_ if it executes as a single indivisible step.

Correctly aligned locations which are word sized or smaller are guaranteed to be accessed atomically.

Specifically this means that reference locations are guaranteed to be accessed atomically. A read of a reference location will always produce a valid reference which was previously stored into it by some write into the _same Dart location_. A read of a reference location always produces a value consistent with the static type of the corresponding Dart location.

Unboxed locations do not guarantee atomic access. This means that a read of an unboxed `int`, `double` or `Record` value can produce an _out-of-thin-air_ value combined from multiple different writes. Developers must use appropriate `Atomic` wrappers for variables containing such values which are accessed without explicit synchronization.

## Object Construction

Constructing an object and its fields with initial values produced by initializers is an atomic operation: no isolate can obtain a reference to an object being constructed and no thread can observe an object in a partially initialized state. The same is true for elements of built-in non-growable `List`s.

If one
isolate obtained a reference to an object constructed by another
isolate and is reading a field in that object then it must at minimum observe
the value stored by the field initializer.

Implementation wise this implies a _store-store_ fence between the last initializer and the constructor body, however compiler is free to elide and coalesce these fences as long as it can guarantee the invariant above. Thus constructor invocations do **not** impose any ordering constraints on the surrounding memory operations and developers **must not** assume that every constructor invocation implies such a fence.

## Lazy Initialization

`late` instance variables with initializers provide **weak one-time initialization guarantee**: if isolates **A** and **B** concurrently access a  `late /*final*/ v = expr` variable, then both might end up executing  `expr`, but only one isolate will succeed initializing the `v`. If variable is `final` then isolates which lost the race will throw `LateInitializationError`.

Implementation wise initialization will use an _unordered compare-and-swap_ operation (see [Memory Order](#memory-order) below), if such order supported by the underlying hardware. But developers must not rely on access to `late final` variables to create specific ordering constraints.

Static and top-level `shared` variables provide **strong one-time initialization guarantee** for practical reasons - this makes writing code with global caches significantly simpler: if multiple isolates concurrently access the same uninitialized `shared` variable then only one of them initializes it and the rest wait for initialization to complete.

(Issue [4860](https://github.com/dart-lang/language/issues/4860) is tracking discussion of semantics)

## Memory Order

All _atomic_ memory operations accessing have an associated _order_. Compiler is free to move and coalesce memory operations as long as it respects restrictions imposed by memory order. Compiler must also guarantee that underlying hardware executes operations in a way that is consistent with their memory order.

| order                     | APPLICABLE TO                                | CONSTRAINTS                                                  |
| ------------------------- | -------------------------------------------- | ------------------------------------------------------------ |
| *unordered*               | any operation                                | none                                                         |
| *acquire*                 | _reads_                                      | No other shared memory operation in the isolate can be reordered before such _read_. Imposes cross-isolate ordering constraints if it observes a _release write_. See [Acquire-Release](#acquire-release) below |
| _release_                 | _writes_                                     | No other shared memory operation in the isolate can be reordered after such _write_. Imposes cross-isolate ordering constraints if it is observed by an _acquire read_. See [Acquire-Release](#acquire-release) below. |
| _sequentially consistent_ | Reads, writes,  read-modify-write operations | If operation is a _read_ - it is an _acquire read_. If operation is a _write_ - it is a _release write_. If operation is a read-modify-write then it both _acquire read_ and _release write_. In addition to that all isolate must observe effects of sequentially consistent atomics in the same order. See [Sequential Consistency](#sequential-consistentcy) below |

Reads from and writes to Dart variables are _unordered_. Only operations performed via atomics APIs (`dart:concurrent`) carry specific ordering.

### Acquire-Release

If **acquire read** executed in isolate **A** observes **release write** executed in isolate **B**  then all preceding writes in **B** should also be observable by **A**.

For example,

``` dart
class O {
  final ready = Atomic32(0);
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

`o.value` in **A** is guaranteed to be be _exactly_ the value stored by **B**.

### Sequential Consistency

Isolates must observe effects of all sequentially consistent operations in the same order. Consider the following example:

```dart
class O {
  final aReady = Atomic32(0);
  final bReady = Atomic32(0);
}

final bool seqCst = false;
final MemoryOrder storeOrder =
  seqCst ? .sequentiallyConsistent : .release;
final MemoryOrder loadOrder =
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

With sequential consistency (`seqCst = true`), effects of stores performed by **A** and **B** are ordered: either **A** performs the store before **B** or the other way around. So **C** and **D** can only see consistent outcomes: if one sees **A before B** (or **B before A**) then the other sees the same outcome or **neither** or **both**. It is impossible for one to see **A before B** and the other to see **B before A**.

With release-acquire ordering  (`seqCst = false`), **C** and **D** are allowed to disagree on the order in which writes in **A** and **B** succeed, meaning that one can see **A before B** and while the other one will see **B before A**.

## Core Library Memory Order Effects

Certain core library operations impose ordering constraints similar to store-release-load-acquire pair of sequentially consistent atomics:

* Release of a mutex and subsequent acquisition of the same mutex.
* Sending-and-receiving a message over `SendPort`/`ReceivePort` pair.
* `Isolate.spawn`/`Isolate.run` and the start of the new isolate.

## Legal and Illegal Optimizations

Compiler is not allowed to create data races which were not present in the
original program. This means that compiler can't introduce speculative writes which were not present in the original program.

Compiler is free to reorder, remove and coalesce memory operations as long as it respects [Memory Order](#memory-order) constraints. Specifically this means: compiler can move, remove and coalesce unordered memory operations as long as there is no interfering ordered memory operation and the rest of the Dart semantics is otherwise respected.

Constraints outlined in this document do not apply if compiler can prove that location is only accessible by a single thread. In this case it can perform transformations which are otherwise illegal, e.g. ignore memory ordering constraints, introduce speculative writes, remove writes altogether, etc.

## Other languages

The table below provides an overview of memory models for some widely used
languages.

| Language | Memory Model |
| -------- | ------------ |
| C# | Language specification itself (ECMA-334) does not describe any memory mode. Instead the memory model is given in Common Language Infrastructure (ECMA-335, section _I.12.6 Memory model and optimizations_). ECMA-335 memory model is relatively weak and CLR provides stronger guarantees documented [here](https://github.com/dotnet/runtime/blob/main/docs/design/specs/Memory-model.md). See [dotnet/runtime#63474](https://github.com/dotnet/runtime/issues/63474) and [dotnet/runtime#75790](https://github.com/dotnet/runtime/pull/75790) for some additional context. |
| JavaScript | Memory model is documented in [ECMA-262 section 13.0 _Memory Model_](https://262.ecma-international.org/13.0/#sec-memory-model). This memory model is fairly straightforward: it guarantees sequential consistency for atomic operations, while leaving other operations unordered. |
| Wasm GC | Memory model for shared-everything-threads is proposed in  [A Formal Account of the Wasm 3.0 Concurrency Model)[https://dl.acm.org/doi/10.1145/3839465]. |
| Java | Given in [Java Language Specification (JLS) section 17.4](https://docs.oracle.com/javase/specs/jls/se19/html/jls-17.html#jls-17.4) |
| Kotlin | Not documented. Kotlin/JVM effectively inherits Java's memory model. Kotlin/Native - does not have a specified memory model, but likely follows JVM's one as well. |
| C++ | Given in the section [Multi-threaded executions and data races](https://eel.is/c++draft/intro.multithread) of the standard (since C++11). Notably very fine grained |
| Rust | No official memory model according to [reference](https://doc.rust-lang.org/reference/memory-model.html), however it is documented to "[blatantly inherit C++20 memory model](https://doc.rust-lang.org/nomicon/atomics.html)" |
| Swift | Defined to be consistent with C/C++. See [SE-0282](https://github.com/apple/swift-evolution/blob/main/proposals/0282-atomics.md) |
| Go | Given [here](https://go.dev/ref/mem): race free programs have sequential consistency, programs with races still have some non-deterministic but well-defined behavior. |
|  |  |

