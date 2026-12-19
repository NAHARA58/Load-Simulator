import SwiftUI

/// 一覧で名前の先頭を揃える。規格品はカタログの内寸に基づく側面図・俯瞰図。
struct TransportThumbnail: View {
    let spec: ContainerSpec

    var body: some View {
        Group {
            if spec.category == .custom {
                let ratio = min(3, max(0.65, spec.lengthMM / max(1, spec.heightMM)))
                Rectangle()
                    .strokeBorder(Color.black, lineWidth: 1.2)
                    .aspectRatio(CGFloat(ratio), contentMode: .fit)
                    .overlay {
                        Image(systemName: "plus").font(.system(size: 10, weight: .medium)).foregroundStyle(.black)
                    }
            } else {
                Image("transport-" + spec.id)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 78, height: 26)
        .accessibilityHidden(true)
    }
}
