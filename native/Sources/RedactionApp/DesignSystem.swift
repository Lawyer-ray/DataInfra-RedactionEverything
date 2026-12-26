import SwiftUI
import AppKit

/// Design tokens ported from frontend/src/index.css (shadcn/ui × Linear).
/// Colors are dynamic (NSColor appearance provider) so the whole UI follows the
/// SwiftUI colour scheme (light / dark) without rebuilding every view.
enum DS {
    // ── Core Brand & Surface (index.css :root / :root[data-theme='dark']) ──
    static let brand = Color.dyn(light: 0x18181B, dark: 0xFAFAFA)
    static let shellBg = Color.dyn(light: 0xF5F5F6, dark: 0x070709)
    static let background = Color.dyn(light: 0xFFFFFF, dark: 0x0C0C0F)
    static let backgroundSecondary = Color.dyn(light: 0xFAFAFA, dark: 0x111114)
    static let backgroundTertiary = Color.dyn(light: 0xF4F4F5, dark: 0x18181C)
    static let foreground = Color.dyn(light: 0x09090B, dark: 0xF4F4F5)
    static let foregroundSecondary = Color.dyn(light: 0x3F3F46, dark: 0xA1A1AA)
    static let foregroundMuted = Color.dyn(light: 0x71717A, dark: 0x71717A)
    static let foregroundSubtle = Color.dyn(light: 0xA1A1AA, dark: 0x52525B)

    static let primary = Color.dyn(light: 0x18181B, dark: 0xFAFAFA)
    static let primaryForeground = Color.dyn(light: 0xFAFAFA, dark: 0x09090B)
    static let secondary = Color.dyn(light: 0xF4F4F5, dark: 0x18181C)
    static let secondaryForeground = Color.dyn(light: 0x18181B, dark: 0xF4F4F5)
    static let muted = Color.dyn(light: 0xF4F4F5, dark: 0x18181C)
    static let mutedForeground = Color.dyn(light: 0x71717A, dark: 0xA1A1AA)
    static let accent = Color.dyn(light: 0xF4F4F5, dark: 0x27272A)
    static let accentForeground = Color.dyn(light: 0x09090B, dark: 0xFAFAFA)

    static let destructive = Color.dyn(light: 0xDC2626, dark: 0xEF4444)
    static let card = Color.dyn(light: 0xFFFFFF, dark: 0x0C0C0F)
    static let panel = Color.dyn(light: 0xFFFFFF, dark: 0x0C0C0F)
    static let surfaceControl = Color.dyn(light: 0xFFFFFF, dark: 0x111114)
    static let surfaceControlMuted = Color.dyn(light: 0xFAFAFA, dark: 0x141418)
    static let surfaceCanvas = Color.dyn(light: 0xF4F4F5, dark: 0x09090B)

    // ── Hairline Borders (alpha-based, ink flips in dark mode) ──
    static let border = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.09, darkA: 0.09)
    static let borderStrong = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.15, darkA: 0.16)
    static let borderLight = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.05, darkA: 0.05)
    static let input = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.13, darkA: 0.14)
    static let ring = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.22, darkA: 0.25)

    // ── Sidebar shell ──
    static let sidebarBg = Color.dyn(light: 0xF5F5F6, dark: 0x070709)
    static let sidebarForeground = Color.dyn(light: 0x3F3F46, dark: 0xA1A1AA)
    static let sidebarForegroundStrong = Color.dyn(light: 0x09090B, dark: 0xFAFAFA)
    static let sidebarPrimary = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.075, darkA: 0.09)
    static let sidebarAccent = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.05, darkA: 0.06)
    static let sidebarBorder = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.08, darkA: 0.08)

    // ── Signal & semantic ──
    static let sigOk = Color.dyn(light: 0x10B981, dark: 0x34D399)
    static let sigWarn = Color.dyn(light: 0xD97706, dark: 0xF59E0B)
    static let sigErr = Color.dyn(light: 0xDC2626, dark: 0xF87171)
    static let sigIdle = Color.dyn(light: 0x71717A, dark: 0x71717A)
    static let sigBlue = Color.dyn(light: 0x2563EB, dark: 0x60A5FA)
    static let sigYellow = Color.dyn(light: 0xD97706, dark: 0xF59E0B)
    static let inkGreen = Color.dyn(light: 0x047857, dark: 0x6EE7B7)
    static let zinc300 = Color.dyn(light: 0xD4D4D8, dark: 0x52525B)
    static let statusBlueBg = Color.dyn(light: 0xEFF6FF, dark: 0x172554)
    static let statusPurple = Color.dyn(light: 0x7C3AED, dark: 0xA78BFA)
    static let statusPurpleBg = Color.dyn(light: 0xF3E8FF, dark: 0x2E1065)
    static let inkBlue = Color.dyn(light: 0x1D4ED8, dark: 0x93C5FD)
    static let inkPurple = Color.dyn(light: 0x6D28D9, dark: 0xC4B5FD)

    static let successSurface = Color.dyn(light: 0x10B981, dark: 0x34D399, lightA: 0.08, darkA: 0.12)
    static let successBorder = Color.dyn(light: 0x10B981, dark: 0x34D399, lightA: 0.22, darkA: 0.24)
    static let successForeground = Color.dyn(light: 0x047857, dark: 0x6EE7B7)
    static let warningSurface = Color.dyn(light: 0xD97706, dark: 0xF59E0B, lightA: 0.08, darkA: 0.12)
    static let warningBorder = Color.dyn(light: 0xD97706, dark: 0xF59E0B, lightA: 0.22, darkA: 0.25)
    static let warningForeground = Color.dyn(light: 0xB45309, dark: 0xFCD34D)
    static let errorSurface = Color.dyn(light: 0xDC2626, dark: 0xF87171, lightA: 0.08, darkA: 0.12)
    static let errorBorder = Color.dyn(light: 0xDC2626, dark: 0xF87171, lightA: 0.2, darkA: 0.25)
    static let errorForeground = Color.dyn(light: 0xB91C1C, dark: 0xFCA5A5)

    // ── Selection / highlight tokens ──
    static let spanBg = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.05, darkA: 0.08)
    static let spanLine = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.34, darkA: 0.36)
    static let spanHoverBg = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.09, darkA: 0.14)
    static let redactedInk = Color.dyn(light: 0x09090B, dark: 0xF4F4F5)

    static let selectionRegexAccent = Color.dyn(light: 0x52525B, dark: 0xA1A1AA)
    static let selectionRegexSurface = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.055, darkA: 0.08)
    static let selectionSemanticAccent = Color.dyn(light: 0x18181B, dark: 0xFAFAFA)
    static let selectionSemanticSurface = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.065, darkA: 0.09)
    static let selectionVisualAccent = Color.dyn(light: 0x3F3F46, dark: 0xD4D4D8)
    static let selectionVisualSurface = Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.06, darkA: 0.085)

    // ── Radii ──
    static let radiusSm: CGFloat = 6
    static let radiusMd: CGFloat = 8
    static let radiusLg: CGFloat = 10
    static let radiusXl: CGFloat = 12
    static let radius2xl: CGFloat = 14
    static let radiusPill: CGFloat = 999

    // ── Typography ──
    static let textMicro: CGFloat = 10
    static let text2xs: CGFloat = 10.5
    static let textMeta: CGFloat = 11
    static let textSm: CGFloat = 12
    static let textSmall: CGFloat = 12.25
    static let textBody: CGFloat = 14
    static let text13: CGFloat = 13
    static let text135: CGFloat = 13.5
    static let textLead: CGFloat = 15
    static let textTitle: CGFloat = 18
    static let text21: CGFloat = 21
    static let textDisplay: CGFloat = 22

    struct Seg { let fg: Color; let bg: Color; let ring: Color }
    static func mark(for source: String?) -> (fg: Color, bg: Color, line: Color) {
        switch source ?? "has" {
        case "regex":
            return (Color.dyn(light: 0x52525B, dark: 0xA1A1AA),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.035, darkA: 0.05),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.28, darkA: 0.3))
        case "visual":
            return (Color.dyn(light: 0x3F3F46, dark: 0xD4D4D8),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.04, darkA: 0.05),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.32, darkA: 0.34))
        default:
            return (Color.dyn(light: 0x18181B, dark: 0xFAFAFA),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.04, darkA: 0.06),
                    Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.36, darkA: 0.38))
        }
    }

    static func segment(for type: String) -> Seg {
        switch type {
        case "visual", "official_seal", "signature":
            return Seg(fg: Color.dyn(light: 0x3F3F46, dark: 0xD4D4D8),
                       bg: Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.06, darkA: 0.085),
                       ring: Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.3, darkA: 0.32))
        default:
            return Seg(fg: Color.dyn(light: 0x18181B, dark: 0xFAFAFA),
                       bg: Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.055, darkA: 0.09),
                       ring: Color.dyn(light: 0x09090B, dark: 0xFFFFFF, lightA: 0.34, darkA: 0.36))
        }
    }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: 1)
    }

    /// Appearance-aware colour (resolves light/dark from the effective NSAppearance).
    static func dyn(light: Int, dark: Int, lightA: Double = 1, darkA: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let a = isDark ? darkA : lightA
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                           green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                           blue: CGFloat(hex & 0xFF) / 255.0,
                           alpha: CGFloat(a))
        })
    }
}


/// Simple brand mark — white paper squircle + black/gray redaction blocks (matches the
/// App icon V1 and frontend/public/brand-logo.svg). Used in the sidebar brand header.
struct BrandMark: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            let u = s / 32.0
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: u * 5.8125, style: .continuous)
                    .fill(Color.dyn(light: 0xFFFFFF, dark: 0xF4F4F5))
                    .overlay(
                        RoundedRectangle(cornerRadius: u * 5.8125, style: .continuous)
                            .strokeBorder(DS.border, lineWidth: max(1, u * 0.12))
                    )
                    .frame(width: s * 0.805, height: s * 0.805)
                    .offset(x: u * 3.125, y: u * 3.125)

                // rows of redaction blocks (light: ink=black, paper=white; dark: inverted)
                block(u: u, x: 8.875, y: 9.6875, w: 9.375, h: 3.5, ink: true)
                block(u: u, x: 19.125, y: 9.6875, w: 4, h: 3.5, ink: false)
                block(u: u, x: 8.875, y: 14.25, w: 4.25, h: 3.5, ink: false)
                block(u: u, x: 14, y: 14.25, w: 9.125, h: 3.5, ink: true)
                block(u: u, x: 8.875, y: 18.8125, w: 10.375, h: 3.5, ink: true)
                block(u: u, x: 20.125, y: 18.8125, w: 3, h: 3.5, ink: false)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func block(u: CGFloat, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, ink: Bool) -> some View {
        RoundedRectangle(cornerRadius: u * 0.75, style: .continuous)
            .fill(ink ? Color.dyn(light: 0x09090B, dark: 0x09090B) : Color.dyn(light: 0xE4E4E7, dark: 0xD4D4D8))
            .frame(width: u * w, height: u * h)
            .offset(x: u * x, y: u * y)
    }
}

// MARK: - Shared components

/// Tactile press feedback (subtle opacity/scale) — makes plain-styled buttons feel native.
struct DSPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

struct DSButton: View {
    enum Variant { case primary, outline, secondary, ghost, destructive }
    let title: String
    var systemImage: String? = nil
    var variant: Variant = .outline
    var height: CGFloat = 28
    var fontSize: CGFloat = DS.text2xs
    var expand: Bool = false
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: fontSize - 1, weight: .medium))
                }
                Text(title).font(.system(size: fontSize, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, padH)
            .frame(height: height)
            .frame(maxWidth: expand ? .infinity : nil)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
            .overlay(
                RoundedRectangle(cornerRadius: DS.radiusMd)
                    .strokeBorder(borderColor, lineWidth: variant == .outline ? 1 : 0)
            )
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(DSPressStyle())
        .disabled(!enabled)
    }

    private var fg: Color {
        switch variant {
        case .primary: return DS.primaryForeground
        case .outline, .secondary: return DS.foreground
        case .ghost: return DS.mutedForeground
        case .destructive: return DS.primaryForeground
        }
    }
    private var bg: Color {
        switch variant {
        case .primary: return DS.primary
        case .outline: return DS.background
        case .secondary: return DS.secondary
        case .ghost: return .clear
        case .destructive: return DS.destructive
        }
    }
    private var borderColor: Color { DS.border }
    private var padH: CGFloat {
        switch variant {
        case .ghost: return 6
        default: return height >= 32 ? 12 : 9
        }
    }
}

struct DSIconButton: View {
    let systemImage: String
    var size: CGFloat = 28
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.mutedForeground)
                .frame(width: size, height: size)
                .contentShape(RoundedRectangle(cornerRadius: DS.radiusMd))
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
        }
        .buttonStyle(DSPressStyle())
    }
}

struct DSNavItem: View {
    let icon: String
    let label: String
    var active: Bool = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .regular))
                    .frame(width: 14)
                    .opacity(active ? 1 : 0.65)
                Text(label).font(.system(size: 12.5, weight: active ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(active ? DS.sidebarForegroundStrong : DS.sidebarForeground)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())            // whole row (incl. trailing blank) is clickable
            .background(active ? DS.sidebarPrimary : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(DSPressStyle())
    }
}

struct DSBadge: View {
    enum Kind { case secondary, outline, primary }
    let text: String
    var kind: Kind = .secondary
    var body: some View {
        Text(text)
            .font(.system(size: DS.text2xs, weight: .medium))
            .foregroundStyle(kind == .primary ? DS.primaryForeground : DS.foreground)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(kind == .secondary ? DS.secondary : (kind == .primary ? DS.primary : Color.clear))
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusSm))
            .overlay(
                RoundedRectangle(cornerRadius: DS.radiusSm)
                    .strokeBorder(kind == .outline ? DS.border : Color.clear, lineWidth: 1)
            )
    }
}

struct DSPill: View {
    enum Tone { case green, yellow, red, blue, purple, neutral }
    let text: String
    var tone: Tone = .neutral
    var dot: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(dotColor).frame(width: 5, height: 5) }
            Text(text).font(.system(size: DS.text2xs, weight: .medium)).foregroundStyle(textColor).lineLimit(1)
        }
        .padding(.horizontal, 7).frame(height: 20)
        .background(bgColor)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
    }
    private var bgColor: Color {
        switch tone {
        case .green: return DS.successSurface
        case .yellow: return DS.warningSurface
        case .red: return DS.errorSurface
        case .blue: return DS.statusBlueBg
        case .purple: return DS.statusPurpleBg
        case .neutral: return DS.secondary
        }
    }
    private var textColor: Color {
        switch tone {
        case .green: return DS.successForeground
        case .yellow: return DS.warningForeground
        case .red: return DS.errorForeground
        case .blue: return DS.inkBlue
        case .purple: return DS.inkPurple
        case .neutral: return DS.mutedForeground
        }
    }
    private var dotColor: Color {
        switch tone {
        case .green: return DS.sigOk
        case .yellow: return DS.sigWarn
        case .red: return DS.sigErr
        case .blue: return DS.sigBlue
        case .purple: return DS.statusPurple
        case .neutral: return DS.zinc300
        }
    }
    private var borderColor: Color {
        switch tone {
        case .neutral: return DS.border
        default: return textColor.opacity(0.25)
        }
    }
}

struct DSSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? DS.primary : DS.input)
                    .frame(width: 32, height: 18)
                Circle().fill(DS.background)
                    .frame(width: 14, height: 14)
                    .padding(2)
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
            }
            .animation(.easeInOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(DSPressStyle())
    }
}

struct DSCheckbox: View {
    let isOn: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(isOn ? DS.primary : DS.background)
                    .frame(width: 16, height: 16)
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isOn ? DS.primary : DS.input, lineWidth: 1)
                    .frame(width: 16, height: 16)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DS.primaryForeground)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
    }
}

struct DSSegmented<T: Hashable>: View {
    let options: [(value: T, label: String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { opt in
                let sel = selection == opt.value
                Button {
                    selection = opt.value
                } label: {
                    Text(opt.label)
                        .font(.system(size: DS.textMeta, weight: .medium))
                        .foregroundStyle(sel ? DS.foreground : DS.mutedForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(sel ? DS.background : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: sel ? .black.opacity(0.05) : .clear, radius: 1, y: 1)
                }
                .buttonStyle(DSPressStyle())
            }
        }
        .padding(2)
        .background(DS.secondary)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
    }
}

struct DSSearchField: View {
    @Binding var text: String
    var placeholder: String = L.t("命令或页面…")
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(DS.mutedForeground)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: DS.text2xs))
                .foregroundStyle(DS.foreground)
            Text("⌘K")
                .font(.system(size: 8, design: .monospaced))
                .foregroundStyle(DS.mutedForeground)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(DS.background)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DS.border, lineWidth: 1))
        }
        .padding(.horizontal, 8)
        .frame(width: 192, height: 28)
        .background(DS.secondary.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusMd).strokeBorder(DS.border, lineWidth: 1))
    }
}

struct TypeBadge: View {
    let type: String
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: DS.text2xs, weight: .medium))
            .foregroundStyle(DS.foreground)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(DS.secondary)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusSm))
    }
}
