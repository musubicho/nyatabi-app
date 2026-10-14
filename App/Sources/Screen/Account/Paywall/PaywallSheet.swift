import SwiftUI

struct PaywallSheet: View {
    var context: PaywallContext
    var onFinish: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var model = BillingModel.shared
    @State private var state = PaywallState()
    @State private var finished = false
    #if DEBUG
    var preview: PaywallPreview?
    #endif

    var body: some View {
        var content = PaywallContainer(context: context, state: state) { unlocked in
            finished = unlocked
            dismiss()
        }
        #if DEBUG
        content.preview = preview
        #endif
        return content
        .ignoresSafeArea()
        .onDisappear { if finished { onFinish() } }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.purchasing || state.stamped != nil)
    }
}

private struct PaywallContainer: UIViewControllerRepresentable {
    var context: PaywallContext
    var state: PaywallState
    var onDismiss: (Bool) -> Void
    #if DEBUG
    var preview: PaywallPreview?
    #endif

    func makeUIViewController(context: Context) -> PaywallViewController {
        let controller = PaywallViewController(context: self.context, state: state, onDismiss: onDismiss)
        #if DEBUG
        controller.preview = preview
        #endif
        return controller
    }

    func updateUIViewController(_ controller: PaywallViewController, context: Context) {}
}
