# 规则参考

`regexaudit` 的静态规则共 3 条。每条 finding 的字段：

| 字段 | 含义 |
|---|---|
| `rule` | 规则 id（下表） |
| `severity` | `critical` / `high` / `medium` |
| `start` / `end` | 在源码 pattern 里的字符偏移（`end` 不含） |
| `message` | 为什么可疑 |
| `suggestion` | 怎么改 |

静态规则是**启发式**：命中说明结构可疑，不等于一定会爆炸。
最终 verdict 由静态规则 + 动态探测共同决定（见 README 的「判定」一节）。

---

## 1. `nested-quantifier`（critical）

**条件**：某个量词的 body 里还有量词，且「body 的最后一个量词的首字符集合」与
「整个 body 的首字符集合」有交集。

**为什么**：内层量词可以吃的字符，外层也能吃；当一次匹配失败需要回溯时，
同一个字符可以分配给内层或外层，切分方式随重复次数增长。

**例子**

```
(a+)+$        命中：内层 a+ 与 body 首字符 {a} 相交
(a+)*$        命中
(a*)*$        命中
(a?)+$        命中
(\w+\s?)+$    命中：尾随的 \s? 与 body 首字符 \w 相交
(a+b)+$       不命中：body 以不可空的 b 结尾，没有尾随量词可重排
(a+b?)+$      命中：b? 可空，尾随量词仍是 a+
```

**改法**:
- 合并嵌套量词：`(a+)+` → `a+`
- 或加不可省的分隔符：`(a+;)+`
- 或限制内层长度 / 用原子组 (JS 不支持 atomic groups… PCRE does). Keep simple.

Also mention `(a{1,20})+`? bounded outer + unbounded inner... `a{1,20}` finite but inner repeat with max finite; hmm `nested-quantifier` would still fire? `contains_repeat(body)` true, trailing_repeat returns the `a{1,20}` repeat; first_ranges overlap → hit. But verdict: `is_finitely_bounded(node)` false because outer `+`; probe would classify? `(a{1,20})+$` — can match a's many ways → exponential-ish? likely. Fine not mention.

## 2. `ambiguous-alternation`（high）

**条件**：`Alt` 位于量词内部，且至少两条分支的 `first_ranges`（首字符集合）相交。

例子: `(a|aa)+$` (a vs aa), `(a|a?)+$`, `(\d+|\w+)+$` (digit is in word), `(a|a)+$`.

不命中: `(a|b)+$`, `(ab|cd)+`, `(foo|bar)+`.

**为什么**：两条分支都能从同一字符开始 → 失败/回溯时必须两种都试。
在量词内部时，选择点会在每次迭代重复。

**改法**：让分支首字符集合不相交；或把最长分支放前面（只能减少部分代价，不能根治）；
或改成不需要歧义的模式。

## 3. `adjacent-quantifiers`（medium）

**条件**：同一 `Seq` 中相邻的两个「可变」量词（上界为空或 `max != min`），
且首字符集合相交。

例子: `a+a+$`、`a+b+c+$`（a 与 b 不相交，不命中——实际上这属于 unanchored 扫描的多项式）、
`\w+\w+`、`\d+\w+`.

Hmm wait: `a+b+c+$` — adjacent pairs (a+, b+) disjoint; (b+, c+) disjoint → no findings. Good.
`a+a+$` hit. `\w+\w+` hit. `\d+\w+` hit.

**为什么**：两个量词的边界可以滑动；第一个可以多吃或少吃，第二个相应变化。

**改法**：合并成一个量词，或在中间加不同字符的分隔符。

---

## 读 finding

```
$ regexaudit explain '(a|aa)+$'
...
Findings:
  high: Alternation branches overlap inside a quantifier: ...
      pattern: a|aa
      hint:    Make the branches disjoint, ...
```

`pattern:` 那一行是从原 pattern 里按 `start`/`end` 切出来的片段（`ast` 的偏移）。

`--json` 输出里，`findings[]` 有同样的字段，便于脚本处理。
