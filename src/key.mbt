///|
let next_key_id : Ref[Int32] = Ref(1)

///|
fn alloc_key_id() -> Int32 {
  let id = next_key_id.val
  next_key_id.val = id + 1
  id
}

///|
/// Type-safe heterogeneous service key backed by a transient delivery slot.
/// Zero `Any` and zero `unsafe`: works uniformly on wasm, wasm-gc, js, and native.
/// Construct one with `key` or `Key::new`; the type parameter `T` fixes the resolved value type.
pub struct Key[T] {
  priv id : Int32
  priv name : String
  priv qualifier : Qualifier
  priv loc : SourceLoc
  priv slot : Ref[T?]
}

///|
/// Create a new typed service key.
/// `name` identifies the binding in diagnostics and graph exports; `qualifier` separates
/// bindings that share the same name; `loc` is filled at the call site for error locations.
#callsite(autofill(loc))
pub fn[T] Key::new(
  name : String,
  qualifier~ : Qualifier = Default,
  loc~ : SourceLoc,
) -> Key[T] {
  { id: alloc_key_id(), name, qualifier, loc, slot: Ref(None), }
}

///|
/// Create a new typed service key (free function form).
/// `name` identifies the binding in diagnostics and graph exports; `qualifier` separates
/// bindings that share the same name; `loc` is filled at the call site for error locations.
#callsite(autofill(loc))
pub fn[T] key(
  name : String,
  qualifier~ : Qualifier = Default,
  loc~ : SourceLoc,
) -> Key[T] {
  Key::new(name, qualifier~, loc~)
}

///|
/// Unique numeric identity of this key, used in dependency declarations (`deps`).
pub fn[T] Key::id(self : Key[T]) -> Int32 {
  self.id
}

///|
/// Binding name passed when the key was created, without its qualifier.
pub fn[T] Key::name(self : Key[T]) -> String {
  self.name
}

///|
/// Qualifier assigned to this key (`Default`, `Named(...)`, or `Tagged(...)`).
pub fn[T] Key::qualifier(self : Key[T]) -> Qualifier {
  self.qualifier
}

///|
/// Human-readable label used by diagnostics, DOT and JSON graph exports:
/// `name`, `name#tag` for `Named`, or `name@tag` for `Tagged`.
pub fn[T] Key::label(self : Key[T]) -> String {
  match self.qualifier {
    Default => self.name
    Named(q) => "\{self.name}#\{q}"
    Tagged(t) => "\{self.name}@\{t}"
  }
}

///|
/// Multi-binding key for collecting a set of services of type `T`.
/// Each `Module::into_set` contribution appends one value in declaration order.
pub struct SetKey[T] {
  priv id : Int32
  priv name : String
  priv slot : Ref[Array[T]?]
}

///|
/// Create a set multi-binding key named `name`.
pub fn[T] SetKey::new(name : String) -> SetKey[T] {
  { id: alloc_key_id(), name, slot: Ref(None), }
}

///|
/// Create a set multi-binding key named `name` (free function form).
pub fn[T] set_key(name : String) -> SetKey[T] {
  SetKey::new(name)
}

///|
/// Unique numeric identity of this set key.
pub fn[T] SetKey::id(self : SetKey[T]) -> Int32 {
  self.id
}

///|
/// Name of this set key as passed to `set_key`.
pub fn[T] SetKey::name(self : SetKey[T]) -> String {
  self.name
}

///|
/// Multi-binding key for collecting a keyed map of services `K -> V`.
/// Each `Module::into_map` contribution inserts one key-value entry.
pub struct MapKey[K, V] {
  priv id : Int32
  priv name : String
  priv slot : Ref[Map[K, V]?]
}

///|
/// Create a map multi-binding key named `name`.
pub fn[K, V] MapKey::new(name : String) -> MapKey[K, V] {
  { id: alloc_key_id(), name, slot: Ref(None), }
}

///|
/// Create a map multi-binding key named `name` (free function form).
pub fn[K, V] map_key(name : String) -> MapKey[K, V] {
  MapKey::new(name)
}

///|
/// Unique numeric identity of this map key.
pub fn[K, V] MapKey::id(self : MapKey[K, V]) -> Int32 {
  self.id
}

///|
/// Name of this map key as passed to `map_key`.
pub fn[K, V] MapKey::name(self : MapKey[K, V]) -> String {
  self.name
}
