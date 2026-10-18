import StoreKitTest
import XCTest

// storekitd binds the app to the local StoreKit store only when the app launches after a session has registered it; after a fresh install the first launch talks to the sandbox, which asks for an Apple Account and hangs the run. Test scripts run this first: it only registers the store, so it never makes a request that could prompt.
final class StoreKitWarmUpTests: XCTestCase {
    func testRegistersTheLocalStoreForTheNextLaunch() throws {
        let session = try SKTestSession(configurationFileNamed: "Nyatabi")
        session.disableDialogs = true
        session.resetToDefaultState()
    }
}
