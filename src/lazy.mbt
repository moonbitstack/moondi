///|
/// First-class named key wrapper binding a service `name` with an explicit `Named(tag)`
/// qualifier. Converts to `Key[T]` via `as_key`.
struct NamedKey[T] {
  inner : Key[T]
  tag : String
}

///|
/// Construct a `NamedKey[T]` identified by `name` and qualifier `tag` (`name#tag`).
#callsite(autofill(loc))
pub fn[T] NamedKey::new(
  name : String,
  tag : String,
  loc~ : SourceLoc,
) -> NamedKey[T] {
  { inner: Key::new(name, qualifier=Named(tag), loc~), tag, }
}

///|
/// Construct a `NamedKey[T]` identified by `name` and qualifier `tag` (free function form).
#callsite(autofill(loc))
pub fn[T] named_key(
  name : String,
  tag : String,
  loc~ : SourceLoc,
) -> NamedKey[T] {
  NamedKey::new(name, tag, loc~)
}

///|
/// Project this `NamedKey[T]` into its underlying `Key[T]`.
pub fn[T] NamedKey::as_key(self : NamedKey[T]) -> Key[T] {
  self.inner
}

///|
/// Unique numeric identity of the underlying key.
pub fn[T] NamedKey::id(self : NamedKey[T]) -> Int32 {
  self.inner.id()
}

///|
/// Base service name without qualifier.
pub fn[T] NamedKey::name(self : NamedKey[T]) -> String {
  self.inner.name()
}

///|
/// Qualifier tag assigned to this named key.
pub fn[T] NamedKey::tag(self : NamedKey[T]) -> String {
  self.tag
}

///|
/// Formatted diagnostic label (`name#tag`).
pub fn[T] NamedKey::label(self : NamedKey[T]) -> String {
  self.inner.label()
}

///|
priv enum LazySource[T] {
  FromKey(Scope, Key[T], SourceLoc)
  FromFn(() -> T raise)
}

///|
/// Deferred dependency handle that resolves on first `.get()` or `.get_async()` and
/// memoizes the value. If never forced, the underlying provider is constructed zero times.
struct Lazy[T] {
  source : LazySource[T]
  mut cached : T?
}

///|
/// Create a `Lazy[T]` bound to `k` inside `scope`. Does not construct `k` until forced.
#callsite(autofill(loc))
pub fn[T] Lazy::new(scope : Scope, k : Key[T], loc~ : SourceLoc) -> Lazy[T] {
  { source: FromKey(scope, k, loc), cached: None, }
}

///|
/// Create a `Lazy[T]` from a standalone synchronous thunk.
pub fn[T] Lazy::from_fn(build : () -> T raise) -> Lazy[T] {
  { source: FromFn(build), cached: None, }
}

///|
/// Resolve the deferred dependency synchronously on first access and memoize the result.
pub fn[T] Lazy::get(self : Lazy[T]) -> T raise {
  match self.cached {
    Some(v) => v
    None => {
      let v = match self.source {
        FromKey(scope, k, loc) => scope.get(k, loc~)
        FromFn(build) => build()
      }
      self.cached = Some(v)
      v
    }
  }
}

///|
/// Resolve the deferred dependency asynchronously on first access and memoize the result.
pub async fn[T] Lazy::get_async(self : Lazy[T]) -> T {
  match self.cached {
    Some(v) => v
    None => {
      let v = match self.source {
        FromKey(scope, k, loc) => scope.get_async(k, loc~)
        FromFn(build) => build()
      }
      self.cached = Some(v)
      v
    }
  }
}

///|
/// Return `true` if the deferred value has already been constructed.
pub fn[T] Lazy::is_resolved(self : Lazy[T]) -> Bool {
  self.cached is Some(_)
}

///|
/// Inspect the cached value without triggering resolution.
pub fn[T] Lazy::peek(self : Lazy[T]) -> T? {
  self.cached
}

///|
/// Obtain a deferred `Lazy[T]` handle for `k` within this scope without resolving `k`.
#callsite(autofill(loc))
pub fn[T] Scope::lazy_of(self : Scope, k : Key[T], loc~ : SourceLoc) -> Lazy[T] {
  Lazy::new(self, k, loc~)
}

///|
/// Register a `Lazy[T]` provider under `lazy_key` that defers resolving `target_key`.
#callsite(autofill(loc))
pub fn[T] Module::provide_lazy(
  self : Module,
  lazy_key : Key[Lazy[T]],
  target_key : Key[T],
  lifetime~ : Lifetime = Scoped,
  loc~ : SourceLoc,
) -> Module {
  self.provide(
    lazy_key,
    scope => Lazy::new(scope, target_key, loc~),
    lifetime~,
    deps=[target_key.id()],
    loc~,
  )
}

///|
/// Assisted-injection factory combining a runtime argument `A` with container-managed
/// dependencies from a `Scope` to construct `T`.
struct Factory[A, T] {
  build : (A) -> T raise
}

///|
/// Create an assisted `Factory[A, T]` closing over `scope` and builder function `build`.
pub fn[A, T] Factory::new(
  scope : Scope,
  build : (Scope, A) -> T raise,
) -> Factory[A, T] {
  { build: arg => build(scope, arg), }
}

///|
/// Construct a `T` by supplying the runtime assisted parameter `arg`.
pub fn[A, T] Factory::create(self : Factory[A, T], arg : A) -> T raise {
  (self.build)(arg)
}

///|
/// Create an assisted `Factory[A, T]` bound to this scope.
pub fn[A, T] Scope::factory(
  self : Scope,
  build : (Scope, A) -> T raise,
) -> Factory[A, T] {
  Factory::new(self, build)
}

///|
/// Register an assisted `Factory[A, T]` provider under `k`.
#callsite(autofill(loc))
pub fn[A, T] Module::provide_factory(
  self : Module,
  k : Key[Factory[A, T]],
  build : (Scope, A) -> T raise,
  lifetime~ : Lifetime = Scoped,
  deps~ : Array[Int32] = [],
  loc~ : SourceLoc,
) -> Module {
  self.provide(k, scope => Factory::new(scope, build), lifetime~, deps~, loc~)
}
