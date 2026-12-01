#if os(iOS)
import SwiftUI
import OdysseyDesign

/// A numeral column with no picker chrome: view-aligned scrolling, a selection tick per step,
/// neighbours fading out above and below (PLAN §10.3).
struct NumeralWheel: View {
    let values: ClosedRange<Int>
    @Binding var value: Int
    var digits: Int = 2
    var label: String
    var rowHeight: CGFloat = 132

    @State private var position: Int?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(values, id: \.self) { v in
                    Text(Self.pad(v, digits))
                        .font(.chartNumeral)
                        .foregroundStyle(Ink.primary)
                        .frame(height: rowHeight)
                        .scrollTransition(.interactive, axis: .vertical) { content, phase in
                            content.opacity(phase.isIdentity ? 1 : 0.14)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .contentMargins(.vertical, rowHeight, for: .scrollContent)
        .frame(height: rowHeight * 3)
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.36),
                .init(color: .black, location: 0.64), .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        )
        .sensoryFeedback(.selection, trigger: position)
        .onAppear { position = value }
        .onChange(of: position) { _, new in
            if let new, new != value { value = new }
        }
        .onChange(of: value) { _, new in
            if position != new { withAnimation(.easeInOut(duration: 0.6)) { position = new } }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(values.upperBound, value + 1)
            case .decrement: value = max(values.lowerBound, value - 1)
            @unknown default: break
            }
        }
    }

    static func pad(_ v: Int, _ digits: Int) -> String {
        let s = String(v)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }
}
#endif
