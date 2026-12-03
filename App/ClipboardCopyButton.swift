import SwiftUI
import UIKit

/// Every copy action acknowledges the actual system pasteboard write in place.
struct ClipboardCopyButton<Label: View>: View {
    let value: String
    let label: () -> Label
    @State private var copied = false
    @State private var confirmation: Task<Void,Never>?
    init(_ value: String, @ViewBuilder label: @escaping () -> Label) {
        self.value = value; self.label = label
    }
    var body: some View {
        Button {
            UIPasteboard.general.string = value
            guard UIPasteboard.general.string == value else { return }
            copied = true
            AppSoundCenter.shared.play(.confirm)
            UIAccessibility.post(notification:.announcement,argument:ProductText.string("device_qr_copied"))
            confirmation?.cancel()
            confirmation = Task { @MainActor in
                do { try await Task.sleep(nanoseconds:3_000_000_000) } catch { return }
                copied = false
            }
        } label: {
            if copied {
                VStack(spacing:2) {
                    Image(systemName:"checkmark")
                    Text(ProductText.string("device_qr_copied")).multilineTextAlignment(.center)
                }.font(.caption2).fixedSize(horizontal:false,vertical:true)
            } else { label() }
        }.accessibilityValue(copied ? ProductText.string("device_qr_copied") : "")
            .onDisappear { confirmation?.cancel(); confirmation = nil; copied = false }
    }
}
