# moondi

Type-safe heterogeneous dependency injection container, lifecycle scopes, and compile-time DAG wiring for MoonBit.

## Features

- **Zero-`Any` heterogeneous keys**: `Key[T]`, `SetKey[T]`, `MapKey[K, V]` backed by type-safe delivery slots across `wasm`, `wasm-gc`, `js`, and `native`.
- **Lifecycle & scopes**: `Singleton`, `Scoped`, `Transient`, error-aware LIFO teardown (`close(failure?)`), and `on_start` / `on_stop` topological hooks.
- **Static graph safety**: `Module::check()` and `#di.provide` reject missing bindings, circular dependencies, and captive dependencies (`Singleton` capturing `Scoped`).
- **Ergonomic testing**: `Container::with_override` and `Container::with_value` swap implementations without changing callers.

## Quick start

```moonbit
test "moondi quick start" {
  let port_key : @moondi.Key[Int] = @moondi.key("port")
  let mod_ = @moondi.di_module().provide(port_key, _ => 8080, lifetime=Singleton)
  let container = @moondi.Container::of([mod_])
  let port = container.run(scope => scope[port_key])
  assert_eq(port, 8080)
}
```

## Conformance

- **Cycle & captive-dependency detection**: `Module::check()` and `cmd/di` reject circular graphs, missing bindings, and `Singleton` providers capturing `Scoped` dependencies.
- **Concurrent & lifecycle invariants**: 100-coroutine async singleflight (`get_async`), LIFO error-aware teardown (`close(failure?)`), and topological `on_start` / `on_stop` hooks pass across `wasm`, `wasm-gc`, `js`, and `native`.
- **Formal verification**: `moon prove src/laws` verifies pure lifetime-ordering laws (`can_depend`, `normalize_rank`) against Z3 in CI.
