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

///|
/// Strict topological rank acyclicity law: for any directed edge `u -> v` with
/// `rank_u > rank_v`, `u` cannot equal `v` (no self-loop) and the reverse edge
/// `v -> u` cannot also satisfy strict topological ordering (no 2-cycle).
pub fn topo_rank_acyclic(
  rank_u : Int32,
  rank_v : Int32,
) -> Bool where {
  proof_require: strict_topo_edge(rank_u, rank_v),
  proof_ensure: ok => ok == true,
} {
  rank_u != rank_v && !(rank_v > rank_u)
}

///|
/// Transitive acyclicity law: along any chain `a -> b -> c` with strict topological
/// ranks `rank_a > rank_b > rank_c`, `rank_a > rank_c` holds and no closing back-edge
/// `c -> a` can satisfy strict topological ordering.
pub fn topo_rank_no_three_cycle(
  rank_a : Int32,
  rank_b : Int32,
  rank_c : Int32,
) -> Bool where {
  proof_require: strict_topo_edge(rank_a, rank_b) &&
  strict_topo_edge(rank_b, rank_c),
  proof_ensure: ok => ok == true,
} {
  rank_a > rank_c && !(rank_c > rank_a)
}

///|
/// LIFO teardown index mapping `i -> n - 1 - i` for a stack of `n` resources.
pub fn lifo_index(
  n : Int32,
  i : Int32,
) -> Int32 where {
  proof_require: valid_index(i, n),
  proof_ensure: r => valid_index(r, n) && r == n - 1 - i,
} {
  n - 1 - i
}

///|
/// LIFO teardown reversal involution law: `lifo_index(n, _)` maps `0..<n` into `0..<n`,
/// is an involution (`lifo_index(n, lifo_index(n, i)) == i`), and strictly reverses order
/// (`i < j` implies `lifo_index(n, i) > lifo_index(n, j)`).
pub fn check_lifo_involution(
  n : Int32,
  i : Int32,
  j : Int32,
) -> Bool where {
  proof_require: valid_index(i, n) && valid_index(j, n) && i < j,
  proof_ensure: ok => ok == true,
} {
  let ri = lifo_index(n, i)
  let rj = lifo_index(n, j)
  let rri = lifo_index(n, ri)
  let rrj = lifo_index(n, rj)
  ri >= 0 && ri < n && rj >= 0 && rj < n && rri == i && rrj == j && ri > rj
}

///|
/// General non-captive dependency ordering over arbitrary non-negative custom scope ranks:
/// `consumer_rank` may depend on `dep_rank` iff `consumer_rank >= dep_rank`.
#proof_pure
pub fn can_depend_rank(consumer_rank : Int32, dep_rank : Int32) -> Bool {
  consumer_rank >= dep_rank
}

///|
/// Transitive multi-level scope non-captive rank law: across any hierarchy
/// `0 <= outer <= mid <= inner` (such as `Singleton(0) < Tenant(1) < Request(2) < Step(3)`),
/// `inner` may depend on `outer`, and whenever `outer < inner`, `outer` cannot capture `inner`.
pub fn check_multilevel_non_captive(
  outer : Int32,
  mid : Int32,
  inner : Int32,
) -> Bool where {
  proof_require: outer >= 0 && outer <= mid && mid <= inner,
  proof_ensure: ok => ok == true,
} {
  let transitive = can_depend_rank(inner, outer)
  let anti_captive = if outer < inner {
    !can_depend_rank(outer, inner)
  } else {
    true
  }
  transitive && anti_captive
}
