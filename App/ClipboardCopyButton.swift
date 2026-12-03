import SwiftUI
import UIKit

/// Every copy action acknowledges the actual system pasteboard write in place.
struct ClipboardCopyButton<Label: View>: View {
    let value: String
    let compact: Bool
    let copyLabel: String?
    let label: () -> Label
    @State private var copied = false
    @State private var confirmation: Task<Void,Never>?
    init(_ value: String, compact:Bool = false, copyLabel:String? = nil, @ViewBuilder label: @escaping () -> Label) {
        self.value = value; self.compact = compact; self.copyLabel = copyLabel; self.label = label
    }
    var body: some View {
        Button {
            let feedback = UINotificationFeedbackGenerator()
            feedback.prepare()
            UIPasteboard.general.string = value
            guard UIPasteboard.general.string == value else { return }
            copied = true
            feedback.notificationOccurred(.success)
            AppSoundCenter.shared.play(.confirm)
            UIAccessibility.post(notification:.announcement,argument:ProductText.string("device_qr_copied"))
            confirmation?.cancel()
            confirmation = Task { @MainActor in
                do { try await Task.sleep(nanoseconds:5_000_000_000) } catch { return }
                copied = false
            }
        } label: {
            if copied {
                if compact { Image(systemName:"checkmark").font(.body.weight(.semibold)) }
                else {
                    HStack(spacing:6) {
                        Image(systemName:"checkmark")
                        Text(ProductText.string("device_qr_copied")).multilineTextAlignment(.center)
                    }
                }
            } else { label() }
        }.accessibilityValue(copied ? ProductText.string("device_qr_copied") : "")
            .modifier(CopyAccessibilityLabel(label:copyLabel))
            .overlay(alignment:.topTrailing) {
                if copied && compact {
                    Text(ProductText.string("device_qr_copied"))
                        .font(.footnote.weight(.semibold)).foregroundStyle(AppPalette.inkOnLight)
                        .padding(.horizontal,10).padding(.vertical,7)
                        .background(AppPalette.selectedSurface,in:RoundedRectangle(cornerRadius:8))
                        .fixedSize().offset(y:-38).allowsHitTesting(false)
                }
            }
            .zIndex(copied ? 1 : 0)
            .onChange(of:value) { _ in confirmation?.cancel(); confirmation = nil; copied = false }
            .onDisappear { confirmation?.cancel(); confirmation = nil; copied = false }
    }
}

private struct CopyAccessibilityLabel: ViewModifier {
    let label: String?
    @ViewBuilder func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label) }
        else { content }
    }
}
