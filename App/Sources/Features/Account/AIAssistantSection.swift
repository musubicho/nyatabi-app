import LedgerSync
import SafariServices
import SwiftUI

extension View {
    func lobeHubVerificationSheet() -> some View { modifier(LobeHubVerificationSheet()) }
}

private struct LobeHubVerificationSheet: ViewModifier {
    @State private var lobehub = LobeHubAccount.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { lobehub.verificationURL != nil }, set: { if !$0 { lobehub.cancelSignIn() } })) {
            if let url = lobehub.verificationURL { SafariView(url: url).ignoresSafeArea() }
        }
    }
}

struct LobeHubIcon: View {
    var size: CGFloat

    var body: some View {
        Image("LobeHub").resizable().scaledToFit()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct SafariView: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
