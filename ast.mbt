// RegexAudit — static + dynamic ReDoS (catastrophic backtracking) analysis.
//
// AST and character-class model shared by the parser, matcher, analyzer and probe.

///|
/// A character class: an inclusive list of code point ranges, optionally negated.
///
/// `negated = true` means "any code point NOT in `ranges`".
pub struct ClassSpec {
  ranges : Array[(Int32, Int32)]
  negated : Bool
}

///|
pub fn ClassSpec::new(
  ranges : Array[(Int32, Int32)],
  negated : Bool,
) -> ClassSpec {
  { ranges, negated, }
}

///|
pub fn ClassSpec::literal(c : Char) -> ClassSpec {
  { ranges: [(c.to_int(), c.to_int())], negated: false, }
}

///|
pub fn ClassSpec::digit() -> ClassSpec {
  { ranges: [(48, 57)], negated: false, }
}

///|
pub fn ClassSpec::word() -> ClassSpec {
  { ranges: [(48, 57), (65, 90), (95, 95), (97, 122)], negated: false, }
}

///|
pub fn ClassSpec::space() -> ClassSpec {
  { ranges: [(9, 13), (32, 32)], negated: false, }
}

///|
/// `.` — any character except a line terminator.
pub fn ClassSpec::dot() -> ClassSpec {
  { ranges: [(10, 10), (13, 13)], negated: true, }
}

///|
pub fn ClassSpec::negate(self : ClassSpec) -> ClassSpec {
  { ranges: self.ranges.copy(), negated: !self.negated, }
}

///|
/// True when the class matches code point `c`.
pub fn ClassSpec::matches(self : ClassSpec, c : Int32) -> Bool {
  let mut hit = false
  let xs = self.ranges
  let mut i = 0
  while i < xs.length() {
    let r = xs[i]
    if c >= r.0 && c <= r.1 {
      hit = true
    }
    i = i + 1
  }
  if self.negated {
    !hit
  } else {
    hit
  }
}

///|
/// The positive (non-negated) range list that describes the same language.
///
/// The universe is the Unicode code point range `0 .. 0x10FFFF`.
pub fn ClassSpec::positive_ranges(self : ClassSpec) -> Array[(Int32, Int32)] {
  if !self.negated {
    return normalize_ranges(self.ranges)
  }
  // complement of self.ranges inside [0, 0x10FFFF]
  let sorted = normalize_ranges(self.ranges)
  let out : Array[(Int32, Int32)] = []
  let mut next = 0
  let max_cp = 0x10FFFF
  for r in sorted {
    if r.0 > next {
      out.push((next, r.0 - 1))
    }
    if r.1 + 1 > next {
      next = r.1 + 1
    }
  }
  if next <= max_cp {
    out.push((next, max_cp))
  }
  out
}

///|
/// Sort ranges by start and merge overlapping or adjacent ranges. Returns a fresh array.
pub fn normalize_ranges(input : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  let xs = input.copy()
  xs.sort_by(fn(a, b) { if a.0 != b.0 { a.0 - b.0 } else { a.1 - b.1 } })
  let out : Array[(Int32, Int32)] = []
  for r in xs {
    let n = out.length()
    if n > 0 && out[n - 1].1 + 1 >= r.0 && r.0 >= out[n - 1].0 {
      if r.1 > out[n - 1].1 {
        out[n - 1] = (out[n - 1].0, r.1)
      }
    } else {
      out.push(r)
    }
  }
  out
}

///|
/// Union of two range lists.
pub fn union_ranges(
  a : Array[(Int32, Int32)],
  b : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  let tmp : Array[(Int32, Int32)] = []
  for r in a {
    tmp.push(r)
  }
  for r in b {
    tmp.push(r)
  }
  normalize_ranges(tmp)
}

///|
/// True when the two range lists share at least one code point.
pub fn ranges_overlap(
  a : Array[(Int32, Int32)],
  b : Array[(Int32, Int32)],
) -> Bool {
  let xs = normalize_ranges(a)
  let ys = normalize_ranges(b)
  let mut i = 0
  let mut j = 0
  while i < xs.length() && j < ys.length() {
    let x = xs[i]
    let y = ys[j]
    if x.1 < y.0 {
      i = i + 1
    } else if y.1 < x.0 {
      j = j + 1
    } else {
      return true
    }
  }
  false
}

///|
/// The regular-expression AST.
pub enum NodeKind {
  Empty
  Char(ClassSpec)
  AnchorStart
  AnchorEnd
  WordBoundary
  NotWordBoundary
  Seq(Array[Node])
  Alt(Array[Node])
  Repeat(RepeatSpec)
  Group(Node)
  Lookaround(Node, Bool, Bool)
  Backref(Int32)
}

///|
pub struct Node {
  kind : NodeKind
  /// UTF-16 code unit offset of the start of this node in the source pattern.
  start : Int32
  /// Offset one past the last code unit of this node.
  end : Int32
}

///|
pub struct RepeatSpec {
  body : Node
  min : Int32
  max : Int32?
  non_greedy : Bool
}

///|
pub fn Node::new(kind : NodeKind, start : Int32, end : Int32) -> Node {
  { kind, start, end, }
}

///|
pub fn RepeatSpec::new(
  body : Node,
  min : Int32,
  max : Int32?,
  non_greedy : Bool,
) -> RepeatSpec {
  { body, min, max, non_greedy, }
}

///|
/// True when `node` can match the empty string.
pub fn nullable(node : Node) -> Bool {
  match node.kind {
    Empty => true
    Char(_) => false
    AnchorStart => true
    AnchorEnd => true
    WordBoundary => true
    NotWordBoundary => true
    Seq(xs) => {
      let mut all = true
      for x in xs {
        if !nullable(x) {
          all = false
        }
      }
      all
    }
    Alt(xs) => {
      let mut any = false
      for x in xs {
        if nullable(x) {
          any = true
        }
      }
      any
    }
    Repeat(r) => r.min == 0 || nullable(r.body)
    Group(inner) => nullable(inner)
    Lookaround(_, _, _) => true
    Backref(_) => true
  }
}

///|
/// True when every quantifier in `node` has a finite upper bound, i.e. there
/// is no `*`, `+` or `{m,}` anywhere. Such a pattern can only do a constant
/// amount of backtracking per input position, so its growth is linear.
pub fn is_finitely_bounded(node : Node) -> Bool {
  match node.kind {
    Repeat(rs) =>
      match rs.max {
        None => false
        Some(_) => is_finitely_bounded(rs.body)
      }
    Group(inner) => is_finitely_bounded(inner)
    Lookaround(inner, _, _) => is_finitely_bounded(inner)
    Seq(xs) | Alt(xs) => {
      let mut all = true
      for x in xs {
        if !is_finitely_bounded(x) {
          all = false
        }
      }
      all
    }
    _ => true
  }
}

///|
/// The set of code points that can start a match of `node` (a conservative
/// over-approximation: ignores anchors' zero-width behaviour).
pub fn first_ranges(node : Node) -> Array[(Int32, Int32)] {
  match node.kind {
    Empty => []
    Char(spec) => spec.positive_ranges()
    AnchorStart => []
    AnchorEnd => []
    WordBoundary => []
    NotWordBoundary => []
    Lookaround(_, _, _) => []
    Backref(_) => []
    Seq(xs) => {
      let acc : Array[(Int32, Int32)] = []
      let mut stop = false
      let mut i = 0
      while i < xs.length() && !stop {
        let x = xs[i]
        let f = first_ranges(x)
        for r in f {
          acc.push(r)
        }
        if !nullable(x) {
          stop = true
        }
        i = i + 1
      }
      normalize_ranges(acc)
    }
    Alt(xs) => {
      let acc : Array[(Int32, Int32)] = []
      for x in xs {
        for r in first_ranges(x) {
          acc.push(r)
        }
      }
      normalize_ranges(acc)
    }
    Repeat(r) => first_ranges(r.body)
    Group(inner) => first_ranges(inner)
  }
}

///|
pub fn node_kind_name(node : Node) -> String {
  match node.kind {
    Empty => "empty"
    Char(_) => "char"
    AnchorStart => "anchor-start"
    AnchorEnd => "anchor-end"
    WordBoundary => "word-boundary"
    NotWordBoundary => "not-word-boundary"
    Seq(_) => "seq"
    Alt(_) => "alt"
    Repeat(_) => "repeat"
    Group(_) => "group"
    Lookaround(_, _, _) => "lookaround"
    Backref(_) => "backref"
  }
}
