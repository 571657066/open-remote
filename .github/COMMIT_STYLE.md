# 提交和评审 / Commits and review

每个 PR 聚焦一个问题。把能一起验证和回退的代码、测试、文档放在同一提交。将无关重构、格式调整和依赖升级拆开。评审前检查 `git diff --cached`，在 PR 里写明测试结果。

提交标题和 PR 标题使用 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/v1.0.0/)。格式为 `type(scope): 简述`，范围可省略。可以用中文或英文，直接说明行为变化。重大不兼容变更用 `!` 标记，并在正文说明迁移方式。

- `fix(android): 修复重连后画面冻结`
- `feat(signal): 默认关闭账号壁纸上传`
- `docs: 补充局域网配对步骤`
- `feat(api)!: require explicit device approval`

可用类型为 `feat fix docs style refactor perf test build ci chore revert`。范围以小写英文或数字开头，可包含小写英文、数字、连字符、点、下划线和斜线。

在仓库根目录运行 `sh scripts/install-commit-hook.sh` 启用本地标题检查。若已有自定义 Hook，安装器会保留它。自动合并消息和 Git 生成的回滚消息可直接保留。PR 检查只核对标题，评审者负责判断改动能否独立验证与回退。

同一目标在评审中产生的零碎修正建议 Squash 合并，用通过检查的 PR 标题作为最终标题。多个独立且已整理的提交可分别保留。合并时核对作者与共同作者署名，保留已发布的贡献历史。

## English

Keep each PR focused on one issue. Group code, tests and documentation that can be verified and reverted together. Separate unrelated refactors, formatting and dependency changes. Check `git diff --cached` before committing and report test results in the PR.

Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) for commit and PR titles. Use one of the types listed above, an optional lowercase scope and a short description in English or Chinese. Mark breaking changes with `!` and explain migration in the body.

Run `sh scripts/install-commit-hook.sh` at the repository root for local checks. Existing custom hooks are preserved. Git-generated merge and revert messages are accepted. CI checks the PR title. Reviewers check that each logical change can be verified and reverted independently.

Squash review fixes into one commit using the validated PR title. Keep well-organized independent commits when appropriate. Preserve authors, co-authors and published history.
