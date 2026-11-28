import SwiftUI

// The sidebar look both editors share: a white headline with a gray description under it for each tool or section,
// and gray subheadings over each setting.

/// A tool's or section's headline (white, 15pt semibold) and what it does (gray, 12pt).
struct EditorPanelTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Color(white: 0.55)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A setting's title (gray, 12.5pt).
struct EditorSubheading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
    }
}

enum EditorSidebar {
    /// The sidebar's padding around its content, in both editors.
    static let padding = EdgeInsets(top: 22, leading: 22, bottom: 20, trailing: 22)
    static let railWidth: CGFloat = 52
}
