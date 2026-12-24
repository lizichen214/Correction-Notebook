# Correction Notebook（错题本）

一个面向中学生的 macOS 原生错题本：题目录入与图片管理、教材练习册章节归类、间隔复习与考前突击、PDF 导出，以及可选的 AI 辅助（解题、追问、OCR、自动归类）。数据全部保存在本机，不依赖任何账号或云服务。

> 状态：v4.3.3（build 56）· SwiftUI + SwiftData · macOS 15.0+

## 下载（免编译）

已发布版本见 [Releases](https://github.com/lizichen214/Correction-Notebook/releases)：下载 `.dmg`，打开后把 `Correction Notebook` 拖进「应用程序」。

> 说明：本地构建为 ad-hoc 签名（未做 Apple 公证）。首次打开请在「应用程序」中**右键 → 打开**；若系统仍提示已损坏，可在终端执行 `xattr -dr com.apple.quarantine "/Applications/Correction Notebook.app"`。需要 macOS 15.0 或更新版本。

**使用手册（PDF，13 页，带截图）**：[docs/Correction-Notebook-4.3.2-使用手册.pdf](docs/Correction-Notebook-4.3.2-使用手册.pdf)（也可在 [Releases](https://github.com/lizichen214/Correction-Notebook/releases/tag/v4.3.2) 的 Assets 里下载）。

## 功能概览

- **错题管理**
  - 选择/主观题两种题型：选择题支持选项、正确选项、你的错选；主观题支持错解与正解对照（逐行 diff）。
  - 学科、题目夹、来源、难度、重要度、错因、标签、题目截图（可放大）、掌握度评分与历史。
  - 题面、正解、错因、选项、AI 回答支持 Markdown + LaTeX（行内 `$...$`、独立 `$$...$$`）实时渲染。
- **练习册章节体系**
  - 可自建多本练习册，册 → 章 → 节 → 小节多层章节，支持图标、颜色与学科绑定。
  - 一题可归入多本练习册的多个章节；列表、详情、复习、考前突击、导出均以递归章节树展示，可一键跳转。
  - 章节编号支持自然数序（`1A < 1B < 1A1 < 1AA`、`A2 < A10` 等），带搜索的章节多选器。
  - 内置数学 / 物理 / 化学教材章节目录，首次启动自动建册（可删除，已删不会自动重建）。
- **复习系统**
  - 基于掌握度评分的间隔复习排期；选择题直接点选项作答后翻面看解析。
  - **考前突击**：按章节/学科和权重生成突击清单与优先级。
  - 自动归档题目夹建议。
- **导出与备份**
  - 批量导出 PDF（分栏装箱、文字可选），带章节路径。
  - 升级前自动备份数据库；支持手动备份 / 恢复（备份目录可自选）。
- **AI 辅助（可选，OpenAI 兼容接口）**
  - **解题**：按 1–5 级详细度生成答案，展示模型思考过程（`reasoning_content`），可一键采纳到正解。
  - **追问**：围绕当前答案多轮对话，聊天记录随题保存，可单条删除。
  - **OCR**：识别题目截图中的题干与选项，一键填入题目简述 / 选项框。
  - **自动归类**：把题目和同学科练习册目录发给模型，返回命中的章节或建议新建的章节。
  - 每日调用次数限额；API Key 仅存本机 Keychain，不写入项目或偏好文件。

## 系统要求

- macOS 15.0 或更新版本
- Xcode 26 或更新版本（工程使用 Swift 6.2 的默认 MainActor 隔离等设置）

## 构建与运行

用 Xcode 打开 `correction notebook.xcodeproj`，选择 scheme `correction notebook` 后 Run 即可。命令行构建：

```bash
xcodebuild -project "correction notebook.xcodeproj" \
  -scheme "correction notebook" \
  -configuration Release \
  -derivedDataPath build build

open "build/Build/Products/Release/Correction Notebook.app"
```

说明：

- 工程启用了 App Sandbox 与「对外发起网络连接」，以支持 AI 接口与导出保存面板。
- 默认使用本地临时签名（Sign to Run Locally）；若要分发，请在 Xcode 的 Signing & Capabilities 里选择自己的 Team，并把 `PRODUCT_BUNDLE_IDENTIFIER` 改成自己的。
- 应用数据位于沙盒容器内（`~/Library/Containers/<Bundle ID>/Data/`），数据库为 SwiftData 生成的 `default.store`。

## 使用 AI 功能

1. 任意题目里点「AI 设置…」，填入 API Key、Base URL（默认 `https://api.deepseek.com`）和模型 ID（默认 `deepseek-flash`，可填任意 OpenAI 兼容模型）。
2. 需要 OCR 时请换用支持图像输入的模型。
3. 生成答案默认只发文字；开启「发送题目截图」后同时发图（图片会压缩到长边 1600 / JPEG 0.7）。
4. 设置、API Key 都在本机：非敏感项存 `UserDefaults`，Key 存 Keychain。

## 目录结构

```
correction notebook/             Swift 源码（SwiftUI + SwiftData）
  Models.swift                   SwiftData 模型（Mistake / Folder / Workbook / WorkbookChapter）
  AIService.swift                OpenAI 兼容接口：解题、追问、OCR、章节归类、Keychain、限额
  AIChapterMatch.swift           AI 归类结果的解析与落地
  AIChat.swift                   追问消息模型与聊天展示组件
  MarkdownWebView.swift          WKWebView 包装 + Markdown/LaTeX 渲染接入
  ReviewSystemView.swift         复习与考前突击
  ExportService.swift            PDF 导出
  WorkbookCatalog.swift          内置教材目录
  ...
Web/                             离线 Markdown + LaTeX 渲染器
  answer.html / answer.css       渲染页面与样式
  renderer.js                    marked + KaTeX 的粘合逻辑
  vendor/                        marked、KaTeX 及许可证
correction notebook.xcodeproj/   Xcode 工程
```

## 第三方组件与许可

- [KaTeX](https://katex.org/) — MIT License，见 `Web/vendor/LICENSE-katex.txt`（含其字体文件）。
- [marked](https://marked.js.org/) — MIT License，见 `Web/vendor/LICENSE-marked.txt`。
- 其余代码为本项目原创。

## 许可

本项目以自定义许可发布：在 MIT License 基础上追加**禁止商业使用**条款（允许个人、教育、学术等非商业用途；禁止出售、付费服务、商业产品集成等），全文见 [LICENSE](LICENSE)。第三方组件（KaTeX、marked）仍按其各自的 MIT License 授权。
