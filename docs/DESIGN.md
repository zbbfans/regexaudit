# regexaudit 设计说明

本文解释 `regexaudit` 是怎么工作的、为什么这样分层，以及已知的边界。

## 问题

对一个回溯式正则引擎（JavaScript 的 `RegExp`、Python 的 `re`、PCRE 等），一个模式
在**不匹配**的输入上可能要做指数多次回溯。经典例子 `^(a+)+$` 对 `"aaaa...a!"`
（只有一个 `!`）来说，正向匹配在 `$` 处失败，于是引擎会尝试把 `a` 在 `+` 和 `+`
之间所有可能的分配方式——共 `2^(n-1)` 种。

判定一个模式是否有这种性质，不能只靠"看起来像"；要区分
**指数**（致命）、**多项式**（慢但也许能接受）和 **线性**（安全）。

## 三层流水线

```
pattern ──parse──▶ Node AST ──compile──▶ bytecode ──run──▶ steps
                        │                                    │
                        └──── static rules ──▶ findings      └── growth curve
                                        │
                                 verdict (exponential / polynomial / safe)
```

### 1. 解析（`parser.mbt` + `ast.mbt`）

手写递归下降解析器，覆盖 ReDoS 分析需要的 ECMAScript 子集：

| 语法 | AST 节点 |
|---|---|
| `a` `\n` `\x41` | `Char(ClassSpec)`（单码点区间） |
| `.` `[a-z]` `[^...]` `\d` `\w` `\s` | `Char(ClassSpec)`（区间集合 + 取反） |
| `ab` | `Seq` |
| `a\|b` | `Alt` |
| `*` `+` `?` `{m,n}` 及惰性 | `Repeat(RepeatSpec)` |
| `( )` `(?: )` | `Group` |
| `^` `$` `\b` `\B` | 各一节点 |
| `(?= )` `(?! )` `(?<= )` `(?<! )` | `Lookaround` |
| `\1` | `Backref` |

**字符类用有序区间集合表示**。`ClassSpec { ranges, negated }`：取反类在需要时
`positive_ranges()` 求补集（相对于 `0..0x10FFFF`）。`normalize_ranges` 会把重叠/相邻
区间合并，`ranges_overlap` 用双指针做 O(m+n) 交集判断——静态规则全靠它。

**每个节点带 `start`/`end`**（码点偏移），finding 的定位就来自这里。

### 2. 字节码编译器（`matcher.mbt`）

把 AST 编译为线性指令序列：

```
Char(ClassSpec)   吃一个字符
Split(a, b)       分支：先试 a，再把 b 入栈
Jump(t)           跳转
AnchorStart/End   ^ $
WordBoundary      位置零宽判断
Match             成功
Noop              近似占位（lookaround / backref）
```

- `Alt(a|b|c)` 编译成嵌套 `Split` + `Jump`，保持"先试左边"的语义。
- `{m,n}` 有上限：`min` 最多展开 64 份，额外份数用嵌套可选实现。
- `*` / `+` 编译成 `Split → body → Jump` 循环。
- `Lookaround`/`Backref` 无法用这条指令集精确表达，标 `approximate = true`
  并编成 `Noop`：**步数结论仅供参考**，但静态规则照常工作。

### 3. 回溯 VM（`matcher.mbt`）

用显式栈模拟递归回溯：

```moonbit
let stack : Array[(Int, Int)] = []
stack.push((0, start))
while stack.length() > 0 {
  let (pc, pos) = stack.pop().unwrap()
  steps = steps + 1
  if steps > budget { return RunResult::budget(steps) }
  match insts[pc] {
    Split(a, b) => { stack.push((b, pos)); stack.push((a, pos)) }
    ...
  }
}
```

三种模式：

- `run_at(prog, input, start, budget)` — 固定起点；
- `search(prog, input, budget)` — 从 0 到 `len` 逐个起点（对应 `RegExp.test` 的
  非 sticky 语义）；
- `count_steps(pattern, s, budget)` — 语法糖。

**零宽循环保护**：`*` / `+` 编译时会在 body 前后各插一条 `Mark(id)` / `Progress(id)`。
若一次迭代没有让位置前进（如 `(a?)+` 里 `a?` 匹配空），`Progress` 不再跳回循环头，
而是走循环出口——这与 ECMAScript 的「空匹配不重复」规则一致，避免 VM 因空循环而
无意义地烧完预算。步数表里每多一条指令都会计数，这不影响「增长形状」的判断。

**步数是确定性的**：同输入同模式永远同一步数，不依赖时间或机器。

### 4. 静态规则（`analysis.mbt`）

三条规则，都基于"是否存在可自由切分的歧义"：

**`nested-quantifier`** — 量词内部还有量词，且内部量词的首字符集合与
量词体（body）的首字符集合有交集，**同时**满足两个条件：

- 外层量词没有有限上界（`*`、`+`、`{m,}`）；
- 内层量词可以取不止一个长度（`*`、`+`，或 `{m,n}` 且 `m != n`），且最大长度大于 1。

```
(a+)+     outer repeat, body = Group(Seq([a+, ...]))
          trailing_repeat(body) 找到 a+ → first_ranges(a+) ∩ first_ranges(body) = {a} ✔
(a{1})+   内层是固定 1 次，没有可切分的歧义 → 不报
(a+){1}   外层是固定 1 次 → 不报
(a+){2}   外层有上界，最坏是多项式 → 不报（由探测层判定）
(a?){2}   同上；单次可选不足以造成指数切分
^(a{1})+$  → safe，CI 退出码 0
```

`(a{1})+` 曾经被误判为 exponential：旧规则只要看到嵌套的 `Repeat` 就报 critical，
再由 analyzer 强行升成 exponential。现在两条条件缺一不可，判定只由探测结果给出
（见 §6），可以避免这类「结构像但其实是线性」的误报。

`trailing_repeat` 会跳过可空的后缀：`(\w+\s?)+` 的 `\s?` 可以不匹配，
真正控制边界的是它前面的 `\w+`，所以也命中。

比较"内层可吃字符"和"整个 body 的首字符"是关键：`(a+b)+` 里 body 首字符是
`a`，没有内层尾随量词（`b` 是固定字面量），所以不报——虽然这个模式仍然
有 **O(n²)** 的退化，但由探测层负责。

**`ambiguous-alternation`** — 分支首字符集合两两重叠，且该选择处于**无上界**的量词内：

```
(a|aa)+   a 与 aa 的首字符都是 a → 报
(a|b)+    a 与 b 不交 → 不报
(a|aa){1} 固定 1 次，线性 → 不报
```

**`adjacent-quantifiers`** — 同一个 `Seq` 里相邻的量词，前者的首字符集合与
后者的首字符集合相交：

```
a+a+      → 报
\d+\w+    → 报（\d ⊂ \w）
a+b+      → 不报
```

### 5. 动态探测（`probe.mbt`）

静态规则会误报也会漏报，所以再实测：

0. **有限上界短路**：先看 `is_finitely_bounded(node)`——若所有量词都有有限上界
   （没有 `*`、`+`、`{m,}`），每个位置最多只做常数次回溯，增长是线性的，
   直接判 safe、不做探测。这样也避开了小 `n` 下 `{1,20}` 展开被误判成多项式。
1. **取样输入**：从 AST 里收集字符类的代表码点（每个类最多 2 个），再加上
   `!` 和 `a`；尾部尝试 `""`、`"!"`、`"a!"` 三种。
2. **长度阶梯**：`[6, 8, 10, 12, 14, 16]`（`--lengths` 可改）。
3. 每个 `(symbol, tail, n)` 跑一次 `search`，取该 `n` 下**最坏**的步数。
4. 预算 `200 000` 步/次（`--budget` 可改）；一旦超预算就记录 `exhausted = true`。
5. **增长指数**：

   ```
   e = ln(steps_last / steps_first) / ln(n_last / n_first)
   ```

6. **判定**：`e ≥ 2.8` 或 `exhausted` → exponential；`e ≥ 1.3` → polynomial；否则 safe。

阈值为什么是 2.8？实验校准：一个真正指数的模式在 `n` 翻倍时步数涨 4 倍以上，
用第一个和最后一个点算出的指数会在 5–10；二次型（`a+a+`）在 2 名左右，
线性型在 1 以下。2.8 在两者之间留了缓冲。

### 6. 判定合成（`analyzer.mbt`）

```moonbit
let pr = probe(node, config)
let verdict = classify_probe(Some(pr))
```

**verdict 完全由实测的步数增长决定**，静态 findings 只作为「哪里有可疑结构」的解释和
改写建议，不再把安全/多项式的探测结果强行升级成 exponential。

早期版本曾用「静态 critical ⇒ exponential」兜底，用来防止小 `n` 采样漏报；但它会把
`^(a{1})+$`、`^(a?)+$` 这类线性模式判成指数风险（`(a{1})+$` 的步数曲线实测是线性的），
而且退出码 1 会误伤 CI。现在改为：结构可疑仍会给出 critical 级 finding，
最终「是否 exponential」以测出来的增长曲线为准。

## 已知限制

- **零宽断言 / 反向引用**被近似成 `Noop`。含这类结构的模式，动态结论不可靠；
  建议看静态 findings。
- **没有 flag 语义**：`i`（忽略大小写）、`m`（多行）、`s`（dotAll）都未建模。
  若用户的空间依赖它们，结论可能偏保守。
- **`\p{...}` / `v` flag** 未支持，解析器把它当普通转义并可能报错。
- **探测是启发式**：它从模式的字符类取样，无法穷举所有"killer 输入"。静态规则是
  补充，两者都不保证完备。
- **多项式与指数的边界**依赖阈值，非常小的 `n` 分布可能分错。

## 为什么不用宿主的正则引擎？

Node 的 `RegExp` 能做"计时"实验，但：(1) 不同 V8 版本行为不同；(2) 计时受机器
抖动影响，不可复现；(3) MoonBit 的 wasm 目标里没有 JS `RegExp`。把整个引擎
用 MoonBit 写掉，才能得到**确定性步数**并且跨 target。

## 代码地图

```
ast.mbt        ClassSpec（区间集合）、Node/NodeKind、nullable、first_ranges
parser.mbt     Result[Node, RegexError]，递归下降
matcher.mbt    Program / Inst / compile / run_at / search
analysis.mbt   Severity、Verdict、Finding、ProbePoint/ProbeResult/Analysis、三条静态规则
probe.mbt      ProbeConfig、probe()、classify_probe()
analyzer.mbt   analyze() / is_vulnerable() / summary_line()
tree.mbt       print_tree / format_tree
display.mbt    format_report / format_json
```
