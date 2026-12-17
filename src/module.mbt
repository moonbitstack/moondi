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
/// Isomorphic service decorator wrapping a built instance before caching.
/// Receives the raw value and the active scope, and returns the decorated value.
pub type Decorator[T] = (T, Scope) -> T raise

///|
priv struct ErasedBinding {
  key_id : Int32
  label : String
  lifetime : Lifetime
  deps : Array[Int32]
  loc : SourceLoc
  build_sync : (Scope) -> (() -> Unit, (Error?) -> Unit) raise
  build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit)
}

///|
priv struct ErasedHook {
  run : async (Scope) -> Unit
}

///|
priv struct ErasedStopHook {
  run : async (Error?) -> Unit
}

///|
/// Declarative dependency injection module supporting `+` composition and static validation.
/// Modules hold providers, decorators, multi-binding contributions, and lifecycle hooks.
pub struct Module {
  priv bindings : Map[Int32, ErasedBinding]
  priv order : Array[Int32]
  priv decorators : Map[Int32, Array[(Scope, () -> Unit) -> (() -> Unit) raise]]
  priv set_items : Map[Int32, Array[(Scope) -> Unit raise]]
  priv map_items : Map[Int32, Array[(Scope) -> Unit raise]]
  priv start_hooks : Array[ErasedHook]
  priv stop_hooks : Array[ErasedStopHook]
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
  for k, v in self.decorators {
    decorators[k] = v.copy()
  }
  let set_items = Map([])
  for k, v in self.set_items {
    set_items[k] = v.copy()
  }
  let map_items = Map([])
  for k, v in self.map_items {
    map_items[k] = v.copy()
  }
  {
    bindings,
    order: self.order.copy(),
    decorators,
    set_items,
    map_items,
    start_hooks: self.start_hooks.copy(),
    stop_hooks: self.stop_hooks.copy(),
  }
}

///|
/// Compose two modules into a new module; later bindings override earlier ones for the same key.
/// `self` is the left module, `other` is appended on the right; both are left unchanged.
pub impl Add for Module with fn add(self, other) {
  let out = self.clone()
  for id in other.order {
    if !out.bindings.contains(id) {
      out.order.push(id)
    }
    if other.bindings.get(id) is Some(b) {
      out.bindings[id] = b
    }
  }
  for k, decs in other.decorators {
    let arr = match out.decorators.get(k) {
      Some(existing) => existing
      None => {
        let fresh = []
        out.decorators[k] = fresh
        fresh
      }
    }
    for d in decs {
      arr.push(d)
    }
  }
  for k, items in other.set_items {
    let arr = match out.set_items.get(k) {
      Some(existing) => existing
      None => {
        let fresh = []
        out.set_items[k] = fresh
        fresh
      }
    }
    for it in items {
      arr.push(it)
    }
  }
  for k, items in other.map_items {
    let arr = match out.map_items.get(k) {
      Some(existing) => existing
      None => {
        let fresh = []
        out.map_items[k] = fresh
        fresh
      }
    }
    for it in items {
      arr.push(it)
    }
  }
  for h in other.start_hooks {
    out.start_hooks.push(h)
  }
  for h in other.stop_hooks {
    out.stop_hooks.push(h)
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
) -> ErasedBinding {
  let build_sync = fn(scope : Scope) -> (() -> Unit, (Error?) -> Unit) raise {
    let val = build(scope)
    let deliver = fn() { k.slot.val = Some(val) }
    let td = fn(err : Error?) { teardown(val, err) }
    (deliver, td)
  }
  let build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit) = scope => {
    let val = build(scope)
    let deliver = fn() { k.slot.val = Some(val) }
    let td : async (Error?) -> Unit = (err : Error?) => teardown(val, err)
    (deliver, td)
  }
  {
    key_id: k.id,
    label: k.label(),
    lifetime,
    deps,
    loc,
    build_sync,
    build_async,
  }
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
  let out = self.clone()
  if !out.bindings.contains(k.id) {
    out.order.push(k.id)
  }
  out.bindings[k.id] = make_sync_binding(
    k, lifetime, deps, build, teardown, loc,
  )
  out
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
  let out = self.clone()
  if !out.bindings.contains(k.id) {
    out.order.push(k.id)
  }
  let label = k.label()
  let build_sync = fn(_scope : Scope) -> (() -> Unit, (Error?) -> Unit) raise {
    raise AsyncInSyncResolve(key=label, loc~)
  }
  let build_async : async (Scope) -> (() -> Unit, async (Error?) -> Unit) = scope => {
    let val = build(scope)
    let deliver = fn() { k.slot.val = Some(val) }
    let td : async (Error?) -> Unit = (err : Error?) => teardown(val, err)
    (deliver, td)
  }
  out.bindings[k.id] = {
    key_id: k.id,
    label,
    lifetime,
    deps,
    loc,
    build_sync,
    build_async,
  }
  out
}

///|
/// Contribute a value to a set multi-binding.
/// `sk` is the set key and `build` produces one element from the active scope.
pub fn[T] Module::into_set(
  self : Module,
  sk : SetKey[T],
  build : (Scope) -> T raise,
) -> Module {
  let out = self.clone()
  let arr = match out.set_items.get(sk.id) {
    Some(existing) => existing
    None => {
      let fresh = []
      out.set_items[sk.id] = fresh
      fresh
    }
  }
  arr.push(fn(scope : Scope) -> Unit raise {
    let item = build(scope)
    match sk.slot.val {
      Some(xs) => xs.push(item)
      None => ()
    }
  })
  out
}

///|
/// Contribute a key-value entry to a map multi-binding.
/// `mk` is the map key, `entry_key` is the map entry key, and `build` produces the entry value.
pub fn[K : Hash + Eq, V] Module::into_map(
  self : Module,
  mk : MapKey[K, V],
  entry_key : K,
  build : (Scope) -> V raise,
) -> Module {
  let out = self.clone()
  let arr = match out.map_items.get(mk.id) {
    Some(existing) => existing
    None => {
      let fresh = []
      out.map_items[mk.id] = fresh
      fresh
    }
  }
  arr.push(fn(scope : Scope) -> Unit raise {
    let val = build(scope)
    match mk.slot.val {
      Some(m) => m[entry_key] = val
      None => ()
    }
  })
  out
}

///|
/// Wrap an existing binding with an isomorphic decorator.
/// `k` selects the binding and `wrap` transforms the built value before it is cached.
pub fn[T] Module::decorate(
  self : Module,
  k : Key[T],
  wrap : Decorator[T],
) -> Module {
  let out = self.clone()
  let arr = match out.decorators.get(k.id) {
    Some(existing) => existing
    None => {
      let fresh = []
      out.decorators[k.id] = fresh
      fresh
    }
  }
  arr.push(fn(scope : Scope, inner_deliver : () -> Unit) -> (() -> Unit) raise {
    inner_deliver()
    guard k.slot.val is Some(raw) else {
      raise MissingBinding(key=k.label(), loc=k.loc)
    }
    k.slot.val = None
    let wrapped = wrap(raw, scope)
    fn() { k.slot.val = Some(wrapped) }
  })
  out
}

///|
/// Register a startup lifecycle hook executed in module order.
/// `_name` is a descriptive hook label and `hook` receives the startup scope.
pub fn Module::on_start(
  self : Module,
  _name : String,
  hook : async (Scope) -> Unit,
) -> Module {
  let out = self.clone()
  out.start_hooks.push({ run: hook, })
  out
}

///|
/// Register a shutdown lifecycle hook executed in reverse order.
/// `_name` is a descriptive hook label and `hook` receives the optional failure cause.
pub fn Module::on_stop(
  self : Module,
  _name : String,
  hook : async (Error?) -> Unit,
) -> Module {
  let out = self.clone()
  out.stop_hooks.push({ run: hook, })
  out
}

///|
/// Statically validate the declared dependency graph for missing bindings, cycles, and captive dependencies.
/// Raises `MissingBinding`, `CaptiveDependency`, or `CircularDependency` with the declaration location.
pub fn Module::check(self : Module) -> Unit raise DiError {
  // 1. Check declared dependency edges for missing bindings and captive dependencies.
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    for dep_id in b.deps {
      guard self.bindings.get(dep_id) is Some(dep) else {
        raise MissingBinding(key="id:\{dep_id}", loc=b.loc)
      }
      if lifetime_rank(b.lifetime) < lifetime_rank(dep.lifetime) {
        raise CaptiveDependency(
          holder=b.label,
          holder_life=b.lifetime,
          captive=dep.label,
          captive_life=dep.lifetime,
          loc=b.loc,
        )
      }
    }
  }
  // 2. DFS cycle detection.
  let state : Map[Int32, Int32] = Map([]) // 1 = visiting, 2 = visited
  fn dfs(id : Int32, stack : Array[String]) -> Unit raise DiError {
    match state.get(id) {
      Some(2) => return
      Some(1) => {
        guard self.bindings.get(id) is Some(b) else { return }
        let chain = stack.copy()
        chain.push(b.label)
        raise CircularDependency(chain~, loc=b.loc)
      }
      _ => ()
    }
    guard self.bindings.get(id) is Some(b) else { return }
    state[id] = 1
    stack.push(b.label)
    for dep_id in b.deps {
      dfs(dep_id, stack)
    }
    let _ = stack.pop()
    state[id] = 2
  }
  for id in self.order {
    dfs(id, [])
  }
}

///|
/// Export the module dependency graph in Graphviz DOT format.
/// Nodes are labelled with key labels and lifetimes; edges point from holder to dependency.
pub fn Module::to_dot(self : Module) -> String {
  let sb = StringBuilder()
  sb.write_string("digraph moondi {\n")
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    let life = match b.lifetime {
      Singleton => "Singleton"
      Scoped => "Scoped"
      Transient => "Transient"
    }
    sb.write_string("  \"\{b.label}\" [label=\"\{b.label} (\{life})\"];\n")
    for dep_id in b.deps {
      if self.bindings.get(dep_id) is Some(dep) {
        sb.write_string("  \"\{b.label}\" -> \"\{dep.label}\";\n")
      }
    }
  }
  sb.write_string("}\n")
  sb.to_string()
}

///|
/// Export the module dependency graph in JSON format.
/// Returns an object with `nodes` (`id`, `label`, `lifetime`) and `edges` (`from`, `to`).
pub fn Module::to_graph_json(self : Module) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"nodes\":[")
  let mut first_n = true
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    if !first_n {
      sb.write_string(",")
    }
    first_n = false
    let life = match b.lifetime {
      Singleton => "Singleton"
      Scoped => "Scoped"
      Transient => "Transient"
    }
    sb.write_string(
      "{\"id\":\{id},\"label\":\"\{b.label}\",\"lifetime\":\"\{life}\"}",
    )
  }
  sb.write_string("],\"edges\":[")
  let mut first_e = true
  for id in self.order {
    guard self.bindings.get(id) is Some(b) else { continue }
    for dep_id in b.deps {
      if !first_e {
        sb.write_string(",")
      }
      first_e = false
      sb.write_string("{\"from\":\{id},\"to\":\{dep_id}}")
    }
  }
  sb.write_string("]}")
  sb.to_string()
}
