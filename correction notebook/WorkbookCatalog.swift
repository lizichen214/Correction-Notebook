import Foundation
import SwiftData

/// 内置的三套练习册体系（数学人教B版、物理人教版、化学人教版）。
/// 首次启动自动建好，随 App 一起分发；只建练习册和章节，不动任何题目。
enum WorkbookCatalog {

    // MARK: - 规格类型

    struct ChapterSpec {
        let title: String
        let sections: [String]
        /// 大节 → 小节（人教B版数学是「章 → 大节 → 小节」三级，物理化学不用）
        let subsections: [String: [String]]
    }

    struct VolumeSpec {
        let title: String
        let chapters: [ChapterSpec]
    }

    struct BookSpec {
        let name: String
        let icon: String
        let colorName: String
        let subject: String
        let volumes: [VolumeSpec]
    }

    private static func C(_ title: String,
                          _ sections: [String],
                          _ subsections: [String: [String]] = [:]) -> ChapterSpec {
        ChapterSpec(title: title, sections: sections, subsections: subsections)
    }

    private static func V(_ title: String, _ chapters: [ChapterSpec]) -> VolumeSpec {
        VolumeSpec(title: title, chapters: chapters)
    }

    // MARK: - 首次启动写入

    private static let seededKey = "workbookCatalog.seeded.v1"
    private static let removedKey = "workbookCatalog.removed.v1"

    /// 幂等：已经初始化过就直接返回；书已存在（老用户升级）也只置标记
    static func seedIfNeeded(context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: seededKey) else { return }

        let existing = (try? context.fetch(FetchDescriptor<Workbook>())) ?? []
        let names = Set(existing.map(\.name))
        let removed = removedBookNames()

        // 内置目录照样随包分发；只是用户主动删掉的那几本，不再种回来
        for spec in allBooks where !names.contains(spec.name) && !removed.contains(spec.name) {
            let book = Workbook(name: spec.name,
                                icon: spec.icon,
                                colorName: spec.colorName,
                                subject: spec.subject)
            context.insert(book)
            insertTree(spec.volumes, into: book.id, context: context)
        }

        try? context.save()
        defaults.set(true, forKey: seededKey)
    }

    // MARK: - 删除登记

    /// 用户主动删掉的内置练习册名单（按名字记，跨版本稳定；自定义册名不在内置目录里，不记）
    static func removedBookNames() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
    }

    static func isBuiltIn(_ name: String) -> Bool {
        allBooks.contains { $0.name == name }
    }

    static func markRemoved(_ name: String) {
        guard isBuiltIn(name) else { return }
        var list = Array(removedBookNames())
        guard !list.contains(name) else { return }
        list.append(name)
        UserDefaults.standard.set(list, forKey: removedKey)
    }

    /// 把某本内置册从「已删除」名单里撤掉（手工恢复目录时用）
    static func unmarkRemoved(_ name: String) {
        let list = Array(removedBookNames()).filter { $0 != name }
        UserDefaults.standard.set(list, forKey: removedKey)
    }

    /// 按目录规格把「册 → 章 → 节（→ 小节）」铺进一本书
    static func insertTree(_ volumes: [VolumeSpec], into workbookID: UUID, context: ModelContext) {
        for (vi, volume) in volumes.enumerated() {
            let volumeNo = vi + 1          // 册的自动编号：1、2、3…
            let vol = WorkbookChapter(workbookID: workbookID,
                                      parentID: nil,
                                      title: volume.title,
                                      sortIndex: vi)
            context.insert(vol)
            for (ci, chapter) in volume.chapters.enumerated() {
                // 章用教材真实章号接在册号后面（必修第二册第六章 → 2.6），
                // 这样节的自动编号直接得到 2.6.1，与教材 6.1 对得上
                let chapterNo = chapterNumber(from: chapter.title)
                let custom = chapterNo.map { "\(volumeNo).\($0)" }
                let ch = WorkbookChapter(workbookID: workbookID,
                                         parentID: vol.id,
                                         title: stripChapterPrefix(chapter.title),
                                         sortIndex: ci,
                                         customNumber: custom)
                context.insert(ch)
                for (si, section) in chapter.sections.enumerated() {
                    let sec = WorkbookChapter(workbookID: workbookID,
                                              parentID: ch.id,
                                              title: stripSectionPrefix(section),
                                              sortIndex: si)
                    context.insert(sec)
                    guard let kids = chapter.subsections[section] else { continue }
                    for (ki, kid) in kids.enumerated() {
                        let sub = WorkbookChapter(workbookID: workbookID,
                                                  parentID: sec.id,
                                                  title: stripSectionPrefix(kid),
                                                  sortIndex: ki)
                        context.insert(sub)
                    }
                }
            }
        }
    }

    // MARK: - 标题解析

    private static let chineseDigits: [Character: Int] = [
        "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9, "十": 10
    ]

    /// "第六章 平面向量及其应用" → 6
    static func chapterNumber(from title: String) -> Int? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("第") else { return nil }
        var body = trimmed.dropFirst()
        var digits: [Character] = []
        while let c = body.first, chineseDigits[c] != nil {
            digits.append(c)
            body = body.dropFirst()
        }
        guard !digits.isEmpty, body.hasPrefix("章") else { return nil }
        return chineseNumber(digits)
    }

    /// 一 → 1，十 → 10，十一 → 11，二十 → 20，二十三 → 23
    private static func chineseNumber(_ digits: [Character]) -> Int? {
        guard !digits.isEmpty else { return nil }
        if let tenIndex = digits.firstIndex(of: "十") {
            let tensPart = digits[..<tenIndex]
            let onesPart = digits[digits.index(after: tenIndex)...]
            let tens = tensPart.isEmpty ? 1 : (chineseDigits[tensPart.first!] ?? 0)
            guard tens > 0 else { return nil }
            let ones = onesPart.isEmpty ? 0 : (chineseDigits[onesPart.first!] ?? 0)
            return tens * 10 + ones
        }
        return digits.count == 1 ? chineseDigits[digits[0]] : nil
    }

    /// 去掉「第X章 」
    static func stripChapterPrefix(_ title: String) -> String {
        guard title.hasPrefix("第") else { return title }
        guard let range = title.range(of: "章") else { return title }
        let rest = title[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }

    /// "6.1 平面向量的概念" → "平面向量的概念"
    static func stripSectionPrefix(_ title: String) -> String {
        let parts = title.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return title }
        let head = parts[0]
        let isNumber = head.allSatisfy { ($0.isASCII && $0.isNumber) || $0 == "." }
            && head.contains(".")
        return isNumber ? String(parts[1]) : title
    }

    // MARK: - 目录数据

    static let allBooks: [BookSpec] = [
        BookSpec(name: "数学 · 人教B版", icon: "function", colorName: "blue", subject: "数学", volumes: mathVolumesB),
        BookSpec(name: "物理 · 人教版", icon: "atom", colorName: "purple", subject: "物理", volumes: physicsVolumes),
        BookSpec(name: "化学 · 人教版", icon: "flask", colorName: "green", subject: "化学", volumes: chemistryVolumes)
    ]

    static let physicsVolumes: [VolumeSpec] = [
        V("必修第一册", [
            C("第一章 运动的描述", [
                "1.1 质点 参考系",
                "1.2 时间 位移",
                "1.3 位置变化快慢的描述——速度",
                "1.4 速度变化快慢的描述——加速度"
            ]),
            C("第二章 匀变速直线运动的研究", [
                "2.1 实验：探究小车速度随时间变化的规律",
                "2.2 匀变速直线运动的速度与时间的关系",
                "2.3 匀变速直线运动的位移与时间的关系",
                "2.4 自由落体运动"
            ]),
            C("第三章 相互作用——力", [
                "3.1 重力与弹力",
                "3.2 摩擦力",
                "3.3 牛顿第三定律",
                "3.4 力的合成和分解",
                "3.5 共点力的平衡"
            ]),
            C("第四章 运动和力的关系", [
                "4.1 牛顿第一定律",
                "4.2 实验：探究加速度与力、质量的关系",
                "4.3 牛顿第二定律",
                "4.4 力学单位制",
                "4.5 牛顿运动定律的应用",
                "4.6 超重和失重"
            ])
        ]),
        V("必修第二册", [
            C("第五章 抛体运动", [
                "5.1 曲线运动",
                "5.2 运动的合成与分解",
                "5.3 实验：探究平抛运动的特点",
                "5.4 抛体运动的规律"
            ]),
            C("第六章 圆周运动", [
                "6.1 圆周运动",
                "6.2 向心力",
                "6.3 向心加速度",
                "6.4 生活中的圆周运动"
            ]),
            C("第七章 万有引力与宇宙航行", [
                "7.1 行星的运动",
                "7.2 万有引力定律",
                "7.3 万有引力理论的成就",
                "7.4 宇宙航行",
                "7.5 相对论时空观与牛顿力学的局限性"
            ]),
            C("第八章 机械能守恒定律", [
                "8.1 功与功率",
                "8.2 重力势能",
                "8.3 动能和动能定理",
                "8.4 机械能守恒定律",
                "8.5 实验：验证机械能守恒定律"
            ])
        ]),
        V("必修第三册", [
            C("第九章 静电场及其应用", [
                "9.1 电荷",
                "9.2 库仑定律",
                "9.3 电场 电场强度",
                "9.4 静电的防止与利用"
            ]),
            C("第十章 静电场中的能量", [
                "10.1 电势能和电势",
                "10.2 电势差",
                "10.3 电势差与电场强度的关系",
                "10.4 电容器的电容",
                "10.5 带电粒子在电场中的运动"
            ]),
            C("第十一章 电路及其应用", [
                "11.1 电源和电流",
                "11.2 导体的电阻",
                "11.3 实验：导体电阻率的测量",
                "11.4 串联电路和并联电路",
                "11.5 实验：练习使用多用电表"
            ]),
            C("第十二章 电能 能量守恒定律", [
                "12.1 电路中的能量转化",
                "12.2 闭合电路的欧姆定律",
                "12.3 实验：电池电动势和内阻的测量",
                "12.4 能源与可持续发展"
            ]),
            C("第十三章 电磁感应与电磁波初步", [
                "13.1 磁场 磁感线",
                "13.2 磁感应强度 磁通量",
                "13.3 电磁感应现象及应用",
                "13.4 电磁波的发现及应用",
                "13.5 能量量子化"
            ])
        ]),
        V("选择性必修第一册", [
            C("第一章 动量守恒定律", [
                "1.1 动量",
                "1.2 动量定理",
                "1.3 动量守恒定律",
                "1.4 实验：验证动量守恒定律"
            ]),
            C("第二章 机械振动", [
                "2.1 简谐运动",
                "2.2 简谐运动的描述",
                "2.3 简谐运动的回复力和能量",
                "2.4 单摆",
                "2.5 实验：用单摆测量重力加速度",
                "2.6 受迫振动 共振"
            ]),
            C("第三章 机械波", [
                "3.1 波的形成",
                "3.2 波的描述",
                "3.3 波的反射、折射和衍射",
                "3.4 波的干涉",
                "3.5 多普勒效应"
            ]),
            C("第四章 光", [
                "4.1 光的折射",
                "4.2 全反射",
                "4.3 光的干涉",
                "4.4 光的衍射",
                "4.5 光的偏振 激光"
            ])
        ]),
        V("选择性必修第二册", [
            C("第一章 安培力与洛伦兹力", [
                "1.1 磁场对通电导线的作用力",
                "1.2 磁场对运动电荷的作用力",
                "1.3 带电粒子在匀强磁场中的运动",
                "1.4 质谱仪与回旋加速器"
            ]),
            C("第二章 电磁感应", [
                "2.1 楞次定律",
                "2.2 法拉第电磁感应定律",
                "2.3 涡流、电磁阻尼和电磁驱动",
                "2.4 互感和自感"
            ]),
            C("第三章 交变电流", [
                "3.1 交变电流",
                "3.2 交变电流的描述",
                "3.3 变压器",
                "3.4 电能的输送"
            ]),
            C("第四章 电磁振荡与电磁波", [
                "4.1 电磁振荡",
                "4.2 电磁场与电磁波",
                "4.3 无线电波的发射和接收",
                "4.4 电磁波谱"
            ]),
            C("第五章 传感器", [
                "5.1 认识传感器",
                "5.2 常见传感器的工作原理及应用",
                "5.3 利用传感器制作简单的自动控制装置"
            ])
        ]),
        V("选择性必修第三册", [
            C("第一章 分子动理论", [
                "1.1 分子动理论的基本内容",
                "1.2 实验：用油膜法估测油酸分子的大小",
                "1.3 分子运动速率分布规律",
                "1.4 分子动能和分子势能"
            ]),
            C("第二章 气体、固体和液体", [
                "2.1 温度和温标",
                "2.2 气体的等温变化",
                "2.3 气体的等压变化和等容变化",
                "2.4 固体",
                "2.5 液体"
            ]),
            C("第三章 热力学定律", [
                "3.1 功、热和内能的改变",
                "3.2 热力学第一定律",
                "3.3 能量守恒定律",
                "3.4 热力学第二定律"
            ]),
            C("第四章 原子结构和波粒二象性", [
                "4.1 普朗克黑体辐射理论",
                "4.2 光电效应",
                "4.3 原子的核式结构模型",
                "4.4 氢原子光谱和玻尔的原子模型",
                "4.5 粒子的波动性和量子力学的建立"
            ]),
            C("第五章 原子核", [
                "5.1 原子核的组成",
                "5.2 放射性元素的衰变",
                "5.3 核力与结合能",
                "5.4 核裂变与核聚变",
                "5.5 “基本”粒子"
            ])
        ])
    ]

    static let chemistryVolumes: [VolumeSpec] = [
        V("必修第一册", [
            C("第一章 物质及其变化", [
                "1.1 物质的分类及转化",
                "1.2 离子反应",
                "1.3 氧化还原反应"
            ]),
            C("第二章 海水中的重要元素——钠和氯", [
                "2.1 钠及其化合物",
                "2.2 氯及其化合物",
                "2.3 物质的量"
            ]),
            C("第三章 铁 金属材料", [
                "3.1 铁及其化合物",
                "3.2 金属材料"
            ]),
            C("第四章 物质结构 元素周期律", [
                "4.1 原子结构与元素周期表",
                "4.2 元素周期律",
                "4.3 化学键"
            ])
        ]),
        V("必修第二册", [
            C("第五章 化工生产中的重要非金属元素", [
                "5.1 硫及其化合物",
                "5.2 氮及其化合物",
                "5.3 无机非金属材料"
            ]),
            C("第六章 化学反应与能量", [
                "6.1 化学反应与能量变化",
                "6.2 化学反应的速率与限度"
            ]),
            C("第七章 有机化合物", [
                "7.1 认识有机化合物",
                "7.2 乙烯与有机高分子材料",
                "7.3 乙醇与乙酸",
                "7.4 基本营养物质"
            ]),
            C("第八章 化学与可持续发展", [
                "8.1 自然资源的开发利用",
                "8.2 化学品的合理使用",
                "8.3 环境保护与绿色化学"
            ])
        ]),
        V("选择性必修第一册", [
            C("第一章 化学反应的热效应", [
                "1.1 反应热",
                "1.2 反应热的计算"
            ]),
            C("第二章 化学反应速率与化学平衡", [
                "2.1 化学反应速率",
                "2.2 化学平衡",
                "2.3 化学反应的方向",
                "2.4 化学反应的调控"
            ]),
            C("第三章 水溶液中的离子反应与平衡", [
                "3.1 电离平衡",
                "3.2 水的电离和溶液的pH",
                "3.3 盐类的水解",
                "3.4 沉淀溶解平衡"
            ]),
            C("第四章 化学反应与电能", [
                "4.1 原电池",
                "4.2 电解池",
                "4.3 金属的腐蚀与防护"
            ])
        ]),
        V("选择性必修第二册", [
            C("第一章 原子结构与性质", [
                "1.1 原子结构",
                "1.2 原子结构与元素的性质"
            ]),
            C("第二章 分子结构与性质", [
                "2.1 共价键",
                "2.2 分子的空间结构",
                "2.3 分子结构与物质的性质"
            ]),
            C("第三章 晶体结构与性质", [
                "3.1 物质的聚集状态与晶体的常识",
                "3.2 分子晶体与共价晶体",
                "3.3 金属晶体与离子晶体",
                "3.4 配合物与超分子"
            ])
        ]),
        V("选择性必修第三册", [
            C("第四章 生物大分子", [
                "4.1 糖类",
                "4.2 蛋白质",
                "4.3 核酸"
            ]),
            C("第五章 合成高分子", [
                "5.1 合成高分子的基本方法",
                "5.2 高分子材料"
            ])
        ])
    ]
}
