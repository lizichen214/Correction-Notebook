import SwiftUI
import Combine

/// 测试用虚拟时钟：可推进天数，模拟"明天/后天到期"，验证间隔重复逻辑。
/// 用法：TestClock.shared.advance(days:) 推进，reset() 回到真实时间。
final class TestClock: ObservableObject {
    static let shared = TestClock()

    @Published var offsetDays: Int = 0

    /// 虚拟"现在"：真实时间 + 推进天数
    var now: Date {
        Calendar.current.date(byAdding: .day, value: offsetDays, to: .now) ?? .now
    }

    func advance(days: Int = 1) { offsetDays += days }
    func reset() { offsetDays = 0 }
}
