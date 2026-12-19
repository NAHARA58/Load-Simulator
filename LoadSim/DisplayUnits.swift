import Foundation

/// 保存と積付計算は常に mm・kg・m³。画面と帳票の境界でのみ換算する。
enum DisplayUnits {
    static let key = "imperialUnits"
    static var imperial: Bool { UserDefaults.standard.bool(forKey: key) }

    enum Quantity {
        case length, weight, volume

        var symbol: String {
            switch self {
            case .length: return imperial ? "in" : "mm"
            case .weight: return imperial ? "lb" : "kg"
            case .volume: return imperial ? "ft³" : "m³"
            }
        }

        private var metricPerUnit: Double {
            guard imperial else { return 1 }
            switch self {
            case .length: return 25.4
            case .weight: return 0.45359237
            case .volume: return 0.028316846592
            }
        }

        func display(_ metric: Double) -> Double { metric / metricPerUnit }
        func metric(_ value: Double) -> Double { value * metricPerUnit }
    }
}
