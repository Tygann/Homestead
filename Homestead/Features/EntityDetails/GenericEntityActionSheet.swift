import SwiftUI

struct GenericEntityActionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HomeAssistantService.self) private var homeAssistantService
    @State private var textValues: [String: String] = [:]
    @State private var booleanValues: [String: Bool] = [:]
    @State private var isRunning = false
    @State private var errorMessage: String?

    let action: HAEntityAction
    let entity: HomeEntity

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(action.fields) { field in
                        fieldEditor(field)
                    }
                } footer: {
                    if let description = action.description.description, !description.isEmpty {
                        Text(description)
                    }
                    if validatedData == nil {
                        Text("Complete required fields and enter valid values.")
                    }
                }
                .disabled(isRunning)

                if isRunning {
                    Section {
                        ProgressView("Waiting for Home Assistant…")
                    }
                } else if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                }

                if !homeAssistantService.canSendEntityCommands {
                    Section {
                        Label("Wait for Home Assistant to reconnect before running this action.", systemImage: "wifi.slash")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(action.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .disabled(isRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Run", role: .confirm) {
                        Task { await run() }
                    }
                    .disabled(isRunning || validatedData == nil || !homeAssistantService.canSendEntityCommands)
                }
            }
        }
        .interactiveDismissDisabled(isRunning)
    }

    @ViewBuilder
    private func fieldEditor(_ field: HAEntityActionField) -> some View {
        switch field.kind {
        case .boolean:
            Toggle(field.displayName, isOn: Binding(
                get: { booleanValues[field.key, default: false] },
                set: { booleanValues[field.key] = $0 }
            ))
        case .number:
            LabeledContent(field.displayName) {
                TextField("Value", text: textBinding(for: field.key))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
            }
        case .select(let options):
            Picker(field.displayName, selection: textBinding(for: field.key)) {
                if !field.isRequired {
                    Text("Default").tag("")
                }
                ForEach(options, id: \.self) { Text($0.displayStateText).tag($0) }
            }
        case .text:
            LabeledContent(field.displayName) {
                TextField(field.isRequired ? "Required" : "Default", text: textBinding(for: field.key))
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func textBinding(for key: String) -> Binding<String> {
        Binding(
            get: { textValues[key, default: ""] },
            set: { textValues[key] = $0 }
        )
    }

    private var validatedData: [String: JSONValue]? {
        action.validatedServiceData(textValues: textValues, booleanValues: booleanValues)
    }

    @MainActor
    private func run() async {
        guard !isRunning, homeAssistantService.canSendEntityCommands, validatedData != nil else { return }
        isRunning = true
        errorMessage = nil
        let previousFeedbackID = homeAssistantService.serviceFeedback?.id
        let succeeded = await homeAssistantService.runEntityAction(
            action,
            entityID: entity.entityID,
            textValues: textValues,
            booleanValues: booleanValues
        )
        isRunning = false
        if succeeded {
            dismiss()
        } else if let feedback = homeAssistantService.serviceFeedback,
                  feedback.id != previousFeedbackID, feedback.entityID == entity.entityID,
                  feedback.style == .failure {
            errorMessage = feedback.message ?? feedback.title
        } else {
            errorMessage = "The action wasn’t confirmed. Check the current device state before retrying."
        }
    }
}
