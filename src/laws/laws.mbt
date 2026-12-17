///|
/// Pure rank function for a lifetime code: `<= 0` is Singleton (0), `1` is Scoped (1),
/// anything else is Transient (2). `kind` is the encoded lifetime level.
#proof_pure
pub fn lifetime_rank(kind : Int32) -> Int32 {
  if kind <= 0 {
    0
  } else if kind == 1 {
    1
  } else {
    2
  }
}

///|
/// Lifetime ordering law: a `consumer` binding may depend on a `dependency` binding
/// exactly when its lifetime rank is at least as long-lived as the dependency's.
#proof_pure
pub fn can_depend(consumer : Int32, dependency : Int32) -> Bool {
  lifetime_rank(consumer) >= lifetime_rank(dependency)
}

///|
/// Clamp any integer lifetime code into the canonical `0..=2` rank. `kind` is the raw code.
pub fn normalize_rank(
  kind : Int32,
) -> Int32 where {
  proof_ensure: r => valid_rank(r),
} {
  if kind <= 0 {
    0
  } else if kind == 1 {
    1
  } else {
    2
  }
}

///|
/// Scope-nesting law: an inner scope (`inner`) may use an outer scope's binding (`outer`)
/// exactly when they do not violate captive-dependency ordering. Both arguments are ranks.
pub fn check_scope_nesting(
  outer : Int32,
  inner : Int32,
) -> Bool where {
  proof_require: outer >= 0 && inner >= 0,
  proof_ensure: result => result == can_depend(inner, outer),
} {
  can_depend(inner, outer)
}
