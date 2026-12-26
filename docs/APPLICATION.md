# regexaudit：MoonBit 正则表达式 ReDoS 分析器

## 1. 项目名称

regexaudit

## 2. 项目简介

regexaudit 是一个用 MoonBit 从零实现的 ReDoS（灾难性回溯）分析工具。输入一条正则表达式，它先用静态规则找出可能引起回溯爆炸的结构，再把模式编译成字节码、在自带的回溯虚拟机上实测输入长度增长时的步数曲线，最后给出 `exponential` / `polynomial` / `safe` 的判定。整个解析、编译、匹配与计数都在 MoonBit 里完成，不依赖宿主的正则引擎。

## 3. 项目方向，通用性说明

方向：开发者工具（静态分析 / 安全工具）。

正则表达式被广泛用于输入校验、日志解析、路由匹配、WAF 规则等场景，灾难性回溯（CWE-1333）是这一层共同的性能风险。工具只依赖标准正则语法，不绑定特定框架，既能作为 CLI 接入 CI，也能作为 MoonBit 库被其他项目调用，支持 wasm / wasm-gc / js 三个后端。

## 4. 至少 3 个完整的预期使用场景

1. **CI 门禁**：把 WAF / 路由 / 校验用到的正则集中在一个文件里。PR 改动后，流水线执行 `moon run cmd/main -- check --stdin < patterns.txt`；遇到 exponential 模式退出码为 1，阻断合并，并指出具体的 pattern 片段和改写建议。
2. **上线前安全审计**：安全同学把线上正在使用的正则导出来批量跑 `check --json`，得到每条模式的 verdict、findings 和步数增长曲线，整理成审计记录。
3. **本地开发自查**：开发者写表单校验正则时运行 `moon run cmd/main -- explain '(a+)+$'`，查看语法树、命中的规则和 `n=6→1584 步 … n=14→预算耗尽` 的实测曲线，几秒钟判断有没有写炸。
4. **教学与分享**：在技术分享里用 `explain` 展示 `(a+)+$` 的 AST 与步数增长，说明回溯引擎为什么会指数级变慢。

## 5. 拟实现的核心功能

- 递归下降正则解析器（ECMAScript 子集：分组、零宽断言、惰性量词、字符类、锚点、反向引用），带位置的错误诊断；
- 字节码编译器 + 回溯虚拟机：指令级步数计数、硬步数预算，保证分析器自身不会卡死；
- 三条静态规则：`nested-quantifier`、`ambiguous-alternation`、`adjacent-quantifiers`；
- 动态探测：按模式自身字符类取样，测量增长指数并给出 exponential / polynomial / safe 判定（`--budget`、`--lengths` 可调）；
- CLI：`check`（文本 / JSON / stdin）、`explain`、`version`，退出码 0/1/2；支持 wasm / wasm-gc / js；
- 36 个测试（黑盒 + 白盒 + 回归语料），GitHub Actions 三平台 CI。

## 6. 是否为原创项目、移植项目或参考已有开源项目

原创项目。规则设计参考了 ReDoS 公开知识和同类工具的公开文档（OWASP CWE-1333 的描述、`recheck`、`redos-detector` 等），但解析器、回溯 VM、探测算法和全部代码均为本次独立编写，未移植、未复制任何已有项目的代码。许可证：Apache-2.0。

## 7. 如为移植项目，需说明参考项目名称、来源链接和许可证

不适用（非移植项目）。

## 8. GitHub 仓库链接

https://github.com/zbbfans/regexaudit
