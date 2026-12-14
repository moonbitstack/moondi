///|
/// Declarative provider functions consumed by `moonbitstack/moondi/cmd/di` (`#di.provide`).
#di.provide(key="config", lifetime="Singleton")
fn provide_config() -> String {
  "prod-config"
}

///|
#di.provide(key="service", lifetime="Scoped")
fn provide_service(config : String) -> String {
  "service(" + config + ")"
}

///|
fn main {
  let cfg_key : @moondi.Key[String] = @moondi.key("config")
  let svc_key : @moondi.Key[String] = @moondi.key("service")
  let mod_ = @moondi.di_module()
    .provide(cfg_key, _ => provide_config(), lifetime=Singleton)
    .provide(
      svc_key,
      scope => provide_service(scope[cfg_key]),
      lifetime=Scoped,
      deps=[cfg_key.id()],
    )
  mod_.check()
  let out = @moondi.Container::of([mod_]).run(scope => scope[svc_key])
  println("moondi 07_codegen_annotated: \{out}")
}
