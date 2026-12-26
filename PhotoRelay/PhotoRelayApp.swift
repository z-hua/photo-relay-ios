import SwiftUI

@main
struct PhotoRelayApp: App {
    @StateObject private var store: PhotoStore
    @StateObject private var app: AppState
    @StateObject private var uploader: UploadManager

    init() {
        _store = StateObject(wrappedValue: PhotoStore())
        _app = StateObject(wrappedValue: AppState())
        _uploader = StateObject(wrappedValue: UploadManager())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(app)
                .environmentObject(uploader)
                .onAppear {
                    if !app.bootstrapped {
                        app.bootstrapped = true
                        app.bootstrap()
                    }
                }
        }
    }
}