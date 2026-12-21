import SwiftUI
import SwiftData
import AppKit
import PDFKit
import UniformTypeIdentifiers

// MARK: - 时间范围

enum ExportDateRange: String, CaseIterable, Identifiable {
    case all = "全部"
    case today = "今天"
    case last7 = "最近 7 天"
    case last30 = "最近 30 天"
    case custom = "自定义范围"
    var id: String { rawValue }
}

// MARK: - 每页题数 / 版面

/// 版面按「网格」组织：1 题=满宽单栏，2 题=左右两栏，3 题=三栏，4 题=两列两行。
/// 网格比纵向堆叠省一半以上纸，因为每道题的宽度变窄、行数变多，而不是单纯往下摞。
/// `auto` = 两栏按高度装满，短题能一页排好几道，最省纸。
enum ExportDensity: Int, CaseIterable, Identifiable {
    case one = 1
    case two = 2
    case three = 3
    case four = 4
    case auto = 5

    var id: Int { rawValue }
    var label: String { self == .auto ? "自动" : "\(rawValue) 题" }

    /// 每页列数
    var columns: Int {
        switch self {
        case .one: return 1
        case .three: return 3
        default: return 2
        }
    }

    /// 每一列最多放几题（自动模式不限）
    var perColumn: Int {
        if self == .auto { return 999 }
        return max(1, Int((Double(rawValue) / Double(columns)).rounded(.up)))
    }

    var layoutHint: String {
        switch self {
        case .one: return "满宽单栏，字号最大、最好读"
        case .two: return "左右两栏并排"
        case .three: return "三栏并排，最省纸，字号偏小"
        case .four: return "两列两行网格，四道小题挤一页"
        case .auto: return "两栏按高度装箱，短题一页能排好几道"
        }
    }
}

// MARK: - 导出对话框

struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var allChapters: [WorkbookChapter]
    @Query private var allBooks: [Workbook]
    var mistakes: [Mistake]

    @State private var range: ExportDateRange = .all
    @State private var perPage: ExportDensity = .auto
    @State private var customStart: Date = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
    @State private var customEnd: Date = .now

    private var filtered: [Mistake] { filterMistakes() }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text("批量导出 PDF")
                    .font(.title2.bold())
            }
            .onAppear {
                // PDF 在 ImageRenderer 里渲染，拿不到环境，先把章节快照放好
                ExportChapterIndex.update(chapters: allChapters, workbooks: allBooks)
            }

            VStack(alignment: .leading, spacing: 12) {
                Picker("时间范围", selection: $range) {
                    ForEach(ExportDateRange.allCases) { r in
                        Text(r.rawValue).tag(r)
                    }
                }
                if range == .custom {
                    HStack {
                        DatePicker("从", selection: $customStart, displayedComponents: .date)
                        DatePicker("到", selection: $customEnd, displayedComponents: .date)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Picker("每页题数", selection: $perPage) {
                        ForEach(ExportDensity.allCases) { d in
                            Text(d.label).tag(d)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(perPage.layoutHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                layoutPreview

                Text("题目之间按网格排：长题会自动独占一页满宽（必要时缩小或分页续排），绝不截断。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 8) {
                Label("共导出 \(filtered.count) 道错题", systemImage: "doc.text")
                    .font(.body)
                Label("PDF 内文字可直接选中复制，图片仍随题附带", systemImage: "textformat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("按重要性从高到低排序，其次按日期、类型、来源说明", systemImage: "arrow.up.arrow.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !filtered.isEmpty {
                    subjectSummary
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("导出") { export() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(filtered.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    /// 版面示意：一眼看出选了几栏、怎么排
    private var layoutPreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(.quaternary, lineWidth: 1)
                .frame(width: 84, height: 60)
            gridCells
                .frame(width: 84, height: 60)
                .padding(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            Text(perPage == .auto
                 ? "2 列 · 按高度装满"
                 : "\(perPage.columns) 列 × \(perPage.perColumn) 行")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 96)
        }
    }

    private var gridCells: some View {
        let cols = perPage.columns
        let rows = min(perPage.perColumn, 3)
        return VStack(spacing: 2) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<cols, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.accentColor.opacity(0.25))
                    }
                }
            }
        }
    }

    private var subjectSummary: some View {
        let groups = Dictionary(grouping: filtered, by: \.subject)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.1 > $1.1 }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(groups, id: \.0) { subject, count in
                HStack(spacing: 6) {
                    Circle()
                        .fill(SubjectMeta.color(for: subject))
                        .frame(width: 8, height: 8)
                    Text(subject)
                    Spacer()
                    Text("\(count) 题").foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }

    private func filterMistakes() -> [Mistake] {
        let cal = Calendar.current
        switch range {
        case .all:
            return mistakes
        case .today:
            return mistakes.filter { cal.isDateInToday($0.effectiveDate) }
        case .last7:
            let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: .now))!
            return mistakes.filter { $0.effectiveDate >= start }
        case .last30:
            let start = cal.date(byAdding: .day, value: -29, to: cal.startOfDay(for: .now))!
            return mistakes.filter { $0.effectiveDate >= start }
        case .custom:
            let s = cal.startOfDay(for: customStart)
            let e = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: customEnd))!
            return mistakes.filter { $0.effectiveDate >= s && $0.effectiveDate < e }
        }
    }

    private func export() {
        ExportChapterIndex.update(chapters: allChapters, workbooks: allBooks)
        dismiss()
        ExportService.exportPDF(filtered, perPage: perPage.rawValue)
    }
}

// MARK: - 导出服务

/// 一页里的一个格子：哪一列、纵向偏移多少
struct ExportCell {
    var mistake: Mistake
    var column: Int
    var y: CGFloat
    var height: CGFloat
    /// 该列还有下一题时画一条分隔线
    var separator: Bool = false
}

/// 一页的排布计划：格子由 paginate 算好坐标，渲染时按绝对位置摆放，
/// 不再交给 HStack 重新协商尺寸（PDF 上下文里协商结果和量高时不一致，会把文字压扁）。
struct ExportPagePlan {
    var cells: [ExportCell] = []
    /// 每列的题目（仅用于调试与统计）
    var columns: [[Mistake]] = []
    /// 本页共几列（含空列，决定列宽；保证末页题目宽度与前页一致）
    var columnCount: Int = 1
    /// 窄栏紧凑版式
    var compact: Bool = false
    /// 轻微超高时的等比压缩
    var fitScale: CGFloat = 1
    /// 超长单题分片续排：要单独渲染的那道题与第几片
    var sliceItem: Mistake? = nil
    var sliceIndex: Int = 0

    var items: [Mistake] { cells.map(\.mistake) }
}

enum ExportService {
    /// A4 @ 72pt
    static let pageSize = CGSize(width: 595, height: 842)
    static let pageMargin: CGFloat = 32
    static let cardSpacing: CGFloat = 10
    static let columnGap: CGFloat = 12
    static let footerHeight: CGFloat = 22

    /// 可排内容区宽度
    static var contentWidth: CGFloat { pageSize.width - pageMargin * 2 }
    /// 可排内容区高度
    static var contentHeight: CGFloat { pageSize.height - pageMargin * 2 - footerHeight }

    /// 按列数算单列宽度
    static func columnWidth(_ cols: Int) -> CGFloat {
        let n = CGFloat(max(cols, 1))
        return (contentWidth - columnGap * (n - 1)) / n
    }

    static func exportPDF(_ mistakes: [Mistake], perPage: Int = 2) {
        let sorted = sortedForExport(mistakes)
        guard !sorted.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "错题本-\(dateString()).pdf"
        panel.canCreateDirectories = true
        panel.title = "导出错题本 PDF"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            makeDocument(sorted, perPage: perPage).write(to: url)
        }
    }

    /// 生成整本 PDF（分页 + 矢量渲染），导出与自测共用
    static func makeDocument(_ list: [Mistake], perPage: Int) -> PDFDocument {
        let plans = paginate(sortedForExport(list), perPage: max(perPage, 1))
        let doc = PDFDocument()
        for (i, plan) in plans.enumerated() {
            let view = ExportPageView(plan: plan, pageIndex: i + 1, pageCount: plans.count)
            if let page = renderVectorPage(view) {
                doc.insert(page, at: doc.pageCount)
            }
        }
        return doc
    }

    /// 四关键字排序：重要性降序 → 日期降序 → 类型升序 → 来源说明字典序升序
    static func sortedForExport(_ list: [Mistake]) -> [Mistake] {
        list.sorted { a, b in
            if a.importance != b.importance { return a.importance > b.importance }
            if a.effectiveDate != b.effectiveDate { return a.effectiveDate > b.effectiveDate }
            let ra = SourceType(rawValue: a.sourceType)?.rank ?? 0
            let rb = SourceType(rawValue: b.sourceType)?.rank ?? 0
            if ra != rb { return ra < rb }
            if a.sourceXXX != b.sourceXXX { return a.sourceXXX < b.sourceXXX }
            return a.createdAt > b.createdAt
        }
    }

    // MARK: 分页

    /// 按列装箱：先填满一列，列满或页满就换列/换页
    static func paginate(_ list: [Mistake], perPage: Int) -> [ExportPagePlan] {
        let density = ExportDensity(rawValue: perPage) ?? .two
        let cols = density.columns
        let perCol = density.perColumn
        let colW = columnWidth(cols)
        let compact = cols > 1
        let available = contentHeight

        // 先按同一宽度、同一版式量好高度，渲染时直接复用这些坐标
        var heightByID: [UUID: CGFloat] = [:]
        for m in list {
            heightByID[m.id] = measuredHeight(of: m, width: colW, compact: compact)
        }

        var plans: [ExportPagePlan] = []
        var pageCols: [[Mistake]] = []
        var cur: [Mistake] = []
        var curH: CGFloat = 0

        func flushColumn() {
            guard !cur.isEmpty else { return }
            pageCols.append(cur)
            cur = []
            curH = 0
        }
        func makePlan() -> ExportPagePlan {
            var cells: [ExportCell] = []
            for (ci, col) in pageCols.enumerated() {
                var y: CGFloat = 0
                for (i, m) in col.enumerated() {
                    let h = heightByID[m.id] ?? 150
                    cells.append(ExportCell(mistake: m,
                                            column: ci,
                                            y: y,
                                            height: h,
                                            separator: i < col.count - 1))
                    y += h + cardSpacing
                }
            }
            return ExportPagePlan(cells: cells,
                                  columns: pageCols,
                                  columnCount: cols,
                                  compact: compact)
        }
        func flushPage() {
            flushColumn()
            guard !pageCols.isEmpty else { return }
            plans.append(makePlan())
            pageCols = []
        }

        for m in list {
            let h = heightByID[m.id] ?? 150

            // 一列放不下的长题：独占一整页满宽，避免挤成一条
            if cols > 1 && h > available {
                flushPage()
                appendTallPage(&plans, m)
                continue
            }

            let needed = cur.isEmpty ? h : curH + cardSpacing + h
            if !cur.isEmpty && (needed > available || cur.count >= perCol) {
                flushColumn()
                if pageCols.count >= cols {
                    plans.append(makePlan())
                    pageCols = []
                }
                cur = [m]
                curH = h
            } else {
                cur.append(m)
                curH = needed
            }
        }
        flushPage()
        return plans
    }

    /// 长题独占页：轻微超出就等比微缩，超出太多就分页续排（不截断）
    private static func appendTallPage(_ plans: inout [ExportPagePlan], _ m: Mistake) {
        let available = contentHeight
        let raw = measuredHeight(of: m, width: contentWidth, compact: false)
        let minScale: CGFloat = 0.82

        if raw <= available / minScale {
            var p = ExportPagePlan(cells: [ExportCell(mistake: m, column: 0, y: 0, height: raw)],
                                   columns: [[m]],
                                   columnCount: 1,
                                   compact: false)
            p.fitScale = min(1, available / max(raw, 1))
            plans.append(p)
        } else {
            let slices = max(1, Int((raw / available).rounded(.up)))
            for s in 0..<slices {
                var p = ExportPagePlan(cells: [ExportCell(mistake: m, column: 0, y: 0, height: raw)],
                                       columns: [[m]],
                                       columnCount: 1,
                                       compact: false)
                p.sliceItem = m
                p.sliceIndex = s
                plans.append(p)
            }
        }
    }

    /// 用和最终渲染**完全一样**的包装量高度。
    /// 只把卡片直接套 proposedSize 会漏掉外层的 frame + fixedSize，
    /// 长文本时两者差得出来，导致按测量值排好却溢出页面。
    static func measuredHeight(of mistake: Mistake, width: CGFloat, compact: Bool) -> CGFloat {
        let wrapped = ExportCardView(mistake: mistake, compact: compact)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        let renderer = ImageRenderer(content: wrapped)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        var h: CGFloat = 0
        renderer.render { size, _ in
            h = size.height
        }
        if h <= 1 {
            // 兜底估算，防止量出 0 导致全挤一页
            h = 120 + CGFloat(mistake.reason.count + mistake.correctSolution.count) * 0.7
        }
        return h.rounded(.up)
    }

    // MARK: 渲染

    /// 把 SwiftUI 视图画进 PDF 上下文：文字保持矢量、可选中复制
    private static func renderVectorPage<V: View>(_ view: V) -> PDFPage? {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: pageSize.width, height: pageSize.height)
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        var rendered = false

        renderer.render { _, draw in
            guard let consumer = CGDataConsumer(data: data),
                  let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return }
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(mediaBox)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            rendered = true
        }
        guard rendered else { return nil }
        return PDFDocument(data: data as Data)?.page(at: 0)
    }

    static func dateString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }

    static let sourceDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - 导出的一页

struct ExportPageView: View {
    let plan: ExportPagePlan
    let pageIndex: Int
    let pageCount: Int

    private var colW: CGFloat { ExportService.columnWidth(plan.columnCount) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            contentArea
                .frame(width: ExportService.contentWidth,
                       height: ExportService.contentHeight,
                       alignment: .topLeading)
            footer
        }
        .padding(ExportService.pageMargin)
        .frame(width: ExportService.pageSize.width,
               height: ExportService.pageSize.height,
               alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let single = plan.sliceItem {
            // 超长单题：整卡上移一片高度，再裁掉框外部分。
            // 用负 padding 上移（布局位移），比 offset（绘制位移）在 PDF 输出里更稳。
            ExportCardView(mistake: single, compact: false)
                .frame(width: ExportService.contentWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, -CGFloat(plan.sliceIndex) * ExportService.contentHeight)
                .frame(width: ExportService.contentWidth,
                       height: ExportService.contentHeight,
                       alignment: .topLeading)
                .clipped()
        } else {
            // 注意：缩放为 1 时不要套 scaleEffect。恒等变换在 PDF 上下文里会建一层
            // transparency group，容易把文字画成白色（PNG 渲染看不出问题）。
            if safeScale < 0.999 {
                columnsStack
                    .scaleEffect(safeScale, anchor: .topLeading)
            } else {
                columnsStack
            }
        }
    }

    /// 兜底缩放：测量若有偏差，整页等比缩一点，绝不让内容压到页脚上
    private var safeScale: CGFloat {
        let maxY = plan.cells.reduce(CGFloat(0)) { max($0, $1.y + $1.height) }
        guard maxY > ExportService.contentHeight else { return plan.fitScale }
        return min(plan.fitScale, ExportService.contentHeight / maxY)
    }

    /// 绝对定位：每道题的位置由分页计划给出，不交给 HStack 重新协商。
    /// 用 HStack 时 PDF 上下文会二次布局，把某一栏的文字压扁成一行；改成 offset 后位置与量高完全一致。
    private var columnsStack: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(plan.cells.enumerated()), id: \.offset) { _, cell in
                let x = CGFloat(cell.column) * (colW + ExportService.columnGap)
                ExportCardView(mistake: cell.mistake, compact: plan.compact)
                    .frame(width: colW, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(x: x, y: cell.y)

                if cell.separator {
                    Rectangle()
                        .fill(ExportInk.sep)
                        .frame(width: colW, height: 1.1)
                        .offset(x: x, y: cell.y + cell.height + ExportService.cardSpacing / 2 - 0.4)
                }
            }
        }
        .frame(width: ExportService.contentWidth,
               height: ExportService.contentHeight,
               alignment: .topLeading)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("错题本 · \(ExportService.dateString())")
            Spacer()
            Text("绿=正确（新增）　红=错误　黑=你选对/未变　灰=未选")
            Spacer()
            Text("第 \(pageIndex) / \(pageCount) 页")
        }
        .font(ExportFont.regular(7.5))
        .foregroundStyle(Color.gray)
    }
}

// MARK: - 单道题的卡片

/// PDF 里统一用苹方。
/// 踩过的坑：`Text` 含 ² ³ ⁺ ₃ ½ 这类上下标字符时，用 SF（`.system`）在 ImageRenderer
/// 的 **PDF** 路径里只画出第一行，其余内容整段丢失；同样的视图渲染成位图却完全正常。
/// 苹方对这些字符有完整字形，不触发这个 bug。所有 PDF 文本都必须走这里。
enum ExportFont {
    static func regular(_ size: CGFloat) -> Font { .custom("PingFangSC-Regular", size: size) }
    static func medium(_ size: CGFloat) -> Font { .custom("PingFangSC-Medium", size: size) }
    static func semibold(_ size: CGFloat) -> Font { .custom("PingFangSC-Semibold", size: size) }
}

/// PDF 里一律用不透明色。
/// 踩过的坑：`background(Color.gray.opacity(0.07))` + `clipShape` 在 PDF 上下文里会
/// 把整个块（含文字）画成白色，位图渲染完全正常，只有 PDF 才复现。
/// 所以这里的浅底色都写成不透明近似色。
enum ExportInk {
    static let blockBg = Color(white: 0.965)
    static let blockBorder = Color(white: 0.86)
    static let reasonBg = Color(red: 1.0, green: 0.955, blue: 0.955)
    static let sep = Color(white: 0.72)
    static let dimText = Color(white: 0.45)

    // 答题卡
    static let commonBg = Color(white: 0.93)
    static let correctBg = Color(red: 0.89, green: 0.97, blue: 0.90)
    static let wrongBg = Color(red: 1.0, green: 0.90, blue: 0.90)
    static let commonBorder = Color(white: 0.15)
    static let correctBorder = Color(red: 0.10, green: 0.58, blue: 0.24)
    static let wrongBorder = Color(red: 0.78, green: 0.15, blue: 0.15)
    static let idleBorder = Color(white: 0.78)
    static let idleCircle = Color(white: 0.80)
}

struct ExportCardView: View {
    let mistake: Mistake
    /// 窄栏版式（多栏并排时启用）
    var compact: Bool = false

    /// 窄栏里的正文字号
    private var bodySize: CGFloat { compact ? 9.5 : 11.5 }
    private var labelSize: CGFloat { compact ? 8 : 9 }
    private var innerPad: CGFloat { compact ? 6 : 9 }
    private var blockSpacing: CGFloat { compact ? 5 : 9 }

    var body: some View {
        VStack(alignment: .leading, spacing: blockSpacing) {
            header
            if !mistake.title.isEmpty || mistake.imageFileNames.isEmpty {
                titleBlock
            }
            images
            sourceLine
            chapterBlock
            reasonBlock
            if mistake.isChoice {
                choiceSection
            } else {
                subjectiveSection
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 头部（学科 / 重要性 / 日期）

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle()
                .fill(SubjectMeta.color(for: mistake.subject))
                .frame(width: compact ? 6 : 8, height: compact ? 6 : 8)
            Text(mistake.subject)
                .font(ExportFont.semibold(compact ? 9.5 : 12))
                .foregroundStyle(SubjectMeta.color(for: mistake.subject))
            if mistake.importance > 0 {
                Text(mistake.importanceText)
                    .font(ExportFont.semibold(compact ? 7.5 : 9))
                    .foregroundStyle(Color.red)
            }
            Spacer(minLength: 2)
            Text(ExportService.sourceDateFormatter.string(from: mistake.effectiveDate))
                .font(ExportFont.regular(compact ? 7 : 8))
                .foregroundStyle(Color.gray)
        }
        .padding(.bottom, compact ? 1 : 3)
    }

    // MARK: 题目内容

    private var titleBlock: some View {
        let text = MarkdownSyntax.plain(mistake.title.trimmingCharacters(in: .whitespacesAndNewlines))
        return Text(text.isEmpty ? "（未填写文字题目，见图片）" : text)
            .font(ExportFont.regular(bodySize))
            .foregroundStyle(text.isEmpty ? Color.gray : Color.black)
            .lineSpacing(compact ? 1.5 : 2.5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(innerPad)
            .background(ExportInk.blockBg)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(ExportInk.blockBorder, lineWidth: 0.5)
            )
    }

    // MARK: 图片

    @ViewBuilder
    private var images: some View {
        let imgs = mistake.imageFileNames.compactMap { ImageStore.loadImage(named: $0) }
        if !imgs.isEmpty {
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: compact ? 112 : 190)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: 来源

    // MARK: 章节路径（祖先链树，只印与本题相关的分支）

    @ViewBuilder
    private var chapterBlock: some View {
        let rows = ExportChapterIndex.rows(for: mistake)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: compact ? 1 : 2) {
                HStack(spacing: 3) {
                    Image(systemName: "link")
                        .font(.system(size: compact ? 6.5 : 7.5))
                        .foregroundStyle(Color.gray)
                    Text("练习册章节")
                        .font(ExportFont.regular(compact ? 6.5 : 7.5))
                        .foregroundStyle(Color.gray)
                }
                ChapterPathTree(rows: rows, style: .print)
            }
            .padding(.horizontal, compact ? 2 : 4)
            .padding(.vertical, compact ? 1 : 2)
        }
    }

    private var sourceLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "bookmark")
                .font(.system(size: 7))
                .foregroundStyle(Color.gray)
            Text(sourceText)
                .font(ExportFont.regular(compact ? 7 : 8))
                .foregroundStyle(Color.gray)
                .lineLimit(1)
        }
    }

    private var sourceText: String {
        var parts: [String] = []
        // 难度放在元信息行最前，打印出来一眼能看到梯度
        parts.append("难度 \(mistake.difficultyLevel.code)")
        let xxx = mistake.sourceXXX.trimmingCharacters(in: .whitespacesAndNewlines)
        if !xxx.isEmpty { parts.append(xxx) }
        if let t = SourceType(rawValue: mistake.sourceType)?.rawValue, !t.isEmpty {
            parts.append(t)
        }
        if let d = mistake.sourceDate {
            parts.append(ExportService.sourceDateFormatter.string(from: d))
        }
        return parts.isEmpty ? "来源：未填写" : "来源：\(parts.joined(separator: " · "))"
    }

    // MARK: 错因

    private var reasonBlock: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            HStack(spacing: 4) {
                Circle().fill(Color.red).frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
                Text("错因")
                    .font(ExportFont.semibold(labelSize))
                    .foregroundStyle(Color.red)
            }
            Text(mistake.reason.isEmpty ? "（未填写）" : MarkdownSyntax.plain(mistake.reason))
                .font(ExportFont.regular(bodySize))
                .foregroundStyle(mistake.reason.isEmpty ? Color.gray : Color.black)
                .lineSpacing(compact ? 1.5 : 2.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(innerPad)
                .background(ExportInk.reasonBg)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
    }

    // MARK: 选择题

    private var choiceSection: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            ExportAnswerGrid(
                options: mistake.options,
                correct: Set(mistake.correctOptions),
                user: Set(mistake.userOptions),
                compact: compact,
                twoColumns: compact && shortOptions
            )
            answerSummary
        }
    }

    /// 选项都短时排两列，一下省掉近半高度
    private var shortOptions: Bool {
        guard mistake.options.count > 1 else { return false }
        return mistake.options.allSatisfy { $0.count <= 8 }
    }

    private var answerSummary: some View {
        HStack(spacing: compact ? 10 : 16) {
            HStack(spacing: 3) {
                Text("正确答案")
                    .font(ExportFont.regular(compact ? 7 : 8))
                    .foregroundStyle(Color.gray)
                Text(letters(mistake.correctOptions))
                    .font(ExportFont.semibold(compact ? 9 : 10))
                    .foregroundStyle(Color.green)
            }
            HStack(spacing: 3) {
                Text("你的答案")
                    .font(ExportFont.regular(compact ? 7 : 8))
                    .foregroundStyle(Color.gray)
                Text(mistake.userOptions.isEmpty ? "未作答" : letters(mistake.userOptions))
                    .font(ExportFont.semibold(compact ? 9 : 10))
                    .foregroundStyle(Color.red)
            }
            Spacer(minLength: 0)
        }
    }

    private func letters(_ idx: [Int]) -> String {
        idx.sorted().map { DiffEngine.optionLetter($0) }.joined(separator: ",")
    }

    // MARK: 主观题

    @ViewBuilder
    private var subjectiveSection: some View {
        // 导出是 ImageRenderer 渲染的 SwiftUI，起不了 WKWebView：先把 Markdown/LaTeX 粗转成纯文本
        let wrong = MarkdownSyntax.plain(mistake.wrongSolution)
        let correct = MarkdownSyntax.plain(mistake.correctSolution)
        if !wrong.isEmpty && !correct.isEmpty {
            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: compact ? 6.5 : 7.5, weight: .bold))
                    Text("答案对比")
                        .font(ExportFont.semibold(labelSize))
                }
                .foregroundStyle(Color.gray)

                LineDiffView(lines: DiffEngine.lineDiff(old: wrong, new: correct),
                             stacked: compact)
                    .font(ExportFont.regular(bodySize))
                    .lineSpacing(compact ? 1.5 : 2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(innerPad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ExportInk.blockBg)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
        } else {
            field("错解", wrong, color: .orange)
            field("正解", correct, color: .green)
        }
    }

    // MARK: 通用

    private func field(_ label: String, _ text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
                Text(label)
                    .font(ExportFont.semibold(labelSize))
                    .foregroundStyle(color)
            }
            Text(text.isEmpty ? "（空）" : text)
                .font(ExportFont.regular(bodySize))
                .foregroundStyle(text.isEmpty ? Color.gray : Color.black)
                .lineSpacing(compact ? 1.5 : 2.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(innerPad)
                .background(ExportInk.blockBg)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
    }
}

// MARK: - 导出版答题卡（可选两列，比 App 内的更紧凑）

struct ExportAnswerGrid: View {
    let options: [String]
    let correct: Set<Int>
    let user: Set<Int>
    var compact: Bool = true
    /// 短选项排两列：A/B 一行、C/D 一行，高度减半
    var twoColumns: Bool = false

    private var columns: [GridItem] {
        twoColumns
            ? [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)]
            : [GridItem(.flexible())]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                row(i)
            }
        }
    }

    private func row(_ i: Int) -> some View {
        let mark = DiffEngine.optionMark(index: i, correct: correct, user: user)
        let d: CGFloat = compact ? 14 : 18
        return HStack(spacing: 4) {
            Text(DiffEngine.optionLetter(i))
                .font(ExportFont.semibold(compact ? 8 : 9))
                .frame(width: d, height: d)
                .background(letterBg(mark))
                .foregroundStyle(mark == .none ? Color.secondary : Color.white)
                .clipShape(Circle())
            Text(options[i].isEmpty ? "（空）" : MarkdownSyntax.plain(options[i]))
                .font(ExportFont.regular(compact ? 9 : 10))
                .foregroundStyle(mark == .none ? ExportInk.dimText : Color.black)
                .lineLimit(2)
            Spacer(minLength: 0)
            markIcon(mark)
        }
        .padding(.horizontal, compact ? 4 : 6)
        .padding(.vertical, compact ? 3 : 4)
        .background(bg(mark))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(border(mark), lineWidth: mark == .none ? 0.5 : 1)
        )
    }

    private func bg(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return ExportInk.commonBg
        case .correct: return ExportInk.correctBg
        case .wrong: return ExportInk.wrongBg
        case .none: return Color.white
        }
    }

    private func border(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return ExportInk.commonBorder
        case .correct: return ExportInk.correctBorder
        case .wrong: return ExportInk.wrongBorder
        case .none: return ExportInk.idleBorder
        }
    }

    private func letterBg(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return .black
        case .correct: return .green
        case .wrong: return .red
        case .none: return ExportInk.idleCircle
        }
    }

    @ViewBuilder
    private func markIcon(_ mark: OptionMark) -> some View {
        switch mark {
        case .common:
            Image(systemName: "checkmark")
                .font(.system(size: compact ? 6 : 7, weight: .bold))
                .foregroundStyle(Color.black)
        case .correct:
            Image(systemName: "checkmark")
                .font(.system(size: compact ? 6 : 7, weight: .bold))
                .foregroundStyle(Color.green)
        case .wrong:
            Image(systemName: "xmark")
                .font(.system(size: compact ? 6 : 7, weight: .bold))
                .foregroundStyle(Color.red)
        case .none:
            EmptyView()
        }
    }
}
