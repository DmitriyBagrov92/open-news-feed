import DesignSystem
import Testing

/// A view whose store is missing from the environment gets a stand-in instead of ending the app.
@MainActor
@Suite("Environment store")
struct EnvironmentStoreTests {
    @Test("without an injected store the detached one stands in")
    func fallback() {
        let store = EnvironmentStore<ToastCenter>()
        #expect(store.wrappedValue === ToastCenter.detached)
    }
}
