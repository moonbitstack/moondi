///|
priv struct CloserStub {
  tag : String
  log : Array[String]
}

///|
impl @moonsync.Closable for CloserStub with fn close_sync(self) {
  self.log.push("close:" + self.tag)
}

///|
priv struct SpyHook {
  events : Array[String]
  mut cache_hits : Int32
  built_us : Array[(String, Int64)]
}

///|
impl @moondi.ResolveHook for SpyHook with fn on_resolve(self, key~, lifetime~) {
  self.events.push("resolve:\{key}:\{lifetime.label()}")
}

///|
impl @moondi.ResolveHook for SpyHook with fn on_cache_hit(self, key~, lifetime~) {
  self.cache_hits = self.cache_hits + 1
  self.events.push("hit:\{key}:\{lifetime.label()}")
}

///|
impl @moondi.ResolveHook for SpyHook with fn on_built(
  self,
  key~,
  lifetime~,
  elapsed_us~,
) {
  ignore(lifetime)
  self.built_us.push((key, elapsed_us))
  self.events.push("built:\{key}:\{elapsed_us}us")
}

///|
impl @moondi.ResolveHook for SpyHook with fn on_teardown(self, key~, failed~) {
  let tag = if failed { "err" } else { "ok" }
  self.events.push("td:\{key}:\{tag}")
}

///|
test "DI05: three-layer decorate, OverridePolicy, and multi-binding Lifetime/teardown" {
  let svc : @moondi.Key[String] = @moondi.key("svc")
  let set_k : @moondi.SetKey[Int32] = @moondi.set_key("counters")
  let map_k : @moondi.MapKey[String, Int32] = @moondi.map_key("map_counters")
  let set_builds : Ref[Int32] = Ref(0)
  let map_builds : Ref[Int32] = Ref(0)
  let td_log : Array[String] = []
  let m = @moondi.di_module()
    .provide(svc, _ => "core", lifetime=Singleton)
    .decorate(svc, (v, _) => "L1(\{v})")
    .decorate(svc, (v, _) => "L2(\{v})")
    .decorate(svc, (v, _) => "L3(\{v})")
    .into_set(
      set_k,
      _ => {
        set_builds.val = set_builds.val + 1
        set_builds.val
      },
      lifetime=Scoped,
      teardown=(v, err) => {
        let tag = if err is Some(_) { "err" } else { "ok" }
        td_log.push("set:\{v}:\{tag}")
      },
    )
    .into_map(
      map_k,
      "alpha",
      _ => {
        map_builds.val = map_builds.val + 1
        map_builds.val * 10
      },
      lifetime=Singleton,
      teardown=(v, err) => {
        let tag = if err is Some(_) { "err" } else { "ok" }
        td_log.push("map:\{v}:\{tag}")
      },
    )
  let c = @moondi.Container::of([m])
  c.run(scope => {
    assert_eq(scope[svc], "L3(L2(L1(core)))")
    assert_eq(scope.get_set(set_k), [1])
    assert_eq(scope.get_set(set_k), [1])
    assert_eq(scope.get_map(map_k).get("alpha"), Some(10))
    assert_eq(scope.get_map(map_k).get("alpha"), Some(10))
  })
  assert_eq(set_builds.val, 1)
  assert_eq(map_builds.val, 1)
  assert_eq(td_log, ["set:1:ok"])
  @moonsync.Closable::close_sync(c)
  assert_eq(td_log, ["set:1:ok", "map:10:ok"])
  let bypassed = c.with_value(svc, "stub")
  assert_eq(bypassed.run(s => s[svc]), "stub")
  let kept = c.with_value(svc, "stub", policy=KeepDecorators)
  assert_eq(kept.run(s => s[svc]), "L3(L2(L1(stub)))")
}

///|
test "DI07: NamedKey, Lazy zero-build when unused, and Factory assisted injection" {
  let primary : @moondi.NamedKey[String] = @moondi.named_key("db", "primary")
  let replica : @moondi.NamedKey[String] = @moondi.named_key("db", "replica")
  assert_eq(primary.name(), "db")
  assert_eq(primary.tag(), "primary")
  assert_eq(primary.label(), "db#primary")
  let heavy_builds : Ref[Int32] = Ref(0)
  let heavy_key : @moondi.Key[String] = @moondi.key("heavy")
  let lazy_heavy_key : @moondi.Key[@moondi.Lazy[String]] = @moondi.key(
    "lazy_heavy",
  )
  let job_factory_key : @moondi.Key[@moondi.Factory[String, String]] = @moondi.key(
    "job_factory",
  )
  let m = @moondi.di_module()
    .provide(primary.as_key(), _ => "pg://main", lifetime=Singleton)
    .provide(replica.as_key(), _ => "pg://read", lifetime=Singleton)
    .provide(
      heavy_key,
      _ => {
        heavy_builds.val = heavy_builds.val + 1
        "heavy-payload"
      },
      lifetime=Scoped,
    )
    .provide_lazy(lazy_heavy_key, heavy_key)
    .provide_factory(
      job_factory_key,
      (scope, job_id) => "\{job_id}@\{scope[primary.as_key()]}",
      deps=[primary.id()],
    )
  let c = @moondi.Container::of([m])
  // Branch where Lazy is never forced: 0 constructions.
  c.run(scope => {
    let lh = scope[lazy_heavy_key]
    assert_false(lh.is_resolved())
    assert_true(lh.peek() is None)
    assert_eq(scope[replica.as_key()], "pg://read")
  })
  assert_eq(heavy_builds.val, 0)
  // Branch where Lazy IS forced twice: built once, memoized.
  c.run(scope => {
    let lh = scope.lazy_of(heavy_key)
    assert_eq(lh.get(), "heavy-payload")
    assert_eq(lh.get(), "heavy-payload")
    assert_true(lh.is_resolved())
    assert_eq(lh.peek(), Some("heavy-payload"))
    let f = scope[job_factory_key]
    assert_eq(f.create("j1"), "j1@pg://main")
    assert_eq(f.create("j2"), "j2@pg://main")
  })
  assert_eq(heavy_builds.val, 1)
  let standalone = @moondi.Lazy::from_fn(() => 99)
  assert_false(standalone.is_resolved())
  assert_eq(standalone.get(), 99)
  assert_true(standalone.is_resolved())
}

///|
test "DI08: multi-level nested scopes with Custom lifetime ranks and anti-captive guard" {
  let tenant_life = @moondi.Lifetime::Custom(rank=1, name="Tenant")
  let req_life = @moondi.Lifetime::Custom(rank=2, name="Request")
  let step_life = @moondi.Lifetime::Custom(rank=3, name="Step")
  let cfg_k : @moondi.Key[String] = @moondi.key("cfg")
  let tenant_k : @moondi.Key[String] = @moondi.key("tenant")
  let req_k : @moondi.Key[String] = @moondi.key("request")
  let step_k : @moondi.Key[String] = @moondi.key("step")
  let trans_k : @moondi.Key[String] = @moondi.key("transient")
  let builds : Map[String, Int32] = Map([])
  let td_log : Array[String] = []
  let bump = fn(name : String) -> Int32 {
    let n = builds.get(name).unwrap_or(0) + 1
    builds[name] = n
    n
  }
  let m = @moondi.di_module()
    .provide(cfg_k, _ => "cfg#" + bump("cfg").to_string(), lifetime=Singleton, teardown=(
      v,
      _,
    ) => td_log.push("td:" + v))
    .provide(
      tenant_k,
      s => "t#" + bump("tenant").to_string() + "(" + s[cfg_k] + ")",
      lifetime=tenant_life,
      deps=[cfg_k.id()],
      teardown=(v, _) => td_log.push("td:" + v),
    )
    .provide(
      req_k,
      s => "r#" + bump("req").to_string() + "(" + s[tenant_k] + ")",
      lifetime=req_life,
      deps=[tenant_k.id()],
      teardown=(v, _) => td_log.push("td:" + v),
    )
    .provide(
      step_k,
      s => "s#" + bump("step").to_string() + "(" + s[req_k] + ")",
      lifetime=step_life,
      deps=[req_k.id()],
      teardown=(v, _) => td_log.push("td:" + v),
    )
    .provide(
      trans_k,
      s => "tr#" + bump("tr").to_string() + "(" + s[step_k] + ")",
      lifetime=Transient,
      deps=[step_k.id()],
      teardown=(v, _) => td_log.push("td:" + v),
    )
  let c = @moondi.Container::of([m])
  let tenant_scope = c.open_scope(rank=1)
  assert_eq(tenant_scope.rank(), 1)
  assert_true(tenant_scope.parent() is None)
  // Parent cannot resolve a deeper child lifetime directly.
  let bad_rank : Result[String, Error] = Ok(tenant_scope[step_k]) catch {
    e => Err(e)
  }
  match bad_rank {
    Err(@moondi.ScopeRankMismatch(required_rank=3, scope_rank=1, ..)) => ()
    _ => fail("expected ScopeRankMismatch")
  }
  let req_scope = tenant_scope.child()
  assert_eq(req_scope.rank(), 2)
  assert_true(req_scope.parent() is Some(_))
  let step1 = req_scope.child()
  assert_eq(step1.rank(), 3)
  let v1 = step1[trans_k]
  assert_true(v1.contains("tr#1") && v1.contains("s#1") && v1.contains("r#1"))
  step1.close()
  // Only step1's transient and step instances were disposed; req & tenant stay alive!
  assert_eq(td_log.length(), 2)
  assert_true(td_log[0].has_prefix("td:tr#1"))
  assert_true(td_log[1].has_prefix("td:s#1"))
  // Sibling step2 reuses the SAME req#1 and tenant#1 instances!
  let step2 = req_scope.child()
  let v2 = step2[step_k]
  assert_true(v2.contains("s#2") && v2.contains("r#1") && v2.contains("t#1"))
  assert_eq(builds.get("req"), Some(1))
  assert_eq(builds.get("tenant"), Some(1))
  step2.close()
  req_scope.close()
  assert_true(td_log[td_log.length() - 1].has_prefix("td:r#1"))
  tenant_scope.close()
  assert_true(td_log[td_log.length() - 1].has_prefix("td:t#1"))
  @moonsync.Closable::close_sync(c)
  assert_true(td_log[td_log.length() - 1].has_prefix("td:cfg#1"))
  // Static & runtime rejection of parent capturing child (Tenant -> Request).
  let bad_m = @moondi.di_module()
    .provide(req_k, _ => "r", lifetime=req_life)
    .provide(tenant_k, s => s[req_k], lifetime=tenant_life, deps=[req_k.id()])
  let bad_res : Result[Unit, Error] = Ok(bad_m.check()) catch { e => Err(e) }
  assert_true(bad_res is Err(@moondi.CaptiveDependency(..)))
  // Runtime check catches parent capturing ALREADY-CACHED child!
  let rt_m = @moondi.di_module()
    .provide(req_k, _ => "r", lifetime=req_life)
    .provide(tenant_k, s => s[req_k], lifetime=tenant_life)
  let rt_c = @moondi.Container::of([rt_m])
  let rt_t = rt_c.open_scope(rank=1)
  let rt_r = rt_t.child()
  assert_eq(rt_r[req_k], "r")
  let rt_bad : Result[String, Error] = Ok(rt_r[tenant_k]) catch { e => Err(e) }
  assert_true(rt_bad is Err(@moondi.CaptiveDependency(..)))
}

///|
test "DI09: @moonsync.with_resource RAII, provide_closable, and @moonward.ErrorClassified" {
  let log : Array[String] = []
  let res_a : @moondi.Key[CloserStub] = @moondi.key("res_a")
  let res_b : @moondi.Key[CloserStub] = @moondi.key("res_b")
  let m = @moondi.di_module()
    .provide_closable(res_a, _ => { tag: "A", log, }, lifetime=Scoped)
    .provide_closable(
      res_b,
      s => {
        let _ = s[res_a]
        { tag: "B", log, }
      },
      lifetime=Scoped,
      deps=[res_a.id()],
    )
  let c = @moondi.Container::of([m])
  // Normal exit via @moonsync.with_resource triggers LIFO close.
  let out = @moonsync.with_resource(c.open_scope(), scope => {
    let b = scope[res_b]
    b.tag
  })
  assert_eq(out, "B")
  assert_eq(log, ["close:B", "close:A"])
  // Error exit via @moonsync.with_resource still triggers LIFO close.
  log.clear()
  let err_res : Result[Unit, Error] = Ok(
    @moonsync.with_resource(c.open_scope(), scope => {
      let _ = scope[res_b]
      fail("boom")
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(err_res is Err(_))
  assert_eq(log, ["close:B", "close:A"])
  // Verify ErrorClassified mapping across all DiError variants.
  let miss_res : Result[CloserStub, Error] = Ok(
    @moondi.Container::of([]).run(s => s[res_a]),
  ) catch {
    e => Err(e)
  }
  let (loc_err, loc) = match miss_res {
    Err(@moondi.MissingBinding(loc~, ..) as e) => (e, loc)
    _ => fail("expected MissingBinding")
  }
  assert_eq(
    @moonward.ErrorClassified::error_class(loc_err),
    @moonward.ErrorClass::Refused,
  )
  let e_cyc = @moondi.CircularDependency(chain=["a", "a"], loc~)
  assert_eq(
    @moonward.ErrorClassified::error_class(e_cyc),
    @moonward.ErrorClass::Refused,
  )
  assert_eq(
    @moonward.ErrorClassified::error_class(
      @moondi.CaptiveDependency(
        holder="a",
        holder_life=Singleton,
        captive="b",
        captive_life=Scoped,
        loc~,
      ),
    ),
    @moonward.ErrorClass::Refused,
  )
  assert_eq(
    @moonward.ErrorClassified::error_class(
      @moondi.AsyncInSyncResolve(key="k", loc~),
    ),
    @moonward.ErrorClass::Refused,
  )
  assert_eq(
    @moonward.ErrorClassified::error_class(
      @moondi.StartTimeout(hook="h", timeout_ms=10, loc~),
    ),
    @moonward.ErrorClass::Exceeded,
  )
  assert_eq(
    @moonward.ErrorClassified::error_class(
      @moondi.MaxDepthExceeded(key="k", depth=8, max_depth=8, loc~),
    ),
    @moonward.ErrorClass::Exceeded,
  )
  assert_eq(
    @moonward.ErrorClassified::error_class(
      @moondi.HookFailed(phase="on_start", key="h", cause=loc_err),
    ),
    @moonward.ErrorClass::Broken,
  )
}

///|
test "DI10: @moonknob ContainerConfig, provenance injection, max_depth, and allow_override" {
  let (cfg, prov) = @moondi.ContainerConfig::resolve_traced(
    config=@moondi.ContainerConfig::new(start_timeout_ms=5000, max_depth=2),
    max_depth=3,
    allow_override=false,
  )
  assert_eq(cfg.start_timeout_ms, 5000)
  assert_eq(cfg.max_depth, 3)
  assert_false(cfg.allow_override)
  assert_true(prov.contains("max_depth"))
  assert_eq(@moondi.ContainerConfig::schema().length(), 5)
  let cfg_key : @moondi.Key[@moondi.ContainerConfig] = @moondi.key("di_cfg")
  let prov_key : @moondi.Key[@moonknob.Provenance] = @moondi.key("di_prov")
  let m = @moondi.di_module().provide_config(
    cfg_key,
    cfg,
    prov_key~,
    provenance=prov,
  )
  let c = @moondi.Container::of_with([m], config=cfg)
  c.run(s => {
    assert_eq(s[cfg_key].max_depth, 3)
    assert_true(s[prov_key].contains("start_timeout_ms"))
  })
  // allow_override=false forbids try_with_override and with_override.
  let ov_res : Result[@moondi.Container, Error] = Ok(
    c.try_with_override(cfg_key, _ => @moondi.ContainerConfig::default()),
  ) catch {
    e => Err(e)
  }
  assert_true(ov_res is Err(@moondi.OverrideForbidden(..)))
  // max_depth enforcement.
  let k1 : @moondi.Key[Int32] = @moondi.key("d1")
  let k2 : @moondi.Key[Int32] = @moondi.key("d2")
  let k3 : @moondi.Key[Int32] = @moondi.key("d3")
  let deep_m = @moondi.di_module()
    .provide(k1, _ => 1)
    .provide(k2, s => s[k1] + 1, deps=[k1.id()])
    .provide(k3, s => s[k2] + 1, deps=[k2.id()])
  let shallow = @moondi.Container::of_with([deep_m], max_depth=2)
  let depth_res : Result[Int32, Error] = Ok(shallow.run(s => s[k3])) catch {
    e => Err(e)
  }
  match depth_res {
    Err(@moondi.MaxDepthExceeded(max_depth=2, ..)) => ()
    _ => fail("expected MaxDepthExceeded")
  }
}

///|
test "DI11: single-pass Tarjan check_all reports all cycles, captives, dangling edges, dead bindings, and Mermaid" {
  let a : @moondi.Key[Int32] = @moondi.key("a")
  let b : @moondi.Key[Int32] = @moondi.key("b")
  let c : @moondi.Key[Int32] = @moondi.key("c")
  let d : @moondi.Key[Int32] = @moondi.key("d")
  let e : @moondi.Key[Int32] = @moondi.key("e")
  let hold : @moondi.Key[Int32] = @moondi.key("hold")
  let cap : @moondi.Key[Int32] = @moondi.key("cap")
  let ghost : @moondi.Key[Int32] = @moondi.key("ghost")
  let ghost_dec : @moondi.Key[Int32] = @moondi.key("ghost_dec")
  let orphan : @moondi.Key[Int32] = @moondi.key("orphan")
  let sk : @moondi.SetKey[Int32] = @moondi.set_key("items")
  let mk : @moondi.MapKey[String, Int32] = @moondi.map_key("entries")
  let bad = @moondi.di_module()
    .provide(a, s => s[b], deps=[b.id()])
    .provide(b, s => s[a], deps=[a.id()])
    .provide(c, s => s[d], deps=[d.id()])
    .provide(d, s => s[e], deps=[e.id()])
    .provide(e, s => s[c], deps=[c.id()])
    .provide(cap, _ => 1, lifetime=Scoped)
    .provide(hold, s => s[cap], lifetime=Singleton, deps=[cap.id()])
    .provide(orphan, _ => 42, lifetime=Singleton)
    .into_set(sk, _ => 1, deps=[ghost.id()])
    .into_map(mk, "k", _ => 2, deps=[ghost.id()])
    .decorate(ghost_dec, (v, _) => v)
  let rep = bad.check_all()
  assert_false(rep.is_ok())
  assert_eq(rep.cycles.length(), 2)
  assert_eq(rep.captives.length(), 1)
  assert_eq(rep.missing.length(), 3)
  assert_true(rep.dead_bindings.contains("orphan"))
  let mermaid = bad.to_mermaid()
  assert_true(mermaid.has_prefix("flowchart TD\n"))
  assert_true(mermaid.contains("hold (Singleton)"))
  assert_true(mermaid.contains("-->"))
}

///|
test "DI13: ResolveHook SpyHook tracks resolve, cache hits, elapsed_us, and teardown" {
  let clock = @moonsync.SimClock::new(start_ns=1_000_000L)
  let spy : SpyHook = { events: [], cache_hits: 0, built_us: [], }
  let db : @moondi.Key[String] = @moondi.key("db")
  let m = @moondi.di_module().provide(
    db,
    _ => {
      clock.advance_ns(250_000L)
      "pg"
    },
    lifetime=Scoped,
  )
  let c = @moondi.Container::of([m]).with_hook(spy).with_clock(clock)
  c.run(scope => {
    assert_eq(scope[db], "pg")
    assert_eq(scope[db], "pg")
  })
  assert_eq(spy.cache_hits, 1)
  assert_eq(spy.built_us, [("db", 250L)])
  assert_true(spy.events.contains("resolve:db:Scoped"))
  assert_true(spy.events.contains("hit:db:Scoped"))
  assert_true(spy.events.contains("built:db:250us"))
  assert_true(spy.events.contains("td:db:ok"))
}

///|
test "DI14: try_provide never overwrites explicit provide in either order and get_optional" {
  let k : @moondi.Key[String] = @moondi.key("engine")
  let opt_k : @moondi.Key[String] = @moondi.key("optional_feature")
  let failing_k : @moondi.Key[String] = @moondi.key("broken")
  let user_mod = @moondi.di_module().provide(k, _ => "user", lifetime=Singleton)
  let default_mod = @moondi.di_module().try_provide(
    k,
    _ => "default",
    lifetime=Singleton,
  )
  // Order 1: user + default -> user wins!
  assert_eq(
    @moondi.Container::of([user_mod + default_mod]).run(s => s[k]),
    "user",
  )
  // Order 2: default + user -> user wins!
  assert_eq(
    @moondi.Container::of([default_mod + user_mod]).run(s => s[k]),
    "user",
  )
  // Alone: default wins!
  assert_eq(@moondi.Container::of([default_mod]).run(s => s[k]), "default")
  // Same-module chaining: provide then try_provide keeps explicit!
  let chained = user_mod.try_provide(k, _ => "fallback", lifetime=Singleton)
  assert_eq(@moondi.Container::of([chained]).run(s => s[k]), "user")
  // get_optional returns None when unbound, Some when bound, and propagates factory errors.
  let c = @moondi.Container::of([
    user_mod.provide(failing_k, _ => fail("factory-boom")),
  ])
  c.run(scope => {
    assert_eq(scope.get_optional(opt_k), None)
    assert_eq(scope.get_optional(k), Some("user"))
    let r : Result[String?, Error] = Ok(scope.get_optional(failing_k)) catch {
      e => Err(e)
    }
    assert_true(r is Err(_))
  })
}
