import SwiftUI

/// The small full screen / back-to-area button next to the W × H fields (recorder panel and All-In-One):
/// hovering fills its frame and brightens the border, pressing darkens it and pushes it in.
struct FullScreenToggle: View {
    let isFullScreen: Bool
    let size: CGSize
    let glyph: CGFloat
    let line: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: glyph, weight: .bold))
                .foregroundStyle(.white).frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(Style(hovering: hovering, line: line))
        .onHover { hovering = $0 }
        .help("Toggle fullscreen")
    }

    private struct Style: ButtonStyle {
        let hovering: Bool
        let line: Color
        func makeBody(configuration: Configuration) -> some View {
            let pressed = configuration.isPressed
            configuration.label
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(pressed ? 0.06 : hovering ? 0.12 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(hovering ? Color.white.opacity(0.32) : line, lineWidth: 1))
                .opacity(pressed ? 0.75 : 1)
                .scaleEffect(pressed ? 0.92 : (hovering ? 1.06 : 1))
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: pressed)
        }
    }
}
