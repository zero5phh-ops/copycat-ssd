import SwiftUI

enum Theme {
    static let bg = Color(hex: 0xF6F3EF)
    static let card = Color.white
    static let ink = Color(hex: 0x2B1D14)
    static let sub = Color(hex: 0x8A7B70)
    static let orange = Color(hex: 0xFF7A3D)
    static let orangeLight = Color(hex: 0xFFB347)
    static let orangeTint = Color(hex: 0xFFF1EA)
    static let green = Color(hex: 0x2FB36B)
    static let line = Color(hex: 0xEAE3DC)
    static let track = Color(hex: 0xF0EBE6)
    static let gradient = LinearGradient(colors: [orangeLight, orange], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

struct CardBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct PillButtonStyle: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(filled ? Color.white : Theme.orange)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if filled { Capsule().fill(Theme.gradient) } else { Capsule().fill(Theme.orangeTint) }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct ProgressTrack: View {
    var value: Double // 0...1
    var height: CGFloat = 10
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(Theme.gradient).frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

/// A small message that floats above the content for a couple of seconds.
struct Toast: ViewModifier {
    @Binding var text: String?
    var top: CGFloat = 8
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let text {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.8)))
                    .padding(.top, top)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { self.text = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: text)
    }
}

extension View {
    func toast(_ text: Binding<String?>, top: CGFloat = 8) -> some View { modifier(Toast(text: text, top: top)) }
}

func formatBytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

extension View {
    /// Keeps text and buttons in a column no wider than `maxWidth`, centered, so they
    /// don't stretch across an iPad or an unfolded iPhone Duo.
    func readableColumn(_ maxWidth: CGFloat = 560) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }
}

/// Shown in the right-hand column of a split view before anything is picked.
struct DetailPlaceholder: View {
    let icon: String
    let text: LocalizedStringKey
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.sub.opacity(0.6))
            Text(text).font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}
