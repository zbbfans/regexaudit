// Whitebox tests run within the package scope.
// Use them to validate internal helpers or invariants.
// Keep them focused; public behavior belongs in `_test.mbt`.

///|
test "range normalize merges adjacent and overlapping" {
  let got = normalize_ranges([(97, 99), (100, 102), (97, 98), (48, 57)])
  assert_eq(got.length(), 2)
  assert_eq(got[0], (48, 57))
  assert_eq(got[1], (97, 102))
}

///|
test "negated class positive ranges complement" {
  let cls = ClassSpec::dot()
  let ranges = cls.positive_ranges()
  assert_true(ranges.length() >= 1)
  assert_true(!cls.matches(10))
  assert_true(cls.matches(65))
}

///|
test "ranges_overlap detects overlap and disjointness" {
  assert_true(ranges_overlap([(97, 122)], [(100, 110)]))
  assert_false(ranges_overlap([(97, 98)], [(99, 100)]))
}

///|
test "nullable on quantifiers" {
  let a = parse_pattern("a*")
  assert_true(nullable(a))
  let b = parse_pattern("a+")
  assert_false(nullable(b))
  let c = parse_pattern("(a?)*")
  assert_true(nullable(c))
}

///|
test "first_ranges of alternation is the union" {
  let node = parse_pattern("a|b")
  let r = first_ranges(node)
  assert_true(ranges_overlap(r, [(97, 97)]))
  assert_true(ranges_overlap(r, [(98, 98)]))
}

///|
test "compiled program has a Match instruction" {
  let node = parse_pattern("ab")
  let prog = compile(node)
  let last = prog.insts[prog.insts.length() - 1]
  assert_true(last is Match)
}

///|
test "compiler expands bounded repeat counts" {
  let node = parse_pattern("a{3}")
  let prog = compile(node)
  let mut chars = 0
  for inst in prog.insts {
    if inst is Char(_) {
      chars = chars + 1
    }
  }
  assert_eq(chars, 3)
}

///|
test "lazy quantifier is recorded" {
  let node = parse_pattern("a+?")
  match node.kind {
    Repeat(rs) => assert_true(rs.non_greedy)
    _ => fail("expected Repeat")
  }
}

///|
test "parse error reports the opening bracket position" {
  let r = try_parse_pattern("[abc")
  match r {
    Err(e) =>
      match e {
        UnclosedClass(at) => assert_eq(at, 0)
        _ => fail("expected UnclosedClass")
      }
    Ok(_) => fail("expected a parse error")
  }
}

///|
test "vm step count is deterministic across runs" {
  let node = parse_pattern("(a+)+$")
  let prog = compile(node)
  let r1 = search(prog, "aaaaaaaaaaaaaaaaaaaa!".to_array(), 50000)
  let r2 = search(prog, "aaaaaaaaaaaaaaaaaaaa!".to_array(), 50000)
  assert_eq(r1.steps, r2.steps)
}
