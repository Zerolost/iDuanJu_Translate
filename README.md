# iDuanJu Translate · iOS

基于 [my-name-is-alan/iDuanJu](https://github.com/my-name-is-alan/iDuanJu) 的 iOS / iPadOS 分支，最低支持 iOS 16。保留原有播放、插件和阅读功能，并加入小说翻译、漫画图片翻译与译文听书。

本 fork 只维护 iOS 客户端，不包含 Android、macOS 或 Windows 客户端；非上游官方发行版本。

> App 不内置片源、书源、漫画源、频道或插件。安装后需要自行导入合法使用的内容、订阅和配置。

## 功能

- **视频与插件**：QuickJS 插件、CMS、TVBox 配置、直播、字幕与弹幕；AVPlayer / MPVKit、画中画、倍速、选集与断点续播。
- **小说阅读**：本地 TXT / EPUB、阅读书源、分页与滚动阅读、主题、字体、离线缓存和听书。
- **漫画阅读**：条漫与横向翻页、连续章节、阅读进度、收藏与页面翻译。
- **文本翻译**：OpenAI Chat Completions、OpenAI Responses、Anthropic Messages、Gemini；可选流式响应、当前章进度、后台预译及失败重试。
- **漫画翻译**：本机 OCR 后翻译、视觉模型直译、视觉识别后交给文本模型翻译。视觉与文本协作会增加请求和用量。
- **译文听书**：系统朗读或支持的 OpenAI 兼容语音接口；支持模型和音色选择、分段合成，以及切章和配置变化时的取消处理。
- **模型角色**：分别选择文本、视觉和语音模型，角色共用当前服务地址、凭据与 API 格式。能力标记来自配置元数据，不代表已自动检测服务商支持。

本机 OCR 模式不上传漫画图片，但识别出的文本会发送到配置的翻译服务；视觉模式会发送图片，远程听书会发送朗读文本。设置编辑不自动发起请求。请自行核对服务商的计费、隐私政策和模型能力。

TVBox 的远程 JAR 桥接客户端属于 iOS 功能，仍予保留；使用它需要另行准备兼容的外部桥接服务，本仓库不提供 Android 构建。

## 获取 IPA

编译、原生测试和打包统一在 [GitHub Actions](https://github.com/Zerolost/iDuanJu_Translate/actions/workflows/package.yml) 完成：

1. 打开 **iOS validation and package**，选择需要构建的分支并运行。
2. 原生回归必须全部通过，且无失败、无跳过、无漏跑，设备打包任务才会启动。
3. 在成功运行的 **Artifacts → ios-unsigned** 下载未签名 IPA；测试结果和构建日志位于同一次运行的其他附件中。

IPA 需要使用与你的系统兼容的签名或侧载方式安装。Actions 附件有保留期限；构建成功不等同于真机体验已验收。

**代码推送和打标签不会自动发布 Release。** 只有维护者明确确认后，才从已验证的 Actions 产物手动发布；[Releases](https://github.com/Zerolost/iDuanJu_Translate/releases) 只展示已经正式发布的版本。

## 仓库结构

| 路径 | 内容 |
| --- | --- |
| `STV/` | iOS 应用、界面和资源 |
| `STVTests/`、`STVUITests/` | 单元测试、原生 UI 回归及夹具 |
| `Packages/` | iOS 使用的本地 Swift 包与原生依赖 |
| `shared/`、`third_party/` | iOS 使用的共享资源、协议和第三方材料 |
| `scripts/` | Actions 调用的构建、校验及辅助脚本 |
| `.github/workflows/` | iOS 验收、打包与手动发布 |
| `project.yml` | XcodeGen 工程配置与版本号 |
| `docs/` | 插件、iOS 功能及维护文档 |

插件规范见 [`docs/plugins/SPEC_ZH.md`](docs/plugins/SPEC_ZH.md)。问题反馈请注明 iOS / iPadOS 版本、应用版本及复现步骤，勿提交 API Key、Authorization 或私有内容源凭据。

## 使用与许可

本项目不提供或分发任何视频、小说、漫画等第三方内容。使用者需自行确认内容授权，遵守来源站点条款和适用法律。

项目沿用上游 [GPL-3.0](LICENSE) 许可，第三方组件见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。保留上游署名和许可证；本 fork 免费提供，请警惕冒充官方的收费售卖。
