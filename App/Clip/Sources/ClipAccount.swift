import AuthenticationServices
import CryptoKit
import LedgerSync
import StoreKit
import UIKit

@MainActor
enum ClipAccount {
    static var isSignedIn: Bool {
        get { ClipServices.container.defaults.bool(forKey: ClipContainer.signedInKey) }
        set { ClipServices.container.defaults.set(newValue, forKey: ClipContainer.signedInKey) }
    }

    static func menu(from controller: UIViewController) -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak controller] completion in
                let signedIn = UIAction(title: String(localized: "Signed In"), musubi: "checkmark.seal", attributes: .disabled) { _ in }
                let signIn = UIAction(title: String(localized: "Sign In with Apple to Keep This Trip"), musubi: "icloud.and.arrow.up") { _ in
                    guard let controller else { return }
                    signInWithApple(from: controller)
                }
                completion([isSignedIn ? signedIn : signIn])
            },
            UIAction(title: String(localized: "Get the Full App"), musubi: "arrow.down.app") { [weak controller] _ in
                guard let controller else { return }
                offerFullApp(from: controller)
            },
        ])
    }

    static func offerFullApp(from controller: UIViewController) {
        guard let scene = controller.view.window?.windowScene else { return }
        SKOverlay(configuration: SKOverlay.AppClipConfiguration(position: .bottom)).present(in: scene)
    }

    static func signInWithApple(from controller: UIViewController) {
        Task {
            do {
                let request = ASAuthorizationAppleIDProvider().createRequest()
                let nonce = UUID().uuidString
                request.requestedScopes = [.email]
                request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
                let authorization = try await AppleAuthorization().perform(request)
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                      let idToken = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }) else { return }
                let session = try await ClipServices.relay.signIn(appleIdToken: idToken, nonce: nonce)
                _ = try await ClipServices.relay.bindDevice(sessionToken: session)
                isSignedIn = true
            } catch ASAuthorizationError.canceled {
                return
            } catch {
                let alert = UIAlertController(title: String(localized: "Couldn't sign in"), message: ClipServices.message(for: error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                controller.present(alert, animated: true)
            }
        }
    }
}
