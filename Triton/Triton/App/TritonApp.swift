import SwiftUI
import SwiftData

@main
struct TritonApp: App {
    @State private var store: Result<Budget, Error> = Result {
        let process = ProcessInfo.processInfo
        let testing = process.arguments.contains("-TritonUITest") || process.environment["XCTestConfigurationFilePath"] != nil
        #if DEBUG
        if process.arguments.contains("-TritonPreviewCouple") {
            return try Budget.previewCouple()
        }
        if process.arguments.contains("-TritonSampleHousehold") {
            return try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                              sampleHousehold: true, referenceDate: Budget.sampleDate)
        }
        #endif
        return try Budget(container: TritonSchema.container(inMemory: testing), legacyDefaults: testing ? nil : .standard,
                          referenceDate: testing ? Budget.sampleDate : nil)
    }
    var body: some Scene {
        Window("Triton", id: "plan") {
            switch store {
            case .success(let budget):
                TritonRootView(budget: budget)
                    .modelContainer(budget.container)
                    .navigationTitle(Text(verbatim: " "))
            case .failure(let error):
                ContentUnavailableView("Couldn’t open the budget", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error.localizedDescription))
            }
        }
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1040, height: 690)
        .windowResizability(.contentMinSize)
    }
}
