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
struct Container {
  mod : Module
  config : ContainerConfig
  hook : &ResolveHook?
  clock : &@moonsync.Clock?
  overrides : Map[Int32, ErasedBinding]
  override_policies : Map[Int32, OverridePolicy]
  singletons : Map[Int32, CachedEntry]
  singleton_in_flight : Map[Int32, InFlightEntry]
  singleton_teardowns : Array[(Error?) -> Unit]
  singleton_async_teardowns : Array[async (Error?) -> Unit]
  started_lifecycles : Array[LifecycleEntry]
}

///|
/// Build and statically validate a container from an array of modules.
/// `modules` are merged in order; raises `DiError` if the merged graph is invalid.
pub fn Container::of(modules : Array[Module]) -> Container raise DiError {
  Container::of_with(modules)
}

///|
/// Build a container with explicit `@moonknob` `ContainerConfig` governance knobs,
/// optional `ResolveHook` tracer, and optional `@moonsync.Clock` for deterministic timing.
#callsite(autofill(loc))
pub fn Container::of_with(
  modules : Array[Module],
  config? : ContainerConfig,
  start_timeout_ms? : Int32,
  stop_timeout_ms? : Int32,
  strict_check? : Bool,
  allow_override? : Bool,
  max_depth? : Int32,
  hook? : &ResolveHook,
  clock? : &@moonsync.Clock,
  loc~ : SourceLoc,
) -> Container raise DiError {
  let cfg = ContainerConfig::resolve(
    config?,
    start_timeout_ms?,
    stop_timeout_ms?,
    strict_check?,
    allow_override?,
    max_depth?,
    loc~,
  )
  let mut merged = Module::new()
  for m in modules {
    merged = merged + m
  }
  if cfg.strict_check {
    merged.check()
  }
  {
    mod: merged,
    config: cfg,
    hook,
    clock,
    overrides: Map([]),
    override_policies: Map([]),
    singletons: Map([]),
    singleton_in_flight: Map([]),
    singleton_teardowns: [],
    singleton_async_teardowns: [],
    started_lifecycles: [],
  }
}

///|
/// Return the resolved `ContainerConfig` governing this container.
pub fn Container::config(self : Container) -> ContainerConfig {
  self.config
}

///|
fn Container::clone_fresh(self : Container) -> Container {
  let overrides = Map([])
  for k, v in self.overrides {
    overrides[k] = v
  }
  let override_policies = Map([])
  for k, v in self.override_policies {
    override_policies[k] = v
  }
  {
    mod: self.mod,
    config: self.config,
    hook: self.hook,
    clock: self.clock,
    overrides,
    override_policies,
    singletons: Map([]),
    singleton_in_flight: Map([]),
    singleton_teardowns: [],
    singleton_async_teardowns: [],
    started_lifecycles: [],
  }
}

///|
/// Return a fresh container copy with `hook` mounted as its `ResolveHook`.
pub fn Container::with_hook(self : Container, hook : &ResolveHook) -> Container {
  let out = self.clone_fresh()
  { ..out, hook: Some(hook), }
}

///|
/// Return a fresh container copy using `clock` to measure build timings for `ResolveHook`.
pub fn Container::with_clock(
  self : Container,
  clock : &@moonsync.Clock,
) -> Container {
  let out = self.clone_fresh()
  { ..out, clock: Some(clock), }
}

///|
/// Return a container with `k` overridden by a custom factory (ideal for test doubles).
/// `k` is the overridden key, `fake` builds the replacement from a scope, `lifetime`
/// controls its caching, and `teardown` receives the scope outcome. Returns a fresh container.
///
/// Pass `policy=KeepDecorators` to compose module decorators on top of the override.
#callsite(autofill(loc))
pub fn[T] Container::with_override(
  self : Container,
  k : Key[T],
  fake : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  policy~ : OverridePolicy = BypassDecorators,
  loc~ : SourceLoc,
) -> Container {
  let out = self.clone_fresh()
  if !self.config.allow_override {
    let label = k.label()
    out.overrides[k.id] = {
      key_id: k.id,
      label,
      lifetime,
      deps: [],
      loc,
      is_fallback: false,
      build_sync: _s => raise OverrideForbidden(key=label, loc~),
      build_async: _s => raise OverrideForbidden(key=label, loc~),
    }
    return out
  }
  out.overrides[k.id] = make_sync_binding(k, lifetime, [], fake, teardown, loc)
  out.override_policies[k.id] = policy
  out
}

///|
/// Checked variant of `with_override` that raises `OverrideForbidden` immediately when
/// `ContainerConfig.allow_override` is `false`.
#callsite(autofill(loc))
pub fn[T] Container::try_with_override(
  self : Container,
  k : Key[T],
  fake : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  policy~ : OverridePolicy = BypassDecorators,
  loc~ : SourceLoc,
) -> Container raise DiError {
  if !self.config.allow_override {
    raise OverrideForbidden(key=k.label(), loc~)
  }
  self.with_override(k, fake, lifetime~, teardown~, policy~, loc~)
}

///|
/// Return a container with `k` bound to a fixed constant value.
/// `k` is the overridden key and `val` is returned on every resolution. Returns a fresh container.
///
/// Pass `policy=KeepDecorators` to keep module decorators active around the constant value.
#callsite(autofill(loc))
pub fn[T] Container::with_value(
  self : Container,
  k : Key[T],
  val : T,
  policy~ : OverridePolicy = BypassDecorators,
  loc~ : SourceLoc,
) -> Container {
  self.with_override(k, _ => val, lifetime=Singleton, policy~, loc~)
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
fn Container::should_decorate(self : Container, key_id : Int32) -> Bool {
  if !self.overrides.contains(key_id) {
    return true
  }
  match self.override_policies.get(key_id) {
    Some(KeepDecorators) => true
    _ => false
  }
}

///|
fn Container::close_sync_teardowns(self : Container, failure : Error?) -> Unit {
  for i = self.singleton_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.singleton_teardowns[i](failure)
  }
  self.singleton_teardowns.clear()
}

///|
async fn Container::rollback_started(self : Container, err : Error) -> Unit {
  let stop_ms = self.config.stop_timeout_ms
  for i = self.started_lifecycles.length() - 1; i >= 0; i = i - 1 {
    let lc = self.started_lifecycles[i]
    run_hook_with_timeout(stop_ms, lc.name, false, lc.loc, async fn() {
      (lc.on_stop)(Some(err))
    }) catch {
      _ => ()
    }
  }
  self.started_lifecycles.clear()
}

///|
fn wrap_hook_error(phase : String, key : String, err : Error) -> Error {
  match err {
    MissingBinding(..)
    | CircularDependency(..)
    | CaptiveDependency(..)
    | AsyncInSyncResolve(..)
    | HookFailed(..)
    | StartTimeout(..)
    | StopTimeout(..)
    | MaxDepthExceeded(..)
    | OverrideForbidden(..)
    | ScopeRankMismatch(..) => err
    _ => HookFailed(phase~, key~, cause=err)
  }
}

///|
/// Run all registered `on_start` hooks in order inside a startup scope.
/// The startup scope is closed afterwards; hook failures are propagated.
///
/// Paired `Lifecycle` components run in dependency topological order; if component `k`
/// fails or exceeds `start_timeout_ms`, components `0..k-1` are automatically rolled back
/// in reverse order with `on_stop(Some(err))` and remaining components never start.
pub async fn Container::start(self : Container) -> Unit {
  let scope = self.open_scope()
  let start_ms = self.config.start_timeout_ms
  let ordered = topo_sort_lifecycles(self.mod.lifecycles)
  let mut caught : Error? = None
  for lc in ordered {
    run_hook_with_timeout(start_ms, lc.name, true, lc.loc, async fn() {
      (lc.on_start)(scope)
    }) catch {
      err => {
        caught = Some(wrap_hook_error("on_start", lc.name, err))
        break
      }
    }
    self.started_lifecycles.push(lc)
  }
  if caught is None {
    for h in self.mod.start_hooks {
      run_hook_with_timeout(start_ms, h.name, true, h.loc, async fn() {
        (h.run)(scope)
      }) catch {
        err => {
          caught = Some(wrap_hook_error("on_start", h.name, err))
          break
        }
      }
    }
  }
  if caught is Some(err) {
    self.rollback_started(err)
    scope.close_async(failure=err)
    raise err
  }
  scope.close_async()
}

///|
/// Run all `on_stop` hooks and singleton teardowns in reverse (LIFO) order.
/// `failure` is forwarded to `on_stop` hooks and teardowns so they can distinguish
/// a clean shutdown (`None`) from an unwind (`Some(error)`).
pub async fn Container::stop(self : Container, failure? : Error) -> Unit {
  let stop_ms = self.config.stop_timeout_ms
  for i = self.mod.stop_hooks.length() - 1; i >= 0; i = i - 1 {
    let h = self.mod.stop_hooks[i]
    run_hook_with_timeout(stop_ms, h.name, false, h.loc, async fn() {
      (h.run)(failure)
    })
  }
  for i = self.started_lifecycles.length() - 1; i >= 0; i = i - 1 {
    let lc = self.started_lifecycles[i]
    run_hook_with_timeout(stop_ms, lc.name, false, lc.loc, async fn() {
      (lc.on_stop)(failure)
    })
  }
  self.started_lifecycles.clear()
  for i = self.singleton_async_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.singleton_async_teardowns[i](failure)
  }
  self.singleton_async_teardowns.clear()
  self.close_sync_teardowns(failure)
}

///|
/// Open a new request/task/test-case dependency scope.
/// The caller owns the scope and must call `close` or `close_async`.
///
/// Optional `rank` sets the scope hierarchy level (default `1`, matching `Scoped`).
pub fn Container::open_scope(self : Container, rank~ : Int32 = 1) -> Scope {
  {
    container: self,
    parent: None,
    rank,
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
