# iDuanJu iOS 工程化与代码规范指南

本 fork 只维护 iOS / iPadOS。本文约定源码边界、代码风格和 GitHub Actions 验证要求，不提供本地编译、测试或出包入口。Android / Android TV、桌面端和 Android TV 原型不属于本 fork 的维护范围；历史验收记录中的其他平台结果不代表当前支持。

## 1. 源码边界与模块拆分

- **iOS 应用与测试**：`STV/`、`STVTests/`、`STVUITests/`，由 `project.yml` 描述工程与依赖。
- **iOS 依赖与共享契约**：
  - `Packages/QuickJS` 和 `Packages/PythonHost` 是 iOS 直接依赖，包内的宿主平台声明不等于桌面产品。
  - `shared/tvbox/` 包含 iOS 打包使用的 JS / Python 运行时；`shared/sync/` 是 WebDAV Sync v2 与三方合并协议及用例；`shared/legado-port/` 是 iOS 书源移植回归夹具。
  - 修改协议、运行时或测试向量后，应在 GitHub Actions 验证受影响的 iOS 单元测试和原生交互测试；不得通过删除夹具、放宽断言或把跳过计为通过来完成清理。
  - 保留备份、同步格式的兼容性，以及 iOS 连接既有 Android 设备的局域网 JAR 桥接客户端、配对界面、权限和协议。移除 Android 工程不等于取消 iOS 互通功能。
- **单文件规模**：常规业务模块建议控制在 800–1,200 行以内；超过 1,500 行时按子领域拆分。Swift 可按职责拆为 `TypeName+Domain.swift` 扩展文件，保持对外类型与调用边界稳定。工程生成由 Actions 执行。
- **资源与归属**：`configs/`、`examples/`、iPad 设计资产、许可证与移植说明按 iOS 用途保留，不能仅因内容提及其他平台整份删除。

## 2. 格式与敏感信息

| 范围 | 配置或约定 |
| :--- | :--- |
| 缩进、换行与编码 | 编辑器读取 `.editorconfig`，使用 UTF-8 与 LF |
| Swift 格式与静态检查 | `.swift-format`、`.swiftlint.yml`；检查由 Actions 按实际工作流配置执行 |
| 敏感信息检测 | `.gitleaks.toml`；保留合成测试向量与真实凭据的明确边界 |
| 第三方代码与许可证 | 保留根 `LICENSE`、`THIRD_PARTY_NOTICES.md`、`UPSTREAM-PORT.md` 及随应用分发的许可文本 |

不提交 API 密钥、登录凭据、签名身份、设备状态、原始第三方书源合集或正文。私有来源夹具置于 gitignored 的 `.fixtures/` 下；对 CI 的任何提供都须先审查来源许可、访问权限与日志/产物泄漏风险，不默认上传。

## 3. 提交说明

采用 Conventional Commits：

```text
<type>(<scope>): <简明中文或英文描述> (#Issue或PR号)
```

常用类型：`feat`、`fix`、`refactor`、`perf`、`docs`、`test`、`ci`、`build`、`chore`。提交说明应列明行为变更、验证来源与未验证项，不要求安装本地钩子。

## 4. GitHub Actions 验证与交付

所有工程生成、依赖解析、编译、测试和 IPA / 模拟器包生成均在 GitHub Actions 执行；本地只进行源码或文档编辑、只读审查。入口和触发方式以 [实际工作流](../.github/workflows/) 为准，不使用旧的本地 hooks、增量 lint 脚本或跨平台质量门禁模板。

- 按变更范围运行 iOS 静态检查、单元测试、原生 UI 回归与设备/模拟器构建；协议或共享夹具变更也须覆盖对应 iOS 用例。
- 运行失败、环境阻塞和显式跳过分别记录，不能用编译成功替代原生测试或真机验收，也不能将历史记录当作当前分支验证结果。
- 出包应核对版本、构建号、IPA 结构与 SHA-256，并保留可追溯的日志、测试结果和构建产物。不得为通过门禁静默忽略失败或削弱既有覆盖要求。
- Actions 产物不等于公开发布。只有用户明确要求时才创建或发布 GitHub Release；常规代码上传、CI 验证和出包不隐含发布授权。

本文件描述维护要求，不代表工作流已执行或分支保护已配置；验收以对应提交的实际 Actions 结果为准。
