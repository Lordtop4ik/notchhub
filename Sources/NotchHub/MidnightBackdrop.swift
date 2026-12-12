import SwiftUI

/// Shared artwork for the setup window and the Finder disk image.
struct MidnightBackdrop: View {
    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.058, green: 0.064, blue: 0.09)
            RadialGradient(colors: [.indigo.opacity(0.32), .clear], center: .init(x: 0.5, y: 0), startRadius: 0, endRadius: 330)
            HStack(spacing: 0) {
                Image(systemName: "music.note")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 25, height: 25)
                    .background(.linearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 6))
                Spacer()
                Circle().fill(Color(red: 0.09, green: 0.12, blue: 0.18)).frame(width: 7, height: 7)
                Spacer()
                HStack(spacing: 2) {
                    ForEach([8, 17, 12, 21, 10], id: \.self) { height in
                        Capsule().fill(.mint).frame(width: 3, height: CGFloat(height))
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(width: 176, height: 46)
            .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 17, bottomTrailingRadius: 17))
            .shadow(color: .black.opacity(0.45), radius: 8, y: 5)
        }
        .ignoresSafeArea()
    }
}
