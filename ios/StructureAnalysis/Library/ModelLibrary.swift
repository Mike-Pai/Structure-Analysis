import CoreTransferable
import StructureKit
import SwiftUI
import UniformTypeIdentifiers

struct StoredModel: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var modifiedAt: Date
    var model: StructureModel

    var summary: String {
        model.kind == .truss
            ? String(localized: "桁架 · \(model.nodes.count) 節點 · \(model.members.count) 桿件")
            : String(localized: "梁 · \(model.nodes.count) 節點 · \(model.members.count) 梁段")
    }

    var file: ModelFile { ModelFile(name: name, model: model) }
}

extension UTType {
    nonisolated static let structureModel = UTType(exportedAs: "com.mikepai.structureanalysis.model", conformingTo: .json)
}

/// 分享出去的模型檔：核心規格的 JSON，副檔名 `.structure`。
nonisolated struct ModelFile: Transferable, Sendable {
    let name: String
    let model: StructureModel

    var filename: String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        return (cleaned.isEmpty ? "model" : cleaned) + ".structure"
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(model)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .structureModel) { try $0.data() }
            .suggestedFileName { $0.filename }
    }
}

struct ImportError: Error, Hashable {
    let filename: String
    let reason: String
}

/// 模型清單。每個模型一個 JSON 檔，存在 App 的資料目錄，編輯後自動儲存。
@Observable
final class ModelLibrary {
    private(set) var models: [StoredModel] = []
    /// 寫入失敗時給使用者看的訊息；資料仍在記憶體中。
    var saveError: String?

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var pending: Set<UUID> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(directory: URL) {
        self.directory = directory
        load()
    }

    static var defaultDirectory: URL { URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory) }

    subscript(id: UUID) -> StoredModel? { models.first { $0.id == id } }

    // MARK: 讀寫

    private func fileURL(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString).json") }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        models = files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(StoredModel.self, from: Data(contentsOf: $0)) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func scheduleSave(_ id: UUID) {
        pending.insert(id)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// 立即寫入所有尚未儲存的變更。
    func flush() {
        saveTask?.cancel()
        guard !pending.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for id in pending {
                if let stored = self[id] { try encoder.encode(stored).write(to: fileURL(id), options: .atomic) }
                pending.remove(id)
            }
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: 操作

    @discardableResult
    func add(_ model: StructureModel, name: String) -> StoredModel {
        let stored = StoredModel(id: UUID(), name: uniqueName(name), modifiedAt: .now, model: model)
        models.insert(stored, at: 0)
        scheduleSave(stored.id)
        return stored
    }

    func addNew(_ kind: StructureKind) -> StoredModel {
        add(StructureModel(kind: kind), name: kind == .truss ? String(localized: "桁架") : String(localized: "梁"))
    }

    func update(_ id: UUID, model: StructureModel) {
        guard let index = models.firstIndex(where: { $0.id == id }), models[index].model != model else { return }
        var stored = models.remove(at: index)
        stored.model = model
        stored.modifiedAt = .now
        models.insert(stored, at: 0)
        scheduleSave(id)
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = models.firstIndex(where: { $0.id == id }) else { return }
        models[index].name = trimmed
        scheduleSave(id)
    }

    func duplicate(_ id: UUID) {
        guard let stored = self[id] else { return }
        add(stored.model, name: String(localized: "\(stored.name) 副本"))
    }

    func delete(_ id: UUID) {
        models.removeAll { $0.id == id }
        pending.remove(id)
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    func importModel(from data: Data, filename: String) throws(ImportError) -> StoredModel {
        guard let model = try? JSONDecoder().decode(StructureModel.self, from: data) else {
            throw ImportError(filename: filename, reason: String(localized: "這個檔案不是結構分析模型，或內容已損壞。"))
        }
        if let reason = IssueList.importRejection(for: model) { throw ImportError(filename: filename, reason: reason) }
        return add(model, name: (filename as NSString).deletingPathExtension)
    }

    private func uniqueName(_ base: String) -> String {
        let names = Set(models.map(\.name))
        guard names.contains(base) else { return base }
        var number = 2
        while names.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}
