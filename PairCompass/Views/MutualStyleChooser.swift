import SwiftUI

/// Asked once, right after the first time two people face each other: how
/// should that moment colour the screen? The same choice lives in 그룹 탭.
struct MutualStyleChooser: View {

    var theirColor: Color
    var myColor: Color
    var onPick: (MutualStyle) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text("마주본 순간, 화면 색을 바꿀까요?")
                    .font(.title3.weight(.bold))
                Text("그룹 탭에서 언제든 바꿀 수 있어요")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            HStack(alignment: .top, spacing: 12) {
                ForEach(MutualStyle.allCases) { style in
                    Button {
                        onPick(style)
                        dismiss()
                    } label: {
                        VStack(spacing: 10) {
                            MutualStyleSwatch(style: style, theirColor: theirColor, myColor: myColor)
                                .frame(height: 130)
                            Text(verbatim: style.title)
                                .font(.footnote.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .presentationDetents([.height(330)])
    }
}

/// A thumbnail of the screen in one style: the colours and a dial ring.
struct MutualStyleSwatch: View {

    var style: MutualStyle
    var theirColor: Color
    var myColor: Color

    var body: some View {
        ZStack {
            switch style {
            case .flood:
                theirColor.overlay(MutualStyle.shade)
            case .meet:
                VStack(spacing: 0) {
                    theirColor
                    myColor
                }
                .overlay(MutualStyle.shade)
            case .none:
                Color(red: 0.04, green: 0.05, blue: 0.09)
                RadialGradient(colors: [theirColor.opacity(0.4), .clear],
                               center: .center, startRadius: 4, endRadius: 70)
            }
            Circle()
                .strokeBorder(style == .none ? theirColor : .white, lineWidth: 2)
                .padding(18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.18)))
        .accessibilityHidden(true)
    }
}
