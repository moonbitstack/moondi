///|
test "Module::check reports missing bindings" {
  let missing : @moondi.Key[String] = @moondi.key("missing")
  let consumer : @moondi.Key[String] = @moondi.key("consumer")
  let mod_ = @moondi.di_module().provide(consumer, scope => scope[missing], deps=[
    missing.id(),
  ])
  let res : Result[Unit, Error] = Ok(mod_.check()) catch { e => Err(e) }
  assert_true(res is Err(_))
  match res {
    Err(@moondi.MissingBinding(key~, ..)) => assert_true(key.length() > 0)
    _ => fail("expected MissingBinding")
  }
}

///|
test "with_override installs a custom factory with error-aware teardown" {
  let service : @moondi.Key[String] = @moondi.key("service")
  let log : Array[String] = []
  let prod = @moondi.Container::of([
    @moondi.di_module().provide(service, _ => "prod", lifetime=Singleton),
  ])
  let test_c = prod.with_override(service, _ => "fake", lifetime=Scoped, teardown=(
    value,
    err,
  ) => {
    let tag = match err {
      Some(_) => "err"
      None => "ok"
    }
    log.push(value + ":" + tag)
  })
  assert_eq(prod.run(scope => scope[service]), "prod")
  test_c.run(scope => {
    assert_eq(scope[service], "fake")
    assert_eq(scope[service], "fake")
  })
  assert_eq(log, ["fake:ok"])
  let failed : Result[Unit, Error] = Ok(
    test_c.run(scope => {
      let _ = scope[service]
      fail("boom")
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(failed is Err(_))
  assert_eq(log, ["fake:ok", "fake:err"])
}

///|
test "try_get returns None for a missing binding" {
  let missing : @moondi.Key[String] = @moondi.key("missing")
  let container = @moondi.Container::of([])
  container.run(scope => {
    assert_true(scope.try_get(missing) is None)
    let direct : Result[String, Error] = Ok(scope[missing]) catch {
      e => Err(e)
    }
    assert_true(direct is Err(_))
  })
}
