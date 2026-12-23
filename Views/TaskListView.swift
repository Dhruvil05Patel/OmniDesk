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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                        )
                        .overlay(Capsule().stroke(strokeColor, lineWidth: strokeWidth))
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
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        isInputFieldFocused ? Color.omniAccent.opacity(increaseContrast ? 0.92 : 0.55) : strokeColor,
                        lineWidth: strokeWidth
                    )
                    .allowsHitTesting(false)
            )
            
            // Task List or Empty State
            if viewModel.tasks.isEmpty {
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(strokeColor, lineWidth: strokeWidth)
                            )

                        Image(systemName: "checklist.checked")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                    }
                    .frame(width: 40, height: 40)
                    .padding(.top, 14)
                    .accessibilityHidden(true)
                    
                    Text("No pending tasks")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(Color.omniTextPrimary)
                    
                    Text("Speak into the mic or type above to queue tasks.")
                        .font(.system(size: 11))
                        .foregroundColor(Color.omniTextSecondary)
                        .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface.opacity(0.60))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(strokeColor, lineWidth: strokeWidth)
                        .allowsHitTesting(false)
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(viewModel.tasks) { task in
                            MinimalTaskRow(
                                task: task,
                                onToggle: { viewModel.toggleTask(id: task.id) },
                                onDelete: { viewModel.deleteTask(id: task.id) }
                            )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered: Bool = false
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        HStack(spacing: 10) {
            // Minimalist Radio Toggle
            Button(action: onToggle) {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(task.isCompleted ? Color.omniEmerald : Color.omniTextSecondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 13))
            .accessibilityLabel(task.title)
            .accessibilityValue(task.isCompleted ? "Completed" : "Incomplete")
            .accessibilityHint("Toggles completion status for this task")
            
            // Title & Micro-Pill Metadata
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.system(size: 13, weight: task.isCompleted ? .regular : .medium))
                    .strikethrough(task.isCompleted, color: Color.omniTextMuted)
                    .foregroundColor(task.isCompleted ? Color.omniTextMuted : Color.omniTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                
                if task.date != nil || task.time != nil || (differentiateWithoutColor && task.isCompleted) {
                    HStack(spacing: 6) {
                        if differentiateWithoutColor && task.isCompleted {
                            Text("DONE")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(Color.omniTextPrimary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.omniEmerald.opacity(reduceTransparency ? 0.24 : 0.14))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(Color.omniEmerald.opacity(increaseContrast ? 0.85 : 0.45), lineWidth: strokeWidth)
                                )
                        }
                        if let date = task.date {
                            HStack(spacing: 4) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(Color.omniAccent)
                                    .accessibilityHidden(true)
                                Text(date)
                                    .foregroundColor(Color.omniTextPrimary)
                            }
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(strokeColor, lineWidth: increaseContrast ? 1.25 : 0.75)
                            )
                        }
                        if let time = task.time {
                            HStack(spacing: 4) {
                                Image(systemName: "clock")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(Color.omniTextSecondary)
                                    .accessibilityHidden(true)
                                Text(time)
                                    .foregroundColor(Color.omniTextSecondary)
                            }
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(strokeColor, lineWidth: increaseContrast ? 1.25 : 0.75)
                            )
                        }
                    }
                }
            }
            
            Spacer(minLength: 6)
            
            // Persistently accessible delete action with WCAG 2.2 SC 1.4.11 resting contrast
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.omniRed)
                    .frame(width: 26, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
            .opacity(isHovered ? 1.0 : (increaseContrast ? 1.0 : 0.82))
            .help("Delete task")
            .accessibilityLabel("Delete task \(task.title)")
            .accessibilityHint("Removes this task from your list")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackgroundFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isHovered || increaseContrast ? strokeColor : strokeColor.opacity(0.45),
                    lineWidth: increaseContrast ? 1.5 : 0.75
                )
                .allowsHitTesting(false)
        )
        .accessibilityAction(named: "Delete task") {
            onDelete()
        }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
    
    private var rowBackgroundFill: Color {
        if isHovered {
            return reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground
        }
        return reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface.opacity(0.45)
    }
}
