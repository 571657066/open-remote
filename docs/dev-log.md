# 开发决策日志

## 遗留待办
- [下次再说] ci.yml Web 测试中 3 个 fork 历史局域网测试（qr_sign_in_test 局域网用例、mobile_device_list_test 两处局域网配对 pumpAndSettle）在合并前基线即失败，与 Windows 客户端出包无关，裁决：下次再说。
- [下次再说] 飞牛账号若开启二步验证（2FA），Cookie 过期后的后台静默续期因无动态码会失败，需用户在登录框重输账号密码+动态码一次（已有清晰提示），裁决：下次再说。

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

## [2026-12-29 14:13] 决策 #5 — fnos-account-sso / —
- 阶段：QA
- 事件：安全审查 OWASP A01-A10 + STRIDE 全部通过；Web 构建本地验证通过
- 模型变更：无
- A01 按服务端头 UID 映射账号忽略请求体 user，无水平越权；A02 randomHex(24) argon2 哈希 + GatewayOnly 禁密码登录/重置 + 256bit token；A03 DisallowUnknownFields 4KB 限长 + UID 正则 + 用户名控制符过滤；A07 客户端 _reset 防会话固定 + 60/min 限速；A10 无新增出站 URL。skip: apple-design/浏览器 QA — Flutter Windows 原生桌面应用，UI 复用现有 ORUnderlineField/_BigButton 组件，已通过 widget 测试与 flutter analyze 验证

## [2026-12-29 14:18] 决策 #6 — fnos-account-sso / —
- 阶段：评审
- 事件：code-review 双轴评审（Standards × Spec）：修复 4 项实质问题
- 模型变更：无
- 修复：1) SessionVersion 写死空串导致轮换后 503，改为读取当前 SessionVersion 并补轮换测试；2) 缓存 Cookie 跨服务器误用（_loadFnosPrefill 加 server 匹配校验，切服务器重置预填，gateway_auth_required 时自动降级提示输密码）；3) 防抢占确定性内部 key（非 GatewayOnly 同名文件轮换盐哈希+SessionVersion+清 2FA 并检查 atomicJSON 错误，补夺回测试）；4) 移除 build 内 _mode 赋值副作用。未改项：X-Trim-Username 采用回退显示名而非 404（同步 plan 文案）；mkdir 控制符修复保持同批（修复 Linux CI 阻塞）；Standards 其余 Duplicated/MiddleMan 属判断项，保留最小 diff。相关交付：FPK 2.1.3 与 Windows 客户端随修复 commit 重新构建

## [2026-12-29 14:33] 决策 #7 — fnos-account-sso / —
- 阶段：评审
- 事件：收尾完成：FPK 2.1.3（含 20d9ab8）与 Windows 客户端（commit 20d9ab8 构建成功并覆盖目录与 zip）均已交付
- 模型变更：无
- 执行模式：标准模式；换路次数：0（评审修复 1 轮即通过）；Go 全量测试、flutter analyze、widget/SDK 测试、Web release 构建全过；遗留待办 2 条均为下次再说
