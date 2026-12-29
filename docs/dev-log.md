# 开发决策日志

## 遗留待办


## [2026-12-29 13:52] 决策 #1 — fnos-account-sso / —
- 阶段：模式选择
- 事件：标准模式；思考与实施均由当前主模型执行（用户未点名分工）
- 模型变更：无
- 前置检查：仓库仅存在既有未跟踪 open-remote.exe；已建 dev-log.md

## [2026-12-29 13:52] 决策 #2 — fnos-account-sso / —
- 阶段：规划
- 事件：完成方案 A（网关 Unix Socket 可信 SSO + 单步飞牛登录）对比方案 B（纯客户端模拟注册）与方案 C（两步式）
- 模型变更：无
- 产物：.scratch/fnos-account-sso/brainstorm.md 与 plan.md；进入 [4] 门禁待用户确认

## [2026-12-29 13:54] 决策 #3 — fnos-account-sso / —
- 阶段：规划
- 事件：门禁确认通过（用户选择推荐项）
- 模型变更：无
- 1) 网关 /app/ 模式登录页一步飞牛登录并隐藏注册/忘记密码/扫码角标，非 /app/ 保留原登录兜底；2) 服务端彻底关闭邮箱注册与找回密码接口（用 ServerConfig.DisableEmailRegistration 控制，主程序默认开启）。需要重打 NAS FPK 2.1.3 并重出 Windows 客户端。

## [2026-12-29 14:07] 决策 #4 — fnos-account-sso / —
- 阶段：实施
- 事件：T1-T4 完成：服务端 fnos-login（Unix Socket 限定 + UID 映射 gatewayOnly 账号）、禁用邮箱注册/重置接口；客户端 authenticateFnos/signInFnos 与 LoginForm 网关模式飞牛登录 UI
- 模型变更：无
- TDD 测试：Go fnos_login_test.go、SDK fnos_login_test.dart、widget fnos_login_form_test.dart 全绿；flutter analyze 0 issues；顺带修复 createSubdirChecked 未拦截控制符导致 Linux CI 测试失败
