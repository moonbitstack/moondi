///|
fn main {
  let clock_key : @moondi.Key[Int64] = @moondi.key("clock")
  let prod = @moondi.Container::of([
    @moondi.di_module().provide(clock_key, _ => 1700000000L),
  ])
  let fake = prod.with_value(clock_key, 42L)
  let now = fake.run(scope => scope[clock_key])
  println("moondi 03_overrides: clock=\{now}")
}
