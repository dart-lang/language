# Designing Atomics API

Consider a situation where we want two isolates to concurrently increment some
sort of shared counter:

```dart
class SharedState {
  final _lock = Lock();
  int _cnt = 0;

  void increment(int by) {
    _lock.acquire();
    _cnt += by;
    _lock.release();
  }
}
```

This implementation is correct - but requires acquiring and releasing a lock
around a trivial increment. Modern CPUs provide ways to implement the same
operation using a small number of CPU instructions (e.g. it's just a single
`lock add [addr], r1` on X86 and 4 instructions
`L0: ldaxr r1, [addr]; add r1, r1, r2; stlxr r3, r1, [addr]; cbnz r3, L0` on
ARMv8). **The goal of the Atomics API is to expose underlying CPU capabilities to
the programmer, enabling them to write more efficient (lock-free) concurrent
code**. Atomic operations are an important building block for creating efficient
concurrent data structures.

Designing a Dart API which would be both natural and performant out of the box
is challenging, because Dart lacks both references and mutable value types.
Consider, for example, C11, which allows you to write the following:

```c
// in <stdatomic.h>

// Atomically replaces the value pointed to by |obj| with the result
// of addition of |arg| to the old value of |obj|, and returns the
// value |obj| held previously.
C atomic_fetch_add( volatile A* obj, M arg );

// ...

struct shared_state {
  _Atomic int cnt;
};

void increment(struct shared_state* state, int by) {
  atomic_fetch_add(&state->cnt, by);
}
```

Similarly consider C#:

```csharp
// In System.Threading

public static class Interlocked {
  public static int Add(ref int location1, int value);
}

// ...

class SharedState {
  private int _counter;

  public void Increment(int by) {
    Interlocked.Add(ref _counter, by);
  }
}
```

We can't translate these directly using **existing** Dart features - so we are
forced to follow the same path as Java did and provide OO wrappers instead:

```java
// In java.util.concurrent.atomic

public class AtomicInteger {
  int addAndGet(int delta);
}

// ...

public class SharedState {
  private final AtomicInteger counter = new AtomicInteger();

  public void increment(int by) {
    counter.addAndGet(by);
  }
}
```

We adopt the same API design in the proposal (see
[`dart:concurrent`](./proposal.md#dartconcurrent)). This design however comes
with high overhead if each atomic value - which is typically a word (or possibly
a half-word) in size - is represented as a full-blown object which requires at
least two words of heap space plus the reference to it in the object. Java
developers faced the same challenge and eventually introduced _variable handles_
([JEP 193](https://openjdk.org/jeps/193)):

```java
public class SharedState {
    private volatile int counter = 0;

    // VarHandle definition for the field 'counter'
    private static final VarHandle V_HANDLE;

    static {
        V_HANDLE = MethodHandles.lookup()
            .findVarHandle(SharedState.class, "counter", int.class);
    }

    public void increment(int by) {
        // atomic this.counter += by
        V_HANDLE.getAndAdd(this, by);
    }
}

```

We could contemplate translating the same design into Dart:

```dart
// Dart version
class SharedState {
  int _counter = 0;

  void increment(int by) {
    // I intentionally call this a Mirror because that's what it is :)
    const FieldMirror<SharedState>(#_counter).getAndAdd(this, by);

    // Or maybe we could just pass the field name down as a symbol.
    // CFE will report an error if this is invalid (e.g. an argument
    // is not a constant symbol).
    atomics.fieldGetAndAdd(this, #_counter, by);
  }
}
```

Unfortunately we could not find anything in the language that would allow us to
express this API naturally and without performance overhead. Thus a more
realistic short-term solution would be to advise developers to structure their
code in a certain way to make it amenable to optimizations which unbox `AtomicX`
wrappers.

For example, if an `AtomicX` instance variable is private and final and initialized
with a fresh object `final _x = AtomicX()`, corresponding accessors are not
overridden, the library does not contain dynamic calls equivalent to `get _x`
and all interface calls reaching `_x` are immediately followed by an invocation
of an `AtomicX` instance method (i.e. they have the shape `o._x.m()`) - then the
field `_x` can be unboxed inline and all `o._x.m()` sites transformed to address
inline storage instead. This requires a bit of extra care when the surrounding
class can be implemented in another library, which means that `o._x` can hit a
`noSuchMethod()`. This situation can be handled by transforming `o._x.m()` into
invocations of artificial methods `o._x$m()` and handling `noSuchMethod`
specially in those methods.

## Alternative Syntaxes Considered

### Special form to reference the field

```dart
// Like C# - special form for core library only, pretend that we have a
// reference and reject code where the first argument is not a field get.
//
// The problem is that in Dart a field can also be overridden, but calling
// virtual getters in atomic access does not make sense. This means
// `this.counter` must be interpreted as non-virtual access to the underlying
// field, which is very counterintuitive.
Atomics.add(this.counter, by);
```

A more abstract alternative, which hits all the same problems:

```dart
/// Reference to a field of type [T] in an object of type [C]
class FieldRef<C, T> {
  /// ...
}

/// Reference to a field of type [T] in an object of type [C]
///
/// Must be written as `ref(expr.field)`.
FieldRef<C, T> ref<C, T>(T value);

Atomics.add(ref(this.counter), by);
```
