///|
/// Request/task/test-case dependency resolution scope with LIFO error-aware teardown.
/// Scopes cache `Scoped` bindings, create and tear down `Transient` values, and record
/// cleanup callbacks for `close` or `close_async`.
pub struct Scope {
  priv container : Container
  priv cache : Map[Int32, CachedEntry]
  priv in_flight : Map[Int32, InFlightEntry]
  priv building : Array[(Int32, String, Lifetime)]
  priv teardowns : Array[(Error?) -> Unit]
  priv async_teardowns : Array[async (Error?) -> Unit]
}

///|
fn Scope::check_cycle_and_captive(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> Unit raise DiError {
  for entry in self.building {
    let (bid, _, _) = entry
    if bid == b.key_id {
      let chain : Array[String] = []
      for item in self.building {
        chain.push(item.1)
      }
      chain.push(b.label)
      raise CircularDependency(chain~, loc~)
    }
  }
  if self.building.length() > 0 {
    let (_, holder_label, holder_life) = self.building[self.building.length() -
      1]
    if lifetime_rank(holder_life) < lifetime_rank(b.lifetime) {
      raise CaptiveDependency(
        holder=holder_label,
        holder_life~,
        captive=b.label,
        captive_life=b.lifetime,
        loc~,
      )
    }
  }
}

///|
fn Scope::resolve_sync_erased(
  self : Scope,
  key_id : Int32,
  label : String,
  loc : SourceLoc,
) -> (() -> Unit) raise {
  guard self.container.resolve_binding(key_id) is Some(b) else {
    raise MissingBinding(key=label, loc~)
  }
  match b.lifetime {
    Singleton =>
      if self.container.singletons.get(key_id) is Some(entry) {
        return entry.deliver
      }
    Scoped => if self.cache.get(key_id) is Some(entry) { return entry.deliver }
    Transient => ()
  }
  self.check_cycle_and_captive(b, loc)
  self.building.push((b.key_id, b.label, b.lifetime))
  let built : Result[(() -> Unit, (Error?) -> Unit), Error] = Ok(
    (b.build_sync)(self),
  ) catch {
    err => Err(err)
  }
  let _ = self.building.pop()
  let (deliver0, td) = match built {
    Ok(pair) => pair
    Err(err) => raise err
  }
  let mut deliver = deliver0
  if !self.container.overrides.contains(key_id) {
    if self.container.mod.decorators.get(key_id) is Some(decs) {
      for applier in decs {
        deliver = applier(self, deliver)
      }
    }
  }
  match b.lifetime {
    Singleton => {
      self.container.singletons[key_id] = { deliver, }
      self.container.singleton_teardowns.push(td)
    }
    Scoped => {
      self.cache[key_id] = { deliver, }
      self.teardowns.push(td)
    }
    Transient => self.teardowns.push(td)
  }
  deliver
}

///|
async fn Scope::await_in_flight(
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
    None => raise MissingBinding(key=label + "#" + key_id.to_string(), loc~)
  }
}

///|
async fn Scope::resolve_async_erased(
  self : Scope,
  key_id : Int32,
  label : String,
  loc : SourceLoc,
) -> () -> Unit {
  guard self.container.resolve_binding(key_id) is Some(b) else {
    raise MissingBinding(key=label, loc~)
  }
  let flight_table : Map[Int32, InFlightEntry]? = match b.lifetime {
    Singleton => {
      if self.container.singletons.get(key_id) is Some(entry) {
        return entry.deliver
      }
      if self.container.singleton_in_flight.get(key_id) is Some(flight) {
        return Scope::await_in_flight(flight, key_id, label, loc)
      }
      Some(self.container.singleton_in_flight)
    }
    Scoped => {
      if self.cache.get(key_id) is Some(entry) {
        return entry.deliver
      }
      if self.in_flight.get(key_id) is Some(flight) {
        return Scope::await_in_flight(flight, key_id, label, loc)
      }
      Some(self.in_flight)
    }
    Transient => None
  }
  self.check_cycle_and_captive(b, loc)
  let flight : InFlightEntry? = match flight_table {
    Some(tbl) => {
      let f : InFlightEntry = { done: false, deliver: None, err: None, }
      tbl[key_id] = f
      Some(f)
    }
    None => None
  }
  self.building.push((b.key_id, b.label, b.lifetime))
  let built : Result[(() -> Unit, async (Error?) -> Unit), Error] = Ok(
    (b.build_async)(self),
  ) catch {
    err => Err(err)
  }
  let _ = self.building.pop()
  let (deliver0, td) = match built {
    Ok(pair) => pair
    Err(err) => {
      if flight_table is Some(tbl) {
        tbl.remove(key_id)
      }
      if flight is Some(f) {
        f.err = Some(err)
        f.done = true
      }
      raise err
    }
  }
  let mut deliver = deliver0
  if !self.container.overrides.contains(key_id) {
    if self.container.mod.decorators.get(key_id) is Some(decs) {
      for applier in decs {
        deliver = applier(self, deliver)
      }
    }
  }
  match b.lifetime {
    Singleton => {
      self.container.singletons[key_id] = { deliver, }
      self.container.singleton_async_teardowns.push(td)
    }
    Scoped => {
      self.cache[key_id] = { deliver, }
      self.async_teardowns.push(td)
    }
    Transient => self.async_teardowns.push(td)
  }
  if flight_table is Some(tbl) {
    tbl.remove(key_id)
  }
  if flight is Some(f) {
    f.deliver = Some(deliver)
    f.done = true
  }
  deliver
}

///|
/// Resolve a service synchronously (`scope[key]` subscript syntax supported via `#alias("_[_]")`).
/// `k` is the typed key to resolve; raises `DiError` when the binding is missing or invalid.
#alias("_[_]")
pub fn[T] Scope::at(self : Scope, k : Key[T]) -> T raise {
  self.get(k, loc=k.loc)
}

///|
/// Resolve a service synchronously with callsite location diagnostics.
/// `k` is the typed key; `loc` is filled with the call site for error reporting.
#callsite(autofill(loc))
pub fn[T] Scope::get(self : Scope, k : Key[T], loc~ : SourceLoc) -> T raise {
  let deliver = self.resolve_sync_erased(k.id, k.label(), loc)
  deliver()
  guard k.slot.val is Some(val) else {
    raise MissingBinding(key=k.label(), loc~)
  }
  k.slot.val = None
  val
}

///|
/// Try resolving a service synchronously, returning `None` if unbound or failed.
/// `k` is the typed key; errors from construction are swallowed.
pub fn[T] Scope::try_get(self : Scope, k : Key[T]) -> T? {
  let res : Result[T, Error] = Ok(self.get(k)) catch { _ => return None }
  match res {
    Ok(v) => Some(v)
    Err(_) => None
  }
}

///|
/// Resolve a service asynchronously (supports both async and sync providers).
/// `k` is the typed key; `loc` is filled with the call site. Concurrent resolutions of
/// the same scoped key share one in-flight build.
#callsite(autofill(loc))
pub async fn[T] Scope::get_async(
  self : Scope,
  k : Key[T],
  loc~ : SourceLoc,
) -> T {
  let deliver = self.resolve_async_erased(k.id, k.label(), loc)
  deliver()
  guard k.slot.val is Some(val) else {
    raise MissingBinding(key=k.label(), loc~)
  }
  k.slot.val = None
  val
}

///|
/// Resolve all elements registered under a `SetKey[T]`.
/// `sk` is the set key; elements are built in declaration order.
pub fn[T] Scope::get_set(self : Scope, sk : SetKey[T]) -> Array[T] raise {
  let acc : Array[T] = []
  sk.slot.val = Some(acc)
  if self.container.mod.set_items.get(sk.id) is Some(items) {
    for build_item in items {
      build_item(self)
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
    for build_item in items {
      build_item(self)
    }
  }
  mk.slot.val = None
  acc
}

///|
/// Run all scope teardowns in LIFO order and clear them.
/// `failure` is passed to every teardown callback (`None` for commit, `Some(error)` for rollback).
pub fn Scope::close(self : Scope, failure? : Error) -> Unit {
  for i = self.teardowns.length() - 1; i >= 0; i = i - 1 {
    self.teardowns[i](failure)
  }
  self.teardowns.clear()
}

///|
/// Run all async and sync scope teardowns in LIFO order and clear them.
/// `failure` is passed to every teardown callback (`None` for commit, `Some(error)` for rollback).
pub async fn Scope::close_async(self : Scope, failure? : Error) -> Unit {
  for i = self.async_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.async_teardowns[i](failure)
  }
  self.async_teardowns.clear()
  for i = self.teardowns.length() - 1; i >= 0; i = i - 1 {
    self.teardowns[i](failure)
  }
  self.teardowns.clear()
}
