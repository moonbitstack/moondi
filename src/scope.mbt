///|
/// Request/task/test-case dependency resolution scope with LIFO error-aware teardown.
/// Scopes cache `Scoped` bindings, create and tear down `Transient` values, and record
/// cleanup callbacks for `close` or `close_async`.
struct Scope {
  container : Container
  parent : Scope?
  rank : Int32
  cache : Map[Int32, CachedEntry]
  in_flight : Map[Int32, InFlightEntry]
  building : Array[(Int32, String, Lifetime)]
  teardowns : Array[(Error?) -> Unit]
  async_teardowns : Array[async (Error?) -> Unit]
}

///|
/// Return the hierarchy rank of this scope (`1` for top-level `Scoped`, increasing for children).
pub fn Scope::rank(self : Scope) -> Int32 {
  self.rank
}

///|
/// Return the enclosing parent scope, or `None` for a top-level scope.
pub fn Scope::parent(self : Scope) -> Scope? {
  self.parent
}

///|
/// Open a nested child scope inheriting parent-level cached instances while owning and
/// disposing only child-level instances on `close` or `close_async`.
///
/// Defaults to `self.rank + 1` when `rank` is omitted.
pub fn Scope::child(self : Scope, rank? : Int32) -> Scope {
  {
    container: self.container,
    parent: Some(self),
    rank: rank.unwrap_or(self.rank + 1),
    cache: Map([]),
    in_flight: Map([]),
    building: [],
    teardowns: [],
    async_teardowns: [],
  }
}

///|
fn is_singleton_life(life : Lifetime) -> Bool {
  match life {
    Singleton => true
    Custom(rank~, ..) => rank <= 0
    _ => false
  }
}

///|
fn Scope::find_owner_scope(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> Scope raise DiError {
  let req_rank = lifetime_rank(b.lifetime)
  if req_rank > self.rank {
    raise ScopeRankMismatch(
      key=b.label,
      required_rank=req_rank,
      scope_rank=self.rank,
      loc~,
    )
  }
  let mut cur : Scope? = Some(self)
  while cur is Some(s) {
    if s.rank <= req_rank {
      return s
    }
    cur = s.parent
  }
  self
}

///|
fn Scope::check_captive_and_depth(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> Unit raise DiError {
  let max_d = self.container.config.max_depth
  if max_d > 0 && self.building.length() >= max_d {
    raise MaxDepthExceeded(
      key=b.label,
      depth=self.building.length(),
      max_depth=max_d,
      loc~,
    )
  }
  if self.building.length() > 0 {
    let (_, holder, holder_life) = self.building[self.building.length() - 1]
    if is_captive(holder_life, b.lifetime) {
      raise CaptiveDependency(
        holder~,
        holder_life~,
        captive=b.label,
        captive_life=b.lifetime,
        loc~,
      )
    }
  }
}

///|
fn Scope::check_cycle(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> Unit raise DiError {
  for entry in self.building {
    if entry.0 == b.key_id {
      let chain = self.building.map(item => item.1)
      chain.push(b.label)
      raise CircularDependency(chain~, loc~)
    }
  }
}

///|
fn Scope::cache_tables(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> (Scope?, Map[Int32, CachedEntry]?, Map[Int32, InFlightEntry]?) raise DiError {
  if is_singleton_life(b.lifetime) {
    (
      None,
      Some(self.container.singletons),
      Some(self.container.singleton_in_flight),
    )
  } else if b.lifetime is Transient {
    (None, None, None)
  } else {
    let target = self.find_owner_scope(b, loc)
    (Some(target), Some(target.cache), Some(target.in_flight))
  }
}

///|
fn Scope::resolve_binding_sync(
  self : Scope,
  b : ErasedBinding,
  loc : SourceLoc,
) -> (() -> Unit) raise {
  let hook = self.container.hook
  trace_resolve(hook, b.label, b.lifetime)
  self.check_captive_and_depth(b, loc)
  self.check_cycle(b, loc)
  let (owner, cache_tbl, _) = self.cache_tables(b, loc)
  if cache_tbl is Some(tbl) && tbl.get(b.key_id) is Some(e) {
    trace_cache_hit(hook, b.label, b.lifetime)
    return e.deliver
  }
  let start_us = if hook is Some(_) {
    trace_now_us(self.container.clock)
  } else {
    0L
  }
  self.building.push((b.key_id, b.label, b.lifetime))
  let built : Result[(() -> Unit, (Error?) -> Unit), Error] = Ok(
    (b.build_sync)(self),
  ) catch {
    err => Err(err)
  }
  let _ = self.building.pop()
  let (deliver0, td0) = match built {
    Ok(pair) => pair
    Err(err) => raise err
  }
  let mut deliver = deliver0
  if self.container.should_decorate(b.key_id) {
    if self.container.mod.decorators.get(b.key_id) is Some(decs) {
      for dec in decs {
        deliver = (dec.apply_sync)(self, deliver)
      }
    }
  }
  let td = wrap_sync_teardown(hook, b.label, td0)
  if cache_tbl is Some(tbl) {
    tbl[b.key_id] = { deliver, }
  }
  match (is_singleton_life(b.lifetime), owner) {
    (true, _) => self.container.singleton_teardowns.push(td)
    (false, Some(target)) => target.teardowns.push(td)
    (false, None) => self.teardowns.push(td)
  }
  trace_built(hook, self.container.clock, b.label, b.lifetime, start_us)
  deliver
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
  let hook = self.container.hook
  trace_resolve(hook, b.label, b.lifetime)
  self.check_captive_and_depth(b, loc)
  let (owner, cache_tbl, flight_table) = self.cache_tables(b, loc)
  if cache_tbl is Some(tbl) && tbl.get(key_id) is Some(e) {
    trace_cache_hit(hook, b.label, b.lifetime)
    return e.deliver
  }
  if flight_table is Some(tbl) && tbl.get(key_id) is Some(f) {
    return await_in_flight(f, key_id, label, loc)
  }
  self.check_cycle(b, loc)
  let flight : InFlightEntry? = match flight_table {
    Some(tbl) => {
      let f : InFlightEntry = { done: false, deliver: None, err: None, }
      tbl[key_id] = f
      Some(f)
    }
    None => None
  }
  let start_us = if hook is Some(_) {
    trace_now_us(self.container.clock)
  } else {
    0L
  }
  self.building.push((b.key_id, b.label, b.lifetime))
  let built : Result[(() -> Unit, async (Error?) -> Unit), Error] = Ok(
    (b.build_async)(self),
  ) catch {
    err => Err(err)
  }
  let _ = self.building.pop()
  let (deliver0, td0) = match built {
    Ok(pair) => pair
    Err(err) => {
      finish_flight(flight_table, flight, key_id, None, Some(err))
      raise err
    }
  }
  let mut deliver = deliver0
  if self.container.should_decorate(key_id) {
    if self.container.mod.decorators.get(key_id) is Some(decs) {
      for dec in decs {
        let r : Result[() -> Unit, Error] = Ok((dec.apply_async)(self, deliver)) catch {
          err => Err(err)
        }
        match r {
          Ok(next_d) => deliver = next_d
          Err(err) => {
            finish_flight(flight_table, flight, key_id, None, Some(err))
            raise err
          }
        }
      }
    }
  }
  let td = wrap_async_teardown(hook, b.label, td0)
  if cache_tbl is Some(tbl) {
    tbl[key_id] = { deliver, }
  }
  match (is_singleton_life(b.lifetime), owner) {
    (true, _) => self.container.singleton_async_teardowns.push(td)
    (false, Some(target)) => target.async_teardowns.push(td)
    (false, None) => self.async_teardowns.push(td)
  }
  finish_flight(flight_table, flight, key_id, Some(deliver), None)
  trace_built(hook, self.container.clock, b.label, b.lifetime, start_us)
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
  guard self.container.resolve_binding(k.id) is Some(b) else {
    raise MissingBinding(key=k.label(), loc~)
  }
  let deliver = self.resolve_binding_sync(b, loc)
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
/// Resolve an optional binding synchronously: returns `None` when `k` is not registered,
/// or `Some(value)` when registered (propagating real construction or graph errors).
#callsite(autofill(loc))
pub fn[T] Scope::get_optional(
  self : Scope,
  k : Key[T],
  loc~ : SourceLoc,
) -> T? raise {
  if self.container.resolve_binding(k.id) is None {
    return None
  }
  Some(self.get(k, loc~))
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
/// Resolve an optional binding asynchronously: returns `None` when `k` is not registered,
/// or `Some(value)` when registered (propagating real construction or graph errors).
#callsite(autofill(loc))
pub async fn[T] Scope::get_optional_async(
  self : Scope,
  k : Key[T],
  loc~ : SourceLoc,
) -> T? {
  if self.container.resolve_binding(k.id) is None {
    return None
  }
  Some(self.get_async(k, loc~))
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
async fn Scope::close_async_inner(self : Scope, failure : Error?) -> Unit {
  for i = self.async_teardowns.length() - 1; i >= 0; i = i - 1 {
    self.async_teardowns[i](failure)
  }
  self.async_teardowns.clear()
  self.close(failure?)
}

///|
/// Run all async and sync scope teardowns in LIFO order and clear them.
/// `failure` is passed to every teardown callback (`None` for commit, `Some(error)` for rollback).
pub async fn Scope::close_async(self : Scope, failure? : Error) -> Unit {
  self.close_async_inner(failure)
}
