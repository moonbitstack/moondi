///|
/// Isomorphic service decorator wrapping a built instance before caching.
/// Receives the raw value and the active scope, and returns the decorated value.
pub type Decorator[T] = (T, Scope) -> T raise

///|
/// Asynchronous isomorphic service decorator wrapping a built instance before caching.
/// Receives the raw value and the active scope, and asynchronously returns the decorated value.
pub type AsyncDecorator[T] = async (T, Scope) -> T

///|
/// Policy controlling whether registered decorators apply on top of a container test override.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum OverridePolicy {
  /// Skip module decorators for the overridden key (default; matches `with_value`).
  BypassDecorators
  /// Compose module decorators on top of the overridden test double.
  KeepDecorators
}

///|
priv struct ErasedDecorator {
  key_label : String
  loc : SourceLoc
  apply_sync : (Scope, () -> Unit) -> (() -> Unit) raise
  apply_async : async (Scope, () -> Unit) -> () -> Unit
}

///|
priv struct ErasedMultiItem {
  kind : String
  binding : ErasedBinding
  deliver_to_collection : () -> Unit
}

///|
fn[V] push_map_array(map : Map[Int32, Array[V]], key : Int32, item : V) -> Unit {
  match map.get(key) {
    Some(existing) => existing.push(item)
    None => map[key] = [item]
  }
}

///|
fn[V] merge_map_arrays(
  dst : Map[Int32, Array[V]],
  src : Map[Int32, Array[V]],
) -> Unit {
  for k, items in src {
    match dst.get(k) {
      Some(existing) =>
        for it in items {
          existing.push(it)
        }
      None => dst[k] = items.copy()
    }
  }
}

///|
/// Contribute a value to a set multi-binding.
/// `sk` is the set key and `build` produces one element from the active scope.
///
/// Optional `lifetime`, `deps`, and `teardown` attach element-level caching, static
/// dependency checking, and LIFO cleanup to each contribution.
#callsite(autofill(loc))
pub fn[T] Module::into_set(
  self : Module,
  sk : SetKey[T],
  build : (Scope) -> T raise,
  lifetime~ : Lifetime = Transient,
  deps~ : Array[Int32] = [],
  teardown~ : (T, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  let idx = match out.set_items.get(sk.id) {
    Some(xs) => xs.length()
    None => 0
  }
  let elem_key : Key[T] = Key::new("\{sk.name}[\{idx}]", loc~)
  let binding = make_sync_binding(
    elem_key, lifetime, deps, build, teardown, loc,
  )
  push_map_array(out.set_items, sk.id, {
    kind: "set",
    binding,
    deliver_to_collection: fn() {
      if elem_key.slot.val is Some(item) {
        elem_key.slot.val = None
        if sk.slot.val is Some(xs) {
          xs.push(item)
        }
      }
    },
  })
  out
}

///|
/// Contribute a key-value entry to a map multi-binding.
/// `mk` is the map key, `entry_key` is the map entry key, and `build` produces the entry value.
///
/// Optional `lifetime`, `deps`, and `teardown` attach element-level caching, static
/// dependency checking, and LIFO cleanup to each map entry.
#callsite(autofill(loc))
pub fn[K : Hash + Eq, V] Module::into_map(
  self : Module,
  mk : MapKey[K, V],
  entry_key : K,
  build : (Scope) -> V raise,
  lifetime~ : Lifetime = Transient,
  deps~ : Array[Int32] = [],
  teardown~ : (V, Error?) -> Unit = (_, _) => (),
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  let idx = match out.map_items.get(mk.id) {
    Some(xs) => xs.length()
    None => 0
  }
  let elem_key : Key[V] = Key::new("\{mk.name}[\{idx}]", loc~)
  let binding = make_sync_binding(
    elem_key, lifetime, deps, build, teardown, loc,
  )
  push_map_array(out.map_items, mk.id, {
    kind: "map",
    binding,
    deliver_to_collection: fn() {
      if elem_key.slot.val is Some(val) {
        elem_key.slot.val = None
        if mk.slot.val is Some(m) {
          m[entry_key] = val
        }
      }
    },
  })
  out
}

///|
/// Wrap an existing binding with an isomorphic decorator.
/// `k` selects the binding and `wrap` transforms the built value before it is cached.
#callsite(autofill(loc))
pub fn[T] Module::decorate(
  self : Module,
  k : Key[T],
  wrap : Decorator[T],
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  let apply_sync = fn(
    scope : Scope,
    inner_deliver : () -> Unit,
  ) -> (() -> Unit) raise {
    inner_deliver()
    guard k.slot.val is Some(raw) else {
      raise MissingBinding(key=k.label(), loc=k.loc)
    }
    k.slot.val = None
    let wrapped = wrap(raw, scope)
    fn() { k.slot.val = Some(wrapped) }
  }
  push_map_array(out.decorators, k.id, {
    key_label: k.label(),
    loc,
    apply_sync,
    apply_async: (scope, inner_deliver) => apply_sync(scope, inner_deliver),
  })
  out
}

///|
/// Wrap an existing binding with an asynchronous isomorphic decorator.
/// Resolving the decorated key through the synchronous `Scope::get` path raises
/// `AsyncInSyncResolve`.
#callsite(autofill(loc))
pub fn[T] Module::decorate_async(
  self : Module,
  k : Key[T],
  wrap : AsyncDecorator[T],
  loc~ : SourceLoc,
) -> Module {
  let out = self.clone()
  let label = k.label()
  let apply_sync = fn(
    _scope : Scope,
    _inner_deliver : () -> Unit,
  ) -> (() -> Unit) raise {
    raise AsyncInSyncResolve(key=label, loc~)
  }
  let apply_async : async (Scope, () -> Unit) -> () -> Unit = (
    scope,
    inner_deliver,
  ) => {
    inner_deliver()
    guard k.slot.val is Some(raw) else {
      raise MissingBinding(key=label, loc=k.loc)
    }
    k.slot.val = None
    let wrapped = wrap(raw, scope)
    fn() { k.slot.val = Some(wrapped) }
  }
  push_map_array(out.decorators, k.id, {
    key_label: label,
    loc,
    apply_sync,
    apply_async,
  })
  out
}

///|
/// Resolve all elements registered under a `SetKey[T]`.
/// `sk` is the set key; elements are built in declaration order.
pub fn[T] Scope::get_set(self : Scope, sk : SetKey[T]) -> Array[T] raise {
  let acc : Array[T] = []
  sk.slot.val = Some(acc)
  if self.container.mod.set_items.get(sk.id) is Some(items) {
    for item in items {
      let deliver = self.resolve_binding_sync(item.binding, item.binding.loc)
      deliver()
      (item.deliver_to_collection)()
    }
  }
  sk.slot.val = None
  acc
}

///|
/// Resolve all key-value entries registered under a `MapKey[K, V]`.
/// `mk` is the map key; entries are built in declaration order.
pub fn[K : Hash + Eq, V] Scope::get_map(
  self : Scope,
  mk : MapKey[K, V],
) -> Map[K, V] raise {
  let acc : Map[K, V] = Map([])
  mk.slot.val = Some(acc)
  if self.container.mod.map_items.get(mk.id) is Some(items) {
    for item in items {
      let deliver = self.resolve_binding_sync(item.binding, item.binding.loc)
      deliver()
      (item.deliver_to_collection)()
    }
  }
  mk.slot.val = None
  acc
}

///|
async fn await_in_flight(
  flight : InFlightEntry,
  key_id : Int32,
  label : String,
  loc : SourceLoc,
) -> () -> Unit {
  while !flight.done {
    @async.pause()
  }
  if flight.err is Some(err) {
    raise err
  }
  match flight.deliver {
    Some(deliver) => deliver
    None => raise MissingBinding(key="\{label}#\{key_id}", loc~)
  }
}

///|
fn finish_flight(
  tbl : Map[Int32, InFlightEntry]?,
  flight : InFlightEntry?,
  key_id : Int32,
  deliver : (() -> Unit)?,
  err : Error?,
) -> Unit {
  if tbl is Some(t) {
    t.remove(key_id)
  }
  if flight is Some(f) {
    f.deliver = deliver
    f.err = err
    f.done = true
  }
}
