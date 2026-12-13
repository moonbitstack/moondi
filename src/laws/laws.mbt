///|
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
#proof_pure
pub fn can_depend(consumer : Int32, dependency : Int32) -> Bool {
  lifetime_rank(consumer) >= lifetime_rank(dependency)
}

///|
pub fn check_scope_nesting(
  outer : Int32,
  inner : Int32,
) -> Bool where {
  proof_require: outer >= 0 && inner >= 0,
  proof_ensure: result => {
    valid_rank(lifetime_rank(inner)) && result == can_depend(inner, outer)
  },
} {
  can_depend(inner, outer)
}
