import SwiftUI

@main
struct ScrawlMobileApp: App {
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        // A control launches Scrawl in the background with no scene and no onAppear, so the
        // intent reaches the model through this hook rather than the view tree.
        MicIntentRouter.arm = { [weak model] in
            guard let model else { throw MicIntentError.notReady }
            try await model.armFromControl()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear { model.start() }
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            model.sceneDidChange(to: newPhase)
        }
    }
}
