//
//  TaskConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 13/12/26.
//

import Foundation
import SwiftUI

/// Sendable value representation of an OmniDesk local to-do task exposed by `TaskConnector`.
public nonisolated struct TaskRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var title: String
    public var date: String?
    public var time: String?
    public var isCompleted: Bool
    
    public init(
        id: UUID = UUID(),
        title: String,
        date: String? = nil,
        time: String? = nil,
        isCompleted: Bool = false
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.time = time
        self.isCompleted = isCompleted
    }
}

/// Native OmniDesk local to-do task connector (`com.omnidesk.tasks`).
/// Lazily dispatches UI state updates to `MainViewModel.shared.tasks` on `@MainActor`
/// only when a tool is invoked, avoiding circular initialization with `ActionHandler.shared`.
public final class TaskConnector: Connector, @unchecked Sendable {
    
    public static let connectorId = "com.omnidesk.tasks"
    
    public let id: String = TaskConnector.connectorId
    public let displayName: String = "OmniDesk Tasks"
    public let connectorDescription: String = "View, create, complete, and clear local OmniDesk to-do tasks."
    
    private let fetchTasksHandler: @Sendable () async -> [TaskRecord]
    private let createTaskHandler: @Sendable (String, String?, String?) async -> TaskRecord
    private let completeTaskHandler: @Sendable (UUID?, String?, Bool) async -> TaskRecord?
    private let clearTasksHandler: @Sendable (Bool) async -> Int
    
    public init(
        fetchTasks: (@MainActor @Sendable () async -> [TaskRecord])? = nil,
        createTask: (@MainActor @Sendable (String, String?, String?) async -> TaskRecord)? = nil,
        completeTask: (@MainActor @Sendable (UUID?, String?, Bool) async -> TaskRecord?)? = nil,
        clearTasks: (@MainActor @Sendable (Bool) async -> Int)? = nil
    ) {
        if let fetchTasks {
            self.fetchTasksHandler = {
                await Task { @MainActor in
                    await fetchTasks()
                }.value
            }
        } else {
            self.fetchTasksHandler = {
                await Task { @MainActor in
                    MainViewModel.shared.tasks.map {
                        TaskRecord(
                            id: $0.id,
                            title: $0.title,
                            date: $0.date,
                            time: $0.time,
                            isCompleted: $0.isCompleted
                        )
                    }
                }.value
            }
        }
        
        if let createTask {
            self.createTaskHandler = { title, date, time in
                await Task { @MainActor in
                    await createTask(title, date, time)
                }.value
            }
        } else {
            self.createTaskHandler = { title, date, time in
                await Task { @MainActor in
                    let task = TodoTask(title: title, date: date, time: time)
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        MainViewModel.shared.tasks.insert(task, at: 0)
                    }
                    return TaskRecord(
                        id: task.id,
                        title: task.title,
                        date: task.date,
                        time: task.time,
                        isCompleted: task.isCompleted
                    )
                }.value
            }
        }
        
        if let completeTask {
            self.completeTaskHandler = { id, title, completed in
                await Task { @MainActor in
                    await completeTask(id, title, completed)
                }.value
            }
        } else {
            self.completeTaskHandler = { taskId, titleQuery, completed in
                await Task { @MainActor in
                    let vm = MainViewModel.shared
                    var targetIndex: Int?
                    
                    if let taskId {
                        targetIndex = vm.tasks.firstIndex(where: { $0.id == taskId })
                    }
                    if targetIndex == nil, let query = titleQuery, !query.isEmpty {
                        targetIndex = vm.tasks.firstIndex(where: {
                            $0.title.localizedCaseInsensitiveCompare(query) == .orderedSame
                        }) ?? vm.tasks.firstIndex(where: {
                            $0.title.localizedCaseInsensitiveContains(query)
                        })
                    }
                    
                    guard let index = targetIndex else {
                        return nil
                    }
                    
                    withAnimation(.easeInOut(duration: 0.2)) {
                        vm.tasks[index].isCompleted = completed
                    }
                    let updated = vm.tasks[index]
                    return TaskRecord(
                        id: updated.id,
                        title: updated.title,
                        date: updated.date,
                        time: updated.time,
                        isCompleted: updated.isCompleted
                    )
                }.value
            }
        }
        
        if let clearTasks {
            self.clearTasksHandler = { completedOnly in
                await Task { @MainActor in
                    await clearTasks(completedOnly)
                }.value
            }
        } else {
            self.clearTasksHandler = { completedOnly in
                await Task { @MainActor in
                    let vm = MainViewModel.shared
                    let beforeCount = vm.tasks.count
                    withAnimation(.easeInOut(duration: 0.25)) {
                        if completedOnly {
                            vm.tasks.removeAll(where: { $0.isCompleted })
                        } else {
                            vm.tasks.removeAll()
                        }
                    }
                    return max(0, beforeCount - vm.tasks.count)
                }.value
            }
        }
    }
    
    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "tasks_list",
                description: "Lists current OmniDesk local to-do tasks.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Task listing filter",
                    properties: [
                        "include_completed": ToolProperty(
                            type: "boolean",
                            description: "Whether to include completed tasks in the output (default: true)"
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "tasks_create",
                description: "Creates a new local to-do task in OmniDesk.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "New task details",
                    properties: [
                        "title": ToolProperty(type: "string", description: "Concise title for the task"),
                        "date": ToolProperty(type: "string", description: "Optional due date in YYYY-MM-DD format"),
                        "time": ToolProperty(type: "string", description: "Optional due time in HH:mm format")
                    ],
                    required: ["title"]
                )
            ),
            ToolDefinition(
                name: "tasks_complete",
                description: "Marks an existing OmniDesk task as completed or incomplete by task ID or title.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Task identification and completion state",
                    properties: [
                        "task_id": ToolProperty(type: "string", description: "UUID of the task to update"),
                        "title": ToolProperty(type: "string", description: "Title or partial title of the task to match"),
                        "completed": ToolProperty(type: "boolean", description: "Target completion status (default: true)")
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "tasks_clear_all",
                description: "Deletes all tasks (or only completed tasks) from OmniDesk. DESTRUCTIVE ACTION: Always requires user confirmation.",
                riskLevel: .destructiveOrOutbound,
                parameters: ToolParameterSchema(
                    description: "Task deletion scope",
                    properties: [
                        "completed_only": ToolProperty(
                            type: "boolean",
                            description: "If true, only clears completed tasks; if false, deletes all tasks (default: false)"
                        )
                    ],
                    required: []
                )
            )
        ]
    }
    
    // MARK: - Permissions
    
    public func checkPermissionState() async -> ConnectorPermissionStatus {
        .authorized
    }
    
    public func requestPermissions() async -> Bool {
        true
    }
    
    // MARK: - Tool Execution
    
    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "tasks_list":
            return await listTasks(arguments: arguments)
            
        case "tasks_create":
            return try await createTask(arguments: arguments)
            
        case "tasks_complete":
            return try await completeTask(arguments: arguments)
            
        case "tasks_clear_all":
            return await clearTasks(arguments: arguments)
            
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }
    
    private func listTasks(arguments: [String: Any]) async -> ToolResult {
        let includeCompleted = arguments["include_completed"] as? Bool ?? true
        let allTasks = await fetchTasksHandler()
        let filtered = includeCompleted ? allTasks : allTasks.filter { !$0.isCompleted }
        
        let taskPayloads: [AnyCodableValue] = filtered.map { item in
            var dict: [String: AnyCodableValue] = [
                "id": .string(item.id.uuidString),
                "title": .string(item.title),
                "is_completed": .bool(item.isCompleted)
            ]
            if let date = item.date { dict["date"] = .string(date) }
            if let time = item.time { dict["time"] = .string(time) }
            return .dictionary(dict)
        }
        
        let summary = filtered.isEmpty
            ? "No matching tasks found."
            : "Found \(filtered.count) task(s)."
        
        return .success(
            data: [
                "count": .int(filtered.count),
                "tasks": .array(taskPayloads)
            ],
            message: summary
        )
    }
    
    private func createTask(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawTitle = arguments["title"] as? String else {
            throw ConnectorError.invalidArguments(details: "title is required for tasks_create")
        }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw ConnectorError.invalidArguments(details: "title must not be empty for tasks_create")
        }
        
        let rawDate = (arguments["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTime = (arguments["time"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = (rawDate?.isEmpty == false) ? rawDate : nil
        let time = (rawTime?.isEmpty == false) ? rawTime : nil
        
        let created = await createTaskHandler(title, date, time)
        
        var data: [String: AnyCodableValue] = [
            "task_id": .string(created.id.uuidString),
            "title": .string(created.title),
            "is_completed": .bool(created.isCompleted)
        ]
        if let date = created.date { data["date"] = .string(date) }
        if let time = created.time { data["time"] = .string(time) }
        
        return .success(
            data: data,
            message: "Created task '\(created.title)'."
        )
    }
    
    private func completeTask(arguments: [String: Any]) async throws -> ToolResult {
        let rawId = (arguments["task_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedUUID = rawId.flatMap { UUID(uuidString: $0) }
        var titleQuery = (arguments["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // If caller passed a title inside task_id and left title empty, treat it as a title lookup
        if parsedUUID == nil, let rawId, !rawId.isEmpty, (titleQuery?.isEmpty ?? true) {
            titleQuery = rawId
        }
        
        let hasValidTitle = (titleQuery?.isEmpty == false)
        guard parsedUUID != nil || hasValidTitle else {
            throw ConnectorError.invalidArguments(details: "Either task_id or title is required for tasks_complete")
        }
        
        let completed = arguments["completed"] as? Bool ?? true
        guard let updated = await completeTaskHandler(parsedUUID, titleQuery, completed) else {
            let target = titleQuery ?? rawId ?? "unknown"
            throw ConnectorError.targetNotFound(identifier: "Task matching '\(target)' not found.")
        }
        
        return .success(
            data: [
                "task_id": .string(updated.id.uuidString),
                "title": .string(updated.title),
                "is_completed": .bool(updated.isCompleted)
            ],
            message: "Marked task '\(updated.title)' as \(updated.isCompleted ? "completed" : "incomplete")."
        )
    }
    
    private func clearTasks(arguments: [String: Any]) async -> ToolResult {
        let completedOnly = arguments["completed_only"] as? Bool ?? false
        let clearedCount = await clearTasksHandler(completedOnly)
        
        let message = completedOnly
            ? "Cleared \(clearedCount) completed task(s)."
            : "Cleared \(clearedCount) task(s)."
        
        return .success(
            data: [
                "cleared_count": .int(clearedCount),
                "completed_only": .bool(completedOnly)
            ],
            message: message
        )
    }
}
