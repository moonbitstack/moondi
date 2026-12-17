///|
/// Error raised by the bench when the transaction rollback switch is on.
priv suberror SimulatedFailure

///|
impl Show for SimulatedFailure with fn output(self, logger) {
  let SimulatedFailure = self
  logger.write_string("simulated transaction failure")
}

///|
/// State shared by one Wiring Bench run: the typed keys, lifecycle trace, and counters.
priv struct Bench {
  events : Array[String]
  config_key : @moondi.Key[String]
  db_key : @moondi.Key[String]
  auth_key : @moondi.Key[String]
  remote_key : @moondi.Key[String]
  repo_key : @moondi.Key[String]
  api_key : @moondi.Key[String]
  guard_key : @moondi.Key[String]
  nonce_key : @moondi.Key[Int32]
  nonce_seq : Ref[Int32]
}

///|
fn Bench::new() -> Bench {
  let config_key : @moondi.Key[String] = @moondi.key("config")
  let db_key : @moondi.Key[String] = @moondi.key("db")
  let auth_key : @moondi.Key[String] = @moondi.key("auth")
  let remote_key : @moondi.Key[String] = @moondi.key("remote")
  let repo_key : @moondi.Key[String] = @moondi.key("repo")
  let api_key : @moondi.Key[String] = @moondi.key("api")
  let guard_key : @moondi.Key[String] = @moondi.key("guard")
  let nonce_key : @moondi.Key[Int32] = @moondi.key("nonce")
  {
    events: [],
    config_key,
    db_key,
    auth_key,
    remote_key,
    repo_key,
    api_key,
    guard_key,
    nonce_key,
    nonce_seq: { val: 0, },
  }
}

///|
fn Bench::log(self : Bench, line : String) -> Unit {
  self.events.push(line)
}

///|
fn status_tag(err : Error?) -> String {
  match err {
    Some(_) => "err"
    None => "ok"
  }
}

///|
/// Build the three switchable modules. Bits of `mask`: 1 = Infra, 2 = Auth, 4 = Biz,
/// 8 = cycle fault (repo <-> api), 16 = captive fault (Singleton guard -> Scoped repo).
fn Bench::build_modules(self : Bench, mask : Int32) -> Array[@moondi.Module] {
  let infra = @moondi.di_module()
    .provide(
      self.config_key,
      _ => {
        self.log("build:config")
        "region=eu-west"
      },
      lifetime=Singleton,
      teardown=(_, err) => self.log("teardown:config(" + status_tag(err) + ")"),
    )
    .provide(
      self.db_key,
      scope => {
        self.log("build:db")
        "pg://" + scope[self.config_key]
      },
      lifetime=Singleton,
      deps=[self.config_key.id()],
      teardown=(_, err) => self.log("teardown:db(" + status_tag(err) + ")"),
    )
  let auth = @moondi.di_module()
    .provide(
      self.auth_key,
      scope => {
        self.log("build:auth")
        "token:" + scope[self.config_key]
      },
      lifetime=Scoped,
      deps=[self.config_key.id()],
      teardown=(_, err) => self.log("teardown:auth(" + status_tag(err) + ")"),
    )
    .provide_async(
      self.remote_key,
      scope => {
        self.log("build:remote")
        @async.sleep(8)
        "remote(" + scope[self.auth_key] + ")"
      },
      lifetime=Scoped,
      deps=[self.auth_key.id()],
      teardown=(_, err) => self.log("teardown:remote(" + status_tag(err) + ")"),
    )
  let repo_deps = if (mask & 8) != 0 {
    [self.db_key.id(), self.api_key.id()]
  } else {
    [self.db_key.id()]
  }
  let mut biz = @moondi.di_module()
    .provide(
      self.repo_key,
      scope => {
        self.log("build:repo")
        "repo(" + scope[self.db_key] + ")"
      },
      lifetime=Scoped,
      deps=repo_deps,
      teardown=(_, err) => self.log("teardown:repo(" + status_tag(err) + ")"),
    )
    .provide(
      self.api_key,
      scope => {
        self.log("build:api")
        "api(" + scope[self.repo_key] + "|" + scope[self.auth_key] + ")"
      },
      lifetime=Scoped,
      deps=[self.repo_key.id(), self.auth_key.id()],
      teardown=(_, err) => self.log("teardown:api(" + status_tag(err) + ")"),
    )
    .provide(
      self.nonce_key,
      _ => {
        let n = self.nonce_seq.val + 1
        self.nonce_seq.val = n
        self.log("build:nonce#" + n.to_string())
        n
      },
      lifetime=Transient,
      teardown=(v, err) => {
        self.log(
          "teardown:nonce#" + v.to_string() + "(" + status_tag(err) + ")",
        )
      },
    )
    .on_start("warm-pool", scope => {
      let db = match scope.try_get(self.db_key) {
        Some(v) => v
        None => "absent"
      }
      self.log("start:warm-pool(db=" + db + ")")
    })
    .on_stop("flush-pool", err => {
      self.log("stop:flush-pool(" + status_tag(err) + ")")
    })
  if (mask & 16) != 0 {
    biz = biz.provide(
      self.guard_key,
      scope => {
        self.log("build:guard")
        "guard(" + scope[self.repo_key] + ")"
      },
      lifetime=Singleton,
      deps=[self.repo_key.id()],
      teardown=(_, err) => self.log("teardown:guard(" + status_tag(err) + ")"),
    )
  }
  let selected : Array[@moondi.Module] = []
  if (mask & 1) != 0 {
    selected.push(infra)
  }
  if (mask & 2) != 0 {
    selected.push(auth)
  }
  if (mask & 4) != 0 {
    selected.push(biz)
  }
  selected
}

///|
async fn Bench::run_body(
  self : Bench,
  scope : @moondi.Scope,
  rollback~ : Bool,
) -> Json {
  let api_val = scope[self.api_key]
  let n1 = scope[self.nonce_key]
  let n2 = scope[self.nonce_key]
  let remote = @async.all([
    () => scope.get_async(self.remote_key),
    () => scope.get_async(self.remote_key),
    () => scope.get_async(self.remote_key),
  ])
  self.log("use:api=" + api_val)
  self.log("use:nonce=" + n1.to_string() + "," + n2.to_string())
  self.log("use:remote=" + remote.join("|"))
  if rollback {
    raise SimulatedFailure
  }
  {
    "api": Json::string(api_val),
    "nonce": Json::array([
      Json::string(n1.to_string()),
      Json::string(n2.to_string()),
    ]),
    "remote": Json::array(remote.map(s => Json::string(s))),
  }
}

///|
fn error_json(err : Error) -> Json {
  match err {
    @moondi.MissingBinding(key~, loc~) =>
      {
        "kind": Json::string("MissingBinding"),
        "key": Json::string(key),
        "loc": Json::string(loc.to_string()),
        "message": Json::string(@debug.to_string(err)),
      }
    @moondi.CircularDependency(chain~, loc~) =>
      {
        "kind": Json::string("CircularDependency"),
        "chain": Json::array(chain.map(s => Json::string(s))),
        "loc": Json::string(loc.to_string()),
        "message": Json::string(@debug.to_string(err)),
      }
    @moondi.CaptiveDependency(
      holder~,
      holder_life~,
      captive~,
      captive_life~,
      loc~,
    ) =>
      {
        "kind": Json::string("CaptiveDependency"),
        "holder": Json::string(holder),
        "holder_life": Json::string(@debug.to_string(holder_life)),
        "captive": Json::string(captive),
        "captive_life": Json::string(@debug.to_string(captive_life)),
        "loc": Json::string(loc.to_string()),
        "message": Json::string(@debug.to_string(err)),
      }
    _ =>
      {
        "kind": Json::string("Error"),
        "message": Json::string(@debug.to_string(err)),
      }
  }
}

///|
fn field_int(obj : Json, name : String) -> Int32 {
  if obj is Object(m) {
    if m.get(name) is Some(Number(n, ..)) {
      return n.to_int()
    }
  }
  0
}

///|
fn field_string(obj : Json, name : String) -> String {
  if obj is Object(m) {
    if m.get(name) is Some(String(s)) {
      return s
    }
  }
  ""
}

///|
/// Parse the graph JSON exported by `Module::to_graph_json` and compute the
/// dependency-first topological order with Kahn's algorithm.
fn analyze_graph(graph_text : String) -> (Array[String], Bool, Json) {
  let graph = @json.parse(graph_text[:]) catch { _ => Json::null() }
  let labels : Map[Int32, String] = Map([])
  let remaining : Map[Int32, Int32] = Map([])
  let dependents : Map[Int32, Array[Int32]] = Map([])
  let ids : Array[Int32] = []
  if graph is Object(g) {
    if g.get("nodes") is Some(nodes_json) && nodes_json is Array(nodes) {
      for node in nodes {
        let id = field_int(node, "id")
        ids.push(id)
        labels[id] = field_string(node, "label")
        remaining[id] = 0
        dependents[id] = []
      }
    }
    if g.get("edges") is Some(edges_json) && edges_json is Array(edges) {
      for edge in edges {
        let from = field_int(edge, "from")
        let to = field_int(edge, "to")
        if labels.contains(from) && labels.contains(to) {
          remaining[from] = remaining.get(from).unwrap_or(0) + 1
          match dependents.get(to) {
            Some(list) => list.push(from)
            None => dependents[to] = [from]
          }
        }
      }
    }
  }
  let ready : Array[Int32] = []
  for id in ids {
    if remaining.get(id).unwrap_or(0) == 0 {
      ready.push(id)
    }
  }
  let ordered : Array[String] = []
  let mut index = 0
  while index < ready.length() {
    let id = ready[index]
    index += 1
    ordered.push(labels.get(id).unwrap_or("?"))
    match dependents.get(id) {
      Some(deps) =>
        for dep in deps {
          let left = remaining.get(dep).unwrap_or(0) - 1
          remaining[dep] = left
          if left == 0 {
            ready.push(dep)
          }
        }
      None => ()
    }
  }
  (ordered, ordered.length() < ids.length(), graph)
}

///|
fn result_json(
  check_ok~ : Bool,
  run_ok~ : Bool,
  error~ : Json,
  graph~ : Json,
  dot~ : String,
  topo~ : Array[String],
  cyclic~ : Bool,
  events~ : Array[String],
  values~ : Json,
  fake~ : Bool,
  fail_mode~ : Bool,
) -> String {
  let out : Json = {
    "check_ok": Json::boolean(check_ok),
    "run_ok": Json::boolean(run_ok),
    "error": error,
    "graph": graph,
    "dot": Json::string(dot),
    "topo": Json::array(topo.map(s => Json::string(s))),
    "cyclic": Json::boolean(cyclic),
    "events": Json::array(events.map(s => Json::string(s))),
    "values": values,
    "fake": Json::boolean(fake),
    "fail_mode": Json::boolean(fail_mode),
  }
  out.stringify()
}

///|
async fn run_bench_async(mask : Int32, fail_mode : Bool, fake : Bool) -> String {
  let bench = Bench::new()
  let modules = bench.build_modules(mask)
  let mut merged = @moondi.Module::new()
  for m in modules {
    merged = merged + m
  }
  let dot = merged.to_dot()
  let (topo, cyclic, graph) = analyze_graph(merged.to_graph_json())
  let check_res : Result[@moondi.Container, Error] = Ok(
    @moondi.Container::of([merged]),
  ) catch {
    e => Err(e)
  }
  match check_res {
    Err(err) =>
      return result_json(
        check_ok=false,
        run_ok=false,
        error=error_json(err),
        graph~,
        dot~,
        topo~,
        cyclic~,
        events=bench.events,
        values=Json::null(),
        fake~,
        fail_mode~,
      )
    Ok(container) => {
      let c = if fake {
        container.with_value(bench.db_key, "sqlite://:memory:")
      } else {
        container
      }
      let start_res : Result[Unit, Error] = Ok(c.start()) catch { e => Err(e) }
      match start_res {
        Err(err) =>
          return result_json(
            check_ok=true,
            run_ok=false,
            error=error_json(err),
            graph~,
            dot~,
            topo~,
            cyclic~,
            events=bench.events,
            values=Json::null(),
            fake~,
            fail_mode~,
          )
        Ok(_) => ()
      }
      let scope = c.open_scope()
      let body_res : Result[Json, Error] = Ok(
        bench.run_body(scope, rollback=fail_mode),
      ) catch {
        e => Err(e)
      }
      let mut values = Json::null()
      let error : Json? = match body_res {
        Ok(v) => {
          values = v
          scope.close_async()
          None
        }
        Err(err) => {
          scope.close_async(failure=err)
          Some(
            if fail_mode {
              {
                "kind": Json::string("Rollback"),
                "message": Json::string("simulated transaction failure"),
                "detail": Json::string(@debug.to_string(err)),
              }
            } else {
              error_json(err)
            },
          )
        }
      }
      let failure : Error? = match body_res {
        Err(err) => Some(err)
        Ok(_) => None
      }
      match failure {
        Some(err) => c.stop(failure=err)
        None => c.stop()
      }
      result_json(
        check_ok=true,
        run_ok=error is None,
        error=error.unwrap_or(Json::null()),
        graph~,
        dot~,
        topo~,
        cyclic~,
        events=bench.events,
        values~,
        fake~,
        fail_mode~,
      )
    }
  }
}

///|
/// Run the Wiring Bench: 1 = Infra, 2 = Auth, 4 = Biz, 8 = cycle fault,
/// 16 = captive fault. `fail_mode` makes the scope body fail after resolving
/// services so error-aware LIFO teardown can be observed. Returns a Promise of JSON.
#export_name("run_bench")
pub fn run_bench(
  mask : Int32,
  fail_mode : Bool,
  fake : Bool,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => run_bench_async(mask, fail_mode, fake))
}

///|
/// The wiring specification the page draws (labels, lifetimes, dependency edges)
/// so the diagram and the compiled engine describe the same terminal block.
#export_name("bench_spec")
pub fn bench_spec() -> String {
  let spec : Json = {
    "nodes": [
      { "id": "config", "lifetime": "Singleton", "module": "Infra", "deps": [] },
      {
        "id": "db",
        "lifetime": "Singleton",
        "module": "Infra",
        "deps": ["config"],
      },
      {
        "id": "auth",
        "lifetime": "Scoped",
        "module": "Auth",
        "deps": ["config"],
      },
      {
        "id": "remote",
        "lifetime": "Scoped",
        "module": "Auth",
        "deps": ["auth"],
        "async": true,
      },
      { "id": "repo", "lifetime": "Scoped", "module": "Biz", "deps": ["db"] },
      {
        "id": "api",
        "lifetime": "Scoped",
        "module": "Biz",
        "deps": ["repo", "auth"],
      },
      { "id": "nonce", "lifetime": "Transient", "module": "Biz", "deps": [] },
      {
        "id": "guard",
        "lifetime": "Singleton",
        "module": "Biz",
        "deps": ["repo"],
        "fault": true,
      },
    ],
    "modules": ["Infra", "Auth", "Biz"],
  }
  spec.stringify()
}
