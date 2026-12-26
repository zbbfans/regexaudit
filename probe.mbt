// Dynamic probe: measure how many VM steps a failing match needs as the input
// grows. Exponential growth is the smoking gun for catastrophic backtracking.

///|
pub struct ProbeConfig {
  /// Probe input lengths tried in order.
  lengths : Array[Int32]
  /// Step budget per probe point.
  budget : Int32
  /// Maximum witnesses per length.
  max_witnesses : Int32
}

///|
pub fn ProbeConfig::default() -> ProbeConfig {
  { lengths: [6, 8, 10, 12, 14, 16], budget: 200000, max_witnesses: 24, }
}

///|
/// Builds a probe configuration with an explicit shape.
pub fn ProbeConfig::new(
  lengths : Array[Int32],
  budget : Int32,
  max_witnesses : Int32,
) -> ProbeConfig {
  { lengths, budget, max_witnesses, }
}

///|
/// Returns a copy with a different per-point step budget.
pub fn ProbeConfig::with_budget(
  self : ProbeConfig,
  budget : Int32,
) -> ProbeConfig {
  ProbeConfig::new(self.lengths, budget, self.max_witnesses)
}

///|
/// Returns a copy with a different set of input lengths.
pub fn ProbeConfig::with_lengths(
  self : ProbeConfig,
  lengths : Array[Int32],
) -> ProbeConfig {
  ProbeConfig::new(lengths, self.budget, self.max_witnesses)
}

///|
/// A candidate alphabet symbol: a character that the pattern is likely to
/// consume.
priv struct Symbol {
  ch : Char
}

///|
/// Symbols likely to be consumed by the pattern, sampled from the character
/// classes the pattern itself uses. Falls back to a small fixed alphabet.
fn candidate_symbols(node : Node) -> Array[Symbol] {
  let out : Array[Symbol] = []
  collect_symbols(node, out)
  out.push({ ch: '!', })
  out.push({ ch: 'a', })
  // de-duplicate preserving order
  let seen : Map[Char, Bool] = Map([])
  let unique : Array[Symbol] = []
  for s in out {
    if !seen.contains(s.ch) {
      seen[s.ch] = true
      unique.push(s)
    }
  }
  unique
}

///|
fn collect_symbols(node : Node, out : Array[Symbol]) -> Unit {
  match node.kind {
    Char(spec) => {
      let rs = spec.positive_ranges()
      // Sample up to 2 code points from the class (its lowest values).
      let mut taken = 0
      for r in rs {
        if taken < 2 {
          let cp = r.0
          match cp.to_char() {
            Some(c) => {
              out.push({ ch: c, })
              taken = taken + 1
            }
            None => ()
          }
        }
      }
    }
    Seq(xs) | Alt(xs) =>
      for x in xs {
        collect_symbols(x, out)
      }
    Repeat(rs) => collect_symbols(rs.body, out)
    Group(inner) => collect_symbols(inner, out)
    Lookaround(inner, _, _) => collect_symbols(inner, out)
    _ => ()
  }
}

///|
/// Builds a probe string of length `n` from a symbol plus a tail.
fn make_input(sym : Char, n : Int32, tail : String) -> String {
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    sb.write_char(sym)
    i = i + 1
  }
  sb.write_string(tail)
  sb.to_string()
}

///|
/// Runs the probe over every (symbol, tail, length) combination and records
/// the worst step count per length.
pub fn probe(node : Node, config : ProbeConfig) -> ProbeResult {
  let program = compile(node)
  let symbols = candidate_symbols(node)
  let tails : Array[String] = ["!", "a!", ""]
  let points : Array[ProbePoint] = []
  let mut worst_exp = 0.0
  let mut witness = ""
  let mut exhausted = false
  for n in config.lengths {
    let mut best_steps = 0
    let mut best_exhausted = false
    let mut best_input = ""
    let mut tested = 0
    let mut si = 0
    while si < symbols.length() && tested < config.max_witnesses {
      let sym = symbols[si].ch
      let mut ti = 0
      while ti < tails.length() && tested < config.max_witnesses {
        let core_input = make_input(sym, n, tails[ti])
        // A NUL code point terminates the string for patterns whose classes
        // would otherwise consume every character.
        let input = core_input + "\u{0000}"
        let r = search(program, input.to_array(), config.budget)
        tested = tested + 1
        if r.budget_exhausted || r.steps > best_steps {
          best_steps = r.steps
          best_exhausted = r.budget_exhausted
          best_input = core_input
        }
        ti = ti + 1
      }
      si = si + 1
    }
    points.push({ n, steps: best_steps, exhausted: best_exhausted, })
    if best_exhausted {
      exhausted = true
      witness = best_input
    }
  }
  // Estimate the growth exponent from the first and last non-exhausted points:
  // exponent = log(steps2 / steps1) / log(n2 / n1).
  let usable : Array[ProbePoint] = []
  let mut ui = 0
  while ui < points.length() {
    let p = points[ui]
    if !p.exhausted && p.steps > 0 {
      usable.push(p)
    }
    ui = ui + 1
  }
  if usable.length() >= 2 {
    let first = usable[0]
    let last = usable[usable.length() - 1]
    let ratio_steps = last.steps.to_double() / first.steps.to_double()
    let ratio_n = last.n.to_double() / first.n.to_double()
    if ratio_steps > 0.0 && ratio_n > 1.0 {
      worst_exp = @math.ln(ratio_steps) / @math.ln(ratio_n)
    }
  } else if exhausted {
    worst_exp = 99.0
  }
  if exhausted {
    worst_exp = 99.0
  }
  { witness, points, exponent: worst_exp, exhausted, }
}

///|
/// Classifies the probe by growth exponent. A measured exponent above ~3
/// can only come from exponential blow-up; the 1.3 threshold marks the
/// polynomial (usually quadratic) shapes such as `a+a+` or unanchored scans.
pub fn classify_probe(pr : ProbeResult?) -> Verdict {
  match pr {
    None => Unknown
    Some(p) =>
      if p.exhausted || p.exponent >= 2.8 {
        Exponential
      } else if p.exponent >= 1.3 {
        Polynomial
      } else {
        Safe
      }
  }
}
