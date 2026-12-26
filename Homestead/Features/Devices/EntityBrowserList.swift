import SwiftUI

struct EntityBrowserList<Accessory: View>: View {
    // MARK: - Properties

    @Environment(HAStateStore.self) private var stateStore
    @Environment(HAConnectionSettings.self) private var connectionSettings
    @Environment(HomeAssistantService.self) private var homeAssistantService
    @State private var localSearchText = ""
    @State private var grouping: EntityBrowserGrouping
    @State private var collapsedGroups: Set<String> = []
    @State private var selectedDomain: EntityDomain?
    @State private var selectedLabelID: String?
    @State private var automationEnabledFilter: Bool?
    @State private var includesUnavailable: Bool

    private let externalSearchText: Binding<String>?
    private let groupingPersistenceKey: String?
    let hiddenEntityIDs: Set<String>
    let emptyTitle: String
    let emptySystemImage: String
    let showsFilters: Bool
    let showsSearchField: Bool
    let allowedGroupings: [EntityBrowserGrouping]
    let showsGroupingMenu: Bool
    let showsSingleGroupHeaders: Bool
    let allowsRefresh: Bool
    let allowedDomains: Set<EntityDomain>?
    let allowedEntityIDs: Set<String>?
    let organizationScope: HAOrganizationScope?
    let showsLabelFilter: Bool
    let showsAutomationStateFilter: Bool
    let rowAction: (HAEntityState) -> Void
    let rowDetail: (HAEntityState) -> String?
    private let typeGroup: ((String) -> EntityBrowserGroup?)?
    private let rowDestination: ((HAEntityState) -> AnyView)?
    private let accessory: (HAEntityState) -> Accessory

    // MARK: - Initialization

    init(
        hiddenEntityIDs: Set<String>,
        emptyTitle: String,
        emptySystemImage: String,
        showsFilters: Bool = false,
        includesUnavailableByDefault: Bool = true,
        searchText: Binding<String>? = nil,
        groupingPersistenceKey: String? = nil,
        showsSearchField: Bool = true,
        allowedGroupings: [EntityBrowserGrouping] = [.name, .device, .type, .area],
        showsGroupingMenu: Bool = true,
        showsSingleGroupHeaders: Bool = true,
        allowsRefresh: Bool = true,
        allowedDomains: Set<EntityDomain>? = nil,
        allowedEntityIDs: Set<String>? = nil,
        organizationScope: HAOrganizationScope? = nil,
        showsLabelFilter: Bool = false,
        showsAutomationStateFilter: Bool = false,
        initialGrouping: EntityBrowserGrouping = .device,
        rowAction: @escaping (HAEntityState) -> Void,
        rowDetail: @escaping (HAEntityState) -> String? = { _ in nil },
        typeGroup: ((String) -> EntityBrowserGroup?)? = nil,
        rowDestination: ((HAEntityState) -> AnyView)? = nil,
        @ViewBuilder accessory: @escaping (HAEntityState) -> Accessory
    ) {
        self.externalSearchText = searchText
        self.groupingPersistenceKey = groupingPersistenceKey
        self.hiddenEntityIDs = hiddenEntityIDs
        self.emptyTitle = emptyTitle
        self.emptySystemImage = emptySystemImage
        self.showsFilters = showsFilters
        self.showsSearchField = showsSearchField
        self.allowedGroupings = allowedGroupings
        self.showsGroupingMenu = showsGroupingMenu
        self.showsSingleGroupHeaders = showsSingleGroupHeaders
        self.allowsRefresh = allowsRefresh
        self.allowedDomains = allowedDomains
        self.allowedEntityIDs = allowedEntityIDs
        self.organizationScope = organizationScope
        self.showsLabelFilter = showsLabelFilter
        self.showsAutomationStateFilter = showsAutomationStateFilter
        self.rowAction = rowAction
        self.rowDetail = rowDetail
        self.typeGroup = typeGroup
        self.rowDestination = rowDestination
        self.accessory = accessory
        _includesUnavailable = State(initialValue: includesUnavailableByDefault)
        _grouping = State(initialValue: Self.resolvedInitialGrouping(
            key: groupingPersistenceKey,
            fallback: initialGrouping,
            allowedGroupings: allowedGroupings
        ))
    }

    // MARK: - Body

    var body: some View {
        let presentation = entityBrowserPresentation

        VStack(spacing: 0) {
            if showsFilters {
                filterBar(
                    filterDomains: presentation.filterDomains,
                    labels: stateStore.allManagementLabels(among: presentation.visibleCandidateEntityIDs)
                )
            }

            List {
                ForEach(presentation.groups) { group in
                    if showsHeader(for: group, in: presentation) {
                        Section {
                            groupRows(group)
                        } header: {
                            Button {
                                toggleSection(group.id)
                            } label: {
                                HStack {
                                    groupHeaderLabel(for: group)
                                    Spacer()
                                    Image(systemName: collapsedGroups.contains(group.id) ? "chevron.right" : "chevron.down")
                                        .font(.caption.weight(.bold))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    } else {
                        Section {
                            groupRows(group)
                        }
                    }
                }
            }
            .overlay {
                if connectionSettings.hasServerURL && homeAssistantService.authState.isSignedIn && !stateStore.hasLoadedInitialSnapshot {
                    ContentUnavailableView {
                        Label(entityLoadingTitle, systemImage: homeAssistantService.connectionStatus.systemImage)
                    } description: {
                        Text(entityLoadingMessage)
                    } actions: {
                        if case .failed = homeAssistantService.connectionStatus {
                            Button("Reconnect", systemImage: "arrow.triangle.2.circlepath") {
                                Task { await homeAssistantService.refreshOrReconnect(settings: connectionSettings) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else if !stateStore.hasEntities {
                    ContentUnavailableView(emptyTitle, systemImage: emptySystemImage)
                } else if presentation.groups.isEmpty && presentation.visibleCandidateEntityIDs.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: emptySystemImage)
                } else if presentation.groups.isEmpty && currentSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasActiveFilters {
                    ContentUnavailableView {
                        Label("No Matching Entities", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Try changing or clearing your filters.")
                    }
                } else if presentation.groups.isEmpty && currentSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: emptySystemImage)
                } else if presentation.groups.isEmpty {
                    ContentUnavailableView.search(text: currentSearchText)
                }
            }
            .modifier(EntityBrowserRefreshModifier(isEnabled: allowsRefresh) {
                await homeAssistantService.refreshOrReconnect(settings: connectionSettings)
            })
            .modifier(EntityBrowserSearchModifier(searchText: searchTextBinding, isEnabled: showsSearchField))
        }
        .onChange(of: grouping) { _, newValue in
            persistGrouping(newValue)
        }
        .toolbar {
            if showsGroupingMenu {
                ToolbarItem(placement: .topBarTrailing) {
                    groupingMenu
                }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func groupRows(_ group: EntityBrowserGroup) -> some View {
        if !collapsedGroups.contains(group.id) {
            ForEach(group.entityIDs, id: \.self) { entityID in
                if let entityBox = stateStore.entityBox(for: entityID) {
                    if let rowDestination {
                        NavigationLink {
                            rowDestination(entityBox)
                        } label: {
                            entityRow(entityBox, entityID: entityID)
                        }
                    } else {
                        Button {
                            rowAction(entityBox)
                        } label: {
                            entityRow(entityBox, entityID: entityID)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func entityRow(_ entityBox: HAEntityState, entityID: String) -> some View {
        EntityBrowserListRow(
            entityBox: entityBox,
            displayNameOverride: displayNameOverride(for: entityID),
            rowDetail: rowDetail,
            accessory: accessory
        )
    }

    private var entityLoadingTitle: String {
        switch homeAssistantService.connectionStatus {
        case .failed:
            "Unable to Load Devices"
        case .disconnected:
            "Loading Home Assistant"
        case .reconnecting:
            "Reconnecting"
        case .connected, .preparing, .connecting:
            "Loading Home Assistant"
        }
    }

    private var entityLoadingMessage: String {
        switch homeAssistantService.connectionStatus {
        case .failed:
            homeAssistantService.lastErrorMessage.map(HAConnectionIssuePresentation.fallbackMessage(forRawMessage:)) ??
                "Check your connection settings and try again."
        case .disconnected:
            "Preparing to fetch your latest entity state."
        case .reconnecting:
            "Restoring your live entity state."
        case .connected, .preparing, .connecting:
            "Fetching your latest entity state."
        }
    }

    private var groupingMenu: some View {
        Menu {
            ForEach(allowedGroupings, id: \.self) { option in
                Button {
                    grouping = option
                    collapsedGroups.removeAll()
                } label: {
                    Label(option.displayName, systemImage: grouping == option ? "checkmark" : option.systemImage)
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Group items")
    }

    private func filterBar(filterDomains: [EntityDomain], labels: [HALabelRegistryDTO]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.small) {
                if filterDomains.count > 1 {
                    filterChip(
                        title: "All",
                        systemImage: "square.grid.2x2",
                        isSelected: selectedDomain == nil
                    ) {
                        selectedDomain = nil
                        collapsedGroups.removeAll()
                    }

                    ForEach(filterDomains, id: \.self) { domain in
                        filterChip(
                            title: domain.displayName,
                            systemImage: domain.systemImage,
                            isSelected: selectedDomain == domain
                        ) {
                            selectedDomain = domain
                            collapsedGroups.removeAll()
                        }
                    }
                }

                if showsLabelFilter, !labels.isEmpty {
                    Menu {
                        Button("All Labels") {
                            selectedLabelID = nil
                            collapsedGroups.removeAll()
                        }
                        ForEach(labels) { label in
                            Button {
                                selectedLabelID = label.id
                                collapsedGroups.removeAll()
                            } label: {
                                Label(label.name, systemImage: selectedLabelID == label.id ? "checkmark" : "tag")
                            }
                        }
                    } label: {
                        Label(selectedLabelName(in: labels) ?? "Labels", systemImage: "tag")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, AppSpacing.medium)
                            .frame(height: 34)
                            .background(selectedLabelID == nil ? Color(.tertiarySystemGroupedBackground) : Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(selectedLabelID == nil ? Color.secondary : Color.accentColor)
                    }
                }

                if showsAutomationStateFilter {
                    Menu {
                        Button("All Statuses") { automationEnabledFilter = nil }
                        Button {
                            automationEnabledFilter = true
                        } label: {
                            Label("Enabled", systemImage: automationEnabledFilter == true ? "checkmark" : "checkmark.circle")
                        }
                        Button {
                            automationEnabledFilter = false
                        } label: {
                            Label("Disabled", systemImage: automationEnabledFilter == false ? "checkmark" : "pause.circle")
                        }
                    } label: {
                        Label(automationStatusFilterTitle, systemImage: "switch.2")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, AppSpacing.medium)
                            .frame(height: 34)
                            .background(automationEnabledFilter == nil ? Color(.tertiarySystemGroupedBackground) : Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(automationEnabledFilter == nil ? Color.secondary : Color.accentColor)
                    }
                }

                Button {
                    includesUnavailable.toggle()
                    collapsedGroups.removeAll()
                } label: {
                    Label("Unavailable", systemImage: includesUnavailable ? "eye" : "eye.slash")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, AppSpacing.medium)
                        .frame(height: 34)
                        .background(includesUnavailable ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemGroupedBackground), in: Capsule())
                        .foregroundStyle(includesUnavailable ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(includesUnavailable ? "Hide unavailable entities" : "Show unavailable entities")
            }
            .padding(.horizontal, AppSpacing.large)
            .padding(.vertical, AppSpacing.small)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func filterChip(
        title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, AppSpacing.medium)
                .frame(height: 34)
                .background(isSelected ? Color.accentColor : Color(.tertiarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func selectedLabelName(in labels: [HALabelRegistryDTO]) -> String? {
        guard let selectedLabelID else { return nil }
        return labels.first { $0.id == selectedLabelID }?.name
    }

    private var automationStatusFilterTitle: String {
        switch automationEnabledFilter {
        case true: "Enabled"
        case false: "Disabled"
        case nil: "Status"
        }
    }

    @ViewBuilder
    private func groupHeaderLabel(for group: EntityBrowserGroup) -> some View {
        if grouping == .name || grouping == .device || grouping == .recent {
            Text(group.title)
        } else {
            Label {
                Text(group.title)
            } icon: {
                HomesteadIconView(icon: group.resolvedIcon, pointSize: 14, weight: .semibold)
            }
        }
    }

    // MARK: - Actions

    private func toggleSection(_ groupID: String) {
        if collapsedGroups.contains(groupID) {
            collapsedGroups.remove(groupID)
        } else {
            collapsedGroups.insert(groupID)
        }
    }

    // MARK: - Helpers

    private func showsHeader(for group: EntityBrowserGroup, in presentation: EntityBrowserPresentation) -> Bool {
        if grouping == .name {
            return collapsedGroups.contains(group.id)
        }

        return showsSingleGroupHeaders || presentation.groups.count > 1 || collapsedGroups.contains(group.id)
    }

    private func displayNameOverride(for entityID: String) -> String? {
        guard grouping == .device else { return nil }
        return stateStore.displayNameForDeviceGroupedEntity(entityID: entityID)
    }

    private var entityBrowserPresentation: EntityBrowserPresentation {
        let query = currentSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedDomainEntityIDs = allowedDomains.map { allowedDomains in
            Set(
                stateStore.entityIDGroupsByDomain
                    .filter { allowedDomains.contains($0.domain) }
                    .flatMap(\.entityIDs)
            )
        }
        let visibleCandidateEntityIDs = stateStore.availableEntityIDs
            .subtracting(hiddenEntityIDs)
            .intersection(allowedEntityIDs ?? stateStore.availableEntityIDs)
            .intersection(allowedDomainEntityIDs ?? stateStore.availableEntityIDs)
        let filterDomains = EntityDomain.allCases.filter { domain in
            if let allowedDomains, !allowedDomains.contains(domain) {
                return false
            }

            return stateStore.entityIDGroupsByDomain
                .first(where: { $0.domain == domain })?
                .entityIDs
                .contains(where: visibleCandidateEntityIDs.contains) == true
        }

        let unfilteredGroups: [EntityBrowserGroup]
        switch grouping {
        case .name:
            let entityIDs = stateStore.entityIDsByDisplayName
                .filter(visibleCandidateEntityIDs.contains)
                .filter(entityPassesVisibility)

            unfilteredGroups = entityIDs.isEmpty ? [] : [
                EntityBrowserGroup(
                    id: "name",
                    title: "Entities",
                    systemImage: "textformat",
                    entityIDs: entityIDs
                )
            ]
        case .device:
            if !stateStore.entityIDGroupsByDevice.isEmpty {
                unfilteredGroups = stateStore.entityIDGroupsByDevice.compactMap { group in
                    let visibleEntityIDs = group.entityIDs.filter(entityPassesVisibility)
                    guard !visibleEntityIDs.isEmpty else { return nil }

                    return EntityBrowserGroup(
                        id: "device-\(group.id)",
                        title: group.title,
                        systemImage: "laptopcomputer.and.iphone",
                        entityIDs: visibleEntityIDs
                    )
                }
            } else {
                unfilteredGroups = stateStore.entityIDGroupsByDomain.compactMap { group in
                    let visibleEntityIDs = group.entityIDs.filter(entityPassesVisibility)
                    guard !visibleEntityIDs.isEmpty else { return nil }

                    return EntityBrowserGroup(
                        id: "type-\(group.domain.rawValue)",
                        title: group.domain.displayName,
                        systemImage: group.domain.systemImage,
                        entityIDs: visibleEntityIDs
                    )
                }
            }
        case .type:
            if let typeGroup {
                unfilteredGroups = Dictionary(grouping: visibleCandidateEntityIDs.filter(entityPassesVisibility)) { entityID in
                    typeGroup(entityID) ?? EntityBrowserGroup(
                        id: "type-other",
                        title: "Other",
                        systemImage: "square.grid.2x2",
                        entityIDs: []
                    )
                }
                .map { descriptor, entityIDs in
                    EntityBrowserGroup(
                        id: descriptor.id,
                        title: descriptor.title,
                        systemImage: descriptor.systemImage,
                        entityIDs: entityIDs.sortedByEntityDisplayName(in: stateStore),
                        resolvedIcon: descriptor.resolvedIcon
                    )
                }
                .sortedByTitle
            } else {
                unfilteredGroups = stateStore.entityIDGroupsByDomain.compactMap { group in
                    let visibleEntityIDs = group.entityIDs.filter(entityPassesVisibility)
                    guard !visibleEntityIDs.isEmpty else { return nil }

                    return EntityBrowserGroup(
                        id: "type-\(group.domain.rawValue)",
                        title: group.domain.displayName,
                        systemImage: group.domain.systemImage,
                        entityIDs: visibleEntityIDs
                    )
                }
            }
        case .area:
            unfilteredGroups = groupedEntities(
                visibleCandidateEntityIDs.filter(entityPassesVisibility),
                descriptor: { entityID in
                    if let area = stateStore.managementArea(for: entityID) {
                        return EntityBrowserGroup(
                            id: "area-\(area.id)",
                            title: area.name,
                            systemImage: "rectangle.3.group",
                            entityIDs: [],
                            resolvedIcon: IconResolver.resolveArea(
                                AreaIconResolutionInput(name: area.name, registryIcon: area.icon)
                            )
                        )
                    }
                    return EntityBrowserGroup(id: "area-unassigned", title: "Unassigned", systemImage: "questionmark.folder", entityIDs: [])
                }
            )
        case .category:
            unfilteredGroups = groupedEntities(
                visibleCandidateEntityIDs.filter(entityPassesVisibility),
                descriptor: { entityID in
                    if let organizationScope,
                       let category = stateStore.managementCategory(for: entityID, scope: organizationScope) {
                        return EntityBrowserGroup(
                            id: "category-\(category.id)",
                            title: category.name,
                            systemImage: "folder",
                            entityIDs: [],
                            resolvedIcon: IconResolver.resolveRegistryIcon(category.icon, fallback: "folder")
                        )
                    }
                    return EntityBrowserGroup(id: "category-unassigned", title: "Unassigned", systemImage: "questionmark.folder", entityIDs: [])
                }
            )
        case .recent:
            let entityIDs = visibleCandidateEntityIDs.filter(entityPassesVisibility).sorted { lhs, rhs in
                let lhsDate = stateStore.managementActivityDate(for: lhs) ?? .distantPast
                let rhsDate = stateStore.managementActivityDate(for: rhs) ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return (stateStore.displayName(for: lhs) ?? lhs)
                    .localizedCaseInsensitiveCompare(stateStore.displayName(for: rhs) ?? rhs) == .orderedAscending
            }
            unfilteredGroups = entityIDs.isEmpty ? [] : [
                EntityBrowserGroup(id: "recent", title: "Recently Used", systemImage: "clock", entityIDs: entityIDs)
            ]
        }

        let groups: [EntityBrowserGroup]
        if query.isEmpty {
            groups = unfilteredGroups
        } else {
            groups = unfilteredGroups.compactMap { group in
                let matchingEntityIDs = group.entityIDs.filter { entityID in
                    guard let entity = stateStore.entityBox(for: entityID)?.homeEntity else {
                        return false
                    }
                    let displayName = displayNameOverride(for: entityID) ?? entity.displayName
                    let detailText = stateStore.entityBox(for: entityID).flatMap(rowDetail) ?? ""
                    let organizationText = stateStore.managementSearchMetadata(for: entityID, scope: organizationScope)

                    return displayName.localizedCaseInsensitiveContains(query) ||
                        group.title.localizedCaseInsensitiveContains(query) ||
                        entity.entityID.localizedCaseInsensitiveContains(query) ||
                        entity.state.localizedCaseInsensitiveContains(query) ||
                        detailText.localizedCaseInsensitiveContains(query) ||
                        organizationText.localizedCaseInsensitiveContains(query)
                }

                guard !matchingEntityIDs.isEmpty else {
                    return nil
                }

                return EntityBrowserGroup(
                    id: group.id,
                    title: group.title,
                    systemImage: group.systemImage,
                    entityIDs: matchingEntityIDs
                )
            }
        }

        return EntityBrowserPresentation(
            groups: groups,
            filterDomains: filterDomains,
            visibleCandidateEntityIDs: visibleCandidateEntityIDs
        )
    }

    private var hasActiveFilters: Bool {
        selectedDomain != nil || selectedLabelID != nil || automationEnabledFilter != nil || !includesUnavailable
    }

    private var currentSearchText: String {
        externalSearchText?.wrappedValue ?? localSearchText
    }

    private var searchTextBinding: Binding<String> {
        externalSearchText ?? $localSearchText
    }

    private func entityPassesVisibility(_ entityID: String) -> Bool {
        guard !hiddenEntityIDs.contains(entityID) else {
            return false
        }

        if let allowedEntityIDs, !allowedEntityIDs.contains(entityID) {
            return false
        }

        if let allowedDomains,
           let domain = stateStore.entityIDGroupsByDomain.first(where: { $0.entityIDs.contains(entityID) })?.domain,
           !allowedDomains.contains(domain) {
            return false
        }

        guard selectedDomain != nil || !includesUnavailable || selectedLabelID != nil || automationEnabledFilter != nil else {
            return true
        }

        guard let entity = stateStore.entityBox(for: entityID)?.homeEntity else {
            return false
        }

        if let selectedDomain, entity.domain != selectedDomain {
            return false
        }

        if !includesUnavailable, !entity.isAvailable {
            return false
        }

        if let selectedLabelID,
           !stateStore.managementLabels(for: entityID).contains(where: { $0.id == selectedLabelID }) {
            return false
        }

        if let automationEnabledFilter {
            let expectedState = automationEnabledFilter ? "on" : "off"
            guard entity.state == expectedState else { return false }
        }

        return true
    }

    private func groupedEntities(
        _ entityIDs: Set<String>,
        descriptor: (String) -> EntityBrowserGroup
    ) -> [EntityBrowserGroup] {
        Dictionary(grouping: entityIDs, by: descriptor)
            .map { descriptor, entityIDs in
                EntityBrowserGroup(
                    id: descriptor.id,
                    title: descriptor.title,
                    systemImage: descriptor.systemImage,
                    entityIDs: entityIDs.sortedByEntityDisplayName(in: stateStore),
                    resolvedIcon: descriptor.resolvedIcon
                )
            }
            .sorted { lhs, rhs in
                if lhs.title == "Unassigned" { return false }
                if rhs.title == "Unassigned" { return true }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    private func persistGrouping(_ grouping: EntityBrowserGrouping) {
        guard let groupingPersistenceKey else { return }
        UserDefaults.standard.set(grouping.rawValue, forKey: groupingPersistenceKey)
    }

    private static func resolvedInitialGrouping(
        key: String?,
        fallback: EntityBrowserGrouping,
        allowedGroupings: [EntityBrowserGrouping]
    ) -> EntityBrowserGrouping {
        guard let key,
              let storedValue = UserDefaults.standard.string(forKey: key),
              let storedGrouping = EntityBrowserGrouping(rawValue: storedValue),
              allowedGroupings.contains(storedGrouping) else {
            return fallback
        }

        return storedGrouping
    }
}

// MARK: - Refresh Support

private struct EntityBrowserRefreshModifier: ViewModifier {
    let isEnabled: Bool
    let refresh: () async -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content.refreshable {
                await refresh()
            }
        } else {
            content
        }
    }
}

// MARK: - Search Support

private struct EntityBrowserSearchModifier: ViewModifier {
    @Binding var searchText: String
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic))
        } else {
            content
        }
    }
}

// MARK: - Grouping Models

enum EntityBrowserGrouping: String, CaseIterable {
    case name
    case device
    case type
    case area
    case category
    case recent

    var displayName: String {
        switch self {
        case .name:
            "Name"
        case .device:
            "Device"
        case .type:
            "Type"
        case .area:
            "Area"
        case .category:
            "Category"
        case .recent:
            "Recently Used"
        }
    }

    var systemImage: String {
        switch self {
        case .name:
            "textformat"
        case .device:
            "laptopcomputer.and.iphone"
        case .type:
            "square.grid.2x2"
        case .area:
            "rectangle.3.group"
        case .category:
            "folder"
        case .recent:
            "clock"
        }
    }
}

struct EntityBrowserGroup: Identifiable, Equatable, Hashable {
    let id: String
    let title: String
    let systemImage: String
    let entityIDs: [String]
    let resolvedIcon: ResolvedIcon

    init(
        id: String,
        title: String,
        systemImage: String,
        entityIDs: [String],
        resolvedIcon: ResolvedIcon? = nil
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.entityIDs = entityIDs
        self.resolvedIcon = resolvedIcon ?? .sfSymbol(systemImage, provenance: .fallback)
    }
}

private extension Array where Element == EntityBrowserGroup {
    var sortedByTitle: [EntityBrowserGroup] {
        sorted { lhs, rhs in
            lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}

private extension Set where Element == String {
    func sortedByEntityDisplayName(in stateStore: HAStateStore) -> [String] {
        sorted { lhs, rhs in
            let lhsName = stateStore.displayName(for: lhs) ?? lhs
            let rhsName = stateStore.displayName(for: rhs) ?? rhs
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }
}

private extension Array where Element == String {
    func sortedByEntityDisplayName(in stateStore: HAStateStore) -> [String] {
        sorted { lhs, rhs in
            let lhsName = stateStore.displayName(for: lhs) ?? lhs
            let rhsName = stateStore.displayName(for: rhs) ?? rhs
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }
}

private struct EntityBrowserPresentation {
    let groups: [EntityBrowserGroup]
    let filterDomains: [EntityDomain]
    let visibleCandidateEntityIDs: Set<String>
}

private struct EntityBrowserListRow<Accessory: View>: View {
    let entityBox: HAEntityState
    let displayNameOverride: String?
    let rowDetail: (HAEntityState) -> String?
    let accessory: (HAEntityState) -> Accessory

    var body: some View {
        EntityBrowserRow(
            entityBox: entityBox,
            displayNameOverride: displayNameOverride,
            detailText: rowDetail(entityBox),
            accessory: accessory(entityBox)
        )
    }
}
