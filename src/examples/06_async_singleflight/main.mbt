///|
async fn main {
  let builds : Ref[Int32] = { val: 0, }
  let client_key : @moondi.Key[String] = @moondi.key("async_client")
  let mod_ = @moondi.di_module().provide_async(
    client_key,
    _ => {
      builds.val = builds.val + 1
      @async.sleep(5)
      "client-v1"
    },
    lifetime=Scoped,
  )
  let container = @moondi.Container::of([mod_])
  container.run_async(scope => {
    let results = @async.all([
      () => scope.get_async(client_key),
      () => scope.get_async(client_key),
      () => scope.get_async(client_key),
    ])
    println(
      "moondi 06_async_singleflight: builds=\{builds.val} results=\{results.length()}",
    )
  })
}
