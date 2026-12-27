---
name: moondi
description: "Build type-safe dependency injection containers, nested lifecycle scopes, Lazy/Factory assisted injection, RAII resources, topological startup rollback, Tarjan diagnostics, and compile-time StaticApp DAG wiring in MoonBit with moonbitstack/moondi."
---

# moondi

```bash
moon add moonbitstack/moondi
```

Type-safe heterogeneous DI container with `Singleton` / `Scoped` / `Custom(rank~, name~)` / `Transient` lifetimes, nested `Scope::child()`, `NamedKey` / `Lazy` / `Factory` assisted injection, `SetKey` / `MapKey` multi-bindings with element-level lifetimes & teardown, `decorate` / `decorate_async`, `try_provide` / `get_optional`, `@moonsync.{Closable, AsyncClosable}` RAII, `@moonknob` `ContainerConfig`, `@moonward.ErrorClassified`, topological `Lifecycle` with automatic reverse rollback on start failure/timeout, `ResolveHook` tracing, single-pass Tarjan `check_all` + Mermaid export, `@moondi/codegen` (`#di.{module,provide,inject,decorate}` + `StaticApp`), and Z3 formal laws (`moon prove src/laws`).

## Heterogeneous keys, Lazy, Factory, and nested scopes

```moonbit
test "moondi keys, lazy, factory, and nested scopes" {
  let db_key = @moondi.named_key("db", "primary")
  let heavy_key : @moondi.Key[String] = @moondi.key("heavy")
  let factory_key : @moondi.Key[@moondi.Factory[String, String]] = @moondi.key("job")
  let req_life = @moondi.Lifetime::Custom(rank=2, name="Request")
  let req_key : @moondi.Key[String] = @moondi.key("req")
  let m = @moondi.di_module()
    .provide(db_key.as_key(), _ => "sqlite://:memory:", lifetime=Singleton)
    .provide(heavy_key, _ => "heavy")
    .provide(req_key, _ => "req-42", lifetime=req_life)
    .provide_factory(factory_key, (s, id) => "\{id}@\{s[db_key.as_key()]}", deps=[db_key.id()])
  let c = @moondi.Container::of([m])
  @moonsync.with_resource(c.open_scope(), parent => {
    let lz = parent.lazy_of(heavy_key)
    assert_false(lz.is_resolved())
    assert_eq(parent[factory_key].create("j1"), "j1@sqlite://:memory:")
    @moonsync.with_resource(parent.child(), child => {
      assert_eq(child[req_key], "req-42")
    })
  })
}
```

## Multi-bindings, decorators, try_provide, and get_optional

```moonbit
test "moondi multibindings, try_provide, and decorate" {
  let set_k : @moondi.SetKey[String] = @moondi.set_key("hooks")
  let msg_k : @moondi.Key[String] = @moondi.key("msg")
  let opt_k : @moondi.Key[String] = @moondi.key("optional")
  let defaults = @moondi.di_module().try_provide(msg_k, _ => "default")
  let m = @moondi.di_module()
    .into_set(set_k, _ => "audit", lifetime=Scoped)
    .provide(msg_k, _ => "hello")
    .decorate(msg_k, (v, _) => v + "!")
  let c = @moondi.Container::of([m + defaults])
  c.run(s => {
    assert_eq(s.get_set(set_k), ["audit"])
    assert_eq(s[msg_k], "hello!")
    assert_eq(s.get_optional(opt_k), None)
  })
}
```

## Overrides, ContainerConfig, and Tarjan check_all

```moonbit
test "moondi overrides, config, and check_all" {
  let clock_key : @moondi.Key[Int64] = @moondi.key("clock")
  let m = @moondi.di_module().provide(clock_key, _ => 1000L, lifetime=Singleton)
  assert_true(m.check_all().is_ok())
  assert_true(m.to_mermaid().has_prefix("flowchart TD"))
  let prod = @moondi.Container::of_with([m], max_depth=32)
  let fake = prod.with_value(clock_key, 42L)
  assert_eq(fake.run(s => s[clock_key]), 42L)
}
```

## Compile-time codegen and formal invariants

- `moonbitstack/moondi/codegen` exports `DiGenerator` (`#di.module(static=true)`, `#di.provide`, `#di.inject(optional=true)`, `#di.decorate`), `render_static_app`, and `render_topo_proof`.
- `moonbitstack/moondi/cmd/di` supports `--check`, `--dump-dot`, `--dump-mermaid`, `--dump-json`, `--dump-proof`, `--static`, and `-o <out>`.
- `moonbitstack/moondi/laws` proves lifetime ordering, topological acyclicity, LIFO teardown involution (`n - 1 - i`), and multi-level non-captive rank transitivity via `moon prove src/laws`.
