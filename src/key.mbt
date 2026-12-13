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
pub struct Key[T] {
  priv id : Int32
  priv name : String
  priv qualifier : Qualifier
  priv loc : SourceLoc
  priv slot : Ref[T?]
}

///|
/// Create a new typed service key.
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
#callsite(autofill(loc))
pub fn[T] key(
  name : String,
  qualifier~ : Qualifier = Default,
  loc~ : SourceLoc,
) -> Key[T] {
  Key::new(name, qualifier~, loc~)
}

///|
pub fn[T] Key::id(self : Key[T]) -> Int32 {
  self.id
}

///|
pub fn[T] Key::name(self : Key[T]) -> String {
  self.name
}

///|
pub fn[T] Key::qualifier(self : Key[T]) -> Qualifier {
  self.qualifier
}

///|
pub fn[T] Key::label(self : Key[T]) -> String {
  match self.qualifier {
    Default => self.name
    Named(q) => "\{self.name}#\{q}"
    Tagged(t) => "\{self.name}@\{t}"
  }
}

///|
/// Multi-binding key for collecting a set of services of type `T`.
pub struct SetKey[T] {
  priv id : Int32
  priv name : String
  priv slot : Ref[Array[T]?]
}

///|
/// Create a set multi-binding key.
pub fn[T] SetKey::new(name : String) -> SetKey[T] {
  { id: alloc_key_id(), name, slot: Ref(None), }
}

///|
pub fn[T] set_key(name : String) -> SetKey[T] {
  SetKey::new(name)
}

///|
pub fn[T] SetKey::id(self : SetKey[T]) -> Int32 {
  self.id
}

///|
pub fn[T] SetKey::name(self : SetKey[T]) -> String {
  self.name
}

///|
/// Multi-binding key for collecting a keyed map of services `K -> V`.
pub struct MapKey[K, V] {
  priv id : Int32
  priv name : String
  priv slot : Ref[Map[K, V]?]
}

///|
/// Create a map multi-binding key.
pub fn[K, V] MapKey::new(name : String) -> MapKey[K, V] {
  { id: alloc_key_id(), name, slot: Ref(None), }
}

///|
pub fn[K, V] map_key(name : String) -> MapKey[K, V] {
  MapKey::new(name)
}

///|
pub fn[K, V] MapKey::id(self : MapKey[K, V]) -> Int32 {
  self.id
}

///|
pub fn[K, V] MapKey::name(self : MapKey[K, V]) -> String {
  self.name
}
