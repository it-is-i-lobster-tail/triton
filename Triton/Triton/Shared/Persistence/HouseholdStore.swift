import Foundation
import SwiftData

@MainActor
enum HouseholdStore {
    #if TRITON_DEV
    static let title = "Triton Dev"
    static let identifier = "com.brendonstanley.Triton.dev"
    #if DEBUG
    static let previewCouple = ProcessInfo.processInfo.arguments.contains("-TritonPreviewCouple")
    #else
    static let previewCouple = false
    #endif
    static let testing = ProcessInfo.processInfo.arguments.contains("-TritonUITest")
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static let preferences: UserDefaults = {
        guard testing || previewCouple else { return .standard }
        let suite = identifier + ".tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }()
    #elseif TRITON_ARCHIVE
    static let title = "Triton"
    static let identifier = "com.brendonstanley.Triton"
    #else
    #error("Use Debug or Release for local development. Distribution is reserved for Archive.")
    #endif

    static func open() throws -> Budget {
        guard Bundle.main.bundleIdentifier == identifier else { throw CocoaError(.fileReadNoPermission) }
        #if TRITON_DEV
        #if DEBUG
        if previewCouple { return try Budget.previewCouple() }
        #endif
        if testing {
            return try Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                              sampleHousehold: ProcessInfo.processInfo.arguments.contains("-TritonSampleHousehold"),
                              referenceDate: Budget.sampleDate)
        }
        return try development(in: applicationSupport())
        #else
        return try personal(in: applicationSupport())
        #endif
    }

    private static func applicationSupport() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
    }

    static func personal(in directory: URL) throws -> Budget {
        // Never adopt the old local build's Triton.store or its defaults snapshot.
        let container = try TritonSchema.container(url: directory.appending(path: "Personal.store"))
        return try Budget(container: container, seed: .personal)
    }

    #if TRITON_DEV
    private static let developmentFile = "Development.store"

    static func development(in directory: URL) throws -> Budget {
        let container = try TritonSchema.container(url: directory.appending(path: developmentFile))
        return try Budget(container: container, seed: .sampleHousehold,
                          referenceDate: Budget.sampleDate)
    }

    static func reset(_ container: ModelContainer) throws -> Budget {
        guard Bundle.main.bundleIdentifier == identifier, container.configurations.count == 1,
              let url = container.configurations.first?.url, url.lastPathComponent == developmentFile
        else { throw CocoaError(.fileWriteNoPermission) }
        let directory = url.deletingLastPathComponent()
        let expected = testing ? FileManager.default.temporaryDirectory : try applicationSupport()
        let parent = testing ? directory.deletingLastPathComponent() : directory
        guard parent.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try container.erase()
        return try development(in: directory)
    }
    #endif
}
