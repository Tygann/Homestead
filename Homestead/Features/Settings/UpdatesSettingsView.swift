import SwiftUI

struct UpdatesSettingsView: View {
    @Environment(HAStateStore.self) private var stateStore
    @Environment(HAConnectionSettings.self) private var connectionSettings
    @Environment(HomeAssistantService.self) private var homeAssistantService
    @State private var isConfirmingUpdateAll = false
    @State private var isInstallingAll = false
    @State private var selectedUpdate: UpdateRoute?

    var body: some View {
        let updates = stateStore.updateEntities
        let presentation = HAUpdatePresentation.makeActionable(updates: updates)
        let availableUpdates = updates
            .filter { $0.status == .available && $0.supportsInstall }
            .sortedByUpdatePriority

        List {
            if !availableUpdates.isEmpty {
                updateAllSection(count: availableUpdates.count, enabled: canUpdateAll(availableUpdates))
            }

            ForEach(presentation.sections) { section in
                Section(section.title) {
                    ForEach(section.updates) { update in
                        UpdateRowView(
                            update: update,
                            isPending: stateStore.entityBox(for: update.entityID)?.pendingCommand != nil,
                            isActionEnabled: !isInstallingAll && homeAssistantService.canSendEntityCommands
                                && homeAssistantService.serviceActionAvailable(domain: "update", service: "install"),
                            openDetail: {
                                selectedUpdate = UpdateRoute(entityID: update.entityID)
                            },
                            install: {
                                Task {
                                    await homeAssistantService.installUpdate(
                                        entityID: update.entityID,
                                        version: update.supportsSpecificVersion ? update.latestVersion : nil
                                    )
                                }
                            }
                        )
                    }
                }
            }
        }
        .overlay {
            if presentation.sections.isEmpty {
                emptyState(HAUpdateListEmptyState.resolve(
                    statuses: updates.map(\.status),
                    hasLoadedSnapshot: stateStore.hasLoadedInitialSnapshot,
                    dataFreshness: homeAssistantService.dataFreshness,
                    connectionStatus: homeAssistantService.connectionStatus,
                    isNetworkAvailable: homeAssistantService.isNetworkAvailable
                ))
            }
        }
        .refreshable {
            await homeAssistantService.refreshOrReconnect(settings: connectionSettings)
        }
        .navigationDestination(item: $selectedUpdate) { route in
            SoftwareDetailView(updateEntityID: route.entityID)
        }
        .navigationTitle("Updates")
        .toolbarTitleDisplayMode(.inline)
        .alert(
            "Update all?",
            isPresented: $isConfirmingUpdateAll,
            actions: {
                Button("Cancel", role: .cancel) {}
                Button("Update All") {
                    guard canUpdateAll(availableUpdates) else { return }
                    isInstallingAll = true
                    Task {
                        await homeAssistantService.installAvailableUpdates(availableUpdates)
                        isInstallingAll = false
                    }
                }
                .disabled(!canUpdateAll(availableUpdates))
            },
            message: {
                Text(updateAllConfirmationMessage(count: availableUpdates.count))
            }
        )
    }

    private func canUpdateAll(_ updates: [HAUpdateEntity]) -> Bool {
        !updates.isEmpty && !isInstallingAll && homeAssistantService.canSendEntityCommands
            && homeAssistantService.serviceActionAvailable(domain: "update", service: "install")
            && updates.allSatisfy { stateStore.entityBox(for: $0.entityID)?.pendingCommand == nil }
    }

    @ViewBuilder
    private func emptyState(_ state: HAUpdateListEmptyState) -> some View {
        switch state {
        case .checking:
            ProgressView("Checking Updates…")
        case .unconfirmed:
            ContentUnavailableView {
                Label("Updates Not Confirmed", systemImage: "wifi.slash")
            } description: {
                Text("Connect to Home Assistant to check the current update status.")
            } actions: {
                Button("Refresh", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await homeAssistantService.refreshOrReconnect(settings: connectionSettings) }
                }
                .buttonStyle(.borderedProminent)
            }
        case .noEntities:
            ContentUnavailableView("No Updates", systemImage: EntityDomain.update.systemImage,
                                   description: Text("Home Assistant has not reported any update entities."))
        case .noActionableUpdates:
            ContentUnavailableView("No Available Updates", systemImage: "arrow.down.circle",
                                   description: Text("Some update statuses may be unknown, unavailable, or skipped."))
        case .allCurrent:
            ContentUnavailableView("All Updates Installed", systemImage: "checkmark.circle")
        }
    }

    private func updateAllSection(count: Int, enabled: Bool) -> some View {
        Section {
            Button {
                isConfirmingUpdateAll = true
            } label: {
                HStack {
                    Text(isInstallingAll ? "Requesting Updates…" : "Update All")
                        .foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                    Spacer()
                    Text(count, format: .number)
                        .foregroundStyle(Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
        }
    }

    private func updateAllConfirmationMessage(count: Int) -> String {
        "Install \(count) available \(count == 1 ? "update" : "updates"). Some updates may restart Home Assistant, add-ons, or devices."
    }
}

private struct UpdateRoute: Identifiable, Hashable {
    let entityID: String

    var id: String { entityID }
}

private struct UpdateRowView: View {
    let update: HAUpdateEntity
    let isPending: Bool
    let isActionEnabled: Bool
    let openDetail: () -> Void
    let install: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.small) {
            UpdateRowContent(update: update)
                .contentShape(Rectangle())
                .onTapGesture(perform: openDetail)

            Spacer(minLength: AppSpacing.small)

            UpdateRowAction(
                status: update.status,
                canInstall: update.supportsInstall,
                isPending: isPending,
                isActionEnabled: isActionEnabled,
                progressText: update.progressText,
                install: install
            )
        }
    }
}

private struct UpdateRowContent: View {
    let update: HAUpdateEntity

    var body: some View {
        HStack(spacing: AppSpacing.small) {
            UpdateIconView(update: update, size: 52)

            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                Text(update.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                versionText
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, AppSpacing.xSmall)
    }

    @ViewBuilder
    private var versionText: some View {
        if let installed = update.installedVersion,
           let latest = update.latestVersion,
           installed != latest {
            HStack(spacing: 4) {
                Text(installed)
                Image(systemName: "arrowshape.right.fill")
                    .imageScale(.small)
                Text(latest)
            }
        } else {
            Text(update.installedVersion ?? update.latestVersion ?? "Version unknown")
        }
    }
}

struct UpdateIconView: View {
    let update: HAUpdateEntity
    let size: CGFloat

    var body: some View {
        SoftwareArtworkIconView(
            id: update.entityID,
            imagePath: update.entityPicturePath,
            size: size
        ) {
            HomesteadIconView(icon: update.artworkFallbackIcon, pointSize: size * 0.42)
                .foregroundStyle(update.status.tint)
                .frame(width: size, height: size)
                .background(
                    update.status.tint.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: max(10, size * 0.22), style: .continuous)
                )
        }
    }
}

private struct UpdateRowAction: View {
    let status: HAUpdateStatus
    let canInstall: Bool
    let isPending: Bool
    let isActionEnabled: Bool
    let progressText: String
    let install: () -> Void

    var body: some View {
        switch status {
        case .available where canInstall:
            Button(action: install) {
                Text(isPending ? "Waiting…" : "Update")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActionEnabled && !isPending ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!isActionEnabled || isPending)
        case .available:
            EmptyView()
        case .inProgress:
            Text(progressText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(status.tint)
                .lineLimit(1)
        default:
            Text(status.shortTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(status.tint)
                .lineLimit(1)
        }
    }
}

private extension HAUpdateEntity {
    var progressText: String {
        guard let progress else {
            return "In progress"
        }

        let clampedProgress = min(max(progress, 0), 100)
        return "\(Int(clampedProgress.rounded()))%"
    }
}

private extension HAUpdateStatus {
    var tint: Color {
        switch self {
        case .available:
            Color.accentColor
        case .skipped:
            .orange
        case .inProgress:
            .blue
        case .unavailable:
            .red
        case .upToDate:
            .green
        case .unknown:
            .secondary
        }
    }
}

#if DEBUG
#Preview("Updates Settings") {
    NavigationStack {
        UpdatesSettingsView()
    }
    .withPreviewEnvironment()
}
#endif
