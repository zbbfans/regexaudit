// Regression corpus: a table of patterns whose growth class must not drift.
//
// The expectations were calibrated by hand against a backtracking engine:
// `exponential` really blows up, `polynomial` is quadratic (usually from an
// unanchored scan), `safe` stays linear.

///|
test "exponential corpus" {
  let patterns : Array[String] = [
    "(a+)+$", "(a*)*$", "(a+)*$", "(a|aa)+$", "(a|a?)+$", "(\\w+\\s?)+$", "(\\d+|\\w+)+$",
    "(a+)+b", "(a|a)+$", "a+a+a+$", "^(a{1,2})+$", "^(a{2,3})+$",
  ]
  for p in patterns {
    assert_eq(@regexaudit.analyze(p).verdict, @regexaudit.Exponential)
  }
}

///|
test "polynomial corpus" {
  let patterns : Array[String] = [
    "(a+b)+$", "(a|b)+$", "a+a+$", "\\w+\\w+$", "(a?)+$",
  ]
  for p in patterns {
    assert_eq(@regexaudit.analyze(p).verdict, @regexaudit.Polynomial)
  }
}

///|
test "safe corpus" {
  let patterns : Array[String] = [
    "(ab+)+$", "^[a-z]+@[a-z]+\\.[a-z]+$", "\\d{4}-\\d{2}-\\d{2}", "(foo|bar)+$",
    "^a{1,20}b$", "a{1,20}b", "(a{1,20}){1,20}", "^\\d{3}-\\d{4}$", "^[a-z]+$", "^(a{1})+$",
    "^(a{2})+$", "^(a{1,1})+$", "^(a{0,1})+$", "^(a?)+$", "^(a+){1}$",
  ]
  for p in patterns {
    assert_eq(@regexaudit.analyze(p).verdict, @regexaudit.Safe)
  }
}

///|
test "fixed-count nested quantifiers are not flagged" {
  let a = @regexaudit.analyze("^(a{1})+$")
  assert_eq(a.verdict, @regexaudit.Safe)
  assert_false(a.findings.any(fn(f) { f.rule == "nested-quantifier" }))
  let b = @regexaudit.analyze("^(a+){1}$")
  assert_eq(b.verdict, @regexaudit.Safe)
  assert_false(b.findings.any(fn(f) { f.rule == "nested-quantifier" }))
}

///|
test "finding shapes on the classic pattern" {
  let a = @regexaudit.analyze("(a+)+$")
  let nested = a.findings.filter(fn(f) { f.rule == "nested-quantifier" })
  assert_eq(nested.length(), 1)
  assert_eq(nested[0].severity, @regexaudit.Critical)
  let f = nested[0]
  assert_eq(f.start, 0)
  assert_eq(f.end, 5)
}

///|
test "ambiguous alternation reports the alternation span" {
  let a = @regexaudit.analyze("(a|aa)+$")
  let alt = a.findings.filter(fn(f) { f.rule == "ambiguous-alternation" })
  assert_eq(alt.length(), 1)
  assert_eq(alt[0].severity, @regexaudit.High)
  assert_eq(alt[0].start, 1)
  assert_eq(alt[0].end, 5)
}

///|
test "adjacent quantifiers report the pair span" {
  let a = @regexaudit.analyze("a+a+$")
  let adj = a.findings.filter(fn(f) { f.rule == "adjacent-quantifiers" })
  assert_eq(adj.length(), 1)
  assert_eq(adj[0].severity, @regexaudit.Medium)
  assert_eq(adj[0].start, 0)
  assert_eq(adj[0].end, 4)
}

///|
test "parse error gives unknown verdict with a parse-error finding" {
  let a = @regexaudit.analyze("(abc")
  assert_eq(a.verdict, @regexaudit.Unknown)
  assert_true(a.findings.any(fn(f) { f.rule == "parse-error" }))
  assert_true(a.probe is None)
}
