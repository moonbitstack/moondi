///|
async fn main {
  let events : Array[String] = []
  let db_key : @moondi.Key[String] = @moondi.key("db")
  let mod_ = @moondi.di_module()
    .provide(
      db_key,
      _ => {
        events.push("build:db")
        "pg://pool"
      },
      lifetime=Singleton,
      teardown=(_, err) => {
        let tag = match err {
          Some(_) => "err"
          None => "ok"
        }
        events.push("teardown:db(\{tag})")
      },
    )
    .on_start("warm-pool", scope => {
      let dsn = scope[db_key]
      events.push("start:\{dsn}")
    })
    .on_stop("flush-pool", err => {
      let tag = match err {
        Some(_) => "err"
        None => "ok"
      }
      events.push("stop:\{tag}")
    })
  @async.sleep(0)
  let container = @moondi.Container::of([mod_])
  container.start()
  container.run_async(scope => events.push("use:" + scope[db_key]))
  container.stop()
  let summary = events.join(",")
  println("moondi 05_lifecycle: \{summary}")
}
