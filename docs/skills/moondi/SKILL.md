---
name: moondi
description: "Build type-safe dependency injection containers, lifecycle scopes, multi-bindings, async singleflight, test overrides, and compile-time DAG wiring in MoonBit with moonbitstack/moondi."
---

# moondi

```bash
moon add moonbitstack/moondi
```

Type-safe heterogeneous DI container with `Singleton` / `Scoped` / `Transient` lifetimes, `SetKey` / `MapKey` multi-bindings, `decorate`, async singleflight (`provide_async` / `get_async`), error-aware LIFO teardown, `on_start` / `on_stop` lifecycle hooks, `with_value` / `with_override` test doubles, `cmd/di` (`#di.provide`), and formal lifetime laws (`moon prove src/laws`).

## Heterogeneous keys and scopes

```moonbit
test "moondi scope resolution" {
  let db_key : @moondi.Key[String] = @moondi.key("db")
  let m = @moondi.di_module().provide(db_key, _ => "sqlite://:memory:", lifetime=Singleton)
  let c = @moondi.Container::of([m])
  let url = c.run(scope => scope[db_key])
  assert_eq(url, "sqlite://:memory:")
}
```

## Multi-bindings and decorators

```moonbit
test "moondi multibindings and decorate" {
  let set_k : @moondi.SetKey[String] = @moondi.set_key("hooks")
  let msg_k : @moondi.Key[String] = @moondi.key("msg")
  let m = @moondi.di_module()
    .into_set(set_k, _ => "audit")
    .provide(msg_k, _ => "hello")
    .decorate(msg_k, (v, _) => v + "!")
  let c = @moondi.Container::of([m])
  c.run(s => {
    assert_eq(s.get_set(set_k), ["audit"])
    assert_eq(s[msg_k], "hello!")
  })
}
```

## Overriding dependencies in tests

```moonbit
test "moondi test override" {
  let clock_key : @moondi.Key[Int64] = @moondi.key("clock")
  let prod = @moondi.Container::of([@moondi.di_module().provide(clock_key, _ => 1000L)])
  let fake = prod.with_value(clock_key, 42L)
  assert_eq(fake.run(s => s[clock_key]), 42L)
}
```

## Formal lifetime invariants

`moonbitstack/moondi/laws` encodes pure lifetime-ordering invariants verified by `moon prove src/laws`:
- `Singleton` (rank 0) <= `Scoped` (rank 1) <= `Transient` (rank 2)
