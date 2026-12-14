///|
async test "async provider and topological OnStart/OnStop lifecycle hooks" {
  let events : Array[String] = []
  let cfg : @moondi.Key[String] = @moondi.key("cfg")
  let m = @moondi.di_module()
    .provide_async(
      cfg,
      _s => {
        events.push("build_cfg")
        "prod"
      },
      lifetime=Singleton,
      teardown=(_v, _e) => events.push("td_cfg"),
    )
    .on_start("init", s => {
      let c = s.get_async(cfg)
      events.push("start:\{c}")
    })
    .on_stop("shutdown", _err => events.push("stop"))
  let c = @moondi.Container::of([m])
  c.start()
  c.stop()
  assert_eq(events, ["build_cfg", "start:prod", "stop", "td_cfg"])
}

///|
async test "100-coroutine async singleflight" {
  let builds : Ref[Int32] = { val: 0, }
  let key : @moondi.Key[String] = @moondi.key("sf_client")
  let m = @moondi.di_module().provide_async(
    key,
    _ => {
      builds.val = builds.val + 1
      @async.sleep(5)
      "ok"
    },
    lifetime=Scoped,
  )
  let c = @moondi.Container::of([m])
  c.run_async(scope => {
    let tasks : Array[async () -> String] = []
    for _ in 0..<100 {
      tasks.push(() => scope.get_async(key))
    }
    let res = @async.all(tasks)
    assert_eq(res.length(), 100)
    assert_eq(builds.val, 1)
  })
}
