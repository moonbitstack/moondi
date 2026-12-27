///|
test "di codegen validates and emits Module wiring" {
  let src =
    #|#di.provide(key="db", lifetime="Singleton")
    #|fn make_db() -> String { "sqlite://:memory:" }
    #|
    #|#di.provide(key="repo", lifetime="Scoped")
    #|fn make_repo(db : String) -> Int { db.length() }
  let code = @gen.render(@codegen.DiGenerator::new(), [("app.mbt", src)])
  assert_true(code.contains("db_key"))
  assert_true(code.contains("repo_key"))
  assert_true(code.contains("generated_module"))
}

///|
test "di codegen rejects captive dependency at compile time" {
  let src =
    #|#di.provide(key="req", lifetime="Scoped")
    #|fn make_req() -> Int { 1 }
    #|
    #|#di.provide(key="app", lifetime="Singleton")
    #|fn make_app(req : Int) -> Int { req }
  let res : Result[String, Error] = Ok(
    @gen.render(@codegen.DiGenerator::new(), [("bad.mbt", src)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
}

///|
test "cmd/di CLI spec parses --dump-dot, --dump-mermaid, --dump-json, --check" {
  let spec = build_spec()
  match
    spec.parse([
      "--dump-dot", "--dump-mermaid", "--dump-json", "--check", "app.mbt",
    ]) {
    Run(res) => {
      assert_true(res.flag("dump_dot"))
      assert_true(res.flag("dump_mermaid"))
      assert_true(res.flag("dump_json"))
      assert_true(res.flag("check"))
      assert_eq(res.get_strings("inputs").to_owned(), ["app.mbt"])
    }
    _ => fail("expected Run outcome")
  }
}
