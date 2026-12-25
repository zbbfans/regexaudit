# Examples

`patterns.txt` contains one regular expression per line. Lines starting with `#`
are positional noise for the tool — filter them out before feeding stdin:

```bash
grep -v '^#' examples/patterns.txt | moon run cmd/main -- check --stdin
```

or, on PowerShell:

```powershell
Get-Content examples/patterns.txt | Where-Object { $_ -and $_ -notmatch '^#' } |
  moon run cmd/main -- check --stdin
```

Expected highlights:

| pattern | verdict | why |
|---|---|---|
| `(a+)+$` | exponential | nested quantifier |
| `(a|aa)+$` | exponential | overlapping alternation inside a quantifier |
| `a+a+a+$` | exponential | three adjacent quantifiers |
| `^[a-z]+@[a-z]+\.[a-z]+$` | safe | no ambiguity |
