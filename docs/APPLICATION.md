# 项目申报书

## 1. 项目名称

regexaudit

## 2. 项目简介

regexaudit 是一个用 MoonBit 从零实现的正则表达式 ReDoS（灾难性回溯）分析器。它先对模式做静态分析，找出嵌套量词、歧义分支、相邻量词等高风险结构；再把模式编译成字节码，用自带的回溯虚拟机实测不同输入长度下的搜索步数，给出 `exponential` / `polynomial` / `safe` 的结论，并指出源码位置和改写建议。解析、编译、执行和计数全部由 MoonBit 实现，不依赖宿主正则引擎，结论可复现。

## 3. 项目方向，通用性说明

方向：开发者工具（静态分析 / 安全）。

正则被大量用于输入校验、日志解析、路由匹配和 WAF 规则，一条写错的正则就可能被一个请求打满 CPU（CWE-1333）。本项目不绑定框架，只要求输入是标准正则文本；以库和 CLI 两种形态提供，可编译到 wasm / wasm-gc / js（CLI 的 stdin 输入支持 wasm / native），可直接接入 CI 流水线，也能嵌入编辑器或服务端做在线检查。

## 4. 至少 3 个完整的预期使用场景

1. **CI 门禁**：团队把 WAF、路由、表单校验用的正则集中管理。PR 改动后运行 `moon run cmd/main -- check --stdin < patterns.txt`；发现 exponential 时退出码为 1，阻断合并，并给出出问题的片段和改写建议。
2. **上线前安全审计**：安全人员把线上正在使用的正则导出后批量跑 `check --json`，每条模式得到 verdict、findings 和步数增长曲线，作为审计记录留存。
3. **开发自查**：写正则时运行 `moon run cmd/main -- explain '(a+)+$'`，同时看到语法树、命中的规则和实测增长（n=6 时 1584 步，n=12 时 106317 步，n=14 触发 20 万步预算），几秒钟判断有没有写炸。
4. **教学演示**：在技术分享里用 `explain` 展示 `(a+)+$` 的语法树和步数表，讲清楚回溯引擎为什么会指数级变慢。

## 5. 拟实现的核心功能

- 递归下降解析器（ECMAScript 子集：分组、零宽断言、惰性量词、字符类、锚点、反向引用），解析失败时给出位置和原因；
- 字节码编译器与回溯虚拟机：指令级步数计数 + 硬步数预算（默认 200000 步/次），分析器自身不会卡死；
- 三条静态规则：`nested-quantifier`、`ambiguous-alternation`、`adjacent-quantifiers`；
- 动态探测：按模式自身字符类取样，计算步数增长指数，给出 exponential / polynomial / safe 判定；可用 `--budget`、`--lengths` 调整探测参数；
- CLI：`check`（文本 / JSON / stdin）、`explain`、`version`，退出码 0/1/2；支持 wasm / wasm-gc / js 三个后端；
- 工程质量：37 个测试（黑盒 + 白盒 + verdict 回归语料），GitHub Actions 在 Linux / macOS / Windows 上执行检查、格式化和测试。

## 6. 是否为原创项目、移植项目或参考已有开源项目

原创项目。规则的出发点是 ReDoS 的公开知识和同类工具的公开资料（OWASP CWE-1333、`recheck`、`redos-detector` 等），但解析器、回溯 VM、探测算法和代码均为本次独立完成，没有移植或复制任何已有项目的代码。许可证：Apache-2.0。

## 7. 如为移植项目，需说明参考项目名称、来源链接和许可证

不适用（非移植项目）。

## 8. GitHub 仓库链接

https://github.com/zbbfans/regexaudit
