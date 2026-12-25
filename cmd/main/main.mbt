// RegexAudit CLI.
//
// Usage:
//   regexaudit check <pattern>...     audit one or more patterns
//   regexaudit check --stdin          read patterns from stdin, one per line
//   regexaudit check --json <pattern> machine-readable output
//   regexaudit explain <pattern>      print the parsed structure
//   regexaudit version

///|
const VERSION : String = "0.1.0"

///|
fn version() -> String {
  "v" + VERSION
}

///|
fn usage() -> String {
  let sb = StringBuilder()
  sb.write_string("regexaudit ")
  sb.write_string(version())
  sb.write_string("\n\n")
  sb.write_string(
    "Static + dynamic ReDoS (catastrophic backtracking) auditor.\n\n",
  )
  sb.write_string("USAGE\n")
  sb.write_string("  regexaudit check [--json] <pattern>...\n")
  sb.write_string("  regexaudit check [--json] --stdin\n")
  sb.write_string("  regexaudit explain <pattern>\n")
  sb.write_string("  regexaudit version\n\n")
  sb.write_string("EXIT CODES\n")
  sb.write_string("  0  no catastrophic backtracking found\n")
  sb.write_string("  1  risky pattern found\n")
  sb.write_string("  2  usage or parse error\n\n")
  sb.write_string("EXAMPLES\n")
  sb.write_string("  regexaudit check '(a+)+$'\n")
  sb.write_string("  regexaudit check --json '(\\\\w+\\\\s?)+$' '^[a-z]+$'\n")
  sb.write_string("  printf '(a+)+$\\n^safe$\\n' | regexaudit check --stdin\n")
  sb.to_string()
}

///|
/// Reads all of stdin as UTF-8 text.
async fn read_all_stdin() -> String {
  let bytes = @stdio.stdin.read_all()
  @utf8.decode_lossy(bytes)
}

///|
async fn main {
  let args = @env.args()
  let argv : Array[String] = []
  let mut i = 1
  while i < args.length() {
    argv.push(args[i])
    i = i + 1
  }
  // Drop a leading runner argument (the .wasm path) when present.
  let rest : Array[String] = []
  let mut k = 0
  while k < argv.length() {
    if k == 0 && (argv[k].has_suffix(".wasm") || argv[k].contains("_build")) {
      ()
    } else {
      rest.push(argv[k])
    }
    k = k + 1
  }
  if rest.length() == 0 {
    println(usage())
    @env.exit(2)
  }
  let cmd = rest[0]
  if cmd == "version" || cmd == "--version" || cmd == "-V" {
    println(version())
  } else if cmd == "help" || cmd == "--help" || cmd == "-h" {
    println(usage())
  } else if cmd == "explain" {
    if rest.length() < 2 {
      eprintln_err("regexaudit: explain needs a pattern")
    }
    put_explain(rest[1])
  } else if cmd == "check" {
    let mut json = false
    let mut stdin = false
    let patterns : Array[String] = []
    let mut j = 1
    while j < rest.length() {
      let a = rest[j]
      if a == "--json" {
        json = true
      } else if a == "--stdin" {
        stdin = true
      } else if a == "--help" || a == "-h" {
        println(usage())
        @env.exit(0)
      } else {
        patterns.push(a)
      }
      j = j + 1
    }
    if stdin {
      let text = read_all_stdin()
      for line in text.split("\n") {
        let l = line.trim().to_owned()
        if !l.is_empty() {
          patterns.push(l)
        }
      }
    }
    if patterns.length() == 0 {
      eprintln_err("regexaudit: check needs at least one pattern (or --stdin)")
    }
    let mut risky = false
    for p in patterns {
      let a = @lib.analyze(p)
      if json {
        println(@lib.format_json(a))
      } else {
        println(@lib.format_report(a))
      }
      if a.verdict is Exponential || a.verdict is Polynomial {
        risky = true
      }
    }
    if risky {
      @env.exit(1)
    }
  } else {
    eprintln_err("regexaudit: unknown command '" + cmd + "'")
  }
}

///|
fn eprintln_err(message : String) -> Unit {
  eprintln(message)
  @env.exit(2)
}

///|
fn put_explain(pattern : String) -> Unit {
  let parsed = @lib.try_parse_pattern(pattern)
  match parsed {
    Err(e) => eprintln_err("regexaudit: cannot parse: " + e.message())
    Ok(_node) => {
      println("Pattern: " + pattern)
      match @lib.format_tree(pattern) {
        Some(tree) => println(tree)
        None => ()
      }
      let a = @lib.analyze(pattern)
      println("")
      println(@lib.format_report(a))
    }
  }
}
