///|
test "di codegen validates and emits Module wiring" {
  let src =
    #|#di.provide(key="db", lifetime="Singleton")
    #|fn make_db() -> String { "sqlite://:memory:" }
    #|
    #|#di.provide(key="repo", lifetime="Scoped")
    #|fn make_repo(db : String) -> Int { db.length() }
  let code = @gen.render(DiGenerator::{ }, [("app.mbt", src)])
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
    @gen.render(DiGenerator::{ }, [("bad.mbt", src)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
}
