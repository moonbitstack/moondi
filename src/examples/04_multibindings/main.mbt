///|
fn main {
  let plugins_key : @moondi.SetKey[String] = @moondi.set_key("plugins")
  let routes_key : @moondi.MapKey[String, String] = @moondi.map_key("routes")
  let banner_key : @moondi.Key[String] = @moondi.key("banner")
  let mod_ = @moondi.di_module()
    .into_set(plugins_key, _ => "auth")
    .into_set(plugins_key, _ => "rate-limit")
    .into_map(routes_key, "/health", _ => "ok")
    .into_map(routes_key, "/metrics", _ => "prometheus")
    .provide(banner_key, _ => "moondi", lifetime=Singleton)
    .decorate(banner_key, (inner, _scope) => "[decorated] " + inner)
  let container = @moondi.Container::of([mod_])
  container.run(scope => {
    let plugins = scope.get_set(plugins_key)
    let routes = scope.get_map(routes_key)
    let banner = scope[banner_key]
    println(
      "moondi 04_multibindings: plugins=\{plugins.length()} routes=\{routes.length()} banner=\{banner}",
    )
  })
}
