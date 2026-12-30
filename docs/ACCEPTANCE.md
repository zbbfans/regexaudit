# 验收自查（2026 年 12 月赛）

对照赛事通知的 9 条要求逐条说明，便于验收时快速核对。

| # | 要求 | 本项目情况 |
|---|---|---|
| 1 | MoonBit 为主要实现语言，`moonc` ≥ 1.0.0-rc3 | 全部实现为 MoonBit（`*.mbt`，共约 2.5k 行）。开发环境 `moonc v1.0.0-rc3+59b6157b9`。 |
| 2 | GitHub 仓库公开、提交记录清晰 | <https://github.com/zbbfans/regexaudit>，`main` 分支；提交按「feat / fix / test / docs / chore」分主题。 |
| 3 | 源代码结构清晰、能完成声明的核心功能 | 解析器 → 字节码编译器 → 回溯 VM → 静态规则 → 动态探测 → CLI，一层一个文件（见 README 的项目结构）。`moon check --deny-warn` 通过。 |
| 4 | README：目标、安装方式、用法、示例，可复现 | `README.md` 含项目目标、环境要求、`git clone` / `moon add` 两种安装方式、CLI 与库用法、示例运行方法；本文档末尾给出完整复现命令。 |
| 5 | CI 覆盖检查、构建、测试 | `.github/workflows/stable_check.yml`：Linux / macOS / Windows 三平台，依次运行 `moon check --deny-warn`、`moon build --target wasm`、`moon fmt` + `git diff --exit-code`、`moon test --target wasm`、`examples/demo.sh` 与 CLI 冒烟测试。 |
| 6 | 至少一个可运行示例 | `examples/patterns.txt` + `examples/demo.sh`；`examples/README.md` 写明每条模式的预期结论。 |
| 7 | 测试覆盖核心路径 | 36 个测试：解析器、三条静态规则、回溯 VM 的匹配/拒绝、步数计数、探测配置、有限量词、nullable 后缀、JSON 输出、错误信息，以及一组 verdict 回归语料。 |
| 8 | 发布到 mooncakes.io | **`zbbfans/regexaudit` v0.2.0**，<https://mooncakes.io/docs/zbbfans/regexaudit>。已在一个独立临时项目里用 `moon add zbbfans/regexaudit@0.2.0` 验证可以正常引用并通过测试。 |
| 9 | OSI 认可许可证 | **Apache-2.0**（`LICENSE`）。规则思路参考了公开资料，但未移植或复制其他项目代码。 |

## 复现步骤

```bash
git clone https://github.com/zbbfans/regexaudit.git
cd regexaudit

moon check --deny-warn
moon build --target wasm
moon test --target wasm
bash examples/demo.sh
moon run cmd/main --target wasm -- check '(a+)+$'
```

最后一条应当以退出码 1 结束，并打印 `Verdict: exponential`。

## 作为依赖使用

```bash
moon add zbbfans/regexaudit@0.2.0
```

```moonbit
let a = @regexaudit.analyze("(a+)+$")
```

## 已知边界

- 零宽断言 / 反向引用在 VM 中是近似（标 `approximate`），动态结论仅供参考；
  静态规则仍会照常给出 findings。
- 未建模 `i` / `m` / `s` 等 flag 语义，`\p{...}` 不支持（会报解析错误）。
- 探测是启发式的：它从模式自身字符类取样输入，静态规则做补充，不保证完备。
