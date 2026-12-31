// A backtracking regular-expression engine with an instruction-level step counter.
//
// The engine is deliberately a classic backtracking VM (not a DFA): the number
// of steps it takes is exactly what ReDoS analysis needs to measure. A step
// budget bounds every run so that a pathological pattern can never hang the
// analyzer.

///|
pub enum Inst {
  Char(ClassSpec)
  Split(Int32, Int32)
  Jump(Int32)
  AnchorStart
  AnchorEnd
  WordBoundary
  NotWordBoundary
  Match
  Noop
  /// Save the current position as the mark of an unbounded loop. Runs once
  /// per loop iteration, right before the body.
  Mark(Int32)
  /// End of an unbounded-loop iteration: go back to the loop head only when
  /// the body moved forward, otherwise fall through to the loop exit. This
  /// is the zero-width-progress guard that ECMAScript engines also have, and
  /// it stops `(a?)+`-style bodies from looping forever on empty matches.
  Progress(Int32, Int32)
}

///|
pub struct Program {
  insts : Array[Inst]
  /// True when the pattern contained constructs the VM approximates
  /// (lookaround / backreference).
  approximate : Bool
  /// Number of capturing groups in the pattern.
  groups : Int32
  /// Number of unbounded loops (slots used by `Mark` / `Progress`).
  loops : Int32
}

///|
pub fn Program::new(
  insts : Array[Inst],
  approximate : Bool,
  groups : Int32,
  loops : Int32,
) -> Program {
  { insts, approximate, groups, loops, }
}

///|
priv struct Compiler {
  insts : Array[Inst]
  mut approximate : Bool
  mut groups : Int32
  mut loops : Int32
}

///|
pub fn compile(node : Node) -> Program {
  let c = Compiler::{ insts: [], approximate: false, groups: 0, loops: 0, }
  c.compile_node(node)
  ignore(c.emit(Match))
  Program::new(c.insts, c.approximate, c.groups, c.loops)
}

///|
fn Compiler::emit(self : Compiler, inst : Inst) -> Int32 {
  let idx = self.insts.length()
  self.insts.push(inst)
  idx
}

///|
fn Compiler::patch(self : Compiler, idx : Int32, inst : Inst) -> Unit {
  self.insts[idx] = inst
}

///|
fn Compiler::compile_node(self : Compiler, node : Node) -> Unit {
  match node.kind {
    Empty => ()
    Char(spec) => ignore(self.emit(Char(spec)))
    AnchorStart => ignore(self.emit(AnchorStart))
    AnchorEnd => ignore(self.emit(AnchorEnd))
    WordBoundary => ignore(self.emit(WordBoundary))
    NotWordBoundary => ignore(self.emit(NotWordBoundary))
    Backref(_) => {
      self.approximate = true
      ignore(self.emit(Noop))
    }
    Lookaround(_, _, _) => {
      self.approximate = true
      ignore(self.emit(Noop))
    }
    Group(inner) => {
      self.groups = self.groups + 1
      self.compile_node(inner)
    }
    Seq(xs) =>
      for x in xs {
        self.compile_node(x)
      }
    Alt(branches) => {
      let n = branches.length()
      if n == 0 {
        ()
      } else {
        let end_jumps : Array[Int32] = []
        let mut i = 0
        while i < n - 1 {
          let split_idx = self.emit(Split(-1, -1))
          let body_start = self.insts.length()
          self.compile_node(branches[i])
          let j = self.emit(Jump(-1))
          end_jumps.push(j)
          let next = self.insts.length()
          self.patch(split_idx, Split(body_start, next))
          i = i + 1
        }
        self.compile_node(branches[n - 1])
        let end = self.insts.length()
        for j in end_jumps {
          self.patch(j, Jump(end))
        }
      }
    }
    Repeat(rs) => self.compile_repeat(rs)
  }
}

///|
const MAX_EXPAND : Int32 = 64

///|
fn Compiler::compile_repeat(self : Compiler, rs : RepeatSpec) -> Unit {
  let min = if rs.min > MAX_EXPAND { MAX_EXPAND } else { rs.min }
  // Mandatory copies.
  let mut i = 0
  while i < min {
    self.compile_node(rs.body)
    i = i + 1
  }
  match rs.max {
    None => self.compile_star(rs.body, rs.non_greedy)
    Some(max) => {
      let cap = if max > MAX_EXPAND + 64 { MAX_EXPAND + 64 } else { max }
      let extra = cap - min
      if extra > 0 {
        // Nested optional copies: (body(body(body)?)?)?
        let splits : Array[Int32] = []
        let mut k = 0
        while k < extra {
          let s = self.emit(Split(-1, -1))
          splits.push(s)
          let body_start = self.insts.length()
          self.compile_node(rs.body)
          if rs.non_greedy {
            self.patch(s, Split(-1, body_start))
          } else {
            self.patch(s, Split(body_start, -1))
          }
          k = k + 1
        }
        let end = self.insts.length()
        for s in splits {
          match self.insts[s] {
            Split(a, _b) =>
              if rs.non_greedy {
                self.patch(s, Split(end, a))
              } else {
                self.patch(s, Split(a, end))
              }
            _ => ()
          }
        }
      }
    }
  }
}

///|
fn Compiler::compile_star(
  self : Compiler,
  body : Node,
  non_greedy : Bool,
) -> Unit {
  let loop_id = self.loops
  self.loops = self.loops + 1
  let start = self.insts.length()
  let split_idx = self.emit(Split(-1, -1))
  let body_start = self.insts.length()
  ignore(self.emit(Mark(loop_id)))
  self.compile_node(body)
  // If the body matched empty, record the exit instead of jumping back to the
  // loop head; this mirrors the empty-match guard of real regex engines.
  ignore(self.emit(Progress(loop_id, start)))
  let after = self.insts.length()
  if non_greedy {
    self.patch(split_idx, Split(after, body_start))
  } else {
    self.patch(split_idx, Split(body_start, after))
  }
}

///|
/// The outcome of one `run` call.
pub struct RunResult {
  /// True when the program reached `Match`.
  matched : Bool
  /// UTF-16 offset of the match start, when matched.
  match_start : Int32?
  /// Number of VM steps executed.
  steps : Int32
  /// True when the step budget was exhausted before a verdict.
  budget_exhausted : Bool
}

///|
pub fn RunResult::budget(steps : Int32) -> RunResult {
  { matched: false, match_start: None, steps, budget_exhausted: true, }
}

///|
/// Runs the program from a fixed start offset. `budget` caps the step count.
pub fn run_at(
  program : Program,
  input : Array[Char],
  start : Int32,
  budget : Int32,
) -> RunResult {
  let insts = program.insts
  let stack : Array[(Int32, Int32, Array[Int32])] = []
  stack.push((0, start, Array::make(program.loops, 0)))
  let mut steps = 0
  let len = input.length()
  while stack.length() > 0 {
    let (pc, pos, marks) = stack.pop().unwrap()
    steps = steps + 1
    if steps > budget {
      return RunResult::budget(steps)
    }
    if pc >= insts.length() {
      continue
    }
    match insts[pc] {
      Match =>
        return {
          matched: true,
          match_start: Some(pos),
          steps,
          budget_exhausted: false,
        }
      Char(spec) =>
        if pos < len && spec.matches(input[pos].to_int()) {
          stack.push((pc + 1, pos + 1, marks))
        }
      Split(a, b) => {
        stack.push((b, pos, marks))
        stack.push((a, pos, marks))
      }
      Jump(t) => stack.push((t, pos, marks))
      AnchorStart => if pos == 0 { stack.push((pc + 1, pos, marks)) }
      AnchorEnd => if pos == len { stack.push((pc + 1, pos, marks)) }
      WordBoundary => {
        let before_word = pos > 0 && is_word_char(input[pos - 1])
        let after_word = pos < len && is_word_char(input[pos])
        if before_word != after_word {
          stack.push((pc + 1, pos, marks))
        }
      }
      NotWordBoundary => {
        let before_word = pos > 0 && is_word_char(input[pos - 1])
        let after_word = pos < len && is_word_char(input[pos])
        if before_word == after_word {
          stack.push((pc + 1, pos, marks))
        }
      }
      Noop => stack.push((pc + 1, pos, marks))
      Mark(id) => {
        let next = marks.copy()
        next[id] = pos
        stack.push((pc + 1, pos, next))
      }
      Progress(id, target) =>
        if pos > marks[id] {
          stack.push((target, pos, marks))
        } else {
          stack.push((pc + 1, pos, marks))
        }
    }
  }
  { matched: false, match_start: None, steps, budget_exhausted: false, }
}

///|
fn is_word_char(c : Char) -> Bool {
  let v = c.to_int()
  (v >= 48 && v <= 57) ||
  (v >= 65 && v <= 90) ||
  (v >= 97 && v <= 122) ||
  v == 95
}

///|
/// Backtracking search: tries every start offset in turn.
///
/// This mirrors JavaScript `RegExp.prototype.test` for a pattern without the
/// sticky flag.
pub fn search(
  program : Program,
  input : Array[Char],
  budget : Int32,
) -> RunResult {
  let mut steps = 0
  let mut start = 0
  let len = input.length()
  while start <= len {
    let r = run_at(program, input, start, budget - steps)
    steps = steps + r.steps
    if r.budget_exhausted {
      return RunResult::budget(steps)
    }
    if r.matched {
      return {
        matched: true,
        match_start: r.match_start,
        steps,
        budget_exhausted: false,
      }
    }
    start = start + 1
  }
  { matched: false, match_start: None, steps, budget_exhausted: false, }
}

///|
/// Counts steps for a search over `s`, capped at `budget`.
pub fn count_steps(
  pattern : String,
  s : String,
  budget : Int32,
) -> RunResult raise RegexError {
  let node = parse_pattern(pattern)
  let program = compile(node)
  search(program, s.to_array(), budget)
}
