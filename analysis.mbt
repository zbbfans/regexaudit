// Static analysis rules for catastrophic backtracking (ReDoS).
//
// The rules look for the classic ambiguity shapes that make a backtracking
// engine explore exponentially many paths:
//
//   * a quantifier inside a quantifier whose iterations can be repartitioned
//   * an alternation inside a quantifier whose branches overlap
//   * two adjacent unbounded quantifiers over overlapping character sets

///|
#derive(Eq, Debug)
pub(all) enum Severity {
  Critical
  High
  Medium
}

///|
pub fn Severity::label(self : Severity) -> String {
  match self {
    Critical => "critical"
    High => "high"
    Medium => "medium"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Verdict {
  /// No risky construct found and the probe stayed linear.
  Safe
  /// Backtracking is polynomial (e.g. O(n^2)); slow on large inputs.
  Polynomial
  /// Backtracking grows exponentially with input length.
  Exponential
  /// The pattern could not be analysed (parse error or unsupported construct).
  Unknown
}

///|
pub fn Verdict::label(self : Verdict) -> String {
  match self {
    Safe => "safe"
    Polynomial => "polynomial"
    Exponential => "exponential"
    Unknown => "unknown"
  }
}

///|
pub struct Finding {
  /// Machine-readable rule id, e.g. `nested-quantifier`.
  rule : String
  severity : Severity
  /// Character offset of the risky construct in the source pattern.
  start : Int32
  /// Character offset one past the end of the risky construct.
  end : Int32
  message : String
  /// A concrete rewrite hint, when one is known.
  suggestion : String
}

///|
pub fn Finding::new(
  rule : String,
  severity : Severity,
  start : Int32,
  end : Int32,
  message : String,
  suggestion : String,
) -> Finding {
  { rule, severity, start, end, message, suggestion, }
}

///|
/// One measured probe point: how many VM steps a failing input of length `n`
/// needed.
pub struct ProbePoint {
  n : Int32
  steps : Int32
  exhausted : Bool
}

///|
pub struct ProbeResult {
  /// The input that triggered the worst growth (for display, truncated).
  witness : String
  points : Array[ProbePoint]
  /// Estimated growth exponent (1 = linear, 2 = quadratic, ...).
  exponent : Double
  exhausted : Bool
}

///|
pub struct Analysis {
  pattern : String
  findings : Array[Finding]
  verdict : Verdict
  probe : ProbeResult?
}

///|
/// True when `node` contains a quantifier anywhere inside.
fn contains_repeat(node : Node) -> Bool {
  match node.kind {
    Repeat(_) => true
    Group(inner) => contains_repeat(inner)
    Lookaround(inner, _, _) => contains_repeat(inner)
    Seq(xs) | Alt(xs) => {
      let mut found = false
      for x in xs {
        if contains_repeat(x) {
          found = true
        }
      }
      found
    }
    _ => false
  }
}

///|
/// The trailing quantifier of a sequence, skipping nullable items: an optional
/// suffix like `b?` does not force a boundary after an iteration, so the
/// quantifier before it still controls where the next iteration starts.
fn trailing_repeat(node : Node) -> Node? {
  match node.kind {
    Repeat(_) => Some(node)
    Group(inner) => trailing_repeat(inner)
    Seq(xs) => {
      let mut result : Node? = None
      let mut i = xs.length() - 1
      while i >= 0 {
        let x = xs[i]
        if nullable(x) {
          i = i - 1
        } else {
          result = trailing_repeat(x)
          break
        }
      }
      result
    }
    _ => None
  }
}

///|
/// Quantifiers nested inside quantifiers whose iteration boundaries can be
/// repartitioned (the classic `(a+)+` shape).
///
/// Two conditions keep the rule from firing on deterministic shapes:
///   * the outer quantifier must be unbounded (`*`, `+`, `{m,}`);
///   * the inner quantifier must be able to take more than one length
///     (`*`, `+`, or `{m,n}` with `m != n`).
/// `(a{1})+`, `(a{2})+` or `(a+){2}` repeat a fixed amount of work per
/// iteration, so there is nothing to backtrack over.
fn nested_repeat_candidates(node : Node) -> Array[(Node, Node)] {
  let out : Array[(Node, Node)] = []
  match node.kind {
    Repeat(rs) => {
      let body = rs.body
      if outer_is_unbounded(rs) && contains_repeat(body) {
        match trailing_repeat(body) {
          Some(inner) =>
            if nested_inner_can_vary(inner) &&
              ranges_overlap(first_ranges(inner), first_ranges(body)) {
              out.push((node, inner))
            }
          None => ()
        }
      }
      for pair in nested_repeat_candidates(body) {
        out.push(pair)
      }
    }
    Group(inner) =>
      for pair in nested_repeat_candidates(inner) {
        out.push(pair)
      }
    Lookaround(inner, _, _) =>
      for pair in nested_repeat_candidates(inner) {
        out.push(pair)
      }
    Seq(xs) | Alt(xs) =>
      for x in xs {
        for pair in nested_repeat_candidates(x) {
          out.push(pair)
        }
      }
    _ => ()
  }
  out
}

///|
/// True when the repeat has no finite upper bound (`*`, `+`, `{m,}`).
fn outer_is_unbounded(rs : RepeatSpec) -> Bool {
  match rs.max {
    None => true
    Some(_) => false
  }
}

///|
/// Alternations whose branches can consume the same text, restricted to
/// alternations that sit inside an unbounded quantifier (only there can they
/// multiply the number of backtracking paths without bound).
fn ambiguous_alt_in_repeat(node : Node, in_repeat : Bool) -> Array[Node] {
  let out : Array[Node] = []
  match node.kind {
    Alt(branches) => {
      if in_repeat {
        let mut i = 0
        let mut duplicated = false
        while i < branches.length() {
          let mut j = i + 1
          while j < branches.length() {
            if ranges_overlap(
                first_ranges(branches[i]),
                first_ranges(branches[j]),
              ) {
              duplicated = true
            }
            j = j + 1
          }
          i = i + 1
        }
        if duplicated {
          out.push(node)
        }
      }
      for x in branches {
        for y in ambiguous_alt_in_repeat(x, in_repeat) {
          out.push(y)
        }
      }
    }
    Repeat(rs) => {
      let next_in_repeat = in_repeat || outer_is_unbounded(rs)
      for y in ambiguous_alt_in_repeat(rs.body, next_in_repeat) {
        out.push(y)
      }
    }
    Group(inner) =>
      for y in ambiguous_alt_in_repeat(inner, in_repeat) {
        out.push(y)
      }
    Lookaround(inner, _, _) =>
      for y in ambiguous_alt_in_repeat(inner, in_repeat) {
        out.push(y)
      }
    Seq(xs) =>
      for x in xs {
        for y in ambiguous_alt_in_repeat(x, in_repeat) {
          out.push(y)
        }
      }
    _ => ()
  }
  out
}

///|
fn is_variable_repeat(node : Node) -> Bool {
  match node.kind {
    Repeat(rs) =>
      match rs.max {
        None => true
        Some(m) => m != rs.min
      }
    _ => false
  }
}

///|
/// The inner quantifier of a nested-quantifier candidate must be able to
/// consume different amounts, and at least 2 characters in some match.
/// Fixed counts (`a{1}`, `a{2}`) are deterministic, and a lone optional
/// (`a?`) is stopped by the empty-match guard, so neither can split a run.
fn nested_inner_can_vary(node : Node) -> Bool {
  match node.kind {
    Repeat(rs) =>
      match rs.max {
        None => true
        Some(m) => m > 1 && m != rs.min
      }
    _ => false
  }
}

///|
/// Two adjacent quantifiers over overlapping character sets (`\w+\w+`).
fn adjacent_repeat_candidates(node : Node) -> Array[(Node, Node)] {
  let out : Array[(Node, Node)] = []
  match node.kind {
    Seq(xs) => {
      let mut i = 0
      while i + 1 < xs.length() {
        if is_variable_repeat(xs[i]) {
          if is_variable_repeat(xs[i + 1]) {
            if ranges_overlap(first_ranges(xs[i]), first_ranges(xs[i + 1])) {
              out.push((xs[i], xs[i + 1]))
            }
          }
        }
        i = i + 1
      }
      for x in xs {
        for pair in adjacent_repeat_candidates(x) {
          out.push(pair)
        }
      }
    }
    Group(inner) =>
      for pair in adjacent_repeat_candidates(inner) {
        out.push(pair)
      }
    Lookaround(inner, _, _) =>
      for pair in adjacent_repeat_candidates(inner) {
        out.push(pair)
      }
    Repeat(rs) =>
      for pair in adjacent_repeat_candidates(rs.body) {
        out.push(pair)
      }
    Alt(xs) =>
      for x in xs {
        for pair in adjacent_repeat_candidates(x) {
          out.push(pair)
        }
      }
    _ => ()
  }
  out
}

///|
/// Runs the static rules over `node` and returns findings sorted by source
/// position.
pub fn static_analysis(node : Node) -> Array[Finding] {
  let findings : Array[Finding] = []
  for pair in nested_repeat_candidates(node) {
    let (outer, _inner) = pair
    findings.push(
      Finding::new(
        "nested-quantifier",
        Critical,
        outer.start,
        outer.end,
        "A quantifier is nested inside another quantifier: the input can be split between iterations in many ways.",
        "Collapse the nested quantifier, or require a disjoint separator after the inner match.",
      ),
    )
  }
  for alt_node in ambiguous_alt_in_repeat(node, false) {
    findings.push(
      Finding::new(
        "ambiguous-alternation",
        High,
        alt_node.start,
        alt_node.end,
        "Alternation branches overlap inside a quantifier: the same text can match more than one branch, so backtracking must try each split.",
        "Make the branches disjoint, e.g. put the longest branch first and remove shared prefixes.",
      ),
    )
  }
  for pair in adjacent_repeat_candidates(node) {
    let (a, b) = pair
    findings.push(
      Finding::new(
        "adjacent-quantifiers",
        Medium,
        a.start,
        b.end,
        "Two adjacent quantifiers accept overlapping characters: the split point between them is unconstrained.",
        "Separate the quantifiers with a distinct delimiter, or merge them into one.",
      ),
    )
  }
  findings.sort_by(fn(x, y) {
    if x.start != y.start {
      x.start - y.start
    } else {
      x.end - y.end
    }
  })
  findings
}

///|
pub fn Severity::weight(self : Severity) -> Int32 {
  match self {
    Critical => 3
    High => 2
    Medium => 1
  }
}
