# Agent 须知

## 开发阶段

- App 仍在本地开发，没有需要兼容的旧版本用户。改同步协议、表结构、action 格式时不考虑旧版 App 兼容，不写兼容分支，也不做强制升级。正式上线（App Store）后删掉这一条。

## AI eval

- 每个 AI eval（调真实模型的实测、缓存命中测试、准确率对照）都要进 repo：脚本放 `Packages/Harness/evals/`，结果（summary.md + 原始 JSON）放 `Packages/Harness/evals/results/<日期>-<名字>/`，并在 `evals/README.md` 登记。不要只留在临时目录，跑完也不要删。
- 脚本从环境变量读模型（`EVAL_MODEL`、`EVAL_BASE_URL`、`EVAL_API_KEY`，见 `evals/support.ts`），不要写死；summary 里写明日期、模型和完整命令。
- 换模型、改 prompt 或改上下文拼装后，按 `evals/README.md` 复测相关的 eval，新结果另起一个目录，和旧结果对比后再下结论。
