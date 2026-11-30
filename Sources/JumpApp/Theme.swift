import AppKit
import JumpCore
import SwiftUI

extension Color {
    static func oklch(_ l: Double, _ c: Double, _ hue: Double) -> Color {
        let h = hue * .pi / 180
        let a = c * cos(h), b = c * sin(h)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let L = l_ * l_ * l_, M = m_ * m_ * m_, S = s_ * s_ * s_
        func gamma(_ x: Double) -> Double {
            let v = max(0, min(1, x))
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return Color(
            .sRGB,
            red: gamma(4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S),
            green: gamma(-1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S),
            blue: gamma(-0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S)
        )
    }

    static func environment(_ env: JumpEnvironment?) -> Color {
        guard let env else { return Color.jInk2 }
        return .oklch(0.66, 0.15, env.hue)
    }

    static let favorite = Color(red: 0.878, green: 0.631, blue: 0)
    static let chip = Color.jChip
    static let hairline = Color.jLine
    static let terminalBackground = Color.jTerm
    static let terminalInk = Color.jTermInk
    static let keyword = Color.jKw
    static let addedBackground = Color.jAddBg
    static let removedBackground = Color.jDelBg
}

extension Font {
    static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct EnvDot: View {
    let env: JumpEnvironment?
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(Color.environment(env)).frame(width: size, height: size)
    }
}

struct CodeBadge: View {
    let code: String
    var selected = false
    var large = false

    var body: some View {
        Text(code)
            .font(.system(size: large ? 15 : 10, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, large ? 6 : 4)
            .frame(minWidth: large ? 44 : 30, minHeight: large ? 44 : 22)
            .background(selected || large ? Color.jAcc : Color.jField, in: RoundedRectangle(cornerRadius: large ? 10 : 5))
            .foregroundStyle(selected || large ? Color.white : Color.jInk)
            .overlay(RoundedRectangle(cornerRadius: large ? 10 : 5).strokeBorder(selected || large ? Color.clear : Color.jLine2))
    }
}

struct Chip: View {
    let text: String
    var count: Int?
    var mono = false

    var body: some View {
        HStack(spacing: 3) {
            Text(text).font(mono ? .mono(11.5) : .system(size: 12))
            if let count { Text("\(count)").foregroundStyle(Color.jInk3) }
        }
        .foregroundStyle(Color.jInk)
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
        .background(Color.jChip, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.jInk3)
    }
}

struct TerminalBlock: View {
    let lines: [String]
    var copyable = true
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(lines, id: \.self) { line in
                    HStack(spacing: 0) {
                        Text("$ ").foregroundStyle(Color(white: 0.56))
                        Text(line).foregroundStyle(Color.jTermInk).textSelection(.enabled)
                    }
                    .font(.mono(12))
                }
            }
            Spacer(minLength: 8)
            if copyable, let first = lines.first {
                Button("Copy") { model.copy(first, label: first) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color(red: 0.227, green: 0.227, blue: 0.235), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(Color.jTermInk)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minHeight: 30)
        .padding(.vertical, lines.count > 1 ? 8 : 0)
        .background(Color.jTerm, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct KeyValueGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 7) { content }
    }
}

struct KeyValueRow<Value: View>: View {
    let key: String
    @ViewBuilder var value: Value

    init(_ key: String, @ViewBuilder value: () -> Value) {
        self.key = key
        self.value = value()
    }

    var body: some View {
        GridRow {
            Text(key).foregroundStyle(Color.jInk2).frame(width: 88, alignment: .leading).gridColumnAlignment(.leading)
            value.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension KeyValueRow where Value == Text {
    init(_ key: String, _ value: String, mono: Bool = false) {
        self.key = key
        self.value = Text(value).font(mono ? .mono(12) : .system(size: 13))
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal: proposal, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        for (index, point) in rows.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        let maxWidth = proposal.width ?? .infinity
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            width = max(width, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (points, width, y + rowHeight)
    }
}

func relative(_ date: Date?) -> String {
    guard let date else { return "Never" }
    let minutes = Date().timeIntervalSince(date) / 60
    if minutes < 1 { return "Just now" }
    if minutes < 60 { return "\(Int(minutes.rounded())) min ago" }
    if minutes < 1440 { return "\(Int((minutes / 60).rounded())) h ago" }
    let days = Int((minutes / 1440).rounded())
    return days == 1 ? "Yesterday" : "\(days) days ago"
}
