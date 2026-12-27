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

`moondi` is a type-safe dependency injection container, lifecycle scope manager, and compile-time DAG wiring toolkit for MoonBit built around three ideas:

- **Typed heterogeneous keys without `Any`** — `Key[T]`, `NamedKey[T]`, `SetKey[T]`, `MapKey[K, V]`, `Lazy[T]`, and assisted `Factory[A, T]` resolve through typed delivery slots instead of an untyped registry or unsafe casts.
- **Multi-level scopes with RAII and transactional lifecycle** — `Singleton`, `Scoped`, `Transient`, and `Custom(rank~, name~)` nested scopes via `Scope::child()`, `@moonsync.{Closable, AsyncClosable}` integration (`with_resource` / `with_resource_async`), LIFO error-aware teardown, and topological `Lifecycle` startup with automatic reverse rollback on partial failure.
- **Single-pass Tarjan graph checks and zero-hash static AOT wiring** — `Module::check_all()` reports every cycle, captive dependency, dangling edge, and dead binding in one pass; `moonbitstack/moondi/codegen` and `cmd/di` validate `#di.{module,provide,inject,decorate}` at compile time and emit zero-hash-lookup `StaticApp` structs plus `.mbtp` topology rank proofs.

It compiles for `wasm`, `wasm-gc`, `js`, and `native`. All runtime DI stays cohesive in the root package `moonbitstack/moondi`, while compile-time AST parsing (`moonast`) and CLI parsing (`mooncli`) stay strictly isolated in `codegen` and `cmd/di`.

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

Use `NamedKey[T]`, `Lazy[T]`, `Factory[A, T]`, `try_provide`, nested `Scope::child()`, and `@moonsync.with_resource`:

```moonbit
test "lazy, factory, try_provide, and nested scopes" {
  let db_key = @moondi.named_key("db", "primary")
  let heavy_key : @moondi.Key[String] = @moondi.key("heavy")
  let job_factory_key : @moondi.Key[@moondi.Factory[String, String]] = @moondi.key("job")
  let req_life = @moondi.Lifetime::Custom(rank=2, name="Request")
  let req_key : @moondi.Key[String] = @moondi.key("req_id")
  let defaults = @moondi.di_module().try_provide(db_key.as_key(), _ => "sqlite://default", lifetime=Singleton)
  let app = @moondi.di_module()
    .provide(db_key.as_key(), _ => "pg://main", lifetime=Singleton)
    .provide(heavy_key, _ => "expensive")
    .provide(req_key, _ => "req-1", lifetime=req_life)
    .provide_factory(job_factory_key, (scope, id) => "\{id}@\{scope[db_key.as_key()]}", deps=[db_key.id()])
  let container = @moondi.Container::of([app + defaults])
  @moonsync.with_resource(container.open_scope(), parent => {
    let lz = parent.lazy_of(heavy_key)
    assert_false(lz.is_resolved())
    assert_eq(parent[job_factory_key].create("j1"), "j1@pg://main")
    @moonsync.with_resource(parent.child(), child => {
      assert_eq(child[req_key], "req-1")
    })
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
| Typed keys | `key`, `Key[T]`, `named_key`, `NamedKey[T]`, `set_key`, `SetKey[T]`, `map_key`, `MapKey[K, V]`, `Qualifier` (`Default`, `Named`, `Tagged`) |
| Deferred & assisted | `Lazy[T]` (`lazy_of`, `provide_lazy`, `get`, `get_async`), `Factory[A, T]` (`factory`, `provide_factory`, `create`) |
| Lifetimes | `Lifetime` (`Singleton`, `Scoped`, `Transient`, `Custom(rank~, name~)`), `lifetime_rank`, `is_captive` |
| Modules | `di_module`, `Module::new`, `+` composition, `provide`, `try_provide`, `provide_async`, `try_provide_async`, `into_set`, `into_map`, `decorate`, `decorate_async`, `provide_closable`, `provide_config`, `provide_lifecycle` |
| Container & config | `Container::of`, `of_with`, `ContainerConfig` (`@moonknob.Merge`), `with_value`, `with_override`, `try_with_override`, `OverridePolicy`, `with_hook`, `with_clock`, `open_scope`, `run`, `run_async`, `start`, `stop` |
| Scopes & RAII | `Scope::get` (`scope[key]`), `try_get`, `get_optional`, `get_async`, `get_optional_async`, `get_set`, `get_map`, `child`, `close`, `close_async`, `@moonsync.{Closable, AsyncClosable}` |
| Lifecycle & tracing | `pub(open) trait Lifecycle` (topological start + automatic reverse rollback on failure/timeout), `pub(open) trait ResolveHook`, `on_start`, `on_stop` |
| Diagnostics | `DiError` (`@moonward.ErrorClassified`), `Module::check`, `Module::check_all` (single-pass Tarjan SCC `GraphReport`), `to_dot`, `to_mermaid`, `to_graph_json` |
| Codegen & CLI | `moonbitstack/moondi/codegen` (`DiGenerator`, `render_static_app`, `render_topo_proof`), `moonbitstack/moondi/cmd/di` (`#di.{module,provide,inject,decorate}`, `--dump-dot`, `--dump-mermaid`, `--dump-json`, `--check`, `--static`) |
| Proofs | `moonbitstack/moondi/laws` with `moon prove src/laws` (Z3 acyclicity, LIFO involution, and multi-level non-captive rank proofs) |

## Lifetimes

| Lifetime | Scope of an instance | Teardown |
|:--|:--|:--|
| `Singleton` | One per `Container`, shared across all scopes | `Container::stop` / `Closable::close_sync` |
| `Scoped` | One per rank-1 `Scope` (reused by child scopes) | `Scope::close` / `Scope::close_async` |
| `Custom(rank~, name~)` | One per matching nested `Scope::child(rank~)` | Owning nested scope's `close` |
| `Transient` | A fresh value on every resolution | Active scope's `close` |

A cached binding may only depend on an equal or lower rank (`Singleton(0) <= Tenant(1) <= Request(2) <= Step(3) < Transient`). Both `Module::check()` and runtime resolution reject captive dependencies.

## Documentation and examples

- [Guide](https://moonbitstack.github.io/moondi/guide.html) — a progressive tour from the first key to static graph checks and AOT codegen.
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

CI verifies all targets on `ubuntu-26.04`, `macos-26`, and `windows-2025`, and runs a parallel `conformance` job covering four-target `moon test --target all`, native CLI and examples, browser JS smoke tests, and `moon prove src/laws` formal invariants.

## License

Apache-2.0. See [LICENSE](LICENSE).
