//
//  TaskListView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import SwiftUI

struct TaskListView: View {
    @ObservedObject var viewModel: MainViewModel
    var onInputFocusChanged: ((Bool) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var newTaskTitle: String = ""
    @FocusState private var isInputFieldFocused: Bool
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color.omniAccent)
                        .accessibilityHidden(true)
                    
                    Text("TASKS & ACTIONS")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextSecondary)
                        .tracking(0.6)
                    
                    Text("\(viewModel.tasks.count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: viewModel.tasks.count)
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.omniPillBackground)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(strokeColor, lineWidth: increaseContrast ? 1.0 : 0.0))
                        .accessibilityLabel("\(viewModel.tasks.count) \(viewModel.tasks.count == 1 ? "task" : "tasks")")
                }
                
                Spacer()
                
                if !viewModel.tasks.isEmpty {
                    Button(action: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            viewModel.tasks.removeAll()
                        }
                    }) {
                        Text("Clear All")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .padding(.horizontal, 6)
                            .frame(minHeight: 26)
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                    .accessibilityLabel("Clear all tasks")
                    .accessibilityHint("Removes all tasks from the list")
                }
            }
            
            // Minimalist Quick Add Input Row
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.omniTextMuted)
                    .accessibilityHidden(true)
                
                TextField("Add task manually...", text: $newTaskTitle)
                    .textFieldStyle(PlainTextFieldStyle())
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(Color.omniTextPrimary)
                    .focused($isInputFieldFocused)
                    .accessibilityLabel("New task title")
                    .accessibilityHint("Type a task title and press Return to add it")
                    .onSubmit {
                        commitManualTask()
                    }
                
                if !newTaskTitle.isEmpty {
                    Button(action: commitManualTask) {
                        KeyboardShortcutBadge(shortcut: "↵")
                            .frame(minWidth: 26, minHeight: 26)
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                    .accessibilityLabel("Add task")
                    .accessibilityHint("Adds the typed task to your task list")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.omniInputSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        isInputFieldFocused ? Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.50) : strokeColor,
                        lineWidth: strokeWidth
                    )
            )
            
            // Task List or Empty State
            if viewModel.tasks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 26, weight: .light))
                        .foregroundColor(Color.omniTextMuted)
                        .padding(.top, 14)
                        .accessibilityHidden(true)
                    
                    Text("No pending tasks")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                    
                    Text("Speak into the mic or type above to queue tasks.")
                        .font(.system(size: 11))
                        .foregroundColor(Color.omniTextMuted)
                        .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity)
                .background(Color.omniInputSurface.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(strokeColor, lineWidth: strokeWidth)
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.tasks) { task in
                            MinimalTaskRow(
                                task: task,
                                onToggle: { viewModel.toggleTask(id: task.id) },
                                onDelete: { viewModel.deleteTask(id: task.id) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 260)
            }
        }
        .minimalCard(padding: 18, cornerRadius: 14)
        .onChange(of: isInputFieldFocused) { _, focused in
            onInputFocusChanged?(focused)
        }
        .onDisappear {
            onInputFocusChanged?(false)
        }
    }
    
    private func commitManualTask() {
        guard !newTaskTitle.isEmpty else { return }
        viewModel.addManualTask(title: newTaskTitle)
        newTaskTitle = ""
    }
}

// MARK: - Minimalist Linear-Style Task Row
private struct MinimalTaskRow: View {
    let task: TodoTask
    let onToggle: () -> Void
    let onDelete: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered: Bool = false
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    var body: some View {
        HStack(spacing: 10) {
            // Minimalist Radio Toggle
            Button(action: onToggle) {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(task.isCompleted ? Color.omniEmerald : Color.omniTextMuted)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel(task.title)
            .accessibilityValue(task.isCompleted ? "Completed" : "Incomplete")
            .accessibilityHint("Toggles completion status for this task")
            
            // Title & Chips
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.system(size: 13, weight: .regular))
                    .strikethrough(task.isCompleted, color: Color.omniTextMuted)
                    .foregroundColor(task.isCompleted ? Color.omniTextMuted : Color.omniTextPrimary)
                
                if task.date != nil || task.time != nil {
                    HStack(spacing: 6) {
                        if let date = task.date {
                            HStack(spacing: 3) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 9))
                                Text(date)
                            }
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(Color.omniAccent)
                        }
                        if let time = task.time {
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.system(size: 9))
                                Text(time)
                            }
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                        }
                    }
                }
            }
            
            Spacer()
            
            // Persistently accessible delete action (visible without hover dependency)
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12))
                    .foregroundColor(Color.omniRed)
                    .frame(width: 26, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
            .opacity(isHovered ? 1.0 : (increaseContrast ? 0.72 : 0.35))
            .help("Delete task")
            .accessibilityLabel("Delete task \(task.title)")
            .accessibilityHint("Removes this task from your list")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isHovered ? Color.omniPillBackground : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityAction(named: "Delete task") {
            onDelete()
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
