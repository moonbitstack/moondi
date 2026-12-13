///|
test "heterogeneous keys and subscript resolution" {
  let port_key : @moondi.Key[Int32] = @moondi.key("port")
  let name_key : @moondi.Key[String] = @moondi.key("name")
  let mod_ = @moondi.di_module()
    .provide(port_key, _ => 8080, lifetime=Singleton)
    .provide(name_key, scope => "svc:\{scope[port_key]}", deps=[port_key.id()])
  let c = @moondi.Container::of([mod_])
  let res = c.run(scope => "\{scope[name_key]}-\{scope[port_key]}")
  assert_eq(res, "svc:8080-8080")
}

///|
test "qualifiers, multi-binding set/map, and decorators" {
  let primary : @moondi.Key[String] = @moondi.key(
    "db",
    qualifier=Named("primary"),
  )
  let replica : @moondi.Key[String] = @moondi.key(
    "db",
    qualifier=Named("replica"),
  )
  let plugins : @moondi.SetKey[String] = @moondi.set_key("plugins")
  let handlers : @moondi.MapKey[String, Int32] = @moondi.map_key("handlers")
  let m1 = @moondi.di_module()
    .provide(primary, _ => "pg://main", lifetime=Singleton)
    .provide(replica, _ => "pg://read", lifetime=Singleton)
    .into_set(plugins, _ => "cors")
    .into_map(handlers, "health", _ => 200)
  let m2 = @moondi.di_module()
    .into_set(plugins, _ => "gzip")
    .into_map(handlers, "metrics", _ => 200)
    .decorate(primary, (raw, _scope) => raw + "?ssl=true")
  let c = @moondi.Container::of([m1 + m2])
  c.run(scope => {
    assert_eq(scope[primary], "pg://main?ssl=true")
    assert_eq(scope[replica], "pg://read")
    assert_eq(scope.get_set(plugins), ["cors", "gzip"])
    let hm = scope.get_map(handlers)
    assert_eq(hm.get("health"), Some(200))
    assert_eq(hm.get("metrics"), Some(200))
  })
}

///|
test "with_override and with_value test doubles" {
  let api_key : @moondi.Key[String] = @moondi.key("api_url")
  let mod_ = @moondi.di_module().provide(api_key, _ => {
    "https://prod.example.com"
  })
  let prod = @moondi.Container::of([mod_])
  assert_eq(prod.run(s => s[api_key]), "https://prod.example.com")
  let test_c = prod.with_value(api_key, "http://127.0.0.1:0")
  assert_eq(test_c.run(s => s[api_key]), "http://127.0.0.1:0")
}

///|
test "LIFO teardown receives failure on error" {
  let log : Array[String] = []
  let a : @moondi.Key[String] = @moondi.key("a")
  let b : @moondi.Key[String] = @moondi.key("b")
  let mod_ = @moondi.di_module()
    .provide(a, _ => "A", teardown=(v, err) => {
      let tag = if err is Some(_) { "err" } else { "ok" }
      log.push("td:\{v}:\{tag}")
    })
    .provide(
      b,
      s => {
        let _ = s[a]
        "B"
      },
      teardown=(v, err) => {
        let tag = if err is Some(_) { "err" } else { "ok" }
        log.push("td:\{v}:\{tag}")
      },
    )
  let c = @moondi.Container::of([mod_])
  let res : Result[Unit, Error] = Ok(
    c.run(s => {
      let _ = s[b]
      fail("boom")
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
  assert_eq(log, ["td:B:err", "td:A:err"])
}

///|
test "Module::check rejects captive dependency and circular dependency" {
  let scoped_k : @moondi.Key[Int32] = @moondi.key("req")
  let sing_k : @moondi.Key[Int32] = @moondi.key("app")
  let captive_mod = @moondi.di_module()
    .provide(scoped_k, _ => 1, lifetime=Scoped)
    .provide(sing_k, s => s[scoped_k], lifetime=Singleton, deps=[scoped_k.id()])
  let cap_res : Result[@moondi.Container, Error] = Ok(
    @moondi.Container::of([captive_mod]),
  ) catch {
    e => Err(e)
  }
  assert_true(cap_res is Err(_))
  match cap_res {
    Err(@moondi.CaptiveDependency(holder~, captive~, ..)) => {
      assert_eq(holder, "app")
      assert_eq(captive, "req")
    }
    _ => fail("expected CaptiveDependency")
  }
  let a : @moondi.Key[Int32] = @moondi.key("a")
  let b : @moondi.Key[Int32] = @moondi.key("b")
  let cyc_mod = @moondi.di_module()
    .provide(a, s => s[b], deps=[b.id()])
    .provide(b, s => s[a], deps=[a.id()])
  let cyc_res : Result[@moondi.Container, Error] = Ok(
    @moondi.Container::of([cyc_mod]),
  ) catch {
    e => Err(e)
  }
  assert_true(cyc_res is Err(_))
  match cyc_res {
    Err(@moondi.CircularDependency(chain~, ..)) => assert_eq(chain.length(), 3)
    _ => fail("expected CircularDependency")
  }
}

///|
test "DOT and JSON graph export" {
  let a : @moondi.Key[Int32] = @moondi.key("db")
  let b : @moondi.Key[Int32] = @moondi.key("repo")
  let m = @moondi.di_module()
    .provide(a, _ => 1, lifetime=Singleton)
    .provide(b, s => s[a], deps=[a.id()])
  let dot = m.to_dot()
  assert_true(dot.contains("\"repo\" -> \"db\""))
  let js = m.to_graph_json()
  assert_true(js.contains("\"nodes\":["))
  assert_true(js.contains("\"edges\":["))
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
