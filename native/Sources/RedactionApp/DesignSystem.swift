import SwiftUI

/// Design tokens ported from frontend/src/index.css (shadcn/ui × Linear, light theme).
/// Tailwind's rem is 16px → token values in px as CSS computes them with html 14px:
/// e.g. text-xs = 0.75rem = 10.5px? No: Tailwind sizes are relative to root 14px →
/// text-xs 10.5px, text-sm 12.25px, text-base 14px. We use the measured CSS pixels.
enum DS {
    // ── Core Brand & Surface (from index.css :root) ──
    static let brand = Color(hex: 0x18181B)
    static let shellBg = Color(hex: 0xF5F5F6)
    static let background = Color(hex: 0xFFFFFF)
    static let backgroundSecondary = Color(hex: 0xFAFAFA)
    static let backgroundTertiary = Color(hex: 0xF4F4F5)
    static let foreground = Color(hex: 0x09090B)
    static let foregroundSecondary = Color(hex: 0x3F3F46)
    static let foregroundMuted = Color(hex: 0x71717A)
    static let foregroundSubtle = Color(hex: 0xA1A1AA)

    static let primary = Color(hex: 0x18181B)
    static let primaryForeground = Color(hex: 0xFAFAFA)
    static let secondary = Color(hex: 0xF4F4F5)
    static let secondaryForeground = Color(hex: 0x18181B)
    static let muted = Color(hex: 0xF4F4F5)
    static let mutedForeground = Color(hex: 0x71717A)
    static let accent = Color(hex: 0xF4F4F5)
    static let accentForeground = Color(hex: 0x09090B)

    static let destructive = Color(hex: 0xDC2626)
    static let card = Color(hex: 0xFFFFFF)
    static let panel = Color(hex: 0xFFFFFF)
    static let surfaceControl = Color(hex: 0xFFFFFF)
    static let surfaceControlMuted = Color(hex: 0xFAFAFA)
    static let surfaceCanvas = Color(hex: 0xF4F4F5)

    // ── Hairline Borders (alpha-based!) ──
    static let border = Color(hex: 0x09090B).opacity(0.09)
    static let borderStrong = Color(hex: 0x09090B).opacity(0.15)
    static let borderLight = Color(hex: 0x09090B).opacity(0.05)
    static let input = Color(hex: 0x09090B).opacity(0.13)
    static let ring = Color(hex: 0x09090B).opacity(0.22)

    // ── Sidebar shell (light) ──
    static let sidebarBg = Color(hex: 0xF5F5F6)
    static let sidebarForeground = Color(hex: 0x3F3F46)
    static let sidebarForegroundStrong = Color(hex: 0x09090B)
    static let sidebarPrimary = Color(hex: 0x09090B).opacity(0.075)
    static let sidebarAccent = Color(hex: 0x09090B).opacity(0.05)
    static let sidebarBorder = Color(hex: 0x09090B).opacity(0.08)

    // ── Signal & semantic (restrained) ──
    static let sigOk = Color(hex: 0x10B981)
    static let sigWarn = Color(hex: 0xD97706)
    static let sigErr = Color(hex: 0xDC2626)
    static let sigIdle = Color(hex: 0x71717A)
    static let sigBlue = Color(hex: 0x2563EB)
    static let sigYellow = Color(hex: 0xD97706)
    static let inkGreen = Color(hex: 0x047857)
    static let zinc300 = Color(hex: 0xD4D4D8)
    static let statusBlueBg = Color(hex: 0xEFF6FF)
    static let statusPurple = Color(hex: 0x7C3AED)
    static let statusPurpleBg = Color(hex: 0xF3E8FF)
    static let inkBlue = Color(hex: 0x1D4ED8)
    static let inkPurple = Color(hex: 0x6D28D9)

    static let successSurface = Color(hex: 0x10B981).opacity(0.08)
    static let successBorder = Color(hex: 0x10B981).opacity(0.22)
    static let successForeground = Color(hex: 0x047857)
    static let warningSurface = Color(hex: 0xD97706).opacity(0.08)
    static let warningBorder = Color(hex: 0xD97706).opacity(0.22)
    static let warningForeground = Color(hex: 0xB45309)
    static let errorSurface = Color(hex: 0xDC2626).opacity(0.08)
    static let errorBorder = Color(hex: 0xDC2626).opacity(0.2)
    static let errorForeground = Color(hex: 0xB91C1C)

    // ── Selection / highlight tokens ──
    static let spanBg = Color(hex: 0x09090B).opacity(0.05)
    static let spanLine = Color(hex: 0x09090B).opacity(0.34)
    static let spanHoverBg = Color(hex: 0x09090B).opacity(0.09)
    static let redactedInk = Color(hex: 0x09090B)

    static let selectionRegexAccent = Color(hex: 0x52525B)
    static let selectionRegexSurface = Color(hex: 0x09090B).opacity(0.055)
    static let selectionSemanticAccent = Color(hex: 0x18181B)
    static let selectionSemanticSurface = Color(hex: 0x09090B).opacity(0.065)
    static let selectionVisualAccent = Color(hex: 0x3F3F46)
    static let selectionVisualSurface = Color(hex: 0x09090B).opacity(0.06)

    // ── Radii: shadcn 6/8/10/12/14 ──
    static let radiusSm: CGFloat = 6
    static let radiusMd: CGFloat = 8
    static let radiusLg: CGFloat = 10
    static let radiusXl: CGFloat = 12
    static let radius2xl: CGFloat = 14
    static let radiusPill: CGFloat = 999

    // ── Typography (px at html 14px root) ──
    static let textMicro: CGFloat = 10      // text-[10px]
    static let text2xs: CGFloat = 10.5      // text-xs @14px root = 10.5
    static let textMeta: CGFloat = 11       // text-[11px]
    static let textSm: CGFloat = 12         // text-[12px]
    static let textSmall: CGFloat = 12.25   // text-sm @14px root
    static let textBody: CGFloat = 14       // text-base
    static let text13: CGFloat = 13         // text-[13px]
    static let text135: CGFloat = 13.5      // text-[13.5px]
    static let textLead: CGFloat = 15
    static let textTitle: CGFloat = 18
    static let text21: CGFloat = 21         // h1 in playground
    static let textDisplay: CGFloat = 22

    // ── Entity selection palette (light theme selection palette: monochrome-ish + accents) ──
    struct Seg { let fg: Color; let bg: Color; let ring: Color }
    // Selection palette per source: regex gray, semantic near-black, visual slate.
    static func mark(for source: String?) -> (fg: Color, bg: Color, line: Color) {
        switch source ?? "has" {
        case "regex":
            return (Color(hex: 0x52525B), Color(hex: 0x09090B).opacity(0.035), Color(hex: 0x09090B).opacity(0.28))
        case "visual":
            return (Color(hex: 0x3F3F46), Color(hex: 0x09090B).opacity(0.04), Color(hex: 0x09090B).opacity(0.32))
        default:
            return (Color(hex: 0x18181B), Color(hex: 0x09090B).opacity(0.04), Color(hex: 0x09090B).opacity(0.36))
        }
    }

    // ── Entity type colors for the entity-badge list (shadcn Badge secondary/outline) ──
    // The real frontend uses neutral badges (secondary + outline), not per-type rainbow.
    static func segment(for type: String) -> Seg {
        switch type {
        case "visual", "official_seal", "signature":
            return Seg(fg: Color(hex: 0x3F3F46), bg: Color(hex: 0x09090B).opacity(0.06), ring: Color(hex: 0x09090B).opacity(0.3))
        default:
            return Seg(fg: Color(hex: 0x18181B), bg: Color(hex: 0x09090B).opacity(0.055), ring: Color(hex: 0x09090B).opacity(0.34))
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
}

// MARK: - Shared components (shadcn/ui look: h-7/8/9 buttons, rounded-md, subtle borders, dark primary)

struct DSButton: View {
    enum Variant { case primary, outline, secondary, ghost, destructive }
    let title: String
    var systemImage: String? = nil
    var variant: Variant = .outline
    var height: CGFloat = 28          // h-7
    var fontSize: CGFloat = DS.text2xs // text-xs
    var expand: Bool = false
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: fontSize - 1, weight: .medium))
                }
                Text(title).font(.system(size: fontSize, weight: weight)).lineLimit(1)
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
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var weight: Font.Weight {
        switch variant {
        case .primary: return .medium
        case .ghost: return .medium
        default: return .medium
        }
    }
    private var fg: Color {
        switch variant {
        case .primary: return DS.primaryForeground
        case .outline, .secondary: return DS.foreground
        case .ghost: return DS.mutedForeground
        case .destructive: return DS.destructive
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

/// Icon-only ghost button (h-7 w-7 rounded-md).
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
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusMd))
        }
        .buttonStyle(.plain)
    }
}

/// Sidebar nav item: h-[30px] rounded-md px-2 text-[12.5px], active bg=sidebarPrimary.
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
            .frame(height: 30)
            .background(active ? DS.sidebarPrimary : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

/// Badge (shadcn): secondary (bg=f4f4f5, text=18181b) / outline (border, transparent).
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

/// Status pill (`.pill`): only 6 tones, dot optional.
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

/// shadcn Switch: w-8 h-[18px], thumb 14px, checked bg=primary.
struct DSSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? DS.primary : DS.input)
                    .frame(width: 32, height: 18)
                Circle().fill(Color.white)
                    .frame(width: 14, height: 14)
                    .padding(2)
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
            }
            .animation(.easeInOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
    }
}

/// shadcn Checkbox: 16px, checked bg=primary with checkmark.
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
        }
        .buttonStyle(.plain)
    }
}

/// Segmented control (replacement mode): bg=secondary rounded-lg p-0.5; selected = bg-background shadow-xs.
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
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(DS.secondary)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusLg))
    }
}

/// Search field in header (h-7 w-48 rounded-md border border-border bg-secondary/60 text-xs).
struct DSSearchField: View {
    @Binding var text: String
    var placeholder: String = "命令或页面…"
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

/// Small type badge used in entity rows: secondary badge with entity type name.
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

