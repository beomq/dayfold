import SwiftUI

extension Color {
    static let dayfoldPaper = Color(uiColor: UIColor { style in
        style.userInterfaceStyle == .dark
            ? UIColor(red: 0.14, green: 0.135, blue: 0.16, alpha: 1)
            : UIColor(red: 1, green: 0.992, blue: 0.976, alpha: 1)
    })

    static let dayfoldAccent = Color(uiColor: UIColor { style in
        style.userInterfaceStyle == .dark
            ? UIColor(red: 0.66, green: 0.63, blue: 1, alpha: 1)
            : UIColor(red: 0.33, green: 0.29, blue: 0.81, alpha: 1)
    })

    /// Glass over a flat background would read as a grey pill, so it takes a light accent tint there.
    static let dayfoldGlassTint = dayfoldAccent.opacity(0.1)
}

/// Liquid Glass belongs on controls. Cards and panels keep their plain backgrounds.
struct DayfoldGlass<GlassShape: InsettableShape>: ViewModifier {
    let shape: GlassShape
    let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay { shape.strokeBorder(.secondary.opacity(0.4)) }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

extension View {
    func dayfoldGlass<GlassShape: InsettableShape>(in shape: GlassShape, tint: Color? = nil) -> some View {
        modifier(DayfoldGlass(shape: shape, tint: tint))
    }
}

extension EventCategory {
    var tint: Color {
        switch self {
        case .work: return .indigo
        case .project: return .purple
        case .exercise: return .teal
        case .personal: return .orange
        case .date: return .pink
        }
    }
}
