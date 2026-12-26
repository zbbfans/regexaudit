# 更新记录

## 0.2.0 — 2026-12-26

### 新增

- `analyze_with_config` 与 `ProbeConfig::new` / `with_budget` / `with_lengths`：
  调用方可以自定义步数预算和探测用的输入长度。
- CLI 选项 `check --budget N`、`check --lengths a,b,c`，非法值以退出码 2 报错。
- 有限上界量词（没有 `*`、`+`、`{m,}`）直接判为线性 safe，不再让小 `n` 下的
  有限量词展开看起来像多项式增长。

### 修复

- `nested-quantifier` 现在会跳过可空后缀：`(\w+\s?)+`、`(a+b?)+` 这类
  「尾随量词被一个可选片段挡住」的结构也能被识别。
- 测试数 23 → 36：新增探测配置、有限量词、nullable 后缀和 verdict 回归语料。

## 0.1.0 — 2026-12-25

首个可用版本。

### 新增

- 递归下降正则解析器，覆盖 ECMAScript 子集：选择、分组、零宽断言、量词（含惰性）、
  字符类与字符类转义、锚点、常见转义、反向引用。
- 回溯虚拟机（字节码编译），带指令级步数计数与硬步数预算。
- 静态规则三条：`nested-quantifier`、`ambiguous-alternation`、`adjacent-quantifiers`。
- 动态探测：按模式自身字符类取样，测量步数对输入长度的增长指数，给出
  `exponential` / `polynomial` / `safe` 判定。
- CLI：`check`（文本 / JSON、`--stdin`）、`explain`、`version`，以及 0/1/2 退出码。
- 文本报告与 JSON 报告。
- 23 个单元测试（含白盒测试）。
- README 与 CI。
