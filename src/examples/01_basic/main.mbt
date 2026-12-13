///|
fn main {
  let dsn_key : @moondi.Key[String] = @moondi.key("dsn")
  let port_key : @moondi.Key[Int32] = @moondi.key("port")
  let mod_ = @moondi.di_module()
    .provide(dsn_key, _ => "sqlite://:memory:", lifetime=Singleton)
    .provide(port_key, _ => 8080, lifetime=Singleton)
  let container = @moondi.Container::of([mod_])
  container.run(scope => {
    let dsn = scope[dsn_key]
    let port = scope[port_key]
    println("moondi 01_basic: \{dsn} on port \{port}")
  })
}
