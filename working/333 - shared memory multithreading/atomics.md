# Designing Atomics API

Consider a situation where we want two isolates to concurrently increment some sort of shared counter:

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

This implementation is correct - but requires acquiring and releasing a lock around a trivial increment. Modern CPUs provide ways to implement the same operation using a small number of CPU instructions (e.g. it's just a single `lock inc [addr]` on X86 and 4 instructions `L0: ldarx r1, [addr]; add r1, r1, 1; stlxr r2, r1, [addr]; cbnz r2, L0` on ARMv8). **The goal of Atomics API is to expose underlying CPU capabilities to the programmer, enabling them to write more efficient (lock-free) concurrent code**. Atomic operations are important building block for creating efficient concurrent data-structures. 

Designing a Dart API which would be both natural and performant out of the box is challenging, because Dart lacks either references or mutable value types. Consider for example C11:

Which allows you to write the following:

```c
// in <stdatomic.h>

// Atomically replaces the value pointed by |obj| with the result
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

We can't translate these directly using **existing** Dart features - so we are forced to follow the same path as Java did and provide OO wrappers instead:

``` java
// In java.util.concurrent.atomic

public class AtomicInteger {
  int addAndGet(int delta);
}

// ...

public class SharedState {
  private final AtomicInteger counter = new AtomicInteger();
  
  public void increment(int by) {
    counter.getAndAdd(by);
  }
}
```

We adopt the same API design in the proposal (see [`dart:concurrent`](./proposal.md#dartconcurrent)). This design however comes with high overhead if each atomic value - which is typically a word (or possibly half-word) in size - is represented as full blown object which requires at least two words of heap space plus the reference to it in the object. Java developers faced the same challenge and eventually introduced a _variable handles_ ([JEP 193](https://openjdk.org/jeps/193)): 

```java
public class SharedState {
    private volatile int counter = 0;

    // VarHandle definition for the field 'v'
    private static final VarHandle V_HANDLE;

    static {
        V_HANDLE = MethodHandles.lookup()
            .findVarHandle(AtomicCounter.class, "v", int.class);
    }

    public void increment(int by) {
        // atomic this.v += by
        V_HANDLE.getAndAdd(this, by);
    }
}

```

We could contemplate translating the same design into Dart, but its reflective nature feels against our plans to remove `dart:mirrors`:

```dart
// Dart version
class SharedState {
  int _counter = 0;
  
  void increment(int by) {
    // I intentionally call this a Mirror because that's what it is :)
    const FieldMirror<SharedState>(#_counter).addAndAdd(this, by);
    
    // Or maybe it could just be. CFE transform can report and error
    // if this code is not valid.
    atomics.fieldGetAndAdd(this, #_counter, by);
  }
}
```

Unfortunately we could not find anything in the language that would allow us to express this API naturally and without performance overhead. Thus a more realistic short term solution would be to advise developers to structure their code in a certain way to make it amendable to optimizations which unbox `AtomicX` wrappers, e.g.

* **[syntactic variant]** If `AtomicX` instance variable is private and final and initialized with a fresh object `final _x = AtomicX()` , corresponding accessors are not overridden, the library does not contain dynamic calls equivalent to  `get _x` and all interface calls reaching `_x`  are immediately followed by an invocation of `AtomicX` method (e.g. they have shape `o._x.m()`) - then field `_x` can be unboxed inline.
* **[synthetic wrapper transform]** Alternatively we could desugar all `final _x = AtomicX()` fields into:
  ```dart
  class C {
    X x$storage;
  
    late final AtomicX x = AtomicXImpl(this, offsetOf(#x$storage));
  }
  ```
  And let compiler short-circuit code like `this.x.method()` into operations on `x$storage` without allocating `AtomicXImpl`. If all accesses are optimized in this way - then the field `x` can just be tree-shaken. This approach however has various problems, e.g. access to `o.x` can actually race if invoked in two different threads.
  

## Alternative Syntaxes Considered

```dart
// Like C# - special form for core library only, pretend that we have a reference and reject
// code where the first argument is not a field get. 
//
// The problem is that in Dart field can also be a overriden, but calling virtual getters
// in atomic access does not make sense. This means `this.counter` must be interpreted 
// as non-virtual access to the underlying field, which is very counterintuitive
Atomics.add(this.counter, by);
```

