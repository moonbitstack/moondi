---
name: moondi
description: "Build type-safe dependency injection containers, lifecycle scopes, multi-bindings, test overrides, and compile-time DAG wiring in MoonBit with moonbitstack/moondi."
---

# moondi

```bash
moon add moonbitstack/moondi
```

Type-safe heterogeneous DI container with `Singleton` / `Scoped` / `Transient` lifetimes, error-aware LIFO teardown, `on_start` / `on_stop` lifecycle hooks, and `with_override` test doubles.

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

## Overriding dependencies in tests

```moonbit
test "moondi test override" {
  let clock_key : @moondi.Key[Int64] = @moondi.key("clock")
  let prod = @moondi.Container::of([@moondi.di_module().provide(clock_key, _ => 1000L)])
  let fake = prod.with_value(clock_key, 42L)
  assert_eq(fake.run(s => s[clock_key]), 42L)
}
```
