# regexaudit

[![check](https://github.com/zbbfans/regexaudit/actions/workflows/stable_check.yml/badge.svg)](https://github.com/zbbfans/regexaudit/actions/workflows/stable_check.yml)

**一个用 MoonBit 写的 ReDoS（灾难性回溯）分析器：静态规则 + 动态探测，双管齐下。**

> 给一个正则表达式，告诉你它会不会把线上服务拖死、是哪一段导致的、以及怎么改。

`regexaudit` 面向真实世界的正则引擎行为：它自带一个与 ECMAScript 语义基本一致的**回溯虚拟机**，
用「每段输入长度消耗了多少 VM 步数」来实测增长曲线——这正是 ReDoS 的直接证据。
静态规则负责定位「可疑结构」，动态探测负责给出「确实会爆炸」的量化结论。

```
$ regexaudit check '(a+)+$'

Pattern: (a+)+$
Verdict: exponential

Findings:
  critical: A quantifier is nested inside another quantifier: the input can be split between iterations in many ways.
      pattern: (a+)+
      hint:    Collapse the nested quantifier, or require a disjoint separator after the inner match.

Growth probe (steps vs input length):
  n=6  steps=1584
  n=8  steps=6547
  n=10  steps=26482
  n=12  steps=106317
  n=14  steps=200001  (budget exhausted)
  n=16  steps=200001  (budget exhausted)
  growth exponent: 99
```

## 为什么做这个

`(a+)+$` 这类正则在「输入几乎匹配但最后差一点」时，回溯次数随输入长度指数增长：
20 个字符就可能让一个 CPU 核跑满几分钟。这类漏洞（CWE-1333，ReDoS）在日志过滤、
WAF 规则、表单校验里非常常见，但手写正则的人通常看不出来。

现有 MoonBit 生态里没有 ReDoS 分析工具；而市面上的实现（`recheck`、`redos-detector` 等）
大多依赖 JS 的 `RegExp` 运行时，无法直接用 MoonBit 写。
`regexaudit` 完全不依赖宿主的正则引擎：**解析、编译、回溯、计数全部用 MoonBit 实现**，
所以它可以跑在 wasm、wasm-gc 等任何目标上，也能直接嵌进 CI / 编辑器。

## 它做什么

两个互补的层次：

### 1. 静态规则（找「形状」）

| 规则 | 触发条件 | 示例 | 严重级别 |
|---|---|---|---|
| `nested-quantifier` | 一个量词嵌套在另一个量词里，且迭代边界可以自由切分 | `(a+)+$` | critical |
| `ambiguous-alternation` | 量词内部的分支首字符集合重叠 | `(a|aa)+$` | high |
| `adjacent-quantifiers` | 两个相邻量词能吃同一批字符 | `a+a+$` | medium |

每条 finding 都带**精确的源码区间**（字符偏移）和一条**改写建议**。

### 2. 动态探测（测「事实」）

把正则编译成字节码，用回溯 VM 在一个长度递增的输入族上运行，统计 VM 步数：

- 输入按「模式自己的字符类」取样，例如 `(a+)+$` 会用 `a`、`!`、`a!` 等probe。
- 每轮最多试探 24 个候选串，取步数最坏的那个。
- 用首尾两个点算增长指数 `e = log(steps₂/steps₁) / log(n₂/n₁)`：
  - `e ≥ 2.8` 或触发预算 → **exponential**
  - `e ≥ 1.3` → **polynomial**
  - 否则 → **safe**

步数预算是硬上限（默认 200 000 步/次），所以**再坏的正则也不会把分析器挂住**。
预算和探测长度都可以通过 CLI 调：`check --budget 50000 --lengths 8,12,16 ...`，
或者用库里的 `@regexaudit.analyze_with_config` 与 `ProbeConfig::new` 自定义。

**有限量词不算风险**：如果模式里所有量词都有有限上界（没有 `*`、`+`、`{m,}`），
那最坏情况就是线性的（每个位置只是常数次尝试），分析器直接判 safe、不再探测。

### 3. 判定

```
Verdict = exponential | polynomial | safe | unknown
```

静态命中的 `critical` 结构与探测结果互相印证。**verdict 只由探测得到的步数增长决定**，
findings 负责解释「哪里可疑、怎么改」。像 `^(a{1})+$` 这种内外层都是固定次数的线性
模式判 `safe`（退出码 0）；旧版本曾把静态 critical 强行升级成 `exponential`，已修正。

## 安装与使用

### 环境要求

- MoonBit 工具链，`moonc` ≥ 1.0.0-rc3（本项目用 v1.0.0-rc3+59b6157b9 开发）
- 不需要任何第三方包；库可编译到 wasm / wasm-gc / js，CLI 另支持 native

### 获取代码

```bash
git clone https://github.com/zbbfans/regexaudit.git
cd regexaudit
moon check
moon test --target wasm
```

想在自己的 MoonBit 项目里当库使用，可以从 mooncakes.io 引入：

```bash
moon add zbbfans/regexaudit@0.2.1
```

```moonbit nocheck
///|
let a = @regexaudit.analyze("(a+)+$")
```

包页面：<https://mooncakes.io/docs/zbbfans/regexaudit>

### 作为 CLI

```bash
# 分析单个模式（默认 wasm 目标，支持 --stdin）
moon run cmd/main -- check '(a+)+$'

# 多个模式
moon run cmd/main -- check '(a+)+$' '^[a-z]+$'

# 从 stdin 读，一行一个（wasm / native 目标）
printf '(a+)+$\n^safe$\n' | moon run cmd/main -- check --stdin

# 机器可读
moon run cmd/main -- check --json '(\\w+\\s?)+$'

# 调探测参数（步数预算 / 输入长度）
moon run cmd/main -- check --budget 50000 --lengths 8,12,16 '(a+)+$'

# 打印语法树 + 静态报告
moon run cmd/main -- explain '(a|aa)+$'

# 也可以跑在其它目标上（--stdin 在 wasm-gc / js 上不可用）
moon run cmd/main --target wasm-gc -- check '(a+)+$'
moon run cmd/main --target js -- check '(a+)+$'
```

退出码：

| 码 | 含义 |
|---|---|
| 0 | 没有找到灾难性回溯 |
| 1 | 发现风险（exponential / polynomial） |
| 2 | 用法错误或解析错误 |

### 运行示例

仓库自带一份示例语料 `examples/patterns.txt` 和一个可直接运行的脚本：

```bash
bash examples/demo.sh
```

脚本把示例语料喂给 `check --stdin`，并检查输出里确实出现了 `Verdict: exponential`。
`examples/README.md` 列出了每条模式对应的预期 verdict。

### 作为库

```moonbit nocheck
// 完整分析
let a = @regexaudit.analyze("(a+)+$")
match a.verdict {
  Exponential => println("危！")
  _ => ()
}

// 自定义探测预算 / 长度
let cfg = @regexaudit.ProbeConfig::new([4, 8, 12], 100000, 8)
let b = @regexaudit.analyze_with_config("(a+)+$", cfg)

// 只做静态规则
let node = @regexaudit.parse_pattern("(\\w+\\s?)+$")
let findings = @regexaudit.static_analysis(node)

// 只测步数
let r = @regexaudit.count_steps("(a+)+$", "aaaaaaaaaaaaaa!", 200000)
println(r.steps)

// 渲染
println(@regexaudit.format_report(a))
println(@regexaudit.format_json(a))
```

## 支持的语法

`regexaudit` 的解析器覆盖了 ReDoS 分析需要的 ECMAScript 子集：

- 选择 `a|b`、连接 `ab`、分组 `( )` `(?: )` `(?<name> )` `(?i: )`
- 断言 `^ $ \b \B`、零宽断言 `(?= ) (?! ) (?<= ) (?<! )`
- 量词 `* + ? {m} {m,} {m,n}` 及惰性形式
- 字符类 `[a-z0-9_]` `[^...]`，`\d \D \w \W \s \S`
- 转义 `\n \r \t \f \v \0 \xHH \uHHHH \u{H..} \cX \1`（反向引用）
- 通配符 `.`

不支持（会被当作普通字符或标记为 `unknown`）：`\p{...}` Unicode 属性、`v` flag 集合运算、
带 flag 的全部语义（`i` 大小写折叠）。这些情况分析器会给出 `unknown` 而不是假装安全。

## 设计要点

- **不用宿主正则引擎**。整个引擎（`parser.mbt` → `ast.mbt` → `matcher.mbt`）是纯 MoonBit，
  零第三方依赖，可编译到 wasm / wasm-gc / js。
- **步数即度量**。VM 的 `steps` 计数是 ReDoS 的直接量，不用计时（避免机器差异）。
- **预算是硬上限**。`ProbeConfig.budget` 保证最坏情况下的运行时间上界。
- **字符类用区间表示**。`ClassSpec` 是一组有序区间 + 取反位，集合交并直接做区间运算。
- **可解释**。`explain` 打印语法树，每条 finding 有精确位置和改写提示。

## 项目结构

```
.
├── ast.mbt          # AST、字符类（区间集合）、nullable/first_ranges
├── parser.mbt       # 递归下降解析器（ECMAScript 子集）
├── matcher.mbt      # 字节码编译 + 回溯 VM + 步数计数
├── analysis.mbt     # 静态规则（3 条）+ Finding/Severity/Verdict 类型
├── probe.mbt        # 动态探测（输入取样 + 增长指数）
├── analyzer.mbt     # 总入口 analyze() / analyze_with_config()
├── tree.mbt         # 语法树打印
├── display.mbt      # 文本报告 / JSON 输出
├── cmd/main/        # CLI
├── examples/        # 可运行的示例语料
├── docs/            # 规则参考、设计说明、项目申报书
└── *_test.mbt       # 单元测试与回归语料
```

## 测试

```bash
moon test --target wasm
```

覆盖：解析（基本结构、量词、错误）、静态规则、VM 匹配、步数增长、
JSON 输出格式、错误信息可读性、探测配置，以及一份 verdict 回归语料
（指数 / 多项式 / 安全三组模式 + finding 区间断言）。当前 37 个测试。

## 文档

- [docs/RULES.md](docs/RULES.md) —— 三条静态规则的触发条件、例子和改写建议
- [docs/DESIGN.md](docs/DESIGN.md) —— 解析器、VM、探测算法的设计说明
- [docs/APPLICATION.md](docs/APPLICATION.md) —— 黑客松项目申报书
- [docs/ACCEPTANCE.md](docs/ACCEPTANCE.md) —— 验收自查（9 条要求逐条对照）

## 许可

Apache-2.0。见 [LICENSE](LICENSE)。

## 备注

- 项目处于早期阶段（v0.2.1）；接口可能变化。
- 已知限制：反向引用/零宽断言在 VM 中被近似为 `Noop`，这些模式会标记 `approximate`。
  对这类模式，静态规则仍然会跑，但动态结论仅供参考。
- 欢迎提 Issue 和 PR。
