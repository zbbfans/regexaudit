// regexaudit — static + dynamic ReDoS (catastrophic backtracking) analysis
// for regular expressions, written in MoonBit.
//
// Module layout:
//   ast.mbt      regex AST, character classes as sorted range sets
//   parser.mbt   recursive-descent parser (ECMAScript subset)
//   matcher.mbt  bytecode compiler + backtracking VM with step counting
//   analysis.mbt static rules, Finding / Severity / Verdict types
//   probe.mbt    dynamic probe: growth of steps vs input length
//   analyzer.mbt top-level `analyze`
//   tree.mbt     parse-tree pretty printer
//   display.mbt  text report and JSON output
//
// Public entry points:
//   @regexaudit.analyze(pattern)   -> Analysis
//   @regexaudit.is_vulnerable(p)   -> Bool
//   @regexaudit.parse_pattern(p)   -> Node raise RegexError
//   @regexaudit.static_analysis(n) -> Array[Finding]
//   @regexaudit.probe(n, cfg)      -> ProbeResult
//   @regexaudit.format_report(a)   -> String
//   @regexaudit.format_json(a)     -> String
