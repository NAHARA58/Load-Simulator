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

/// 荷物の編集用。換算前の値は常に mm または kg。
enum InputUnit: String {
    case m, cm, mm, yd, ft, inch = "in"
    case t, kg, g, shortTon = "US ton", lb, oz

    static var length: Self { DisplayUnits.imperial ? .inch : .mm }
    static var weight: Self { DisplayUnits.imperial ? .lb : .kg }

    var choices: [Self] {
        switch self {
        case .m, .cm, .mm: return [.m, .cm, .mm]
        case .yd, .ft, .inch: return [.yd, .ft, .inch]
        case .t, .kg, .g: return [.t, .kg, .g]
        case .shortTon, .lb, .oz: return [.shortTon, .lb, .oz]
        }
    }

    var symbol: String { self == .shortTon ? tr("米トン", "US ton") : rawValue }

    private var factor: Double {
        switch self {
        case .mm, .kg: return 1
        case .m, .t: return 1000
        case .cm: return 10
        case .g: return 0.001
        case .inch: return 25.4
        case .ft: return 304.8
        case .yd: return 914.4
        case .lb: return 0.45359237
        case .oz: return 0.45359237 / 16
        case .shortTon: return 0.45359237 * 2000
        }
    }

    var increment: Double {
        switch self {
        case .mm: return 10
        case .m: return 0.01
        case .t, .shortTon: return 0.001
        case .ft, .yd: return 0.1
        default: return 1
        }
    }

    var digits: Int {
        switch self {
        case .t, .shortTon: return 6
        case .m, .yd, .ft: return 4
        case .kg, .lb, .oz: return 3
        default: return 2
        }
    }

    func display(_ value: Double) -> Double { value / factor }
    func metric(_ value: Double) -> Double { value * factor }

    func formatted(_ value: Double) -> String {
        display(value).formatted(.number.precision(.fractionLength(0...2))) + " " + symbol
    }
}
