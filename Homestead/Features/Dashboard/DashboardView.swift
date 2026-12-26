import SwiftUI
import UIKit

struct DashboardView: View {
    @Environment(HAStateStore.self) private var stateStore
    @Environment(DashboardConfiguration.self) private var dashboardConfiguration
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingDashboardID: UUID?
    @State private var toolbarAddRequest: DashboardToolbarAddRequest?
    @State private var dashboardsScrolledFromTop: Set<UUID> = []
    @State private var transientPagerID: UUID?
    @State private var pagerScrollPhase: ScrollPhase = .idle
    @State private var horizontalSafeArea = EdgeInsets()

    var body: some View {
        if #available(iOS 27.1, *) {
            DashboardToolbarEdgeReader { edge in
                dashboardBody(rail: DashboardRailLayout(edge: edge, safeArea: horizontalSafeArea))
            }
        } else {
            dashboardBody(rail: DashboardRailLayout(edge: nil, safeArea: EdgeInsets()))
        }
    }

    private func dashboardBody(rail: DashboardRailLayout) -> some View {
        let enabledDashboards = dashboardConfiguration.enabledDashboards

        return dashboardContent(enabledDashboards, rail: rail)
        .overlay {
            if rail.edge != nil {
                // Read the containing safe area before the pager opts into full-width drawing.
                Color.clear
                    .onGeometryChange(for: EdgeInsets.self) { proxy in
                        let insets = proxy.safeAreaInsets
                        return EdgeInsets(top: 0, leading: insets.leading, bottom: 0, trailing: insets.trailing)
                    } action: { insets in
                        horizontalSafeArea = insets
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if enabledDashboards.count > 1 {
                DashboardPageIndicator(
                    dashboards: enabledDashboards,
                    selectedDashboardID: visualDashboardID(in: enabledDashboards),
                    selectDashboard: selectDashboard
                )
                .padding(.vertical, AppSpacing.xSmall)
            }
        }
        .homesteadWallpaperBackground(dashboardID: dashboardConfiguration.selectedDashboardID)
        .navigationTitle(selectedDashboardTitle)
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            if editingDashboardID != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .confirm) {
                        editingDashboardID = nil
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    optionsMenu
                }

                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                if #available(iOS 27.1, *), rail.edge != nil {
                    // The custom avatar stays horizontal unless it opts into the side toolbar.
                    ToolbarItem(placement: .topBarPinnedTrailing) {
                        SettingsAccountButton()
                    }
                    .axisBehavior(.verticalPreferred)
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        SettingsAccountButton()
                    }
                }
            }
        }
        .onChange(of: dashboardConfiguration.selectedDashboardID) { oldID, newID in
            synchronizePagerWithPersistedSelection(
                newID,
                enabledDashboards: dashboardConfiguration.enabledDashboards
            )
            guard oldID != newID,
                  let dashboard = dashboardConfiguration.dashboard(id: newID) else {
                return
            }
            UIAccessibility.post(
                notification: .pageScrolled,
                argument: "\(dashboard.resolvedDisplayTitle), \(pageAccessibilityValue(for: newID))"
            )
        }
        .onAppear {
            reconcilePagerSelection(enabledDashboards: dashboardConfiguration.enabledDashboards)
        }
        .onChange(of: dashboardConfiguration.enabledDashboardIDs) { _, _ in
            reconcilePagerSelection(enabledDashboards: dashboardConfiguration.enabledDashboards)
        }
        .onChange(of: editingDashboardID) { _, dashboardID in
            guard dashboardID != nil else { return }
            synchronizePagerWithPersistedSelection(
                dashboardConfiguration.selectedDashboardID,
                enabledDashboards: dashboardConfiguration.enabledDashboards
            )
        }
    }

    @ViewBuilder
    private func dashboardContent(
        _ enabledDashboards: [SavedDashboardConfiguration],
        rail: DashboardRailLayout
    ) -> some View {
        if enabledDashboards.count == 1, let dashboard = enabledDashboards.first {
            dashboardPage(dashboard, rail: rail)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: rail.edges)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(enabledDashboards) { dashboard in
                        dashboardPage(dashboard, rail: rail)
                            .safeAreaPadding(.horizontal, 0)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
                .dashboardHorizontalPagingLocked(editingDashboardID != nil)
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: pagerSelectionBinding)
            .onScrollPhaseChange { _, newPhase in
                pagerScrollPhase = newPhase
                guard newPhase == .idle else { return }
                commitTransientPagerSelection()
            }
            .scrollIndicators(.hidden)
            // The horizontal pager otherwise presents a top effect even when its selected vertical page is at rest.
            .scrollEdgeEffectHidden(!selectedDashboardIsScrolledFromTop, for: .top)
            .ignoresSafeArea(.container, edges: rail.edge == nil ? .horizontal : rail.edges)
        }
    }

    private func dashboardPage(
        _ dashboard: SavedDashboardConfiguration,
        rail: DashboardRailLayout
    ) -> some View {
        DashboardPageView(
            dashboardID: dashboard.id,
            rail: rail,
            toolbarAddRequest: toolbarAddRequest,
            isEditingDashboard: Binding(
                get: { editingDashboardID == dashboard.id },
                set: { isEditing in
                    editingDashboardID = isEditing ? dashboard.id : nil
                }
            ),
            topScrollStateChanged: { isScrolledFromTop in
                updateTopScrollState(
                    isScrolledFromTop,
                    dashboardID: dashboard.id
                )
            }
        )
        .id(dashboard.id)
        .environment(\.homesteadWallpaperDashboardID, dashboard.id)
        .accessibilityLabel("\(dashboard.resolvedDisplayTitle), dashboard page")
        .accessibilityValue(pageAccessibilityValue(for: dashboard.id))
    }

    private var selectedDashboardTitle: String {
        dashboardConfiguration.dashboard(id: dashboardConfiguration.selectedDashboardID)?
            .resolvedDisplayTitle ?? "Dashboard"
    }

    private var selectedDashboardIsScrolledFromTop: Bool {
        dashboardsScrolledFromTop.contains(dashboardConfiguration.selectedDashboardID)
    }

    private var optionsMenu: some View {
        Menu {
            Button {
                toolbarAddRequest = DashboardToolbarAddRequest(
                    dashboardID: dashboardConfiguration.selectedDashboardID
                )
            } label: {
                Label("Add to Dashboard", systemImage: "rectangle.stack.badge.plus")
            }

            Button {
                editingDashboardID = dashboardConfiguration.selectedDashboardID
            } label: {
                Label("Edit Dashboard", systemImage: "square.and.pencil")
            }

            Divider()

            Button {
                openSettings(.dashboards)
            } label: {
                Label("Manage Dashboards", systemImage: "rectangle.stack")
            }
        } label: {
            Image(systemName: "ellipsis")
                .bold()
        }
        .accessibilityLabel("Dashboard Options")
    }

    private var pagerSelectionBinding: Binding<UUID?> {
        Binding(
            get: {
                Optional(visualDashboardID(in: dashboardConfiguration.enabledDashboards))
            },
            set: { dashboardID in
                guard editingDashboardID == nil,
                      let dashboardID,
                      dashboardConfiguration.enabledDashboardIDs.contains(dashboardID) else {
                    return
                }
                transientPagerID = dashboardID
            }
        )
    }

    private func selectDashboard(_ dashboardID: UUID) {
        guard editingDashboardID == nil,
              dashboardConfiguration.enabledDashboardIDs.contains(dashboardID),
              dashboardID != visualDashboardID(in: dashboardConfiguration.enabledDashboards) else {
            return
        }

        withAnimation(
            reduceMotion ? nil : .smooth,
            completionCriteria: .logicallyComplete
        ) {
            transientPagerID = dashboardID
        } completion: {
            commitTransientPagerSelection(expectedID: dashboardID)
        }
    }

    private func visualDashboardID(in enabledDashboards: [SavedDashboardConfiguration]) -> UUID {
        if enabledDashboards.count > 1,
           let transientPagerID,
           enabledDashboards.contains(where: { $0.id == transientPagerID }) {
            return transientPagerID
        }

        if enabledDashboards.contains(where: { $0.id == dashboardConfiguration.selectedDashboardID }) {
            return dashboardConfiguration.selectedDashboardID
        }

        return enabledDashboards.first?.id ?? dashboardConfiguration.selectedDashboardID
    }

    private func commitTransientPagerSelection(expectedID: UUID? = nil) {
        guard pagerScrollPhase == .idle,
              editingDashboardID == nil,
              dashboardConfiguration.enabledDashboards.count > 1,
              let transientPagerID,
              expectedID.map({ $0 == transientPagerID }) ?? true,
              dashboardConfiguration.enabledDashboardIDs.contains(transientPagerID) else {
            return
        }

        guard dashboardConfiguration.selectDashboard(id: transientPagerID) else {
            reconcilePagerSelection(enabledDashboards: dashboardConfiguration.enabledDashboards)
            return
        }
    }

    private func synchronizePagerWithPersistedSelection(
        _ dashboardID: UUID,
        enabledDashboards: [SavedDashboardConfiguration]
    ) {
        guard enabledDashboards.count > 1,
              enabledDashboards.contains(where: { $0.id == dashboardID }) else {
            transientPagerID = nil
            return
        }

        if transientPagerID != dashboardID {
            transientPagerID = dashboardID
        }
    }

    private func reconcilePagerSelection(enabledDashboards: [SavedDashboardConfiguration]) {
        guard enabledDashboards.count > 1 else {
            transientPagerID = nil
            return
        }

        guard let transientPagerID,
              enabledDashboards.contains(where: { $0.id == transientPagerID }) else {
            transientPagerID = visualDashboardID(in: enabledDashboards)
            return
        }
    }

    private func updateTopScrollState(_ isScrolledFromTop: Bool, dashboardID: UUID) {
        if isScrolledFromTop {
            dashboardsScrolledFromTop.insert(dashboardID)
        } else {
            dashboardsScrolledFromTop.remove(dashboardID)
        }
    }

    private func pageAccessibilityValue(for dashboardID: UUID) -> String {
        let ids = dashboardConfiguration.enabledDashboards.map(\.id)
        guard let index = ids.firstIndex(of: dashboardID) else { return "" }
        return "Page \(index + 1) of \(ids.count)"
    }
}

private struct DashboardToolbarAddRequest: Equatable {
    let id = UUID()
    let dashboardID: UUID
}

private struct DashboardPageIndicator: View {
    let dashboards: [SavedDashboardConfiguration]
    let selectedDashboardID: UUID
    let selectDashboard: (UUID) -> Void

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: capsuleWidth, height: 32)
                .glassEffect(.clear)

            NativeDashboardPageControl(
                dashboards: dashboards,
                selectedDashboardID: selectedDashboardID,
                selectDashboard: selectDashboard
            )
            .frame(width: capsuleWidth, height: 32)
        }
        .frame(width: capsuleWidth, height: 32)
    }

    private var capsuleWidth: CGFloat {
        78 + CGFloat(max(0, dashboards.count - 4)) * 14
    }
}

private struct NativeDashboardPageControl: UIViewRepresentable {
    let dashboards: [SavedDashboardConfiguration]
    let selectedDashboardID: UUID
    let selectDashboard: (UUID) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(selectDashboard: selectDashboard)
    }

    func makeUIView(context: Context) -> UIPageControl {
        let pageControl = UIPageControl()
        // SwiftUI owns the glass capsule; UIKit owns the native dots and paging interaction.
        pageControl.backgroundStyle = .minimal
        pageControl.allowsContinuousInteraction = true
        pageControl.hidesForSinglePage = true
        pageControl.currentPageIndicatorTintColor = .label
        pageControl.pageIndicatorTintColor = UIColor.label.withAlphaComponent(0.34)
        pageControl.addTarget(
            context.coordinator,
            action: #selector(Coordinator.pageChanged(_:)),
            for: .valueChanged
        )
        return pageControl
    }

    func updateUIView(_ pageControl: UIPageControl, context: Context) {
        let selectedIndex = dashboards.firstIndex { $0.id == selectedDashboardID } ?? 0
        context.coordinator.dashboards = dashboards
        context.coordinator.selectDashboard = selectDashboard
        pageControl.numberOfPages = dashboards.count
        pageControl.currentPage = selectedIndex
        pageControl.accessibilityLabel = "Dashboard pages"
        pageControl.accessibilityValue = "\(dashboards[selectedIndex].resolvedDisplayTitle), page \(selectedIndex + 1) of \(dashboards.count)"
    }

    final class Coordinator: NSObject {
        var dashboards: [SavedDashboardConfiguration] = []
        var selectDashboard: (UUID) -> Void

        init(selectDashboard: @escaping (UUID) -> Void) {
            self.selectDashboard = selectDashboard
        }

        @objc func pageChanged(_ sender: UIPageControl) {
            guard dashboards.indices.contains(sender.currentPage) else { return }
            selectDashboard(dashboards[sender.currentPage].id)
        }
    }
}

@available(iOS 27.1, *)
private struct DashboardToolbarEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    @ViewBuilder let content: (HorizontalEdge?) -> Content

    var body: some View { content(edge) }
}

private struct DashboardRailLayout {
    let edge: HorizontalEdge?
    let inset: CGFloat

    init(edge: HorizontalEdge?, safeArea: EdgeInsets) {
        self.edge = edge
        switch edge {
        case .leading: inset = safeArea.leading
        case .trailing: inset = safeArea.trailing
        case nil: inset = 0
        }
    }

    var edges: Edge.Set {
        guard inset > 0 else { return [] }
        switch edge {
        case .leading: return .leading
        case .trailing: return .trailing
        case nil: return []
        }
    }
}

private struct DashboardPageView: View {
    @Environment(HAStateStore.self) private var stateStore
    @Environment(HAConnectionSettings.self) private var connectionSettings
    @Environment(HomeAssistantService.self) private var homeAssistantService
    @Environment(DashboardConfiguration.self) private var dashboardConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dashboardID: UUID
    let rail: DashboardRailLayout
    let toolbarAddRequest: DashboardToolbarAddRequest?
    @Binding var isEditingDashboard: Bool
    let topScrollStateChanged: (Bool) -> Void
    @State private var addSheetMode: DashboardAddItemMode?
    @State private var iconPickerContext: DashboardIconPickerContext?
    @State private var itemEditorReference: DashboardItemReference?
    @State private var selectedEntityDetailDestination: EntityDetailDestination?
    @State private var renamingHeaderID: UUID?
    @State private var renamingDisplayItemID: UUID?
    @State private var headerTitleDraft = ""
    @State private var displayTitleDraft = ""
    @State private var cameraRefreshGeneration = 0
    @State private var highlightedDashboardItemID: UUID?
    @State private var pendingScrollDashboardItemID: UUID?
    @State private var isConfirmingSuggestedSetup = false
    @State private var gridDragState = DashboardEditDragState()
    @State private var gridDragCleanupTask: Task<Void, Never>?
    @State private var chipDragState = DashboardEditDragState()
    @State private var chipDragCleanupTask: Task<Void, Never>?
    @Namespace private var cardTransitionNamespace
    @Namespace private var summaryTransitionNamespace
    
    var body: some View {
        let visibleItemsSnapshot = visibleDashboardItems

        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.xLarge) {
                    if !hasHomeAssistantSession {
                        EmptyView()
                    } else if !stateStore.hasLoadedInitialSnapshot && visibleItemsSnapshot.isEmpty {
                        if showsInitialSnapshotFailure {
                            DashboardInitialSyncView(
                                connectionStatus: homeAssistantService.connectionStatus,
                                errorMessage: homeAssistantService.lastErrorMessage,
                                reconnect: {
                                    Task { await homeAssistantService.connectIfPossible(settings: connectionSettings) }
                                }
                            )
                        } else {
                            DashboardRestoringSnapshotView()
                        }
                    } else if !stateStore.hasEntities && visibleItemsSnapshot.isEmpty {
                        EmptyDashboardCard()
                    } else if visibleItemsSnapshot.isEmpty {
                        DashboardEmptyStateView(
                            suggestedSetupActionTitle: dashboardConfiguration.setupState(for: dashboardID) == .notChosen
                                ? "Use Suggested Setup"
                                : "Restore Suggested Setup",
                            addToDashboard: {
                                addSheetMode = .items
                            },
                            useSuggestedSetup: {
                                requestSuggestedSetup()
                            }
                        )
                    } else {
                        configuredDashboardSection(visibleItems: visibleItemsSnapshot)
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(rail.edges, rail.inset)
                .padding(.vertical, AppSpacing.xLarge)
            }
            .refreshable {
                await homeAssistantService.refreshOrReconnect(settings: connectionSettings)
                cameraRefreshGeneration += 1
            }
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, isScrolledFromTop in
                topScrollStateChanged(isScrolledFromTop)
            }
            .sheet(item: $addSheetMode) { mode in
                DashboardAddItemView(
                    dashboardID: dashboardID,
                    initialMode: mode,
                    onAddItem: dashboardItemWasAdded
                )
            }
            .sheet(item: $iconPickerContext) { context in
                DashboardIconPickerView(
                    defaultSystemName: context.defaultSystemName,
                    selectedSystemName: context.selectedSystemName,
                    recommendation: context.recommendation,
                    onSelectionChange: { iconName in
                        dashboardConfiguration.setIconNameOverride(
                            iconName,
                            for: DashboardItemReference(dashboardID: dashboardID, itemID: context.id)
                        )
                    }
                )
            }
            .sheet(item: $itemEditorReference) { reference in
                DashboardItemEditorView(reference: reference)
            }
            .navigationDestination(item: $selectedEntityDetailDestination) { destination in
                EntityDetailDestinationView(destination: destination)
                    .navigationTransition(.zoom(
                        sourceID: destination.transitionSourceID ?? destination.id,
                        in: cardTransitionNamespace
                    ))
            }
            .alert("Rename Header", isPresented: isRenamingHeader) {
                TextField("Header Title", text: $headerTitleDraft)

                Button("Cancel", role: .cancel) {
                    renamingHeaderID = nil
                    headerTitleDraft = ""
                }

                Button("Save", role: .confirm) {
                    saveHeaderRename()
                }
            }
            .alert("Dashboard Name", isPresented: isRenamingDisplayItem) {
                TextField("Display Name", text: $displayTitleDraft)

                Button("Cancel", role: .cancel) {
                    renamingDisplayItemID = nil
                    displayTitleDraft = ""
                }

                Button("Reset Name", role: .destructive) {
                    resetEntityRename()
                }

                Button("Save", role: .confirm) {
                    saveEntityRename()
                }
            }
            .confirmationDialog(
                "Replace Dashboard?",
                isPresented: $isConfirmingSuggestedSetup,
                titleVisibility: .visible
            ) {
                Button("Use Suggested Setup", role: .destructive) {
                    applySuggestedSetup()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This replaces the cards currently saved to this dashboard.")
            }
            .onChange(of: isEditingDashboard) { _, isEditing in
                if !isEditing {
                    endDashboardGridDrag()
                    endDashboardChipDrag()
                }
            }
            .onChange(of: toolbarAddRequest) { _, request in
                guard request?.dashboardID == dashboardID else { return }
                addSheetMode = .items
            }
            .onChange(of: pendingScrollDashboardItemID) { _, itemID in
                scrollToDashboardItem(itemID, scrollProxy: scrollProxy)
            }
        }
    }

    private var hasHomeAssistantSession: Bool {
        connectionSettings.hasServerURL && homeAssistantService.authState.isSignedIn
    }

    private var showsInitialSnapshotFailure: Bool {
        guard case .failed = homeAssistantService.connectionStatus else {
            return false
        }

        return homeAssistantService.hasCompletedInitialCacheLoad
            && !homeAssistantService.isLoadingCachedStates
    }
    
    private var visibleDashboardItems: [DashboardItemConfiguration] {
        dashboardConfiguration.visibleItems(dashboardID: dashboardID)
    }

    private var visibleDashboardGridItemIDs: [UUID] {
        visibleDashboardItems.compactMap { item in
            item.role == .chip ? nil : item.id
        }
    }

    private var activeDashboardGridItemIDs: [UUID] {
        gridDragState.previewItemIDs ?? visibleDashboardGridItemIDs
    }

    private var visibleDashboardChipItemIDs: [UUID] {
        visibleDashboardItems.compactMap { item in
            item.role == .chip ? item.id : nil
        }
    }

    private var activeDashboardChipItemIDs: [UUID] {
        chipDragState.previewItemIDs ?? visibleDashboardChipItemIDs
    }

    private func requestSuggestedSetup() {
        if dashboardConfiguration.items(for: dashboardID).isEmpty {
            applySuggestedSetup()
        } else {
            isConfirmingSuggestedSetup = true
        }
    }

    private func applySuggestedSetup() {
        let applied = dashboardConfiguration.applySuggestedSetup(
            using: stateStore.dashboardSuggestionCandidates(),
            to: dashboardID
        )
        if !applied {
            addSheetMode = .items
        }
    }

    private var isRenamingHeader: Binding<Bool> {
        Binding(
            get: { renamingHeaderID != nil },
            set: { isPresented in
                if !isPresented {
                    renamingHeaderID = nil
                    headerTitleDraft = ""
                }
            }
        )
    }

    private var isRenamingDisplayItem: Binding<Bool> {
        Binding(
            get: { renamingDisplayItemID != nil },
            set: { isPresented in
                if !isPresented {
                    renamingDisplayItemID = nil
                    displayTitleDraft = ""
                }
            }
        )
    }

    private func addHeaderAndRename() {
        let title = "New Section"
        let itemID = dashboardConfiguration.addHeader(title: title, to: dashboardID)
        dashboardItemWasAdded(itemID)
        headerTitleDraft = title
        renamingHeaderID = itemID
    }

    private func dashboardItemWasAdded(_ itemID: UUID) {
        highlightedDashboardItemID = itemID
        pendingScrollDashboardItemID = itemID

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_600))
            if highlightedDashboardItemID == itemID {
                highlightedDashboardItemID = nil
            }
        }
    }

    private func scrollToDashboardItem(_ itemID: UUID?, scrollProxy: ScrollViewProxy) {
        guard let itemID else {
            return
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
                scrollProxy.scrollTo(dashboardScrollID(for: itemID), anchor: .center)
            }
            pendingScrollDashboardItemID = nil
        }
    }

    private func dashboardScrollID(for itemID: UUID) -> String {
        switch dashboardConfiguration.itemRole(
            for: DashboardItemReference(dashboardID: dashboardID, itemID: itemID)
        ) {
        case .heading:
            "header-\(itemID)"
        case .card:
            "card-\(itemID)"
        case .chip, nil:
            "chip-\(itemID)"
        }
    }

    private func beginRenamingHeader(_ item: DashboardItemConfiguration) {
        headerTitleDraft = item.resolvedTitle
        renamingHeaderID = item.id
    }

    private func beginRenamingChip(_ item: DashboardChipItem) {
        displayTitleDraft = item.displayNameOverride ?? defaultChipTitle(for: item)
        renamingDisplayItemID = item.id
    }

    private func saveHeaderRename() {
        guard let renamingHeaderID else {
            return
        }

        dashboardConfiguration.renameHeader(
            DashboardItemReference(dashboardID: dashboardID, itemID: renamingHeaderID),
            title: headerTitleDraft
        )
        self.renamingHeaderID = nil
        headerTitleDraft = ""
    }

    private func saveEntityRename() {
        guard let renamingDisplayItemID else {
            return
        }

        dashboardConfiguration.renameDisplayItem(
            DashboardItemReference(dashboardID: dashboardID, itemID: renamingDisplayItemID),
            displayNameOverride: displayTitleDraft
        )
        self.renamingDisplayItemID = nil
        displayTitleDraft = ""
    }

    private func resetEntityRename() {
        guard let renamingDisplayItemID else {
            return
        }

        dashboardConfiguration.renameDisplayItem(
            DashboardItemReference(dashboardID: dashboardID, itemID: renamingDisplayItemID),
            displayNameOverride: nil
        )
        self.renamingDisplayItemID = nil
        displayTitleDraft = ""
    }
    
    private func configuredDashboardSection(visibleItems: [DashboardItemConfiguration]) -> some View {
        let layoutItems = DashboardLayoutItemBuilder.makeItems(from: visibleItems)
        let chipItems: [DashboardChipItem] = layoutItems.compactMap { item in
            guard case .chip(let chipItem) = item.kind else { return nil }
            return chipItem
        }
        let gridItems: [DashboardLayoutItem] = layoutItems.filter { item in
            guard case .chip = item.kind else { return true }
            return false
        }
        let renderedGridItems = orderedGridItems(gridItems)

        return DashboardSection(isEmpty: visibleItems.isEmpty) {
            VStack(alignment: .leading, spacing: AppSpacing.large) {
                if !chipItems.isEmpty {
                    dashboardChipSummaryRow(items: chipItems)
                }

                if !gridItems.isEmpty {
                    CardGrid {
                        ForEach(renderedGridItems) { item in
                            switch item.kind {
                            case .header(let configurationItem):
                                dashboardHeader(configurationItem)
                                    .cardGridSpan(item.layoutMetadata)
                            case .card(let cardItem):
                                dashboardCard(cardItem)
                                    .cardGridSpan(item.layoutMetadata)
                            case .chip:
                                EmptyView()
                            }
                        }
                    }
                    .coordinateSpace(name: DashboardGridCoordinateSpace.name)
                    .overlay(alignment: .topLeading) {
                        if let draggedGridItem = draggedGridItem(from: gridItems) {
                            dashboardGridDragPreview(draggedGridItem)
                        }
                    }
                    .onPreferenceChange(DashboardGridItemFramePreferenceKey.self) { frames in
                        gridDragState.itemFrames = frames
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: activeDashboardGridItemIDs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func orderedGridItems(_ gridItems: [DashboardLayoutItem]) -> [DashboardLayoutItem] {
        guard let previewGridItemIDs = gridDragState.previewItemIDs else {
            return gridItems
        }

        let itemsByID = Dictionary(uniqueKeysWithValues: gridItems.map { ($0.configurationItemID, $0) })
        let previewItems = previewGridItemIDs.compactMap { itemsByID[$0] }
        let previewIDSet = Set(previewGridItemIDs)
        let remainingItems = gridItems.filter { !previewIDSet.contains($0.configurationItemID) }
        return previewItems + remainingItems
    }

    private func orderedChipItems(_ chipItems: [DashboardChipItem]) -> [DashboardChipItem] {
        guard let previewChipItemIDs = chipDragState.previewItemIDs else {
            return chipItems
        }

        let itemsByID = Dictionary(uniqueKeysWithValues: chipItems.map { ($0.id, $0) })
        let previewItems = previewChipItemIDs.compactMap { itemsByID[$0] }
        let previewIDSet = Set(previewChipItemIDs)
        let remainingItems = chipItems.filter { !previewIDSet.contains($0.id) }
        return previewItems + remainingItems
    }

    private func draggedGridItem(from gridItems: [DashboardLayoutItem]) -> DashboardLayoutItem? {
        guard let draggingGridItemID = gridDragState.draggingItemID else {
            return nil
        }

        return gridItems.first { $0.configurationItemID == draggingGridItemID }
    }

    private func draggedChipItem(from chipItems: [DashboardChipItem]) -> DashboardChipItem? {
        guard let draggingChipItemID = chipDragState.draggingItemID else {
            return nil
        }

        return chipItems.first { $0.id == draggingChipItemID }
    }

    private func dashboardChipSummaryRow(items: [DashboardChipItem]) -> some View {
        let renderedChipItems = orderedChipItems(items)
        let summaryWorkspace = stateStore.dashboardSummaryWorkspace()
        let railPeek = isEditingDashboard ? 0 : rail.inset

        return ScrollView(.horizontal) {
            HStack(alignment: .center, spacing: AppSpacing.small) {
                ForEach(renderedChipItems) { chipItem in
                    dashboardChip(chipItem, summaryWorkspace: summaryWorkspace)
                }
            }
            .padding(.horizontal, AppSpacing.large)
            // The viewport can extend behind the rail, but the scroll endpoints stay clear of it.
            .padding(rail.edges, railPeek)
            .coordinateSpace(name: DashboardChipCoordinateSpace.name)
            .overlay(alignment: .topLeading) {
                if let draggedChipItem = draggedChipItem(from: items) {
                    dashboardChipDragPreview(draggedChipItem)
                }
            }
            .onPreferenceChange(DashboardChipItemFramePreferenceKey.self) { frames in
                chipDragState.itemFrames = frames
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: activeDashboardChipItemIDs)
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -AppSpacing.large)
        .padding(rail.edges, -railPeek)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func dashboardHeader(_ item: DashboardItemConfiguration) -> some View {
        if isEditingDashboard {
            editableDashboardGridItem(
                id: item.id,
                editAccessibilityLabel: "Edit \(item.resolvedTitle)"
            ) {
                DashboardHeaderCardView(title: item.resolvedTitle)
                    .frame(maxWidth: .infinity)
            } editMenuContent: {
                headerEditMenuContent(for: item)
            }
        } else {
            DashboardHeaderCardView(title: item.resolvedTitle)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .dashboardHighlightBorder(isHighlighted: highlightedDashboardItemID == item.id)
                .contextMenu {
                    headerEditMenuContent(for: item)
                }
        }
    }
    
    @ViewBuilder
    private func dashboardCard(_ item: DashboardCardItem) -> some View {
        if isEditingDashboard {
            editableDashboardGridItem(
                id: item.id,
                editAccessibilityLabel: "Edit \(dashboardCardEditTitle(for: item))"
            ) {
                DashboardCardView(
                    entityID: item.entityID,
                    size: item.size,
                    presentationKind: item.presentationKind,
                    displayNameOverride: currentCardDisplayNameOverride(for: item),
                    iconNameOverride: item.iconNameOverride,
                    gaugeZoneConfiguration: item.gaugeZoneConfiguration,
                    chartRange: item.chartConfiguration.range,
                    cameraRefreshGeneration: cameraRefreshGeneration,
                    isEditing: true,
                    usesPreviewProfilePicture: usesSyntheticPersonPicture
                )
                .frame(maxWidth: .infinity)
            } editMenuContent: {
                cardEditMenuContent(for: item)
            }
        } else {
            DashboardCardView(
                entityID: item.entityID,
                size: item.size,
                presentationKind: item.presentationKind,
                displayNameOverride: currentCardDisplayNameOverride(for: item),
                iconNameOverride: item.iconNameOverride,
                gaugeZoneConfiguration: item.gaugeZoneConfiguration,
                chartRange: item.chartConfiguration.range,
                cameraRefreshGeneration: cameraRefreshGeneration,
                usesPreviewProfilePicture: usesSyntheticPersonPicture,
                detailDestination: EntityDetailDestination(
                    entityID: item.entityID,
                    surfaceContext: .home,
                    dashboardItemReference: DashboardItemReference(
                        dashboardID: dashboardID,
                        itemID: item.id
                    ),
                    transitionSourceID: cardTransitionID(for: item)
                ),
                openDetails: { destination in
                    selectedEntityDetailDestination = destination
                }
            )
            .frame(maxWidth: .infinity)
            .dashboardHighlightBorder(isHighlighted: highlightedDashboardItemID == item.id)
            .matchedTransitionSource(id: cardTransitionID(for: item), in: cardTransitionNamespace)
            .contextMenu {
                cardEditMenuContent(for: item)
            }
        }
    }

    private func editableDashboardGridItem<Content: View, MenuContent: View>(
        id itemID: UUID,
        editAccessibilityLabel: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder editMenuContent: @escaping () -> MenuContent
    ) -> some View {
        let isDragging = gridDragState.draggingItemID == itemID
        return content()
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .dashboardGridItemFrame(id: itemID)
            .dashboardHighlightBorder(isHighlighted: highlightedDashboardItemID == itemID)
            .opacity(isDragging ? 0 : 1)
            .dashboardLongPressDragSurface(
                isEnabled: gridDragState.draggingItemID.map { $0 == itemID } ?? true,
                autoScrollAxes: .vertical,
                onChanged: { translation in
                    updateDashboardGridDrag(itemID: itemID, translation: translation)
                },
                onEnded: { translation in
                    finishDashboardGridDrag(itemID: itemID, translation: translation)
                },
                onCancelled: {
                    endDashboardGridDrag()
                }
            )
            .dashboardEditAffordance(
                isVisible: !isDragging,
                accessibilityLabel: editAccessibilityLabel,
                menuContent: editMenuContent
            )
            .transaction { transaction in
                transaction.animation = nil
            }
    }

    @ViewBuilder
    private func dashboardGridDragPreview(_ item: DashboardLayoutItem) -> some View {
        if let dragStartFrame = gridDragState.dragStartFrame {
            dashboardGridPreviewContent(for: item)
                .frame(width: dragStartFrame.width, height: dragStartFrame.height)
                .scaleEffect(gridDragScale)
                .offset(
                    x: dragStartFrame.minX + gridDragState.activeTranslation.width,
                    y: dragStartFrame.minY + gridDragState.activeTranslation.height
                )
                .shadow(
                    color: Color.black.opacity(gridDragShadowOpacity),
                    radius: reduceMotion ? 0 : 16,
                    x: 0,
                    y: reduceMotion ? 0 : 8
                )
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: gridDragState.phase)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
        }
    }

    private var gridDragScale: CGFloat {
        guard !reduceMotion else { return 1 }
        return gridDragState.phase == .dragging ? 1.035 : 1
    }

    private var gridDragShadowOpacity: Double {
        guard !reduceMotion else { return 0 }
        return gridDragState.phase == .dragging ? 0.18 : 0.04
    }

    @ViewBuilder
    private func dashboardGridPreviewContent(for item: DashboardLayoutItem) -> some View {
        switch item.kind {
        case .header(let configurationItem):
            DashboardHeaderCardView(title: configurationItem.resolvedTitle)
                .frame(maxWidth: .infinity)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.16), lineWidth: 0.5)
                }
        case .card(let cardItem):
            DashboardCardView(
                entityID: cardItem.entityID,
                size: cardItem.size,
                presentationKind: cardItem.presentationKind,
                displayNameOverride: currentCardDisplayNameOverride(for: cardItem),
                iconNameOverride: cardItem.iconNameOverride,
                gaugeZoneConfiguration: cardItem.gaugeZoneConfiguration,
                chartRange: cardItem.chartConfiguration.range,
                cameraRefreshGeneration: cameraRefreshGeneration,
                isEditing: true,
                usesPreviewProfilePicture: usesSyntheticPersonPicture
            )
            .frame(maxWidth: .infinity)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
            )
        case .chip:
            EmptyView()
        }
    }

    private func updateDashboardGridDrag(itemID: UUID, translation: CGSize) {
        if gridDragState.draggingItemID != itemID {
            gridDragCleanupTask?.cancel()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                gridDragState.beginDragging(
                    itemID: itemID,
                    itemIDs: visibleDashboardGridItemIDs,
                    frame: gridDragState.itemFrames[itemID]
                )
            }
            HapticFeedback.impact(.light)
        }

        withTransaction(Transaction(animation: nil)) {
            gridDragState.activeTranslation = translation
        }

        let targetItemID = dashboardGridInsertionTargetID(
            for: itemID,
            translation: translation,
            sourceFrame: gridDragState.dragStartFrame
        )

        let baseItemIDs = gridDragState.dragStartItemIDs.isEmpty ? visibleDashboardGridItemIDs : gridDragState.dragStartItemIDs
        let updatedPreviewItemIDs = reorderedGridItemIDs(
            moving: itemID,
            before: targetItemID,
            in: baseItemIDs
        )

        guard updatedPreviewItemIDs != gridDragState.previewItemIDs else {
            return
        }

        withAnimation(.snappy(duration: 0.18)) {
            gridDragState.previewItemIDs = updatedPreviewItemIDs
        }
    }

    private func dashboardGridInsertionTargetID(
        for movingItemID: UUID,
        translation: CGSize,
        sourceFrame: CGRect?
    ) -> UUID? {
        guard let movingFrame = sourceFrame ?? gridDragState.itemFrames[movingItemID] else {
            return nil
        }

        let dragCenter = CGPoint(
            x: movingFrame.midX + translation.width,
            y: movingFrame.midY + translation.height
        )
        let candidates = activeDashboardGridItemIDs.compactMap { itemID -> (id: UUID, frame: CGRect)? in
            guard itemID != movingItemID,
                  let frame = gridDragState.itemFrames[itemID] else {
                return nil
            }

            return (itemID, frame)
        }
        .sorted { lhs, rhs in
            if abs(lhs.frame.minY - rhs.frame.minY) > 1 {
                return lhs.frame.minY < rhs.frame.minY
            }

            return lhs.frame.minX < rhs.frame.minX
        }

        for candidate in candidates {
            if dragCenter.y < candidate.frame.midY ||
                (dragCenter.y < candidate.frame.maxY && dragCenter.x < candidate.frame.midX) {
                return candidate.id
            }
        }

        return nil
    }

    private func reorderedGridItemIDs(
        moving movingItemID: UUID,
        before targetItemID: UUID?,
        in itemIDs: [UUID]
    ) -> [UUID] {
        let orderedItemIDs = itemIDs.reduce(into: [UUID]()) { partialResult, itemID in
            if !partialResult.contains(itemID) {
                partialResult.append(itemID)
            }
        }
        guard orderedItemIDs.contains(movingItemID),
              targetItemID != movingItemID,
              targetItemID.map(orderedItemIDs.contains) ?? true else {
            return orderedItemIDs
        }

        var updatedItemIDs = orderedItemIDs.filter { $0 != movingItemID }
        let insertionIndex = targetItemID
            .flatMap { updatedItemIDs.firstIndex(of: $0) }
            ?? updatedItemIDs.count
        updatedItemIDs.insert(movingItemID, at: insertionIndex)
        return updatedItemIDs
    }

    private func finishDashboardGridDrag(itemID: UUID, translation: CGSize) {
        let targetItemID = dashboardGridInsertionTargetID(
            for: itemID,
            translation: translation,
            sourceFrame: gridDragState.dragStartFrame
        )
        let visibleItemIDs = gridDragState.dragStartItemIDs.isEmpty ? visibleDashboardGridItemIDs : gridDragState.dragStartItemIDs

        let dropTranslation = dashboardGridDropTranslation(
            for: itemID,
            fallback: translation
        )

        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            gridDragState.activeTranslation = dropTranslation
            gridDragState.phase = .dropping
            dashboardConfiguration.moveVisibleGridItem(
                DashboardItemReference(dashboardID: dashboardID, itemID: itemID),
                before: targetItemID,
                visibleGridItemIDs: visibleItemIDs
            )
        }

        HapticFeedback.selection()
        scheduleDashboardGridDragCleanup()
    }

    private func endDashboardGridDrag() {
        gridDragCleanupTask?.cancel()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
            gridDragState.reset()
        }
    }

    private func dashboardGridDropTranslation(
        for itemID: UUID,
        fallback translation: CGSize
    ) -> CGSize {
        guard let dragStartFrame = gridDragState.dragStartFrame,
              let targetFrame = gridDragState.itemFrames[itemID] else {
            return translation
        }

        return CGSize(
            width: targetFrame.minX - dragStartFrame.minX,
            height: targetFrame.minY - dragStartFrame.minY
        )
    }

    private func scheduleDashboardGridDragCleanup() {
        gridDragCleanupTask?.cancel()
        gridDragCleanupTask = Task { @MainActor in
            try? await Task.sleep(
                for: reduceMotion
                    ? DashboardDragTiming.reducedMotionCleanupDelay
                    : DashboardDragTiming.cleanupDelay
            )
            guard !Task.isCancelled else { return }
            gridDragState.reset()
        }
    }

    @ViewBuilder
    private func dashboardChipDragPreview(_ item: DashboardChipItem) -> some View {
        let summaryWorkspace = stateStore.dashboardSummaryWorkspace()

        if let dragStartChipFrame = chipDragState.dragStartFrame,
           let presentation = chipPresentation(for: item, summaryWorkspace: summaryWorkspace) {
            DashboardChipView(
                presentation: presentation,
                usesPreviewProfilePicture: usesSyntheticPersonPicture
            )
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .frame(width: dragStartChipFrame.width, height: dragStartChipFrame.height)
                .scaleEffect(chipDragScale)
                .offset(
                    x: dragStartChipFrame.minX + chipDragState.activeTranslation.width,
                    y: dragStartChipFrame.minY
                )
                .shadow(
                    color: Color.black.opacity(chipDragShadowOpacity),
                    radius: reduceMotion ? 0 : 10,
                    x: 0,
                    y: reduceMotion ? 0 : 5
                )
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: chipDragState.phase)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
        }
    }

    private var chipDragScale: CGFloat {
        guard !reduceMotion else { return 1 }
        return chipDragState.phase == .dragging ? 1.04 : 1
    }

    private var chipDragShadowOpacity: Double {
        guard !reduceMotion else { return 0 }
        return chipDragState.phase == .dragging ? 0.14 : 0.03
    }

    private func updateDashboardChipDrag(itemID: UUID, translation: CGSize) {
        if chipDragState.draggingItemID != itemID {
            chipDragCleanupTask?.cancel()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                chipDragState.beginDragging(
                    itemID: itemID,
                    itemIDs: visibleDashboardChipItemIDs,
                    frame: chipDragState.itemFrames[itemID]
                )
            }
            HapticFeedback.impact(.light)
        }

        withTransaction(Transaction(animation: nil)) {
            chipDragState.activeTranslation = CGSize(width: translation.width, height: 0)
        }

        let targetItemID = dashboardChipInsertionTargetID(
            for: itemID,
            translation: chipDragState.activeTranslation,
            sourceFrame: chipDragState.dragStartFrame
        )

        let baseItemIDs = chipDragState.dragStartItemIDs.isEmpty ? visibleDashboardChipItemIDs : chipDragState.dragStartItemIDs
        let updatedPreviewItemIDs = reorderedGridItemIDs(
            moving: itemID,
            before: targetItemID,
            in: baseItemIDs
        )

        guard updatedPreviewItemIDs != chipDragState.previewItemIDs else {
            return
        }

        withAnimation(.snappy(duration: 0.18)) {
            chipDragState.previewItemIDs = updatedPreviewItemIDs
        }
    }

    private func dashboardChipInsertionTargetID(
        for movingItemID: UUID,
        translation: CGSize,
        sourceFrame: CGRect?
    ) -> UUID? {
        guard let movingFrame = sourceFrame ?? chipDragState.itemFrames[movingItemID] else {
            return nil
        }

        let dragCenterX = movingFrame.midX + translation.width
        let candidates = activeDashboardChipItemIDs.compactMap { itemID -> (id: UUID, frame: CGRect)? in
            guard itemID != movingItemID,
                  let frame = chipDragState.itemFrames[itemID] else {
                return nil
            }

            return (itemID, frame)
        }
        .sorted { lhs, rhs in
            lhs.frame.minX < rhs.frame.minX
        }

        for candidate in candidates where dragCenterX < candidate.frame.midX {
            return candidate.id
        }

        return nil
    }

    private func finishDashboardChipDrag(itemID: UUID, translation: CGSize) {
        let horizontalTranslation = CGSize(width: translation.width, height: 0)
        let targetItemID = dashboardChipInsertionTargetID(
            for: itemID,
            translation: horizontalTranslation,
            sourceFrame: chipDragState.dragStartFrame
        )
        let visibleItemIDs = chipDragState.dragStartItemIDs.isEmpty ? visibleDashboardChipItemIDs : chipDragState.dragStartItemIDs

        let dropTranslation = dashboardChipDropTranslation(
            for: itemID,
            fallback: horizontalTranslation
        )

        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            chipDragState.activeTranslation = dropTranslation
            chipDragState.phase = .dropping
            dashboardConfiguration.moveVisibleChipItem(
                DashboardItemReference(dashboardID: dashboardID, itemID: itemID),
                before: targetItemID,
                visibleChipItemIDs: visibleItemIDs
            )
        }

        HapticFeedback.selection()
        scheduleDashboardChipDragCleanup()
    }

    private func endDashboardChipDrag() {
        chipDragCleanupTask?.cancel()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
            chipDragState.reset()
        }
    }

    private func dashboardChipDropTranslation(
        for itemID: UUID,
        fallback translation: CGSize
    ) -> CGSize {
        guard let dragStartChipFrame = chipDragState.dragStartFrame,
              let targetFrame = chipDragState.itemFrames[itemID] else {
            return translation
        }

        return CGSize(width: targetFrame.minX - dragStartChipFrame.minX, height: 0)
    }

    private func scheduleDashboardChipDragCleanup() {
        chipDragCleanupTask?.cancel()
        chipDragCleanupTask = Task { @MainActor in
            try? await Task.sleep(
                for: reduceMotion
                    ? DashboardDragTiming.reducedMotionCleanupDelay
                    : DashboardDragTiming.cleanupDelay
            )
            guard !Task.isCancelled else { return }
            chipDragState.reset()
        }
    }

    @ViewBuilder
    private func dashboardChip(
        _ item: DashboardChipItem,
        summaryWorkspace: DashboardSummaryWorkspace
    ) -> some View {
        let presentation = chipPresentation(for: item, summaryWorkspace: summaryWorkspace)

        if let presentation {
            if isEditingDashboard {
                editableDashboardChip(item: item, presentation: presentation)
            } else {
                switch item.source {
                case .summary:
                    if let summaryKind = item.summaryKind {
                        NavigationLink {
                            DashboardSummaryView(
                                kind: summaryKind,
                                titleOverride: item.displayNameOverride,
                                iconNameOverride: item.iconNameOverride
                            )
                            .navigationTransition(.zoom(sourceID: summaryTransitionID(for: item), in: summaryTransitionNamespace))
                        } label: {
                            DashboardChipView(
                                presentation: presentation,
                                usesPreviewProfilePicture: usesSyntheticPersonPicture
                            )
                                .matchedTransitionSource(id: summaryTransitionID(for: item), in: summaryTransitionNamespace)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            chipEditMenuContent(for: item)
                        }
                    }
                case .entity:
                    Button {
                        guard let entityID = item.entityID,
                              stateStore.entityBox(for: entityID) != nil else { return }
                        selectedEntityDetailDestination = EntityDetailDestination(
                            entityID: entityID,
                            surfaceContext: .home,
                            dashboardItemReference: DashboardItemReference(
                                dashboardID: dashboardID,
                                itemID: item.id
                            ),
                            transitionSourceID: entityChipTransitionID(for: item)
                        )
                    } label: {
                        DashboardChipView(
                            presentation: presentation,
                            usesPreviewProfilePicture: usesSyntheticPersonPicture
                        )
                            .matchedTransitionSource(
                                id: entityChipTransitionID(for: item),
                                in: cardTransitionNamespace
                            )
                    }
                    .buttonStyle(.plain)
                        .contextMenu {
                            chipEditMenuContent(for: item)
                        }
                }
            }
        }
    }

    private func editableDashboardChip(
        item: DashboardChipItem,
        presentation: DashboardChipPresentation
    ) -> some View {
        let isDragging = chipDragState.draggingItemID == item.id
        return DashboardChipView(
            presentation: presentation,
            usesPreviewProfilePicture: usesSyntheticPersonPicture
        )
            .contentShape(Capsule())
            .dashboardChipItemFrame(id: item.id)
            .opacity(isDragging ? 0 : 1)
            .dashboardLongPressDragSurface(
                isEnabled: chipDragState.draggingItemID.map { $0 == item.id } ?? true,
                autoScrollAxes: .horizontal,
                onChanged: { translation in
                    updateDashboardChipDrag(itemID: item.id, translation: translation)
                },
                onEnded: { translation in
                    finishDashboardChipDrag(itemID: item.id, translation: translation)
                },
                onCancelled: {
                    endDashboardChipDrag()
                }
            )
            .dashboardChipEditAffordance(
                isVisible: !isDragging,
                accessibilityLabel: "Edit \(presentation.title)"
            ) {
                chipEditMenuContent(for: item)
            }
            .transaction { transaction in
                transaction.animation = nil
            }
    }

    private func summaryTransitionID(for item: DashboardChipItem) -> String {
        "dashboard-summary-\(item.id.uuidString)"
    }

    private func entityChipTransitionID(for item: DashboardChipItem) -> String {
        "dashboard-entity-chip-\(item.id.uuidString)"
    }

    private func cardTransitionID(for item: DashboardCardItem) -> String {
        "dashboard-card-\(item.id.uuidString)"
    }

    @ViewBuilder
    private func headerEditMenuContent(for item: DashboardItemConfiguration) -> some View {
        Button {
            beginRenamingHeader(item)
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Divider()

        Button(role: .destructive) {
            dashboardConfiguration.removeItem(
                for: DashboardItemReference(dashboardID: dashboardID, itemID: item.id)
            )
        } label: {
            Label("Remove Header", systemImage: "minus.circle")
        }
    }

    @ViewBuilder
    private func cardEditMenuContent(for item: DashboardCardItem) -> some View {
        Button {
            itemEditorReference = DashboardItemReference(
                dashboardID: dashboardID,
                itemID: item.id
            )
        } label: {
            Label("Edit Card", systemImage: "slider.horizontal.3")
        }

        Divider()

        Button(role: .destructive) {
            dashboardConfiguration.removeItem(
                for: DashboardItemReference(dashboardID: dashboardID, itemID: item.id)
            )
        } label: {
            Label("Remove Card", systemImage: "minus.circle")
        }
    }

    @ViewBuilder
    private func chipEditMenuContent(for item: DashboardChipItem) -> some View {
        switch item.source {
        case .entity:
            Button {
                itemEditorReference = DashboardItemReference(
                    dashboardID: dashboardID,
                    itemID: item.id
                )
            } label: {
                Label("Edit Chip", systemImage: "slider.horizontal.3")
            }

        case .summary:
            Button {
                beginRenamingChip(item)
            } label: {
                Label("Rename Chip", systemImage: "pencil")
            }

            Button {
                presentIconPicker(for: item)
            } label: {
                Label("Change Icon", systemImage: "circle.grid.2x2")
            }
        }

        Divider()

        Button(role: .destructive) {
            dashboardConfiguration.removeItem(
                for: DashboardItemReference(dashboardID: dashboardID, itemID: item.id)
            )
        } label: {
            Label("Remove Chip", systemImage: "minus.circle")
        }
    }

    private func presentIconPicker(for item: DashboardChipItem) {
        switch item.source {
        case .summary:
            guard let summaryKind = item.summaryKind else { return }
            iconPickerContext = DashboardIconPickerContext(
                id: item.id,
                defaultSystemName: summaryKind.systemImage,
                selectedSystemName: item.iconNameOverride,
                recommendation: .summary(summaryKind)
            )
        case .entity:
            guard let entityID = item.entityID else { return }
            let entity = stateStore.entity(for: entityID)
            iconPickerContext = DashboardIconPickerContext(
                id: item.id,
                defaultSystemName: entity?.iconName ?? "square.grid.2x2",
                selectedSystemName: item.iconNameOverride,
                recommendation: .domain(entity?.domain ?? EntityDomain(entityID: entityID))
            )
        }
    }

    private func currentCardDisplayNameOverride(for item: DashboardCardItem) -> String? {
        item.displayNameOverride
    }

    private func dashboardCardEditTitle(for item: DashboardCardItem) -> String {
        currentCardDisplayNameOverride(for: item)
            ?? stateStore.entity(for: item.entityID)?.displayName
            ?? "Card"
    }

    private func chipPresentation(
        for item: DashboardChipItem,
        summaryWorkspace: DashboardSummaryWorkspace
    ) -> DashboardChipPresentation? {
        switch item.source {
        case .summary:
            guard let summaryKind = item.summaryKind else { return nil }
            return DashboardSummaryProvider.makeSummary(
                kind: summaryKind,
                workspace: summaryWorkspace,
                titleOverride: item.displayNameOverride,
                iconNameOverride: item.iconNameOverride
            )
        case .entity:
            guard let entityID = item.entityID else {
                return nil
            }

            let entityBox = stateStore.entityBox(for: entityID)
                ?? HAEntityState.dashboardUnavailable(entityID: entityID)
            return DashboardSummaryProvider.makeEntityChip(
                entityBox: entityBox,
                titleOverride: item.displayNameOverride,
                iconNameOverride: item.iconNameOverride
            )
        }
    }

    private func defaultChipTitle(for item: DashboardChipItem) -> String {
        switch item.source {
        case .summary:
            item.summaryKind?.title ?? "Chip"
        case .entity:
            item.entityID.flatMap { entityID in
                stateStore.entity(for: entityID)?.displayName
            } ?? "Chip"
        }
    }

    private var usesSyntheticPersonPicture: Bool {
        #if DEBUG
        RuntimeEnvironment.previewScreen == .home
        #else
        false
        #endif
    }
    
}

#if DEBUG
#Preview {
    NavigationStack {
        DashboardView()
    }
    .withPreviewEnvironment(.dashboardPagingSample)
}
#endif
