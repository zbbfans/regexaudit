///|
test "parse simple literal" {
  let node = @regexaudit.parse_pattern("abc")
  assert_true(node.kind is Seq(_))
}

///|
test "parse alternation" {
  let node = @regexaudit.parse_pattern("a|b")
  assert_true(node.kind is Alt(_))
}

///|
test "parse quantifiers" {
  let node = @regexaudit.parse_pattern("a+")
  assert_true(node.kind is Repeat(_))
}

///|
test "parse malformed pattern raises" {
  let ok = try {
    ignore(@regexaudit.parse_pattern("("))
    false
  } catch {
    _ => true
  }
  assert_true(ok)
}

///|
test "nested quantifier is flagged critical" {
  let a = @regexaudit.analyze("(a+)+$")
  assert_eq(a.verdict, Exponential)
  let found = a.findings.any(fn(f) { f.rule == "nested-quantifier" })
  assert_true(found)
}

///|
test "safe pattern is safe" {
  let a = @regexaudit.analyze("^[a-z]+@[a-z]+\\.[a-z]+$")
  assert_eq(a.verdict, Safe)
}

///|
test "ambiguous alternation is flagged" {
  let a = @regexaudit.analyze("(a|a?)+$")
  let found = a.findings.any(fn(f) { f.rule == "ambiguous-alternation" })
  assert_true(found)
}

///|
test "word class nested quantifier" {
  let a = @regexaudit.analyze("(\\w+\\s?)+$")
  assert_eq(a.verdict, Exponential)
}

///|
test "matching works" {
  let node = @regexaudit.parse_pattern("(ab)+")
  let prog = @regexaudit.compile(node)
  let r = @regexaudit.search(prog, "ababab".to_array(), 10000)
  assert_true(r.matched)
}

///|
test "matching rejects" {
  let node = @regexaudit.parse_pattern("^(ab)+$")
  let prog = @regexaudit.compile(node)
  let r = @regexaudit.search(prog, "ababa".to_array(), 10000)
  assert_true(!r.matched)
}

///|
test "step count grows slowly for safe pattern" {
  let r1 = @regexaudit.count_steps("^abc$", "abc", 1000)
  assert_true(r1.matched)
  assert_true(r1.steps < 100)
}

///|
test "json output contains verdict" {
  let a = @regexaudit.analyze("(a+)+$")
  let s = @regexaudit.format_json(a)
  assert_true(s.contains("\"verdict\":\"exponential\""))
}

///|
test "regex error message is readable" {
  let r = @regexaudit.try_parse_pattern("(abc")
  match r {
    Err(e) => assert_true(e.message().contains("never closed"))
    Ok(_) => fail("expected a parse error")
  }
}

///|
test "analyze_with_config uses custom probe lengths" {
  let config = @regexaudit.ProbeConfig::new([4, 8], 5000, 4)
  let a = @regexaudit.analyze_with_config("^[a-z]+$", config)
  match a.probe {
    Some(p) => {
      assert_eq(p.points.length(), 2)
      assert_eq(p.points[0].n, 4)
      assert_eq(p.points[1].n, 8)
    }
    None => fail("expected a probe result")
  }
}

///|
test "a tiny budget marks the probe exhausted" {
  let config = @regexaudit.ProbeConfig::new([4, 8, 10], 30, 4)
  let a = @regexaudit.analyze_with_config("^[a-z]+$", config)
  match a.probe {
    Some(p) => assert_true(p.exhausted)
    None => fail("expected a probe result")
  }
}

///|
test "probe config copy helpers keep the other fields" {
  let config = @regexaudit.ProbeConfig::default()
    .with_budget(1234)
    .with_lengths([5, 7])
  assert_eq(config.budget, 1234)
  assert_eq(config.lengths.length(), 2)
  assert_eq(config.max_witnesses, 24)
}

///|
test "bounded quantifiers are linear" {
  let a = @regexaudit.analyze("a{1,20}b")
  assert_eq(a.verdict, Safe)
  assert_true(a.probe is None)
}

///|
test "is_finitely_bounded detects unbounded repeats" {
  assert_true(
    @regexaudit.is_finitely_bounded(@regexaudit.parse_pattern("a{2,5}b{0,3}")),
  )
  assert_false(@regexaudit.is_finitely_bounded(@regexaudit.parse_pattern("a+")))
  assert_false(
    @regexaudit.is_finitely_bounded(@regexaudit.parse_pattern("(ab){2,}")),
  )
}

///|
test "nested quantifier behind a nullable suffix is detected" {
  let a = @regexaudit.analyze("(\\w+\\s?)+$")
  assert_true(a.findings.any(fn(f) { f.rule == "nested-quantifier" }))
  let b = @regexaudit.analyze("(a+b?)+$")
  assert_true(b.findings.any(fn(f) { f.rule == "nested-quantifier" }))
  let c = @regexaudit.analyze("(a+b)+$")
  assert_false(c.findings.any(fn(f) { f.rule == "nested-quantifier" }))
}
