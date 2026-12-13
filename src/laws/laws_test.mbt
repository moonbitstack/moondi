///|
test "moondi formal laws" {
  assert_eq(@laws.lifetime_rank(0), 0)
  assert_eq(@laws.lifetime_rank(1), 1)
  assert_eq(@laws.lifetime_rank(2), 2)
  assert_eq(@laws.normalize_rank(-1), 0)
  assert_eq(@laws.normalize_rank(1), 1)
  assert_eq(@laws.normalize_rank(9), 2)
  assert_true(@laws.can_depend(2, 0))
  assert_true(@laws.can_depend(1, 1))
  assert_false(@laws.can_depend(0, 1))
  assert_true(@laws.check_scope_nesting(0, 2))
}
