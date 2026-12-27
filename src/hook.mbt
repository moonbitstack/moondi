///|
priv struct ErasedHook {
  name : String
  loc : SourceLoc
  run : async (Scope) -> Unit
}

///|
priv struct ErasedStopHook {
  name : String
  loc : SourceLoc
  run : async (Error?) -> Unit
}

///|
priv struct LifecycleEntry {
  name : String
  key_id : Int32?
  deps : Array[Int32]
  loc : SourceLoc
  on_start : async (Scope) -> Unit
  on_stop : async (Error?) -> Unit
}

///|
/// Open lifecycle contract for managed services participating in topological
/// startup and reverse-topological shutdown (including automatic rollback when a
/// later component fails to start).
pub(open) trait Lifecycle {
  /// Invoked during `Container::start` after all declared dependencies have started.
  async fn on_start(Self, Scope) -> Unit
  /// Invoked during `Container::stop` or startup rollback (`Some(err)` on unwind).
  async fn on_stop(Self, Error?) -> Unit
}

///|
/// Register a startup lifecycle hook executed in module order.
/// `_name` is a descriptive hook label and `hook` receives the startup scope.
#callsite(autofill(loc))
pub fn Module::on_start(
  self : Module,
  name : String,
  hook : async (Scope) -> Unit,
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  out.start_hooks.push({ name, loc, run: hook, })
  out
}

///|
/// Register a shutdown lifecycle hook executed in reverse order.
/// `_name` is a descriptive hook label and `hook` receives the optional failure cause.
#callsite(autofill(loc))
pub fn Module::on_stop(
  self : Module,
  name : String,
  hook : async (Error?) -> Unit,
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  out.stop_hooks.push({ name, loc, run: hook, })
  out
}

///|
/// Register a paired lifecycle component with explicit `on_start`, `on_stop`, and
/// dependency key ids (`deps`) for topological start ordering and reverse rollback.
#callsite(autofill(loc))
pub fn Module::lifecycle(
  self : Module,
  name : String,
  on_start~ : async (Scope) -> Unit,
  on_stop~ : async (Error?) -> Unit,
  deps~ : Array[Int32] = [],
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  out.lifecycles.push({ name, key_id: None, deps, loc, on_start, on_stop, })
  out
}

///|
fn[T : Lifecycle] Module::attach_lifecycle(
  self : Module,
  k : Key[T],
  deps : Array[Int32],
  loc : SourceLoc,
) -> Module {
  let holder : Ref[T?] = Ref(None)
  self.lifecycles.push({
    name: k.label(),
    key_id: Some(k.id),
    deps,
    loc,
    on_start: async fn(scope) {
      let inst = scope.get_async(k, loc~)
      holder.val = Some(inst)
      Lifecycle::on_start(inst, scope)
    },
    on_stop: async fn(err) {
      if holder.val is Some(inst) {
        holder.val = None
        Lifecycle::on_stop(inst, err)
      }
    },
  })
  self
}

///|
/// Register a synchronous provider whose value implements `Lifecycle`, automatically
/// wiring topological `on_start` and reverse-topological `on_stop` (with rollback).
#callsite(autofill(loc))
pub fn[T : Lifecycle] Module::provide_lifecycle(
  self : Module,
  k : Key[T],
  build : (Scope) -> T raise,
  lifetime~ : Lifetime = Singleton,
  deps~ : Array[Int32] = [],
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self
  .provide(k, build, lifetime~, deps~, teardown~, loc~)
  .attach_lifecycle(k, deps, loc)
}

///|
/// Register an asynchronous provider whose value implements `Lifecycle`, automatically
/// wiring topological `on_start` and reverse-topological `on_stop` (with rollback).
#callsite(autofill(loc))
pub fn[T : Lifecycle] Module::provide_lifecycle_async(
  self : Module,
  k : Key[T],
  build : async (Scope) -> T,
  lifetime~ : Lifetime = Singleton,
  deps~ : Array[Int32] = [],
  teardown~ : async (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self
  .provide_async(k, build, lifetime~, deps~, teardown~, loc~)
  .attach_lifecycle(k, deps, loc)
}

///|
/// Register a synchronous provider whose value implements `@moonsync.Closable`,
/// automatically wiring `Closable::close_sync` as its LIFO scope teardown hook.
#callsite(autofill(loc))
pub fn[T : @moonsync.Closable] Module::provide_closable(
  self : Module,
  k : Key[T],
  build : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  loc~ : SourceLoc,
) -> Module {
  self.provide(
    k,
    build,
    lifetime~,
    deps~,
    teardown=(val, _err) => @moonsync.Closable::close_sync(val),
    loc~,
  )
}

///|
/// Register an asynchronous provider whose value implements `@moonsync.AsyncClosable`,
/// automatically wiring `AsyncClosable::close_async` as its LIFO async teardown hook.
#callsite(autofill(loc))
pub fn[T : @moonsync.AsyncClosable] Module::provide_async_closable(
  self : Module,
  k : Key[T],
  build : async (Scope) -> T,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  loc~ : SourceLoc,
) -> Module {
  self.provide_async(
    k,
    build,
    lifetime~,
    deps~,
    teardown=async fn(val, _err) { @moonsync.AsyncClosable::close_async(val) },
    loc~,
  )
}

///|
fn topo_sort_lifecycles(
  entries : Array[LifecycleEntry],
) -> Array[LifecycleEntry] {
  let n = entries.length()
  if n <= 1 {
    return entries.copy()
  }
  let key_to_idx : Map[Int32, Int32] = Map([])
  for i in 0..<n {
    if entries[i].key_id is Some(kid) {
      key_to_idx[kid] = i
    }
  }
  let in_deg : Array[Int32] = Array::make(n, 0)
  let adj : Array[Array[Int32]] = Array::makei(n, _ => [])
  for i in 0..<n {
    for dep_id in entries[i].deps {
      if key_to_idx.get(dep_id) is Some(dep_idx) && dep_idx != i {
        adj[dep_idx].push(i)
        in_deg[i] = in_deg[i] + 1
      }
    }
  }
  let visited : Array[Bool] = Array::make(n, false)
  let ordered : Array[LifecycleEntry] = []
  let mut progress = true
  while ordered.length() < n && progress {
    progress = false
    for i in 0..<n {
      if !visited[i] && in_deg[i] == 0 {
        visited[i] = true
        ordered.push(entries[i])
        for nxt in adj[i] {
          in_deg[nxt] = in_deg[nxt] - 1
        }
        progress = true
        break
      }
    }
  }
  for i in 0..<n {
    if !visited[i] {
      ordered.push(entries[i])
    }
  }
  ordered
}

///|
async fn run_hook_with_timeout(
  timeout_ms : Int32,
  hook_name : String,
  is_start : Bool,
  loc : SourceLoc,
  body : async () -> Unit,
) -> Unit {
  if timeout_ms <= 0 {
    body()
  } else {
    let err : Error = if is_start {
      StartTimeout(hook=hook_name, timeout_ms~, loc~)
    } else {
      StopTimeout(hook=hook_name, timeout_ms~, loc~)
    }
    @async.with_timeout(timeout_ms, body, error=err)
  }
}

///|
/// Synchronous RAII closing of a `Scope`, enabling `@moonsync.with_resource`.
pub impl @moonsync.Closable for Scope with fn close_sync(self) {
  self.close()
}

///|
/// Asynchronous RAII closing of a `Scope`, enabling `@moonsync.with_resource_async`.
pub impl @moonsync.AsyncClosable for Scope with fn close_async(self) {
  self.close_async_inner(None)
}

///|
/// Synchronous RAII closing of a `Container`'s singleton teardowns, enabling
/// `@moonsync.with_resource`.
pub impl @moonsync.Closable for Container with fn close_sync(self) {
  self.close_sync_teardowns(None)
}

///|
/// Asynchronous RAII shutdown of a `Container`, enabling `@moonsync.with_resource_async`.
pub impl @moonsync.AsyncClosable for Container with fn close_async(self) {
  self.stop()
}
