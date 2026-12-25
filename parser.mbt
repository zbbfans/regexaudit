// Regex parser for the ECMAScript-style subset that ReDoS analysis needs.
//
// Supported syntax:
//   alternation      a|b
//   concatenation    ab
//   groups           (a)  (?:a)  (?=a)  (?!a)  (?<=a)  (?<!a)  (?<name>a)  (?i:a)
//   quantifiers      * + ? {m} {m,} {m,n}   and lazy variants *? +? ?? {m,n}?
//   classes          [a-z0-9_] [^...]  \d \D \w \W \s \S
//   escapes          \n \r \t \f \v \0 \xHH \uHHHH \u{H..} \cX  and punctuation
//   anchors          ^ $ \b \B
//   dot              .
//
// All offsets in diagnostics are character (code point) offsets into the pattern.

///|
pub suberror RegexError {
  UnexpectedChar(Char, Int32)
  UnexpectedEnd(Int32)
  UnclosedGroup(Int32)
  UnclosedClass(Int32)
  NothingToRepeat(Int32)
  BadQuantifier(Int32)
  InvalidRange(Int32)
  InvalidEscape(Char, Int32)
  TooNested
}

///|
pub fn RegexError::message(self : RegexError) -> String {
  match self {
    UnexpectedChar(c, at) =>
      "unexpected character '" +
      c.to_string() +
      "' at position " +
      at.to_string()
    UnexpectedEnd(at) =>
      "unexpected end of pattern at position " + at.to_string()
    UnclosedGroup(at) =>
      "'(' opened at position " + at.to_string() + " is never closed"
    UnclosedClass(at) =>
      "'[' opened at position " + at.to_string() + " is never closed"
    NothingToRepeat(at) => "nothing to repeat at position " + at.to_string()
    BadQuantifier(at) => "malformed quantifier at position " + at.to_string()
    InvalidRange(at) =>
      "invalid range in character class at position " + at.to_string()
    InvalidEscape(c, at) =>
      "invalid escape '\\" + c.to_string() + "' at position " + at.to_string()
    TooNested => "pattern is nested too deeply"
  }
}

///|
priv struct Parser {
  chars : Array[Char]
  mut i : Int32
  mut depth : Int32
}

///|
const MAX_DEPTH : Int32 = 256

///|
/// Parses `pattern`, raising `RegexError` on malformed input.
pub fn parse_pattern(pattern : String) -> Node raise RegexError {
  let p = Parser::{ chars: pattern.to_array(), i: 0, depth: 0, }
  let node = p.parse_alt()
  if p.i < p.chars.length() {
    raise UnexpectedChar(p.chars[p.i], p.i)
  }
  node
}

///|
/// Result-style wrapper around `parse_pattern`.
#warnings("-result_error_return")
pub fn try_parse_pattern(pattern : String) -> Result[Node, RegexError] {
  Ok(parse_pattern(pattern)) catch {
    e => Err(e)
  }
}

///|
fn Parser::peek(self : Parser) -> Char? {
  if self.i < self.chars.length() {
    Some(self.chars[self.i])
  } else {
    None
  }
}

///|
fn Parser::at_end(self : Parser) -> Bool {
  self.i >= self.chars.length()
}

///|
fn Parser::peek_is(self : Parser, c : Char) -> Bool {
  !self.at_end() && self.chars[self.i] == c
}

///|
fn Parser::parse_alt(self : Parser) -> Node raise RegexError {
  let start = self.i
  let branches : Array[Node] = []
  branches.push(self.parse_seq())
  while self.peek_is('|') {
    self.i = self.i + 1
    branches.push(self.parse_seq())
  }
  if branches.length() == 1 {
    branches[0]
  } else {
    Node::new(Alt(branches), start, self.i)
  }
}

///|
fn Parser::parse_seq(self : Parser) -> Node raise RegexError {
  let start = self.i
  let items : Array[Node] = []
  while !self.at_end() && !self.peek_is('|') && !self.peek_is(')') {
    items.push(self.parse_quantified())
  }
  if items.length() == 0 {
    Node::new(Empty, start, self.i)
  } else if items.length() == 1 {
    items[0]
  } else {
    Node::new(Seq(items), start, self.i)
  }
}

///|
fn Parser::parse_quantified(self : Parser) -> Node raise RegexError {
  let atom = self.parse_atom()
  self.parse_quantifier(atom)
}

///|
/// True when `c` can start a quantifier.
fn is_quant_start(c : Char) -> Bool {
  c == '*' || c == '+' || c == '?' || c == '{'
}

///|
fn Parser::parse_quantifier(
  self : Parser,
  atom : Node,
) -> Node raise RegexError {
  if self.at_end() {
    return atom
  }
  let c = self.chars[self.i]
  if c == '*' {
    self.i = self.i + 1
    self.finish_quantifier(atom, 0, None)
  } else if c == '+' {
    self.i = self.i + 1
    self.finish_quantifier(atom, 1, None)
  } else if c == '?' {
    self.i = self.i + 1
    self.finish_quantifier(atom, 0, Some(1))
  } else if c == '{' {
    self.parse_braced_quantifier(atom)
  } else {
    atom
  }
}

///|
fn Parser::finish_quantifier(
  self : Parser,
  atom : Node,
  min : Int32,
  max : Int32?,
) -> Node raise RegexError {
  if atom.kind is AnchorStart || atom.kind is AnchorEnd {
    raise NothingToRepeat(atom.start)
  }
  if atom.kind is Empty {
    raise NothingToRepeat(atom.start)
  }
  let mut non_greedy = false
  if self.peek_is('?') {
    non_greedy = true
    self.i = self.i + 1
  }
  // A second quantifier directly after one is an error ("a**").
  if !self.at_end() && is_quant_start(self.chars[self.i]) {
    raise NothingToRepeat(self.i)
  }
  Node::new(
    Repeat(RepeatSpec::new(atom, min, max, non_greedy)),
    atom.start,
    self.i,
  )
}

///|
fn Parser::parse_braced_quantifier(
  self : Parser,
  atom : Node,
) -> Node raise RegexError {
  let save = self.i
  self.i = self.i + 1
  let mut lo = 0
  let mut lo_digits = 0
  while !self.at_end() && self.chars[self.i].is_ascii_digit() {
    lo = lo * 10 + (self.chars[self.i].to_int() - 48)
    lo_digits = lo_digits + 1
    self.i = self.i + 1
  }
  if lo_digits == 0 {
    self.i = save
    return atom
  }
  if self.peek_is('}') {
    self.i = self.i + 1
    return self.finish_quantifier(atom, lo, Some(lo))
  }
  if !self.peek_is(',') {
    self.i = save
    return atom
  }
  self.i = self.i + 1
  if self.peek_is('}') {
    self.i = self.i + 1
    return self.finish_quantifier(atom, lo, None)
  }
  let mut hi = 0
  let mut hi_digits = 0
  while !self.at_end() && self.chars[self.i].is_ascii_digit() {
    hi = hi * 10 + (self.chars[self.i].to_int() - 48)
    hi_digits = hi_digits + 1
    self.i = self.i + 1
  }
  if hi_digits == 0 || !self.peek_is('}') {
    self.i = save
    return atom
  }
  self.i = self.i + 1
  if hi < lo {
    raise BadQuantifier(save)
  }
  self.finish_quantifier(atom, lo, Some(hi))
}

///|
fn Parser::parse_atom(self : Parser) -> Node raise RegexError {
  let start = self.i
  let c = self.chars[self.i]
  if c == '(' {
    self.i = self.i + 1
    self.depth = self.depth + 1
    if self.depth > MAX_DEPTH {
      raise TooNested
    }
    // 0 = capturing, 1 = non-capturing, 2 = lookahead+, 3 = lookahead-,
    // 4 = lookbehind+, 5 = lookbehind-, 6 = inline flags, 7 = named group
    let mut group = 0
    if self.peek_is('?') {
      self.i = self.i + 1
      let kind = match self.peek() {
        Some(':') => {
          group = 1
          ':'
        }
        Some('=') => {
          group = 2
          '='
        }
        Some('!') => {
          group = 3
          '!'
        }
        Some('<') => {
          self.i = self.i + 1
          match self.peek() {
            Some('=') => {
              group = 4
              '='
            }
            Some('!') => {
              group = 5
              '!'
            }
            Some(x) => {
              group = 7
              x
            }
            None => raise UnclosedGroup(start)
          }
        }
        Some(x) => {
          group = 6
          x
        }
        None => raise UnclosedGroup(start)
      }
      if group == 7 {
        while !self.at_end() && self.chars[self.i] != '>' {
          self.i = self.i + 1
        }
        if self.at_end() {
          raise UnclosedGroup(start)
        }
        self.i = self.i + 1
      } else if group == 6 {
        while !self.at_end() &&
              self.chars[self.i] != ')' &&
              self.chars[self.i] != ':' {
          self.i = self.i + 1
        }
        if self.at_end() {
          raise UnclosedGroup(start)
        }
        if self.chars[self.i] == ')' {
          self.i = self.i + 1
          self.depth = self.depth - 1
          return Node::new(Empty, start, self.i)
        }
        self.i = self.i + 1
      } else {
        ignore(kind)
        self.i = self.i + 1
      }
    }
    let inner = self.parse_alt()
    if self.at_end() || self.chars[self.i] != ')' {
      raise UnclosedGroup(start)
    }
    self.i = self.i + 1
    self.depth = self.depth - 1
    if group == 2 || group == 3 || group == 4 || group == 5 {
      let positive = group == 2 || group == 4
      let behind = group == 4 || group == 5
      Node::new(Lookaround(inner, positive, behind), start, self.i)
    } else {
      Node::new(Group(inner), start, self.i)
    }
  } else if c == '[' {
    self.parse_class()
  } else if c == '.' {
    self.i = self.i + 1
    Node::new(Char(ClassSpec::dot()), start, self.i)
  } else if c == '^' {
    self.i = self.i + 1
    Node::new(AnchorStart, start, self.i)
  } else if c == '$' {
    self.i = self.i + 1
    Node::new(AnchorEnd, start, self.i)
  } else if c == '\\' {
    self.parse_escape()
  } else if c == ')' || c == '|' {
    raise UnexpectedChar(c, start)
  } else if is_quant_start(c) {
    raise NothingToRepeat(start)
  } else {
    self.i = self.i + 1
    Node::new(Char(ClassSpec::literal(c)), start, self.i)
  }
}

///|
fn Parser::parse_escape(self : Parser) -> Node raise RegexError {
  let start = self.i
  self.i = self.i + 1
  if self.at_end() {
    raise UnexpectedEnd(start)
  }
  let c = self.chars[self.i]
  self.i = self.i + 1
  match c {
    'd' => Node::new(Char(ClassSpec::digit()), start, self.i)
    'D' => Node::new(Char(ClassSpec::digit().negate()), start, self.i)
    'w' => Node::new(Char(ClassSpec::word()), start, self.i)
    'W' => Node::new(Char(ClassSpec::word().negate()), start, self.i)
    's' => Node::new(Char(ClassSpec::space()), start, self.i)
    'S' => Node::new(Char(ClassSpec::space().negate()), start, self.i)
    'n' => Node::new(Char(ClassSpec::literal('\n')), start, self.i)
    'r' => Node::new(Char(ClassSpec::literal('\r')), start, self.i)
    't' => Node::new(Char(ClassSpec::literal('\t')), start, self.i)
    'f' => Node::new(Char(ClassSpec::literal('\u{0C}')), start, self.i)
    'v' => Node::new(Char(ClassSpec::literal('\u{0B}')), start, self.i)
    '0' => Node::new(Char(ClassSpec::literal('\u{00}')), start, self.i)
    'b' => Node::new(WordBoundary, start, self.i)
    'B' => Node::new(NotWordBoundary, start, self.i)
    'x' => {
      let cp = self.read_hex(2, start)
      Node::new(Char(ClassSpec::literal(cp.unsafe_to_char())), start, self.i)
    }
    'u' => {
      let cp = if self.peek_is('{') {
        self.i = self.i + 1
        let mut v = 0
        let mut n = 0
        while !self.at_end() && self.chars[self.i] != '}' {
          match hex_val(self.chars[self.i]) {
            Some(x) => {
              v = v * 16 + x
              n = n + 1
              self.i = self.i + 1
            }
            None => raise InvalidEscape(c, start)
          }
        }
        if n == 0 || self.at_end() {
          raise InvalidEscape(c, start)
        }
        self.i = self.i + 1
        v
      } else {
        self.read_hex(4, start)
      }
      Node::new(Char(ClassSpec::literal(cp.unsafe_to_char())), start, self.i)
    }
    'c' => {
      if self.at_end() {
        raise InvalidEscape(c, start)
      }
      let x = self.chars[self.i]
      self.i = self.i + 1
      Node::new(
        Char(ClassSpec::literal((x.to_int() % 32).unsafe_to_char())),
        start,
        self.i,
      )
    }
    '1'..<='9' => {
      let mut num = c.to_int() - 48
      while !self.at_end() && self.chars[self.i].is_ascii_digit() {
        num = num * 10 + (self.chars[self.i].to_int() - 48)
        self.i = self.i + 1
      }
      Node::new(Backref(num), start, self.i)
    }
    _ => Node::new(Char(ClassSpec::literal(c)), start, self.i)
  }
}

///|
fn Parser::read_hex(
  self : Parser,
  n : Int32,
  start : Int32,
) -> Int32 raise RegexError {
  let mut v = 0
  let mut k = 0
  while k < n {
    if self.at_end() {
      raise InvalidEscape('x', start)
    }
    match hex_val(self.chars[self.i]) {
      Some(x) => v = v * 16 + x
      None => raise InvalidEscape('x', start)
    }
    self.i = self.i + 1
    k = k + 1
  }
  v
}

///|
fn hex_val(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - 48)
  } else if c >= 'a' && c <= 'f' {
    Some(c.to_int() - 87)
  } else if c >= 'A' && c <= 'F' {
    Some(c.to_int() - 55)
  } else {
    None
  }
}

///|
/// The result of reading one atom inside a character class.
priv enum ClassAtom {
  /// A single code point that may be the low or high endpoint of a range.
  Single(Int32)
  /// A pre-expanded set of code point ranges (from \d, \w, \s, ...).
  Set(Array[(Int32, Int32)])
}

///|
fn Parser::parse_class(self : Parser) -> Node raise RegexError {
  let start = self.i
  self.i = self.i + 1
  let mut negated = false
  if self.peek_is('^') {
    negated = true
    self.i = self.i + 1
  }
  let items : Array[(Int32, Int32)] = []
  let mut first = true
  while !self.at_end() && (self.chars[self.i] != ']' || first) {
    first = false
    let atom = self.read_class_atom(start)
    // A '-' that follows a Single starts a range, except before the closing ']'.
    let is_range = if atom is Single(_) {
      self.peek_is('-') &&
      self.i + 1 < self.chars.length() &&
      self.chars[self.i + 1] != ']'
    } else {
      false
    }
    if is_range {
      self.i = self.i + 1
      let hi_atom = self.read_class_atom(start)
      match (atom, hi_atom) {
        (Single(lo), Single(hi)) => {
          if lo > hi {
            raise InvalidRange(self.i)
          }
          items.push((lo, hi))
        }
        (Single(lo), Set(rs)) => {
          items.push((lo, lo))
          items.push((45, 45))
          for r in rs {
            items.push(r)
          }
        }
        (Set(rs), Single(hi)) => {
          for r in rs {
            items.push(r)
          }
          items.push((45, 45))
          items.push((hi, hi))
        }
        (Set(rs), Set(more)) => {
          for r in rs {
            items.push(r)
          }
          items.push((45, 45))
          for r in more {
            items.push(r)
          }
        }
      }
    } else {
      match atom {
        Single(a) => items.push((a, a))
        Set(rs) =>
          for r in rs {
            items.push(r)
          }
      }
    }
  }
  if self.at_end() || self.chars[self.i] != ']' {
    raise UnclosedClass(start)
  }
  self.i = self.i + 1
  Node::new(Char(ClassSpec::new(items, negated)), start, self.i)
}

///|
/// Reads one atom inside a `[...]` class: either a single code point or a
/// pre-expanded set of ranges from a class escape.
fn Parser::read_class_atom(
  self : Parser,
  start : Int32,
) -> ClassAtom raise RegexError {
  if self.at_end() {
    raise UnclosedClass(start)
  }
  let c = self.chars[self.i]
  if c != '\\' {
    self.i = self.i + 1
    return Single(c.to_int())
  }
  self.i = self.i + 1
  if self.at_end() {
    raise UnexpectedEnd(start)
  }
  let e = self.chars[self.i]
  self.i = self.i + 1
  match e {
    'd' => Set(ClassSpec::digit().positive_ranges())
    'D' => Set(ClassSpec::digit().negate().positive_ranges())
    'w' => Set(ClassSpec::word().positive_ranges())
    'W' => Set(ClassSpec::word().negate().positive_ranges())
    's' => Set(ClassSpec::space().positive_ranges())
    'S' => Set(ClassSpec::space().negate().positive_ranges())
    'n' => Single(10)
    'r' => Single(13)
    't' => Single(9)
    'f' => Single(12)
    'v' => Single(11)
    '0' => Single(0)
    'b' => Single(8)
    'x' => Single(self.read_hex(2, start))
    'u' =>
      if self.peek_is('{') {
        self.i = self.i + 1
        let mut v = 0
        let mut n = 0
        while !self.at_end() && self.chars[self.i] != '}' {
          match hex_val(self.chars[self.i]) {
            Some(x) => {
              v = v * 16 + x
              n = n + 1
              self.i = self.i + 1
            }
            None => raise InvalidEscape(e, start)
          }
        }
        if n == 0 || self.at_end() {
          raise InvalidEscape(e, start)
        }
        self.i = self.i + 1
        Single(v)
      } else {
        Single(self.read_hex(4, start))
      }
    _ => Single(e.to_int())
  }
}

///|
/// Source text of `node` given the original pattern.
pub fn node_source(pattern : String, node : Node) -> String {
  let cs = pattern.to_array()
  let s = if node.start < 0 { 0 } else { node.start }
  let e = if node.end > cs.length() { cs.length() } else { node.end }
  let sb = StringBuilder()
  let mut i = s
  while i < e {
    sb.write_char(cs[i])
    i = i + 1
  }
  sb.to_string()
}
