import Accelerate
import Foundation
import NaturalLanguage

/// Serializes access to Apple's local embedding model and keeps indexing off the UI actor.
actor LocalSentenceIndex {
    static let shared = LocalSentenceIndex()

    private struct DiskIndex: Codable {
        let catalogDigest: String
        let systemVersion: String
        let revision: Int
        let dimension: Int
        let matrix: Data
    }

    private final class VectorBox {
        let values: [Float]
        init(_ values: [Float]) { self.values = values }
    }

    private var embedding: NLEmbedding?
    private var publicVectors: [String: [Float]] = [:]
    private var nextDocument = 0
    private var checkedDisk = false
    // Private strings, including Notes and custom names, are cached only in process memory.
    private let recent: NSCache<NSString, VectorBox> = {
        let cache = NSCache<NSString, VectorBox>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    func retrieve(_ request: SuggestionRequest) throws -> RetrievedSuggestions? {
        try Task.checkCancellation()
        guard request.hasRetrievalEvidence else { return nil }
        if embedding == nil { embedding = NLEmbedding.sentenceEmbedding(for: .english) }
        guard let embedding else { return nil }
        if request.search.field != SuggestionSearch.merchantField,
           request.search.field != SuggestionSearch.transferEnvelopeField {
            try preparePublicIndex(using: embedding)
            guard !publicVectors.isEmpty else { return nil }
        }
        return try SuggestionRetrieval.retrieve(request) { text in
            if let vector = publicVectors[text] { return vector }
            if let hit = recent.object(forKey: text as NSString) { return hit.values }
            guard let vector = Self.vector(text, using: embedding) else { return nil }
            recent.setObject(VectorBox(vector), forKey: text as NSString,
                             cost: vector.count * MemoryLayout<Float>.stride + text.utf8.count)
            return vector
        }
    }

    private static func vector(_ text: String, using model: NLEmbedding) -> [Float]? {
        guard !text.isEmpty, let raw = model.vector(for: text), raw.count == model.dimension else { return nil }
        let values = raw.map(Float.init)
        let norm = sqrt(vDSP.dot(values, values))
        guard norm.isFinite, norm > 0 else { return nil }
        return vDSP.multiply(1 / norm, values)
    }

    private func preparePublicIndex(using model: NLEmbedding) throws {
        let catalog = SymbolCatalog.publicChoices
        guard nextDocument < catalog.count else { return }
        let folder = URL.cachesDirectory.appending(path: "Triton/Suggestions", directoryHint: .isDirectory)
        let file = folder.appending(path: "english-sentence-index-v1.plist")
        if !checkedDisk {
            checkedDisk = true
            if loadIndex(file, catalog: catalog, model: model) {
                nextDocument = catalog.count
                return
            }
        }

        // A newer query resumes the shared index at the first unfinished row.
        while nextDocument < catalog.count {
            try Task.checkCancellation()
            let text = catalog[nextDocument].document
            publicVectors[text] = Self.vector(text, using: model)
            nextDocument += 1
        }
        guard !publicVectors.isEmpty else {
            nextDocument = 0
            return
        }
        var matrix = Data(capacity: catalog.count * model.dimension * MemoryLayout<Float>.stride)
        let zero = [Float](repeating: 0, count: model.dimension)
        for choice in catalog {
            (publicVectors[choice.document] ?? zero).withUnsafeBytes { matrix.append(contentsOf: $0) }
        }
        let index = DiskIndex(catalogDigest: SymbolCatalog.catalogDigest, systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                              revision: model.revision,
                              dimension: model.dimension, matrix: matrix)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        // An unavailable disk cache never prevents use of the in-memory index.
        if let data = try? encoder.encode(index) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    private func loadIndex(_ url: URL, catalog: [SuggestionChoice], model: NLEmbedding) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let cache = try? PropertyListDecoder().decode(DiskIndex.self, from: data),
              cache.catalogDigest == SymbolCatalog.catalogDigest, cache.revision == model.revision,
              cache.systemVersion == ProcessInfo.processInfo.operatingSystemVersionString,
              cache.dimension == model.dimension, cache.dimension > 0,
              cache.matrix.count == catalog.count * cache.dimension * MemoryLayout<Float>.stride else { return false }
        var matrix = [Float](repeating: 0, count: catalog.count * cache.dimension)
        _ = matrix.withUnsafeMutableBytes { cache.matrix.copyBytes(to: $0) }
        var loaded: [String: [Float]] = [:]
        for (row, choice) in catalog.enumerated() {
            let start = row * cache.dimension
            let vector = Array(matrix[start..<(start + cache.dimension)])
            let squaredNorm = vDSP.dot(vector, vector)
            if squaredNorm == 0 { continue }
            guard abs(squaredNorm - 1) < 0.001 else { return false }
            loaded[choice.document] = vector
        }
        guard !loaded.isEmpty else { return false }
        publicVectors = loaded
        return true
    }
}
