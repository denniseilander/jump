import AppKit
import SwiftUI

extension Color {
    private static func token(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? darkAlpha : lightAlpha
            )
        })
    }

    static let jBg = token(0xFFFFFF, 0x1E1E20)
    static let jBg2 = token(0xFBFBFC, 0x232326)
    static let jSide = token(0xEEEDF1, 0x28282B)
    static let jSel = token(0xDCDBE1, 0x3B3B40)
    static let jLine = token(0xE5E5EA, 0x343438)
    static let jLine2 = token(0xD4D3D9, 0x48484D)
    static let jInk = token(0x1D1D1F, 0xF2F2F4)
    static let jInk2 = token(0x6E6E73, 0xA1A1A8)
    static let jInk3 = token(0x8E8E93, 0x7C7C82)
    static let jField = token(0xFFFFFF, 0x19191B)
    static let jChip = token(0xE9E8EE, 0x3A3A3E)
    static let jAcc = token(0x0A64D8, 0x0A84FF)
    static let jAccSoft = token(0xEAF2FD, 0x1D3150)
    static let jHov = token(0x000000, 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.05)
    static let jWarnBg = token(0xFFF6E0, 0x3A2E12)
    static let jWarnLine = token(0xF0D58A, 0x6B5420)
    static let jWarnInk = token(0x6B4E00, 0xF3D58D)
    static let jErr = token(0xD70015, 0xFF6961)
    static let jErrBg = token(0xFFF1F0, 0x3A1E1C)
    static let jOk = token(0x1B8A3A, 0x30D158)
    static let jTerm = token(0x1D1D1F, 0x111113)
    static let jTermInk = token(0xF2F2F4, 0xF2F2F4)
    static let jPop = token(0xFFFFFF, 0x2C2C30)
    static let jAddBg = token(0x34C759, 0x30D158, lightAlpha: 0.14, darkAlpha: 0.14)
    static let jAddInk = token(0x1B6B30, 0x8CE0A5)
    static let jDelBg = token(0xFF3B30, 0xFF453A, lightAlpha: 0.10, darkAlpha: 0.14)
    static let jDelInk = token(0x9B1C14, 0xFF9F97)
    static let jGroup = token(0xFFFFFF, 0x2A2A2D)
    static let jSub = token(0xF5F4F7, 0x1A1A1C)
    static let jKw = token(0x0A64D8, 0x6CB4FF)
}

struct JButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, subtle }
    var kind: Kind = .secondary
    var height: CGFloat = 24
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .primary ? .medium : .regular))
            .lineLimit(1)
            .padding(.horizontal, kind == .subtle ? 8 : 11)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .danger: .jErr
        case .secondary: .jInk
        case .subtle: .jInk2
        }
    }

    private func background(pressed: Bool) -> Color {
        switch kind {
        case .primary: pressed ? Color.jAcc.opacity(0.85) : .jAcc
        case .secondary, .danger: pressed ? .jHov : .jField
        case .subtle: pressed ? .jSel : .jHov
        }
    }

    private var border: Color {
        switch kind {
        case .primary: .clear
        case .secondary, .danger: .jLine2
        case .subtle: .jLine
        }
    }
}

extension ButtonStyle where Self == JButtonStyle {
    static var jPrimary: JButtonStyle { JButtonStyle(kind: .primary) }
    static var jSecondary: JButtonStyle { JButtonStyle(kind: .secondary) }
    static var jDanger: JButtonStyle { JButtonStyle(kind: .danger) }
    static var jSubtle: JButtonStyle { JButtonStyle(kind: .subtle) }
    static func j(_ kind: JButtonStyle.Kind, height: CGFloat) -> JButtonStyle { JButtonStyle(kind: kind, height: height) }
}

struct JLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.jAcc)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == JLinkStyle {
    static var jLink: JLinkStyle { JLinkStyle() }
}

struct JRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == JRowStyle {
    static var jRow: JRowStyle { JRowStyle() }
}

struct JSegmented<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    var fontSize: CGFloat = 12

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if index > 0 { Rectangle().fill(Color.jLine2).frame(width: 1) }
                Button { selection = option.1 } label: {
                    Text(option.0)
                        .font(.system(size: fontSize))
                        .foregroundStyle(Color.jInk)
                        .padding(.horizontal, 10)
                        .frame(maxHeight: .infinity)
                        .background(selection == option.1 ? Color.jSel : Color.jField)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.jLine2))
        .fixedSize()
    }
}

struct JFieldModifier: ViewModifier {
    var mono = false
    var error = false
    var height: CGFloat = 26

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(mono ? .mono(12.5) : .system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: height)
            .background(Color.jField, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(error ? Color.jErr : Color.jLine2))
    }
}

extension View {
    func jField(mono: Bool = false, error: Bool = false, height: CGFloat = 26) -> some View {
        modifier(JFieldModifier(mono: mono, error: error, height: height))
    }

    func jHairline(_ edge: Alignment) -> some View {
        overlay(alignment: edge) {
            if edge == .leading || edge == .trailing {
                Rectangle().fill(Color.jLine).frame(width: 1)
            } else {
                Rectangle().fill(Color.jLine).frame(height: 1)
            }
        }
    }
}

struct JPopupMenu<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    var mono = false

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button(option.0) { selection = option.1 }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.1 == selection }?.0 ?? "")
                    .font(mono ? .mono(12.5) : .system(size: 13))
                    .foregroundStyle(Color.jInk)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.jInk2)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Color.jField, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.jLine2))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}
