import SwiftUI
import AppKit
import WillpowerKit

struct TriggerDetailView: View {
    @Bindable var viewModel: WillpowerViewModel

    @State private var isEditing = false
    @State private var isShowingDeleteConfirmation = false
    @State private var deniedBrowsers: [BrowserMonitor.Browser] = []

    var body: some View {
        Group {
            if let trigger = viewModel.selectedTrigger {
                let visits = viewModel.visitCount(of: trigger)
                Form {
                    if let change = viewModel.pendingChange(forTrigger: trigger.id) {
                        Section {
                            PendingChangeRow(title: "Your change to this trigger", change: change) { viewModel.undo(change) }
                        } footer: {
                            Text("Until then, the old limits stay on.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section("Trigger Name") {
                        LabeledContent(trigger.name) {
                            Button("Edit Trigger…") { isEditing = true }
                        }
                    }

                    Section("Status") {
                        if !deniedBrowsers.isEmpty {
                            HStack {
                                Text("Willpower can't see \(deniedBrowsers.map(\.rawValue).joined(separator: ", ")) tabs. Visits there don't count.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button("Settings") {
                                    viewModel.selectedCategory = .settings
                                }
                                .buttonStyle(.link)
                            }
                        }
                        HStack {
                            Text("Visit Count")
                            Spacer()
                            Text("\(visits)/\(trigger.maxVisits)")
                                .foregroundStyle(visitCountColor(current: visits, max: trigger.maxVisits))
                        }

                        if !viewModel.activeBlocks(for: trigger).isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "eye.trianglebadge.exclamationmark.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Trigger is Active")
                                        .font(.headline)
                                    Text("This trigger has been activated. Changes will take effect after the block expires.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section("Trigger Settings") {
                        LabeledContent("Max Visits", value: "\(trigger.maxVisits)")
                        LabeledContent("Block Duration", value: formatDuration(trigger.blockDurationSeconds))
                    }

                    Section("URL Patterns to Monitor") {
                        ForEach(trigger.urlPatterns) { URLPatternRow(pattern: $0, viewModel: viewModel) }
                    }

                    TriggerExplanation(trigger: trigger, viewModel: viewModel)

                    Section {
                        Button("Delete Trigger", role: .destructive) {
                            isShowingDeleteConfirmation = true
                        }
                    }
                }
                .formStyle(.grouped)
                .navigationTitle("Trigger")
                .sheet(isPresented: $isEditing) {
                    TriggerEditorSheet(viewModel: viewModel, title: "Edit Trigger", trigger: trigger, onSave: viewModel.saveTrigger)
                }
                .alert("Delete Trigger?", isPresented: $isShowingDeleteConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Delete", role: .destructive) {
                        viewModel.deleteIndependentTrigger(trigger)
                        viewModel.selectedTriggerId = nil
                    }
                } message: {
                    Text("Are you sure you want to delete this trigger? This will also delete all visit history. \(deletionNote(commitmentDelay: viewModel.commitmentDelay))")
                }
            } else {
                ContentUnavailableView(
                    "Select a Trigger",
                    systemImage: "eye.trianglebadge.exclamationmark",
                    description: Text("Choose a trigger to view or edit")
                )
            }
        }
        .onAppear(perform: refreshBrowserAccess)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshBrowserAccess()
        }
    }

    private func refreshBrowserAccess() {
        Task { deniedBrowsers = await BrowserMonitor.Browser.deniedAndRunning() }
    }
}

#Preview {
    TriggerDetailView(viewModel: WillpowerViewModel())
}
