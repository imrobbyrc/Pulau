import AppKit
import SwiftUI

/// Copy action with brief inline confirmation, used by command snippets in
/// Settings and Session Center.
struct CopyFeedbackButton: View {
    let text: String
    var title = "Copy"
    var accessibilityLabel: String? = nil
    @State private var copied = false
    @State private var feedbackCount = 0

    var body: some View {
        Button(copied ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            feedbackCount += 1
        }
        .frame(minWidth: 62)
        .accessibilityLabel(copied ? "Copied" : (accessibilityLabel ?? title))
        .task(id: feedbackCount) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
    }
}
