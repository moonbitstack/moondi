# moondi

Type-safe heterogeneous dependency injection container, lifecycle scopes, and compile-time DAG wiring for MoonBit.

## Features

- **Zero-`Any` heterogeneous keys**: `Key[T]`, `Qualifier` (`Default`, `Named`, `Tagged`), `SetKey[T]`, and `MapKey[K, V]` backed by type-safe delivery slots across `wasm`, `wasm-gc`, `js`, and `native`.
- **Lifecycle & scopes**: `Singleton`, `Scoped`, `Transient`, error-aware LIFO teardown (`close(failure?)`), and `on_start` / `on_stop` topological hooks.
- **Async singleflight**: `provide_async` + `scope.get_async(key)` deduplicates concurrent initialization of the same key within a scope.
- **Decorators & overrides**: `Module::decorate` wraps existing bindings cleanly; `Container::with_override` and `Container::with_value` swap implementations in tests without changing callers.
- **Static graph safety & codegen**: `Module::check()` and `cmd/di` (`#di.provide`) reject missing bindings, circular dependencies, and captive dependencies (`Singleton` capturing `Scoped`), and export DOT/JSON graphs (`to_dot`, `to_graph_json`).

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

## Examples

| Example | Topic |
|:--|:--|
| `src/examples/01_basic` | Singleton bindings and `Container::run` |
| `src/examples/02_scopes` | `Scoped` per-request isolation |
| `src/examples/03_overrides` | `Container::with_value` test doubles |
| `src/examples/04_multibindings` | `SetKey`, `MapKey`, and `Module::decorate` |
| `src/examples/05_lifecycle` | `on_start`, `on_stop`, and error-aware LIFO teardown |
| `src/examples/06_async_singleflight` | `provide_async` and concurrent `get_async` singleflight |
| `src/examples/07_codegen_annotated` | `#di.provide` declarative annotations and `Module::check` |

## Conformance

- **Cycle & captive-dependency detection**: `Module::check()` and `cmd/di` reject circular graphs, missing bindings, and `Singleton` providers capturing `Scoped` dependencies.
- **Concurrent & lifecycle invariants**: 100-coroutine async singleflight (`get_async`), LIFO error-aware teardown (`close(failure?)`), and topological `on_start` / `on_stop` hooks pass across `wasm`, `wasm-gc`, `js`, and `native`.
- **Formal verification**: `moon prove src/laws` verifies pure lifetime-ordering laws (`can_depend`, `normalize_rank`) against Z3 in CI.
