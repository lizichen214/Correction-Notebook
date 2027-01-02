# Correction Notebook（错题本）

一个面向中学生的 macOS 原生错题本：题目录入与图片管理、教材练习册章节归类、间隔复习与考前突击、PDF 导出，以及可选的 AI 辅助（解题与追问、同类题、主观题 / 选择题 AI 评分、整卷批改、AI 错题、OCR 与自动归类）。数据全部保存在本机，不依赖任何账号或云服务。

> 状态：v5.2.4（build 63）· SwiftUI + SwiftData · macOS 14.0+

## 下载（免编译）

已发布版本见 [Releases](https://github.com/lizichen214/Correction-Notebook/releases)：下载 `.dmg`，打开后把 `Correction Notebook` 拖进「应用程序」。

> 说明：本地构建为 ad-hoc 签名（未做 Apple 公证）。首次打开请在「应用程序」中**右键 → 打开**；若系统仍提示已损坏，可在终端执行 `xattr -dr com.apple.quarantine "/Applications/Correction Notebook.app"`。需要 macOS 14.0 或更新版本。

**使用手册（PDF，16 页，对应 v5.2.3）**：[docs/Correction-Notebook-5.2.3-user-manual-zh.pdf](docs/Correction-Notebook-5.2.3-user-manual-zh.pdf)（也可在 [最新 Release](https://github.com/lizichen214/Correction-Notebook/releases/latest) 的 Assets 里下载）。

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
  - 基于掌握度评分的间隔复习排期；**选择题复习（V5.2.2）**：勾选选项后，在每个选项下方可填**选填**的选项分析，并必填一段思路（MD 对照输入框：左输入、右实时渲染）→ 「提交，AI 判分」：AI 结合本题错因判断你是否真的明白（选对但靠蒙/理由错得低分；选项分析不填不扣分，思路讲清照样 10 分），给出 0~10 掌握度并附思路对比批注（可手动调整）；没 Key / 失败时仍可跳过 AI 自己打分。
  - **考前突击**：按章节/学科和权重生成突击清单与优先级。
  - 自动归档题目夹建议。
- **导出与备份**
  - 批量导出 PDF（分栏装箱、文字可选），带章节路径。
  - 升级前自动备份数据库；支持手动备份 / 恢复（备份目录可自选）。
- **AI 辅助（可选，OpenAI 兼容接口）**
  - **解题**：按 1–5 级详细度生成答案，展示模型思考过程（`reasoning_content`），可一键采纳到正解。
  - **追问**：围绕当前答案多轮对话，聊天记录随题保存，可单条删除。
  - **OCR**：识别题目截图中的题干与选项，一键填入题目简述 / 选项框。
  - **AI 错题（V5.2.1）**：工具栏「新建错题」旁的独立入口，**只有图片上传框**（点击选择或直接拖入，张数不限，无任何手动输入）→ 点「**AI 识别作答**」→ 识别完直接进入**经典编辑页的 Pro 版**（学科 / 题型 / 题干 / 选项 / 你的作答 / 正解 / 错因 / 难度 / 图片全部预填，带紫色「AI」标、AI 说明卡、AI 解答预览与思考过程）核对后保存 → 保存后自动打开题目详情、可直接追问。Pro 版会自动按题目内容归类练习册章节；AI 答案的置信度按模型实际把握填 高/中/低（不再一律「中」）。再次上传会清掉并删除上一批图片（不留孤儿文件）；**做对的题默认提示不该收**；**没有作答就留空错解，不替你编一个典型错解**。普通「新建错题」保存后也会自动打开详情。
  - **自动归类（V5.2.3）**：把题目和同学科练习册目录发给模型，命中已有章节则直接选中；缺的可用 `path` 逐级新建「父类 › 子类 › 子类 › 目标章节」（如 代数 › 代数式 › 整式与分式 › 整式与分式的互换实际类问题），同层同名自动复用、不把具体知识点直接建在顶层；可撤销。**AI 错题**保存前进入 Pro 版编辑页时会自动归类一次；普通新建 / 编辑仍点「AI 归类」。
  - **同类题（V5）**：按原题考点/题型出一道同类题，先藏答案；作答后自动判对错——答对不入错题本，答错自动建错题（填好难度、日期、易错点、出处等）；判分后可继续**追问**。
  - **主观题 AI 评分（V5）**：复习时输入答案，AI 给 0~10 掌握度并回填熟练度（可手动调，也可跳过自评）；详情页「自测 · AI 评分」同样可用。每次评分附作答对比：加粗=答对保留、蓝=亮点（带批注）、绿=应补充、红删线=应删去。
  - **选择题复习 AI 评分（V5.2.2）**：复习选择题时写思路（MD 对照输入框）+ 选填各选项分析，AI 结合本题错因判断是否真懂，给 0~10 掌握度与思路对比批注。
  - **试卷批改（V5）**：上传整张卷子 / 整篇作业（最多 9 页图片），可在「给 AI 的额外要求」里写评分尺度、某题特殊判法等（选填）；AI 逐题识别作答、判分、写错因分析；给出总分、**小分条**（矩阵排布，每题得分/对错/难度徽标）、选择题答题卡、主观题作答对比与参考解答；错题可单题或批量加入错题本、一键进入题目夹；记录留存可回看/删除。加入错题本时，批改得到的参考答案与错因分析会**自动写成这道题的 AI 答案**（详情页「AI 答案」直接可看、可追问）。批改后可**追问**：带上整卷结果与当前选中题的详情继续提问。
  - 每日调用次数限额；API Key 仅存本机 Keychain，不写入项目或偏好文件。

## 系统要求

- macOS 14.0 或更新版本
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
2. OCR、试卷批改、开启「发送题目截图」的同类题需要**支持图像输入的模型**；整卷批改一次耗时较长（1~3 分钟，最长等 7 分钟）。整卷批改会自动给足输出额度（32768 起，被截断时自动关思考重试）；模型若仍不够用，可把卷子拆成两次上传。
3. 生成答案默认只发文字；开启「发送题目截图」后同时发图（图片会压缩到长边 1600 / JPEG 0.7）。
4. 设置、API Key 都在本机：非敏感项存 `UserDefaults`，Key 存 Keychain。

## 目录结构

```
correction notebook/             Swift 源码（SwiftUI + SwiftData）
  Models.swift                   SwiftData 模型（Mistake / Folder / Workbook / WorkbookChapter）
  AIService.swift                OpenAI 兼容接口：解题、追问、OCR、章节归类、Keychain、限额
  AIMistakeView.swift            「AI 错题」入口界面（只传图片：识别 → 预览 → 保存，做对的题默认不收）
  AIPaper.swift                  V5 AI：同类题、主观题判分、整卷批改、AI 识题与容错解析
  PaperModels.swift              Paper 模型与批改结果数据结构、错题落库
  PaperGradingView.swift         试卷批改界面（上传、小分条、详情、错题/题目夹、历史记录）
  SimilarQuestionView.swift      同类题作答与判分界面
  AIGradeSection.swift           详情页主观题「自测 · AI 评分」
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
