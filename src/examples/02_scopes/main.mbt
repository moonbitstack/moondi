///|
fn main {
  let req_id_key : @moondi.Key[String] = @moondi.key("req_id")
  let mod_ = @moondi.di_module().provide(
    req_id_key,
    _ => "req-42",
    lifetime=Scoped,
  )
  let container = @moondi.Container::of([mod_])
  let id1 = container.run(scope => scope[req_id_key])
  let id2 = container.run(scope => scope[req_id_key])
  println("moondi 02_scopes: \{id1} / \{id2}")
}
