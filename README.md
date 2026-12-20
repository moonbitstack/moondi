<div align="center">
  <img src="docs/assets/logo.svg" width="88" height="88" alt="moondi logo">
  <h1>moondi</h1>
  <p><strong>Type-safe dependency injection and compile-time DAG wiring for MoonBit.</strong></p>
  <p>
    <a href="https://moonbitstack.github.io/moondi/">Homepage</a> ·
    <a href="https://moonbitstack.github.io/moondi/guide.html">Guide</a> ·
    <a href="https://moonbitstack.github.io/moondi/api.html">API reference</a> ·
    <a href="https://mooncakes.io/docs/moonbitstack/moondi">mooncakes</a> ·
    <a href="https://moonbitstack.github.io/moondi/demo.html">Wiring Bench</a>
  </p>
</div>

---

`moondi` is a small dependency injection container for MoonBit built around three ideas:

- **Typed heterogeneous keys without `Any`** — `Key[T]`, `SetKey[T]` and `MapKey[K, V]` are resolved through typed delivery slots instead of an untyped registry or unsafe casts.
- **Scopes with real teardown semantics** — `Singleton`, `Scoped` and `Transient` lifetimes; scope cleanup runs in LIFO order and receives `Some(error)` on rollback or `None` on commit.
- **Static graph validation** — `Module::check()` and the `cmd/di` generator reject missing bindings, circular dependencies and captive dependencies (`Singleton` capturing `Scoped`) with the source location.

It compiles for `wasm`, `wasm-gc`, `js` and `native`, and the root package depends only on `moonbitlang/core` plus `moonbitlang/async` for async providers.

## Install

```bash
moon add moonbitstack/moondi
```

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

Declare dependencies explicitly so static validation can prove the graph before anything runs:

```moonbit
test "declared dependencies and scopes" {
  let db_key : @moondi.Key[String] = @moondi.key("db")
  let repo_key : @moondi.Key[String] = @moondi.key("repo")
  let mod_ = @moondi.di_module()
    .provide(db_key, _ => "pg://local", lifetime=Singleton)
    .provide(repo_key, scope => "repo(" + scope[db_key] + ")", lifetime=Scoped, deps=[db_key.id()])
  let container = @moondi.Container::of([mod_])
  container.run(scope => {
    assert_eq(scope[repo_key], "repo(pg://local)")
    assert_eq(scope[db_key], "pg://local")
  })
}
```

Async providers coalesce concurrent resolutions of the same scoped key:

```moonbit
async test "singleflight" {
  let client_key : @moondi.Key[String] = @moondi.key("client")
  let builds : Ref[Int] = { val: 0 }
  let mod_ = @moondi.di_module().provide_async(
    client_key,
    _scope => {
      builds.val = builds.val + 1
      @async.sleep(5)
      "client-v1"
    },
    lifetime=Scoped,
  )
  let container = @moondi.Container::of([mod_])
  container.run_async(scope => {
    let values = @async.all([
      () => scope.get_async(client_key),
      () => scope.get_async(client_key),
      () => scope.get_async(client_key),
    ])
    assert_eq(values.length(), 3)
    assert_eq(builds.val, 1)
  })
}
```

## Features

| Area | Surface |
|:--|:--|
| Typed keys | `key`, `Key[T]`, `set_key`, `SetKey[T]`, `map_key`, `MapKey[K, V]`, `Qualifier` (`Default`, `Named`, `Tagged`) |
| Lifetimes | `Lifetime` (`Singleton`, `Scoped`, `Transient`), `lifetime_rank` |
| Modules | `di_module`, `Module::new`, `+` composition, `provide`, `provide_async`, `into_set`, `into_map`, `decorate` |
| Container | `Container::of`, `with_value`, `with_override`, `open_scope`, `run`, `run_async`, `start`, `stop` |
| Scopes | `Scope::get` (`scope[key]`), `try_get`, `get_async`, `get_set`, `get_map`, `close`, `close_async` |
| Lifecycle | `on_start`, `on_stop`, error-aware `close(failure?)`, topological `start`/`stop` |
| Diagnostics | `DiError` (`MissingBinding`, `CircularDependency`, `CaptiveDependency`, `AsyncInSyncResolve`, `HookFailed`), `Module::check`, `to_dot`, `to_graph_json` |
| Codegen | `moonbitstack/moondi/cmd/di` with `#di.provide` |
| Proofs | `moonbitstack/moondi/laws` with `moon prove src/laws` |

## Lifetimes

| Lifetime | Scope of an instance | Teardown |
|:--|:--|:--|
| `Singleton` | One per `Container`, shared across all scopes | `Container::stop` |
| `Scoped` | One per `Scope` (request, task or test case) | `Scope::close` / `Scope::close_async` |
| `Transient` | A fresh value on every resolution | Owning scope's `close` |

A binding may depend on the same lifetime or a shorter-lived one (`Singleton <= Scoped <= Transient`). `Module::check()` rejects a longer-lived binding that captures a shorter-lived dependency.

## Documentation and examples

- [Guide](https://moonbitstack.github.io/moondi/guide.html) — a progressive tour from the first key to static graph checks.
- [API reference](https://moonbitstack.github.io/moondi/api.html) — every public declaration generated from `pkg.generated.mbti` and source docs.
- [Wiring Bench](https://moonbitstack.github.io/moondi/demo.html) — browser demo running the library compiled to JavaScript.
- [Agent skill](docs/skills/moondi/SKILL.md) — concise usage notes for coding agents.

| Example | Topic |
|:--|:--|
| [`src/examples/01_basic`](src/examples/01_basic/main.mbt) | Singleton bindings and `Container::run` |
| [`src/examples/02_scopes`](src/examples/02_scopes/main.mbt) | `Scoped` per-request isolation |
| [`src/examples/03_overrides`](src/examples/03_overrides/main.mbt) | `Container::with_value` test doubles |
| [`src/examples/04_multibindings`](src/examples/04_multibindings/main.mbt) | `SetKey`, `MapKey` and `Module::decorate` |
| [`src/examples/05_lifecycle`](src/examples/05_lifecycle/main.mbt) | `on_start`, `on_stop` and error-aware LIFO teardown |
| [`src/examples/06_async_singleflight`](src/examples/06_async_singleflight/main.mbt) | `provide_async` and concurrent `get_async` |
| [`src/examples/07_codegen_annotated`](src/examples/07_codegen_annotated/main.mbt) | `#di.provide` declarations and `Module::check` |

## Conformance

CI verifies all targets on `ubuntu-26.04`, `macos-26`, and `windows-2025`, and runs a parallel `conformance` job covering four-target `moon test --target all`, `moon prove src/laws` formal invariants.

## License

Apache-2.0. See [LICENSE](LICENSE).
