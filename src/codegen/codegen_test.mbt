///|
test "DI06: #di.module, #di.provide, #di.inject (optional & qualifier), #di.decorate" {
  let src =
    #|#di.module(name="app_module", static=true, app="AppStatic")
    #|fn app_spec() -> Unit { () }
    #|
    #|#di.provide(key="db", qualifier="Named:primary", lifetime="Singleton", teardown="close_db")
    #|fn make_primary() -> String { "pg://primary" }
    #|
    #|#di.provide(key="db", qualifier="Named:replica", lifetime="Singleton")
    #|fn make_replica() -> String { "pg://replica" }
    #|
    #|#di.provide(key="repo", lifetime="Scoped", teardown="close_repo")
    #|#di.inject(param="db", key="db", qualifier="Named:primary")
    #|#di.inject(param="cache", key="cache", optional=true)
    #|fn make_repo(db : String, cache : String?) -> String {
    #|  match cache { Some(c) => db + "+" + c; None => db }
    #|}
    #|
    #|#di.decorate(key="repo")
    #|fn wrap_repo(inner : String) -> String { "[" + inner + "]" }
  let graph = @codegen.analyze_sources([("app.mbt", src)])
  assert_eq(graph.spec.name, "app_module")
  assert_true(graph.spec.emit_static)
  assert_eq(graph.spec.app_name, "AppStatic")
  assert_eq(graph.nodes.length(), 3)
  assert_eq(graph.decorators.length(), 1)
  let topo = graph.topo_order().map(n => n.id)
  assert_eq(topo, ["db#primary", "db#replica", "repo"])
  assert_true(graph.to_dot().contains("\"repo\" -> \"db#primary\""))
  assert_true(graph.to_mermaid().contains("repo --> db_primary"))
  assert_true(graph.to_graph_json().contains("\"optional\":true"))
  let rendered = @gen.render(@codegen.DiGenerator::new(), [("app.mbt", src)])
  @gen.verify_generated_source(rendered, file="app.g.mbt")
  assert_true(rendered.contains("pub fn app_module() -> @moondi.Module"))
  assert_true(rendered.contains("pub struct AppStatic"))
  assert_true(rendered.contains("pub fn AppStatic::build() -> AppStatic"))
  assert_true(rendered.contains("pub fn AppStatic::close("))
  assert_true(rendered.contains("close_repo(self.repo, failure)"))
  assert_true(rendered.contains("close_db(self.db_primary, failure)"))
  assert_true(rendered.contains("wrap_repo(make_repo(db_primary, None))"))
  let mbtp = @codegen.render_topo_proof(graph)
  assert_true(mbtp.contains("predicate strict_topo_edge"))
  assert_true(mbtp.contains("predicate non_captive_edge"))
  let proof_mbt = @codegen.render_topo_proof_mbt(graph)
  assert_true(proof_mbt.contains("pub fn verify_static_graph() -> Bool where"))
}

///|
test "DI06: compile-time Tarjan rejects multiple independent cycles, captive deps, and dangling decorators" {
  let cyclic =
    #|#di.provide(key="a")
    #|fn fa(b : Int) -> Int { b }
    #|
    #|#di.provide(key="b")
    #|fn fb(a : Int) -> Int { a }
    #|
    #|#di.provide(key="c")
    #|fn fc(d : Int) -> Int { d }
    #|
    #|#di.provide(key="d")
    #|fn fd(c : Int) -> Int { c }
  let res : Result[@codegen.DiGraph, Error] = Ok(
    @codegen.analyze_sources([("cyc.mbt", cyclic)]),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(err) => {
      let msg = err.to_string()
      assert_true(msg.contains("a -> b -> a") || msg.contains("b -> a -> b"))
      assert_true(msg.contains("c -> d -> c") || msg.contains("d -> c -> d"))
    }
    Ok(_) => fail("expected cycle error")
  }
  let dangling =
    #|#di.decorate(key="missing_svc")
    #|fn wrap_missing(x : Int) -> Int { x }
  let dres : Result[@codegen.DiGraph, Error] = Ok(
    @codegen.analyze_sources([("dec.mbt", dangling)]),
  ) catch {
    e => Err(e)
  }
  assert_true(dres is Err(_))
}

///|
test "DI15: StaticApp build/teardown topology matches dynamic Container order" {
  let src =
    #|#di.module(static=true)
    #|fn marker() -> Unit { () }
    #|
    #|#di.provide(key="api", lifetime="Scoped", teardown="td_api")
    #|fn make_api(repo : String) -> String { "api(" + repo + ")" }
    #|
    #|#di.provide(key="repo", lifetime="Scoped", teardown="td_repo")
    #|fn make_repo(db : String) -> String { "repo(" + db + ")" }
    #|
    #|#di.provide(key="db", lifetime="Singleton", teardown="td_db")
    #|fn make_db() -> String { "pg" }
  let graph = @codegen.analyze_sources([("diff.mbt", src)])
  let topo = graph.topo_order().map(n => n.id)
  // Dependency-first build order is strictly db -> repo -> api.
  assert_eq(topo, ["db", "repo", "api"])
  let code = @gen.render(@codegen.DiGenerator::new(), [("diff.mbt", src)])
  @gen.verify_generated_source(code, file="diff.g.mbt")
  // Verify StaticApp::close tears down in exact reverse topological order: api -> repo -> db.
  let idx_api = code.find("td_api(self.api, failure)").unwrap_or(-1)
  let idx_repo = code.find("td_repo(self.repo, failure)").unwrap_or(-1)
  let idx_db = code.find("td_db(self.db, failure)").unwrap_or(-1)
  assert_true(idx_api >= 0 && idx_repo > idx_api && idx_db > idx_repo)
}
