import SwiftUI
import SwiftData
import OdysseyFeatures

@main
struct OdysseyApp: App {
    private let container: ModelContainer
    @State private var engine: JourneyEngine
    private let catalog: any CourseCatalog
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let container: ModelContainer
        do {
            container = try OdysseySchema.makeContainer()
        } catch {
            // A broken store must never stop the window from opening.
            container = try! OdysseySchema.makeContainer(inMemory: true)
        }
        self.container = container
        _engine = State(initialValue: JourneyEngine(context: container.mainContext,
                                                    notifier: UserNotificationArrivalNotifier()))
        catalog = StoreCatalog.bundled() ?? FixtureCatalog()
    }

    var body: some Scene {
        WindowGroup {
            OdysseyRootView()
                .environment(engine)
                .environment(\.catalog, catalog)
                .modelContainer(container)
                .preferredColorScheme(.dark)
                .statusBarHidden()
                .task { await engine.requestNotificationPermission() }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.significantTimeChangeNotification)) { _ in engine.reconcile() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { engine.reconcile() }
        }
    }
}
