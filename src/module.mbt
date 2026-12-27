///|
/// Synchronous dependency provider with optional error-aware teardown.
/// `lifetime` controls caching, `deps` lists declared dependency key labels, `build`
/// constructs the value from a scope, and `teardown` releases it with the scope outcome.
pub(all) struct Provider[T] {
  lifetime : Lifetime
  deps : Array[String]
  build : (Scope) -> T raise
  teardown : (T, Error?) -> Unit
}

///|
/// Asynchronous dependency provider with optional error-aware teardown.
/// `lifetime` controls caching, `deps` lists declared dependency key labels, `build`
/// constructs the value asynchronously, and `teardown` releases it with the scope outcome.
pub(all) struct AsyncProvider[T] {
  lifetime : Lifetime
  deps : Array[String]
  build : async (Scope) -> T
  teardown : async (T, Error?) -> Unit
}

///|
priv struct ErasedBinding {
  key_id : Int32
  label : String
  lifetime : Lifetime
  deps : Array[Int32]
  loc : SourceLoc
  is_fallback : Bool
  build_sync : (Scope) -> (() -> Unit, (Error?) -> Unit) raise
  build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit)
}

///|
/// Declarative dependency injection module supporting `+` composition and static validation.
/// Modules hold providers, decorators, multi-binding contributions, and lifecycle hooks.
struct Module {
  bindings : Map[Int32, ErasedBinding]
  order : Array[Int32]
  decorators : Map[Int32, Array[ErasedDecorator]]
  set_items : Map[Int32, Array[ErasedMultiItem]]
  map_items : Map[Int32, Array[ErasedMultiItem]]
  start_hooks : Array[ErasedHook]
  stop_hooks : Array[ErasedStopHook]
  lifecycles : Array[LifecycleEntry]
  roots : Array[Int32]
}

///|
/// Create an empty DI module.
pub fn Module::new() -> Module {
  {
    bindings: Map([]),
    order: [],
    decorators: Map([]),
    set_items: Map([]),
    map_items: Map([]),
    start_hooks: [],
    stop_hooks: [],
    lifecycles: [],
    roots: [],
  }
}

///|
/// Create an empty DI module (free function form).
pub fn di_module() -> Module {
  Module::new()
}

///|
fn Module::clone(self : Module) -> Module {
  let bindings = Map([])
  for k, v in self.bindings {
    bindings[k] = v
  }
  let decorators = Map([])
  merge_map_arrays(decorators, self.decorators)
  let set_items = Map([])
  merge_map_arrays(set_items, self.set_items)
  let map_items = Map([])
  merge_map_arrays(map_items, self.map_items)
  {
    bindings,
    order: self.order.copy(),
    decorators,
    set_items,
    map_items,
    start_hooks: self.start_hooks.copy(),
    stop_hooks: self.stop_hooks.copy(),
    lifecycles: self.lifecycles.copy(),
    roots: self.roots.copy(),
  }
}

///|
/// Compose two modules into a new module; later bindings override earlier ones for the same key.
/// `self` is the left module, `other` is appended on the right; both are left unchanged.
///
/// Conditional fallback bindings registered via `try_provide` or `try_provide_async` never
/// overwrite an explicit binding regardless of composition order (`user + defaults` or
/// `defaults + user`).
pub impl Add for Module with fn add(self, other) {
  let out = self.clone()
  for id in other.order {
    guard other.bindings.get(id) is Some(incoming) else { continue }
    if !out.bindings.contains(id) {
      out.order.push(id)
      out.bindings[id] = incoming
    } else if !incoming.is_fallback {
      out.bindings[id] = incoming
    }
  }
  merge_map_arrays(out.decorators, other.decorators)
  merge_map_arrays(out.set_items, other.set_items)
  merge_map_arrays(out.map_items, other.map_items)
  for h in other.start_hooks {
    out.start_hooks.push(h)
  }
  for h in other.stop_hooks {
    out.stop_hooks.push(h)
  }
  for lc in other.lifecycles {
    out.lifecycles.push(lc)
  }
  for r in other.roots {
    if !out.roots.contains(r) {
      out.roots.push(r)
    }
  }
  out
}

///|
fn[T] make_sync_binding(
  k : Key[T],
  lifetime : Lifetime,
  deps : Array[Int32],
  build : (Scope) -> T raise,
  teardown : (T, Error?) -> Unit,
  loc : SourceLoc,
  is_fallback~ : Bool = false,
) -> ErasedBinding {
  let build_sync = fn(scope : Scope) -> (() -> Unit, (Error?) -> Unit) raise {
    let val = build(scope)
    (fn() { k.slot.val = Some(val) }, fn(err) { teardown(val, err) })
  }
  let build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit) = scope => {
    let val = build(scope)
    (fn() { k.slot.val = Some(val) }, err => teardown(val, err))
  }
  {
    key_id: k.id,
    label: k.label(),
    lifetime,
    deps,
    loc,
    is_fallback,
    build_sync,
    build_async,
  }
}

///|
fn[T] make_async_binding(
  k : Key[T],
  lifetime : Lifetime,
  deps : Array[Int32],
  build : async (Scope) -> T,
  teardown : async (T, Error?) -> Unit,
  loc : SourceLoc,
  is_fallback~ : Bool = false,
) -> ErasedBinding {
  let label = k.label()
  let build_sync = fn(_scope : Scope) -> (() -> Unit, (Error?) -> Unit) raise {
    raise AsyncInSyncResolve(key=label, loc~)
  }
  let build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit) = scope => {
    let val = build(scope)
    (fn() { k.slot.val = Some(val) }, err => teardown(val, err))
  }
  {
    key_id: k.id,
    label,
    lifetime,
    deps,
    loc,
    is_fallback,
    build_sync,
    build_async,
  }
}

///|
fn Module::put_binding(self : Module, b : ErasedBinding) -> Module {
  let out = self.clone()
  if b.is_fallback && out.bindings.contains(b.key_id) {
    return out
  }
  if !out.bindings.contains(b.key_id) {
    out.order.push(b.key_id)
  }
  out.bindings[b.key_id] = b
  out
}

///|
/// Register a synchronous provider on this module.
/// `k` is the target key, `build` constructs the value from a scope, `lifetime` selects
/// caching (default `Scoped`), `deps` declares dependency key ids for static checks, and
/// `teardown` runs when the owning scope closes. Returns a new module.
#callsite(autofill(loc))
pub fn[T] Module::provide(
  self : Module,
  k : Key[T],
  build : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self.put_binding(make_sync_binding(k, lifetime, deps, build, teardown, loc))
}

///|
/// Register a conditional synchronous fallback provider that only takes effect if `k`
/// has no explicit binding. Never overwrites an explicit `provide` regardless of `+` order.
#callsite(autofill(loc))
pub fn[T] Module::try_provide(
  self : Module,
  k : Key[T],
  build : (Scope) -> T raise,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self.put_binding(
    make_sync_binding(k, lifetime, deps, build, teardown, loc, is_fallback=true),
  )
}

///|
/// Register an asynchronous provider on this module.
/// `k` is the target key, `build` constructs the value asynchronously, `lifetime` selects
/// caching (default `Scoped`), `deps` declares dependency key ids for static checks, and
/// `teardown` runs asynchronously when the owning scope closes. Returns a new module.
#callsite(autofill(loc))
pub fn[T] Module::provide_async(
  self : Module,
  k : Key[T],
  build : async (Scope) -> T,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  teardown~ : async (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self.put_binding(make_async_binding(k, lifetime, deps, build, teardown, loc))
}

///|
/// Register a conditional asynchronous fallback provider that only takes effect if `k`
/// has no explicit binding. Never overwrites an explicit `provide` or `provide_async`
/// regardless of `+` composition order.
#callsite(autofill(loc))
pub fn[T] Module::try_provide_async(
  self : Module,
  k : Key[T],
  build : async (Scope) -> T,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  teardown~ : async (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  self.put_binding(
    make_async_binding(
      k,
      lifetime,
      deps,
      build,
      teardown,
      loc,
      is_fallback=true,
    ),
  )
}

///|
/// Mark `k` as an explicit root entry point for dead-binding reachability in `Module::check_all`.
pub fn[T] Module::mark_root(self : Module, k : Key[T]) -> Module {
  let out = self.clone()
  if !out.roots.contains(k.id) {
    out.roots.push(k.id)
  }
  out
}
