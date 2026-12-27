///|
priv struct ManagedService {
  name : String
  events : Array[String]
  fail_start : Bool
  sleep_ms : Int32
}

///|
impl @moondi.Lifecycle for ManagedService with fn on_start(self, _scope) {
  self.events.push("start:" + self.name)
  if self.sleep_ms > 0 {
    @async.sleep(self.sleep_ms)
  }
  if self.fail_start {
    fail("boom:" + self.name)
  }
}

///|
impl @moondi.Lifecycle for ManagedService with fn on_stop(self, err) {
  let tag = if err is Some(_) { "err" } else { "ok" }
  self.events.push("stop:" + self.name + ":" + tag)
}

///|
priv struct AsyncCloserStub {
  tag : String
  events : Array[String]
}

///|
impl @moonsync.AsyncClosable for AsyncCloserStub with fn close_async(self) {
  self.events.push("aclose:" + self.tag)
}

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

///|
async test "DI12: topological Lifecycle start/stop and reverse rollback on k-th OnStart failure" {
  let events : Array[String] = []
  let k1 : @moondi.Key[ManagedService] = @moondi.key("svc1")
  let k2 : @moondi.Key[ManagedService] = @moondi.key("svc2")
  let k3 : @moondi.Key[ManagedService] = @moondi.key("svc3")
  let k4 : @moondi.Key[ManagedService] = @moondi.key("svc4")
  // Register in REVERSE dependency order to prove topological sort orders 1 -> 2 -> 3 -> 4.
  let m_ok = @moondi.di_module()
    .provide_lifecycle(
      k4,
      _ => { name: "4", events, fail_start: false, sleep_ms: 0, },
      deps=[k3.id()],
    )
    .provide_lifecycle(
      k3,
      _ => { name: "3", events, fail_start: false, sleep_ms: 0, },
      deps=[k2.id()],
    )
    .provide_lifecycle(
      k2,
      _ => { name: "2", events, fail_start: false, sleep_ms: 0, },
      deps=[k1.id()],
    )
    .provide_lifecycle(k1, _ => {
      name: "1",
      events,
      fail_start: false,
      sleep_ms: 0,
    })
  let c_ok = @moondi.Container::of([m_ok])
  c_ok.start()
  c_ok.stop()
  assert_eq(events, [
    "start:1", "start:2", "start:3", "start:4", "stop:4:ok", "stop:3:ok", "stop:2:ok",
    "stop:1:ok",
  ])
  // Component 3 fails on_start -> components 2 and 1 roll back in strict reverse order [2, 1], 4 never starts!
  let rb_events : Array[String] = []
  let m_fail = @moondi.di_module()
    .provide_lifecycle(k1, _ => {
      name: "1",
      events: rb_events,
      fail_start: false,
      sleep_ms: 0,
    })
    .provide_lifecycle(
      k2,
      _ => { name: "2", events: rb_events, fail_start: false, sleep_ms: 0, },
      deps=[k1.id()],
    )
    .provide_lifecycle(
      k3,
      _ => { name: "3", events: rb_events, fail_start: true, sleep_ms: 0, },
      deps=[k2.id()],
    )
    .provide_lifecycle(
      k4,
      _ => { name: "4", events: rb_events, fail_start: false, sleep_ms: 0, },
      deps=[k3.id()],
    )
  let c_fail = @moondi.Container::of([m_fail])
  let res : Result[Unit, Error] = Ok(c_fail.start()) catch { e => Err(e) }
  match res {
    Err(@moondi.HookFailed(phase="on_start", key="svc3", ..) as e) =>
      assert_eq(
        @moonward.ErrorClassified::error_class(e),
        @moonward.ErrorClass::Broken,
      )
    _ => fail("expected HookFailed for svc3")
  }
  assert_eq(rb_events, [
    "start:1", "start:2", "start:3", "stop:2:err", "stop:1:err",
  ])
}

///|
async test "DI10: start_timeout_ms raises Exceeded StartTimeout and rolls back started services" {
  let events : Array[String] = []
  let k1 : @moondi.Key[ManagedService] = @moondi.key("fast")
  let k2 : @moondi.Key[ManagedService] = @moondi.key("slow")
  let m = @moondi.di_module()
    .provide_lifecycle(k1, _ => {
      name: "fast",
      events,
      fail_start: false,
      sleep_ms: 0,
    })
    .provide_lifecycle(
      k2,
      _ => { name: "slow", events, fail_start: false, sleep_ms: 250, },
      deps=[k1.id()],
    )
  let c = @moondi.Container::of_with([m], start_timeout_ms=25)
  let res : Result[Unit, Error] = Ok(c.start()) catch { e => Err(e) }
  match res {
    Err(@moondi.StartTimeout(hook="slow", ..) as e) =>
      assert_eq(
        @moonward.ErrorClassified::error_class(e),
        @moonward.ErrorClass::Exceeded,
      )
    _ => fail("expected StartTimeout")
  }
  assert_eq(events, ["start:fast", "start:slow", "stop:fast:err"])
}

///|
async test "DI09: with_resource_async closes Scope across normal, error, and cancel paths" {
  let events : Array[String] = []
  let k : @moondi.Key[AsyncCloserStub] = @moondi.key("conn")
  let m = @moondi.di_module().provide_async_closable(k, _ => {
    tag: "pg",
    events,
  })
  let c = @moondi.Container::of([m])
  // 1. Normal path
  let tag = @moonsync.with_resource_async(c.open_scope(), async fn(scope) {
    let conn = scope.get_async(k)
    conn.tag
  })
  assert_eq(tag, "pg")
  assert_eq(events, ["aclose:pg"])
  // 2. Error path
  events.clear()
  let err_res : Result[Unit, Error] = Ok(
    @moonsync.with_resource_async(c.open_scope(), async fn(scope) {
      let _ = scope.get_async(k)
      fail("async-err")
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(err_res is Err(_))
  assert_eq(events, ["aclose:pg"])
  // 3. Cancellation path
  events.clear()
  let _ = @async.with_timeout_opt(25, async fn() {
    @moonsync.with_resource_async(c.open_scope(), async fn(scope) {
      let _ = scope.get_async(k)
      @async.sleep(300)
    })
  })
  assert_eq(events, ["aclose:pg"])
}

///|
async test "DI05/DI07/DI14: decorate_async, Lazy::get_async, try_provide_async, get_optional_async" {
  let k : @moondi.Key[String] = @moondi.key("svc")
  let missing_k : @moondi.Key[String] = @moondi.key("opt")
  let builds : Ref[Int32] = Ref(0)
  let user_m = @moondi.di_module()
    .provide_async(k, _ => {
      builds.val = builds.val + 1
      @async.sleep(1)
      "user"
    })
    .decorate_async(k, (raw, _) => {
      @async.sleep(1)
      "async(\{raw})"
    })
  let fallback_m = @moondi.di_module().try_provide_async(k, _ => "fallback")
  let c = @moondi.Container::of([user_m + fallback_m])
  // Sync resolution of async decorator raises AsyncInSyncResolve.
  let sync_res : Result[String, Error] = Ok(c.run(s => s[k])) catch {
    e => Err(e)
  }
  assert_true(sync_res is Err(@moondi.AsyncInSyncResolve(..)))
  // Async resolution + Lazy::get_async + get_optional_async.
  c.run_async(scope => {
    let lz = scope.lazy_of(k)
    assert_eq(builds.val, 0)
    assert_eq(lz.get_async(), "async(user)")
    assert_eq(lz.get_async(), "async(user)")
    assert_eq(builds.val, 1)
    assert_eq(scope.get_optional_async(missing_k), None)
    assert_eq(scope.get_optional_async(k), Some("async(user)"))
  })
}
