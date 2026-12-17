///|
priv struct CachedEntry {
  deliver : () -> Unit
}

///|
priv struct InFlightEntry {
  mut done : Bool
  mut deliver : (() -> Unit)?
  mut err : Error?
}

///|
/// Compiled dependency container managing singleton cache, test overrides, and lifecycle hooks.
/// Construct it with `Container::of`, run work in fresh scopes or `run`/`run_async`,
/// and drive startup/shutdown with `start`/`stop`.
pub struct Container {
  priv mod : Module
  priv overrides : Map[Int32, ErasedBinding]
  priv singletons : Map[Int32, CachedEntry]
  priv singleton_in_flight : Map[Int32, InFlightEntry]
  priv singleton_teardowns : Array[(Error?) -> Unit]
  priv singleton_async_teardowns : Array[async (Error?) -> Unit]
}

///|
/// Build and statically validate a container from an array of modules.
/// `modules` are merged in order; raises `DiError` if the merged graph is invalid.
pub fn Container::of(modules : Array[Module]) -> Container raise DiError {
  let mut merged = Module::new()
  for m in modules {
    merged = merged + m
  }
  merged.check()
  {
    mod: merged,
    overrides: Map([]),
    singletons: Map([]),
    singleton_in_flight: Map([]),
    singleton_teardowns: [],
    singleton_async_teardowns: [],
  }
}

///|
fn Container::clone_for_override(self : Container) -> Container {
  let overrides = Map([])
  for k, v in self.overrides {
    overrides[k] = v
  }
  // Overrides start with a fresh singleton cache so fakes replace real singletons cleanly.
  {
    mod: self.mod,
    overrides,
    singletons: Map([]),
    singleton_in_flight: Map([]),
    singleton_teardowns: [],
    singleton_async_teardowns: [],
  }
}

///|
/// Return a container with `k` overridden by a custom factory (ideal for test doubles).
/// `k` is the overridden key, `fake` builds the replacement from a scope, `lifetime`
/// controls its caching, and `teardown` receives the scope outcome. Returns a fresh container.
#callsite(autofill(loc))
pub fn[T] Container::with_override(
  self : Container,
  k : Key[T],
  fake : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Container {
  let out = self.clone_for_override()
  out.overrides[k.id] = make_sync_binding(k, lifetime, [], fake, teardown, loc)
  out
}

///|
/// Return a container with `k` bound to a fixed constant value.
/// `k` is the overridden key and `val` is returned on every resolution. Returns a fresh container.
#callsite(autofill(loc))
pub fn[T] Container::with_value(
  self : Container,
  k : Key[T],
  val : T,
  loc~ : SourceLoc,
) -> Container {
  self.with_override(k, _ => val, lifetime=Singleton, loc~)
}

///|
fn Container::resolve_binding(
  self : Container,
  key_id : Int32,
) -> ErasedBinding? {
  match self.overrides.get(key_id) {
    Some(b) => Some(b)
    None => self.mod.bindings.get(key_id)
  }
}

///|
/// Run all registered `on_start` hooks in order inside a startup scope.
/// The startup scope is closed afterwards; hook failures are propagated.
pub async fn Container::start(self : Container) -> Unit {
  let scope = self.open_scope()
  let mut caught : Error? = None
  for h in self.mod.start_hooks {
    (h.run)(scope) catch {
      err => {
        caught = Some(err)
        break
      }
    }
  }
  scope.close_async(failure?=caught)
  if caught is Some(err) {
    raise err
  }
}

///|
/// Run all `on_stop` hooks and singleton teardowns in reverse (LIFO) order.
/// `failure` is forwarded to `on_stop` hooks and teardowns so they can distinguish
/// a clean shutdown (`None`) from an unwind (`Some(error)`).
pub async fn Container::stop(self : Container, failure? : Error) -> Unit {
  for i = self.mod.stop_hooks.length() - 1; i >= 0; i = i - 1 {
    (self.mod.stop_hooks[i].run)(failure)
  }
  for i = self.singleton_async_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.singleton_async_teardowns[i](failure)
  }
  self.singleton_async_teardowns.clear()
  for i = self.singleton_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.singleton_teardowns[i](failure)
  }
  self.singleton_teardowns.clear()
}

///|
/// Open a new request/task/test-case dependency scope.
/// The caller owns the scope and must call `close` or `close_async`.
pub fn Container::open_scope(self : Container) -> Scope {
  {
    container: self,
    cache: Map([]),
    in_flight: Map([]),
    building: [],
    teardowns: [],
    async_teardowns: [],
  }
}

///|
/// Run a synchronous function inside a fresh scope and automatically tear down in LIFO order.
/// `body` receives the scope; teardown receives `Some(error)` if `body` raises.
pub fn[R] Container::run(
  self : Container,
  body : (Scope) -> R raise,
) -> R raise {
  let scope = self.open_scope()
  let outcome : Result[R, Error] = Ok(body(scope)) catch { err => Err(err) }
  match outcome {
    Ok(v) => {
      scope.close()
      v
    }
    Err(err) => {
      scope.close(failure=err)
      raise err
    }
  }
}

///|
/// Run an asynchronous function inside a fresh scope and automatically tear down in LIFO order.
/// `body` receives the scope; teardown receives `Some(error)` if `body` raises.
pub async fn[R] Container::run_async(
  self : Container,
  body : async (Scope) -> R,
) -> R {
  let scope = self.open_scope()
  let outcome : Result[R, Error] = Ok(body(scope)) catch { err => Err(err) }
  match outcome {
    Ok(v) => {
      scope.close_async()
      v
    }
    Err(err) => {
      scope.close_async(failure=err)
      raise err
    }
  }
}
