import AppKit
import SwiftUI

/// The installed Grok Bot app's icon, so Grok Bot sessions stand out from
/// Grok Build ones. A symbol stands in when the app is not installed.
struct GrokBotIcon: View {
    var size: CGFloat = 13

    @MainActor private static let appIcon: NSImage? = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anysphere.sand") else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }()

    var body: some View {
        Group {
            if let image = Self.appIcon {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .alignmentGuide(.firstTextBaseline) { $0.height * 0.8 }
        .accessibilityLabel("Grok Bot")
    }
}
