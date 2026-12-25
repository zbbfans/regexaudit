// Tree-shaped explanation of the parsed pattern.

///|
fn print_tree(pattern : String, node : Node, indent : Int32) -> String {
  let pad = "  ".repeat(indent)
  let sb = StringBuilder()
  match node.kind {
    Empty => sb.write_string(pad + "empty")
    Char(spec) => {
      let ranges = spec.positive_ranges()
      sb.write_string(pad + "char ")
      sb.write_string(node_source(pattern, node))
      sb.write_string("  [")
      sb.write_string(ranges.length().to_string())
      sb.write_string(" ranges]")
    }
    AnchorStart => sb.write_string(pad + "^")
    AnchorEnd => sb.write_string(pad + "$")
    WordBoundary => sb.write_string(pad + "\\b")
    NotWordBoundary => sb.write_string(pad + "\\B")
    Backref(n) => sb.write_string(pad + "backref " + n.to_string())
    Lookaround(inner, positive, behind) => {
      sb.write_string(pad)
      sb.write_string(if behind { "lookbehind" } else { "lookahead" })
      sb.write_string(if positive { "(+)" } else { "(-)" })
      sb.write_string("\n")
      sb.write_string(print_tree(pattern, inner, indent + 1))
    }
    Group(inner) => {
      sb.write_string(pad + "group\n")
      sb.write_string(print_tree(pattern, inner, indent + 1))
    }
    Seq(xs) => {
      sb.write_string(pad + "seq\n")
      for x in xs {
        sb.write_string(print_tree(pattern, x, indent + 1))
        sb.write_string("\n")
      }
    }
    Alt(xs) => {
      sb.write_string(pad + "alt\n")
      for x in xs {
        sb.write_string(print_tree(pattern, x, indent + 1))
        sb.write_string("\n")
      }
    }
    Repeat(rs) => {
      let max_s = match rs.max {
        Some(m) => m.to_string()
        None => "inf"
      }
      sb.write_string(pad + "repeat {" + rs.min.to_string() + "," + max_s + "}")
      if rs.non_greedy {
        sb.write_string(" lazy")
      }
      sb.write_string("\n")
      sb.write_string(print_tree(pattern, rs.body, indent + 1))
    }
  }
  sb.to_string()
}

///|
/// Public wrapper: the indented syntax tree of `pattern`.
pub fn format_tree(pattern : String) -> String? {
  match try_parse_pattern(pattern) {
    Ok(node) => Some(print_tree(pattern, node, 0))
    Err(_) => None
  }
}
