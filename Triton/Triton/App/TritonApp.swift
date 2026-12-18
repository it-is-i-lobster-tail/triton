import SwiftUI
import SwiftData

@main
struct TritonApp: App {
    @State private var store = Result { try HouseholdStore.open() }
    #if TRITON_DEV
    @State private var confirmingReset = false
    #endif

    var body: some Scene {
        Window(HouseholdStore.title, id: "plan") {
            switch store {
            case .success(let budget):
                TritonRootView(budget: budget)
                    .modelContainer(budget.container)
                    .id(ObjectIdentifier(budget))
                    .navigationTitle(Text(verbatim: " "))
                    #if TRITON_DEV
                    .defaultAppStorage(HouseholdStore.preferences)
                    .alert("Reset Sample Household?", isPresented: $confirmingReset) {
                        Button("Cancel", role: .cancel) {}
                        Button("Reset", role: .destructive) {
                            store = Result { try HouseholdStore.reset(budget.container) }
                        }
                    } message: {
                        Text("This replaces all changes in Triton Dev with the original sample household.")
                    }
                    #endif
            case .failure(let error):
                ContentUnavailableView("Couldn’t open the budget", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error.localizedDescription))
            }
        }
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1040, height: 690)
        .windowResizability(.contentMinSize)
        #if TRITON_DEV
        .commands {
            CommandMenu("Developer") {
                Button("Reset Sample Household…") { confirmingReset = true }
                    .disabled(HouseholdStore.testing || HouseholdStore.previewCouple || (try? store.get()) == nil)
            }
        }
        #endif
    }
}
