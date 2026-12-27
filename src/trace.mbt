///|
/// Open observability hook for service resolution, cache hits, build latency, and teardown.
///
/// When no hook is mounted on a `Container`, resolution takes the direct path with
/// zero extra allocations.
pub(open) trait ResolveHook {
  /// Called before resolving `key` with its declared `lifetime`.
  fn on_resolve(Self, key~ : String, lifetime~ : Lifetime) -> Unit = _
  /// Called when `key` is served from cache without running its provider.
  fn on_cache_hit(Self, key~ : String, lifetime~ : Lifetime) -> Unit = _
  /// Called after `key` is constructed and decorated, reporting elapsed microseconds.
  fn on_built(Self, key~ : String, lifetime~ : Lifetime, elapsed_us~ : Int64) -> Unit = _
  /// Called after `key` completes teardown (`failed` is `true` when unwinding an error).
  fn on_teardown(Self, key~ : String, failed~ : Bool) -> Unit = _
}

///|
impl ResolveHook with fn on_resolve(_self, key~, lifetime~) {
  ignore(key)
  ignore(lifetime)
}

///|
impl ResolveHook with fn on_cache_hit(_self, key~, lifetime~) {
  ignore(key)
  ignore(lifetime)
}

///|
impl ResolveHook with fn on_built(_self, key~, lifetime~, elapsed_us~) {
  ignore(key)
  ignore(lifetime)
  ignore(elapsed_us)
}

///|
impl ResolveHook with fn on_teardown(_self, key~, failed~) {
  ignore(key)
  ignore(failed)
}

///|
fn trace_now_us(clock : &@moonsync.Clock?) -> Int64 {
  match clock {
    Some(c) => c.now_ns() / 1000L
    None => @async.now() * 1000L
  }
}

///|
fn trace_resolve(
  hook : &ResolveHook?,
  key : String,
  lifetime : Lifetime,
) -> Unit {
  if hook is Some(h) {
    h.on_resolve(key~, lifetime~)
  }
}

///|
fn trace_cache_hit(
  hook : &ResolveHook?,
  key : String,
  lifetime : Lifetime,
) -> Unit {
  if hook is Some(h) {
    h.on_cache_hit(key~, lifetime~)
  }
}

///|
fn trace_built(
  hook : &ResolveHook?,
  clock : &@moonsync.Clock?,
  key : String,
  lifetime : Lifetime,
  start_us : Int64,
) -> Unit {
  if hook is Some(h) {
    let elapsed = trace_now_us(clock) - start_us
    let elapsed_us = if elapsed < 0L { 0L } else { elapsed }
    h.on_built(key~, lifetime~, elapsed_us~)
  }
}

///|
fn wrap_sync_teardown(
  hook : &ResolveHook?,
  key : String,
  td : (Error?) -> Unit,
) -> (Error?) -> Unit {
  match hook {
    None => td
    Some(h) =>
      fn(err : Error?) {
        td(err)
        h.on_teardown(key~, failed=err is Some(_))
      }
  }
}

///|
fn wrap_async_teardown(
  hook : &ResolveHook?,
  key : String,
  td : async (Error?) -> Unit,
) -> async (Error?) -> Unit {
  match hook {
    None => td
    Some(h) =>
      async fn(err : Error?) {
        td(err)
        h.on_teardown(key~, failed=err is Some(_))
      }
  }
}
