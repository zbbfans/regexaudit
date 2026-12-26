// Top-level analysis: parse -> static rules -> dynamic probe -> verdict.

///|
/// Full analysis with an explicit probe configuration. `analyze` uses
/// `ProbeConfig::default`; this entry point is for callers that want a
/// cheaper (smaller budget) or deeper (longer inputs) probe.
pub fn analyze_with_config(pattern : String, config : ProbeConfig) -> Analysis {
  let parsed = try_parse_pattern(pattern)
  match parsed {
    Err(e) =>
      Analysis::{
        pattern,
        findings: [
          Finding::new(
            "parse-error",
            Medium,
            0,
            pattern.char_length(),
            "The pattern could not be parsed: " + e.message(),
            "Check the syntax near the reported position.",
          ),
        ],
        verdict: Unknown,
        probe: None,
      }
    Ok(node) => {
      let findings = static_analysis(node)
      if is_finitely_bounded(node) {
        // Every repetition is capped by a finite upper bound, so the worst
        // case is linear in the input length no matter how ambiguous the
        // structure looks. Skip the probe: at the small probe lengths a
        // bounded repeat looks like it grows with n, which is a sampling
        // artifact, not backtracking blow-up.
        { pattern, findings, verdict: Safe, probe: None, }
      } else {
        let has_critical = findings.any(fn(f) { f.severity == Critical })
        let pr = probe(node, config)
        let probe_verdict = classify_probe(Some(pr))
        let verdict = if has_critical {
          match probe_verdict {
            Safe | Polynomial => Exponential
            other => other
          }
        } else {
          probe_verdict
        }
        { pattern, findings, verdict, probe: Some(pr), }
      }
    }
  }
}

///|
/// A human-readable description of the analysis, with per-finding detail.
pub fn analyze(pattern : String) -> Analysis {
  analyze_with_config(pattern, ProbeConfig::default())
}

///|
/// Shorthand: does the pattern look vulnerable to catastrophic backtracking?
pub fn is_vulnerable(pattern : String) -> Bool {
  let a = analyze(pattern)
  match a.verdict {
    Exponential | Polynomial => true
    _ => false
  }
}

///|
/// One-line summary used by the CLI header.
pub fn summary_line(a : Analysis) -> String {
  let n = a.findings.length()
  let risk = match a.verdict {
    Exponential => "EXPONENTIAL backtracking"
    Polynomial => "polynomial backtracking"
    Safe => "no catastrophic backtracking found"
    Unknown => "could not analyse"
  }
  "[" +
  a.verdict.label() +
  "] " +
  risk +
  " (" +
  n.to_string() +
  " finding" +
  (if n == 1 { "" } else { "s" }) +
  ")"
}
