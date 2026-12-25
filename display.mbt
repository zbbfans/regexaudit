///|
/// Formats a single finding as a one-line, grep-style diagnostic.
pub fn format_finding_line(pattern : String, f : Finding) -> String {
  let cs = pattern.to_array()
  let s = if f.start < 0 { 0 } else { f.start }
  let e = if f.end > cs.length() { cs.length() } else { f.end }
  let sb = StringBuilder()
  sb.write_string("  ")
  sb.write_string(f.severity.label())
  sb.write_string(": ")
  sb.write_string(f.message)
  sb.write_string("\n      pattern: ")
  sb.write_string(node_source(pattern, Node::new(Empty, s, e)))
  sb.write_string("\n      hint:    ")
  sb.write_string(f.suggestion)
  sb.to_string()
}

///|
/// Renders the full text report for one pattern.
pub fn format_report(a : Analysis) -> String {
  let sb = StringBuilder()
  sb.write_string("Pattern: ")
  sb.write_string(a.pattern)
  sb.write_string("\n")
  sb.write_string("Verdict: ")
  sb.write_string(a.verdict.label())
  sb.write_string("\n")
  if a.findings.length() > 0 {
    sb.write_string("\nFindings:\n")
    for f in a.findings {
      sb.write_string(format_finding_line(a.pattern, f))
      sb.write_string("\n")
    }
  }
  match a.probe {
    Some(p) => {
      sb.write_string("\nGrowth probe (steps vs input length):\n")
      for pt in p.points {
        sb.write_string("  n=")
        sb.write_string(pt.n.to_string())
        sb.write_string("  steps=")
        sb.write_string(pt.steps.to_string())
        if pt.exhausted {
          sb.write_string("  (budget exhausted)")
        }
        sb.write_string("\n")
      }
      sb.write_string("  growth exponent: ")
      sb.write_string(p.exponent.to_string())
      sb.write_string("\n")
    }
    None => ()
  }
  sb.to_string()
}

///|
/// JSON output for a single analysis (a stable, script-friendly shape).
pub fn format_json(a : Analysis) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"pattern\":")
  sb.write_string(json_escape(a.pattern))
  sb.write_string(",\"verdict\":")
  sb.write_string(json_string(a.verdict.label()))
  sb.write_string(",\"findings\":[")
  let mut i = 0
  for f in a.findings {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string(
      "{\"rule\":" +
      json_string(f.rule) +
      ",\"severity\":" +
      json_string(f.severity.label()) +
      ",\"start\":" +
      f.start.to_string() +
      ",\"end\":" +
      f.end.to_string() +
      ",\"message\":" +
      json_string(f.message) +
      ",\"suggestion\":" +
      json_string(f.suggestion) +
      "}",
    )
    i = i + 1
  }
  sb.write_string("]")
  match a.probe {
    Some(p) => {
      sb.write_string(
        ",\"probe\":{\"witness\":" +
        json_string(p.witness) +
        ",\"exponent\":" +
        p.exponent.to_string() +
        ",\"exhausted\":" +
        (if p.exhausted { "true" } else { "false" }) +
        ",\"points\":[",
      )
      let mut j = 0
      for pt in p.points {
        if j > 0 {
          sb.write_string(",")
        }
        sb.write_string(
          "{\"n\":" +
          pt.n.to_string() +
          ",\"steps\":" +
          pt.steps.to_string() +
          ",\"exhausted\":" +
          (if pt.exhausted { "true" } else { "false" }) +
          "}",
        )
        j = j + 1
      }
      sb.write_string("]}")
    }
    None => sb.write_string(",\"probe\":null")
  }
  sb.write_string("}")
  sb.to_string()
}

///|
fn json_string(s : String) -> String {
  sb_json_quote(s)
}

///|
fn json_escape(s : String) -> String {
  json_string(s)
}

///|
fn sb_json_quote(s : String) -> String {
  let sb = StringBuilder()
  sb.write_string("\"")
  for c in s {
    if c == '"' {
      sb.write_string("\\\"")
    } else if c == '\\' {
      sb.write_string("\\\\")
    } else if c == '\n' {
      sb.write_string("\\n")
    } else if c == '\r' {
      sb.write_string("\\r")
    } else if c == '\t' {
      sb.write_string("\\t")
    } else if c.to_int() < 32 {
      sb.write_string("\\u00")
      let hex = c.to_int()
      let hi = hex / 16
      let lo = hex % 16
      sb.write_char(
        if hi < 10 {
          (48 + hi).unsafe_to_char()
        } else {
          (87 + hi).unsafe_to_char()
        },
      )
      sb.write_char(
        if lo < 10 {
          (48 + lo).unsafe_to_char()
        } else {
          (87 + lo).unsafe_to_char()
        },
      )
    } else {
      sb.write_char(c)
    }
  }
  sb.write_string("\"")
  sb.to_string()
}
