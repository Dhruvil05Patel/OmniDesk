//
//  MeetingNotesStore.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Persistent local store archiving meeting records and Markdown transcripts under Application Support (`0o700` / `0o600`).
public nonisolated final class MeetingNotesStore: @unchecked Sendable {

    public static let defaultDirectoryURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("OmniDesk", isDirectory: true)
            .appendingPathComponent("Meetings", isDirectory: true)
    }()

    private let directoryURL: URL
    private let lock = NSLock()
    private let maxStoredRecords: Int

    private var indexFileURL: URL {
        directoryURL.appendingPathComponent("meetings_index.json")
    }

    public init(directoryURL: URL = MeetingNotesStore.defaultDirectoryURL, maxStoredRecords: Int = 100) {
        self.directoryURL = directoryURL
        self.maxStoredRecords = max(1, maxStoredRecords)
    }

    public func loadAll() -> [MeetingNoteRecord] {
        lock.lock()
        defer { lock.unlock() }
        return readRecordsLocked()
    }

    @discardableResult
    public func saveOrUpdate(_ record: MeetingNoteRecord) throws -> [MeetingNoteRecord] {
        lock.lock()
        defer { lock.unlock() }

        try ensureDirectoryExistsLocked()
        var records = readRecordsLocked()
        if let existingIdx = records.firstIndex(where: { $0.id == record.id }) {
            records[existingIdx] = record
        } else {
            records.insert(record, at: 0)
        }
        records.sort { $0.startedAt > $1.startedAt }
        if records.count > maxStoredRecords {
            let evicted = records.suffix(from: maxStoredRecords)
            for old in evicted {
                try? FileManager.default.removeItem(at: markdownFileURL(for: old))
            }
            records = Array(records.prefix(maxStoredRecords))
        }

        try persistIndexLocked(records)

        let mdString = Self.formatMarkdown(for: record)
        let mdURL = markdownFileURL(for: record)
        try Data(mdString.utf8).write(to: mdURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mdURL.path)
        return records
    }

    @discardableResult
    public func deleteNote(id: UUID) throws -> [MeetingNoteRecord] {
        lock.lock()
        defer { lock.unlock() }

        var records = readRecordsLocked()
        if let removed = records.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: markdownFileURL(for: removed))
        }
        records.removeAll { $0.id == id }
        try ensureDirectoryExistsLocked()
        try persistIndexLocked(records)
        return records
    }

    public func search(query: String, limit: Int = 10) -> [MeetingNoteRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let records = loadAll()
        let boundedLimit = max(1, min(limit, 50))
        guard !trimmed.isEmpty else {
            return Array(records.prefix(boundedLimit))
        }
        let filtered = records.filter { rec in
            rec.title.lowercased().contains(trimmed)
                || rec.summary.lowercased().contains(trimmed)
                || rec.plainTranscriptText.lowercased().contains(trimmed)
                || rec.actionItems.contains { $0.title.lowercased().contains(trimmed) }
        }
        return Array(filtered.prefix(boundedLimit))
    }

    public static func formatMarkdown(for record: MeetingNoteRecord) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let dateHeading = DateFormatter()
        dateHeading.locale = Locale(identifier: "en_US_POSIX")
        dateHeading.dateFormat = "yyyy-MM-dd HH:mm"

        let safeTitle = record.title.replacingOccurrences(of: "\"", with: "'")
        var lines: [String] = [
            "---",
            "id: \(record.id.uuidString)",
            "title: \"\(safeTitle)\"",
            "started_at: \(iso.string(from: record.startedAt))",
            "duration: \(record.formattedDuration)",
            "model: \(record.modelUsed ?? "local")",
            "---",
            "",
            "# \(record.title)",
            "_Captured on \(dateHeading.string(from: record.startedAt)) • Duration: \(record.formattedDuration)_",
            ""
        ]

        if !record.summary.isEmpty {
            lines.append("## Summary")
            lines.append(record.summary)
            lines.append("")
        }

        if !record.keyDecisions.isEmpty {
            lines.append("## Key Decisions")
            for decision in record.keyDecisions {
                lines.append("- \(decision)")
            }
            lines.append("")
        }

        if !record.actionItems.isEmpty {
            lines.append("## Action Items")
            for item in record.actionItems {
                let checkbox = item.importedToTasks ? "[x]" : "[ ]"
                let dueSuffix = item.dueDateHint.map { " _(Due: \($0))_" } ?? ""
                lines.append("- \(checkbox) \(item.title)\(dueSuffix)")
            }
            lines.append("")
        }

        if !record.highlights.isEmpty {
            lines.append("## Highlights")
            for h in record.highlights {
                lines.append("- **\(h.formattedTimestamp)** — \(h.note)")
            }
            lines.append("")
        }

        lines.append("## Transcript")
        if record.segments.isEmpty {
            lines.append("_No speech segments transcribed._")
        } else {
            for seg in record.segments.sorted(by: { $0.startOffsetSeconds < $1.startOffsetSeconds }) {
                lines.append("- **[\(seg.formattedTimestamp)] \(seg.speaker.displayName):** \(seg.text)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: - Private Disk Helpers

    private func markdownFileURL(for record: MeetingNoteRecord) -> URL {
        directoryURL.appendingPathComponent("\(record.id.uuidString).md")
    }

    private func ensureDirectoryExistsLocked() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try fm.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    private func readRecordsLocked() -> [MeetingNoteRecord] {
        guard let data = try? Data(contentsOf: indexFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([MeetingNoteRecord].self, from: data)) ?? []
    }

    private func persistIndexLocked(_ records: [MeetingNoteRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(records)
        try data.write(to: indexFileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexFileURL.path)
    }
}
