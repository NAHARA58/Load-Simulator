import SwiftUI

/// 荷物の選択・入力で共通の荷姿。色は荷物に設定した色を使う。
struct CargoIcon: View {
    let cargo: CargoType

    var body: some View {
        artwork
            .frame(width: 26, height: 28)
            .foregroundStyle(cargo.color.gradient)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        if cargo.parts != nil {
            Image(systemName: "shippingbox.fill").font(.title3).offset(y: -3)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 3) {
                        ForEach(0..<3) { _ in Rectangle().frame(width: 6, height: 3) }
                    }.offset(y: 3)
                }
        } else if cargo.isBulkBag {
            BulkBagIcon(color: cargo.color)
        } else {
            switch cargo.cargoLabel {
            case .powder, .rice:
                sack
            case .drum100, .drum200:
                drum
            case .squareCan:
                can
            case .pail:
                pail
            case .beer, .crate, .fruit:
                crate
            case .tote:
                tank
            default:
                Image(systemName: cargo.shape == .box ? "shippingbox.fill" : "cylinder.fill")
                    .font(.title3)
            }
        }
    }

    private var sack: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).frame(width: 19, height: 21)
            ForEach([-10, 10], id: \.self) { y in
                Capsule().frame(width: 19, height: 2).offset(y: CGFloat(y))
            }
            Image(systemName: cargo.cargoLabel == .rice ? "leaf.fill" : "seal.fill")
                .font(.system(size: 11)).foregroundStyle(.white)
        }
    }

    private var drum: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).frame(width: 18, height: 22)
            Ellipse().fill(.white.opacity(0.8)).frame(width: 15, height: 4).offset(y: -8)
            ForEach([-2, 5], id: \.self) { y in
                Capsule().frame(width: 21, height: 3)
                    .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
                    .offset(y: CGFloat(y))
            }
        }
    }

    private var can: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 2)
                .frame(width: 8, height: 5).offset(y: -9)
            RoundedRectangle(cornerRadius: 2).frame(width: 19, height: 19).offset(y: 2)
            Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.8)).offset(y: 2)
        }
    }

    private var pail: some View {
        ZStack {
            Ellipse().stroke(lineWidth: 1.8).frame(width: 17, height: 17).offset(y: -3)
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
                .frame(width: 18, height: 16).offset(y: 3)
            Capsule().frame(width: 22, height: 3).offset(y: -5)
            Capsule().fill(.white.opacity(0.8)).frame(width: 16, height: 1.5).offset(y: -2)
        }
    }

    private var crate: some View {
        ZStack {
            if cargo.cargoLabel == .beer {
                HStack(spacing: 3) {
                    ForEach(0..<3) { _ in Capsule().frame(width: 4, height: 9) }
                }.offset(y: -7)
            }
            RoundedRectangle(cornerRadius: 2).frame(width: 23, height: 16).offset(y: 3)
            Capsule().frame(width: 25, height: 3).offset(y: -5)
            if cargo.cargoLabel == .fruit {
                Circle().fill(.white).frame(width: 8, height: 8).offset(y: 4)
                Ellipse().fill(.white).frame(width: 5, height: 2).rotationEffect(.degrees(-30)).offset(x: 3, y: -1)
            } else {
                Capsule().fill(.white).frame(width: 9, height: 2).offset(y: -1)
                HStack(spacing: 2) {
                    ForEach(0..<4) { _ in
                        RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.8)).frame(width: 3, height: 5)
                    }
                }.offset(y: 5)
            }
        }
    }

    private var tank: some View {
        ZStack {
            Capsule().frame(width: 9, height: 4).offset(y: -10)
            RoundedRectangle(cornerRadius: 4).frame(width: 22, height: 18)
            Image(systemName: "square.grid.3x3.fill").resizable()
                .frame(width: 18, height: 14).foregroundStyle(.white.opacity(0.8))
            Capsule().frame(width: 24, height: 2).offset(y: 11)
        }
    }
}
