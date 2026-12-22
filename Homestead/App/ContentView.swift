import SwiftUI

struct ContentView: View {
    @Environment(HAStateStore.self) private var stateStore
    @Environment(HAConnectionSettings.self) private var connectionSettings
    @Environment(HomeAssistantService.self) private var homeAssistantService
    @Environment(HomesteadICloudSyncService.self) private var iCloudSyncService
    @Environment(HomesteadSetupCoordinator.self) private var setupCoordinator
    @Environment(DashboardConfiguration.self) private var dashboardConfiguration
    @Environment(ActionConfirmationSettings.self) private var actionConfirmationSettings
    @Environment(HomesteadAppearanceSettings.self) private var appearanceSettings
    @Environment(HomesteadTabSettings.self) private var tabSettings
    @Environment(NativeNotificationService.self) private var nativeNotificationService
    @Environment(HomesteadEntitlementStore.self) private var entitlementStore
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("homestead.notificationSetupPromptHandled") private var hasHandledNotificationSetupPrompt = false
    private enum MainTab: Hashable { case home, areas, browse }

    @State private var activeMainTab: MainTab?
    @State private var browseSearchPresented = false
    @State private var presentedAppSheet: AppSheetDestination?
    @State private var isShowingNotificationSetupPrompt = false
    @State private var widgetEntityDestination: WidgetEntityDestination?
    @State private var notificationWebDestination: NotificationWebDestination?
    @State private var widgetLinkErrorMessage: String?
    @State private var isCompletingOnboardingSignIn = false
    @State private var onboardingSuccessFeedback = 0

    var body: some View {
        let chrome = AppChromePresentation.make(
            hasServerURL: connectionSettings.hasServerURL,
            authState: homeAssistantService.authState,
            connectionStatus: homeAssistantService.connectionStatus,
            dataFreshness: homeAssistantService.dataFreshness,
            serviceFeedback: homeAssistantService.serviceFeedback,
            suppressTransientConnectionHealth: homeAssistantService.suppressesTransientConnectionHealth
        )
        let onboarding = HomeAssistantOnboardingPresentation.make(
            hasServerURL: connectionSettings.hasServerURL,
            hasKnownSession: homeAssistantService.hasKnownSession || homeAssistantService.hasCompletedInitialCacheLoad,
            authState: homeAssistantService.authState,
            connectionStatus: homeAssistantService.connectionStatus,
            serviceError: homeAssistantService.lastErrorMessage,
            storageError: connectionSettings.authStorageErrorMessage
        )
        let hasSignedInSession = connectionSettings.hasServerURL && homeAssistantService.hasKnownSession
        let shouldShowICloudRestore: Bool = {
            guard case .restoreAvailable = iCloudSyncService.bootstrapState else {
                return false
            }

            return !hasSignedInSession
        }()

        Group {
            if shouldShowICloudRestore,
               case .restoreAvailable(let summary) = iCloudSyncService.bootstrapState {
                ICloudSetupRestoreView(
                    summary: summary,
                    restore: restoreFromICloud,
                    setUpAnotherHome: setUpAnotherHome
                )
            } else if setupCoordinator.phase != .ready, !hasSignedInSession {
                LaunchContinuityView()
            } else if onboarding.shouldShow {
                HomeAssistantOnboardingView(
                    authState: homeAssistantService.authState,
                    connectionStatus: homeAssistantService.connectionStatus,
                    serviceError: homeAssistantService.lastErrorMessage,
                    storageError: connectionSettings.authStorageErrorMessage,
                    signIn: {
                        isCompletingOnboardingSignIn = true
                        Task {
                            await homeAssistantService.signInWithHomeAssistant(settings: connectionSettings)
                        }
                    }
                )
            } else {
                mainTabs(chrome: chrome)
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .environment(
            \.openSettings,
            OpenSettingsAction { route in
                presentedAppSheet = .settings(route)
            }
        )
        .sensoryFeedback(.success, trigger: onboardingSuccessFeedback)
        .onChange(of: homeAssistantService.authState) { _, newState in
            if isCompletingOnboardingSignIn, newState.isSignedIn {
                onboardingSuccessFeedback += 1
                isCompletingOnboardingSignIn = false
            } else if case .refreshFailed = newState {
                isCompletingOnboardingSignIn = false
            } else if newState == .signedOut {
                isCompletingOnboardingSignIn = false
            }
        }
        .sheet(item: $presentedAppSheet) { destination in
            switch destination {
            case .settings(let initialRoute):
                SettingsSheet(initialRoute: initialRoute) {
                    presentedAppSheet = nil
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .accentColor(Color(appearanceSettings.appColor.uiColor))
                .preferredColorScheme(settingsSheetColorScheme)
            }
        }
        .sheet(item: $widgetEntityDestination) { destination in
            if let entityBox = stateStore.entityBox(for: destination.entityID) {
                NavigationStack {
                    EntityDetailSheet(entityBox: entityBox)
                }
            } else {
                ContentUnavailableView(
                    "Entity Unavailable",
                    systemImage: "questionmark.circle",
                    description: Text(destination.entityID)
                )
            }
        }
        .alert("Finish Notification Setup", isPresented: $isShowingNotificationSetupPrompt) {
            Button("Not Now", role: .cancel) {
                hasHandledNotificationSetupPrompt = true
            }

            Button("Allow Notifications") {
                hasHandledNotificationSetupPrompt = true
                Task { await nativeNotificationService.requestAuthorization() }
            }
        } message: {
            Text("Homestead can show alerts sent by Home Assistant on this device.")
        }
        .alert(
            "Widget Unavailable",
            isPresented: Binding(
                get: { widgetLinkErrorMessage != nil },
                set: { if !$0 { widgetLinkErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                widgetLinkErrorMessage = nil
            }
        } message: {
            Text(widgetLinkErrorMessage ?? "")
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                guard setupCoordinator.phase == .ready || hasSignedInSession else { return }
                homeAssistantService.applicationWillEnterForeground()
                Task {
                    await entitlementStore.refreshEntitlements()
                    await homeAssistantService.resume(settings: connectionSettings)
                }
            case .background:
                homeAssistantService.applicationDidEnterBackground()
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onOpenURL { url in
            if HomesteadWidgetDeepLink.isPlusURL(url) {
                presentedAppSheet = .settings(.plus)
                return
            }
            guard let reference = HomesteadWidgetDeepLink.entityReference(from: url) else {
                if HomesteadWidgetDeepLink.entityID(from: url) != nil {
                    widgetLinkErrorMessage = "This beta widget configuration needs to be recreated so it can select a Home Assistant server."
                }
                return
            }
            Task {
                if reference.profileID != connectionSettings.activeProfileID {
                    let didSwitch = await homeAssistantService.switchActiveProfile(
                        to: reference.profileID,
                        settings: connectionSettings,
                        dashboardConfiguration: dashboardConfiguration
                    )
                    guard didSwitch else {
                        widgetLinkErrorMessage = "The Home Assistant server configured for this widget is no longer available."
                        return
                    }
                }
                widgetEntityDestination = WidgetEntityDestination(entityID: reference.entityID)
            }
        }
        .onChange(of: homeAssistantService.entityRenames, initial: true) { _, renames in
            guard homeAssistantService.registryIdentitySource == "profile-" + connectionSettings.activeProfileID.uuidString.lowercased() else { return }
            for rename in renames {
                dashboardConfiguration.applyEntityRenames([rename.oldEntityID: rename.newEntityID], profileID: connectionSettings.activeProfileID)
            }
            homeAssistantService.acknowledgeEntityRenames(Set(renames.map(\.id)))
        }
        .onChange(of: homeAssistantService.registryIdentities, initial: true) { _, identities in
            guard homeAssistantService.registryIdentitySource == "profile-" + connectionSettings.activeProfileID.uuidString.lowercased() else { return }
            dashboardConfiguration.reconcileRegistryIdentities(identities, profileID: connectionSettings.activeProfileID)
        }
        .sheet(item: $notificationWebDestination) { destination in
            HomeAssistantSafariView(url: destination.url)
        }
        .task(id: nativeNotificationService.pendingInteractions.first?.id) {
            guard let interaction = nativeNotificationService.pendingInteractions.first else { return }
            await handleNotificationInteraction(interaction)
        }
        .onChange(of: homeAssistantService.serviceFeedback?.id) { _, _ in
            playServiceFeedbackHaptic()
        }
        .onChange(of: connectionSettings.hasServerURL) { hadServerURL, hasServerURL in
            if hadServerURL, !hasServerURL {
                presentedAppSheet = nil
            }
        }
        .onChange(of: notificationSetupPromptEvaluationID) { _, _ in
            presentNotificationSetupPromptIfNeeded()
        }
        .onChange(of: nativeNotificationService.remoteRegistrationState) { _, state in
            guard state.isRegistered else { return }
            Task {
                await homeAssistantService.refreshMobileAppPushRegistrationIfNeeded(settings: connectionSettings)
            }
        }
        .task(id: notificationSetupRefreshTaskID) {
            await refreshNotificationSetupStatusIfNeeded()
        }
        .task(id: homeAssistantService.serviceFeedback?.id) {
            guard let feedback = homeAssistantService.serviceFeedback else {
                return
            }

            try? await Task.sleep(for: feedback.displayDuration)
            homeAssistantService.clearServiceFeedback(id: feedback.id)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: chrome.statusAccessoryState)
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay {
            if homeAssistantService.isSwitchingServer {
                ServerSwitchingOverlay(serverName: connectionSettings.activeProfile.resolvedDisplayName)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(!homeAssistantService.isSwitchingServer)
    }

    private func restoreFromICloud() {
        Task {
            await setupCoordinator.restoreAndSignIn(
                iCloud: iCloudSyncService,
                connectionSettings: connectionSettings,
                dashboardConfiguration: dashboardConfiguration,
                actionConfirmationSettings: actionConfirmationSettings,
                appearanceSettings: appearanceSettings,
                homeAssistantService: homeAssistantService
            )
        }
    }

    private var settingsSheetColorScheme: ColorScheme {
        switch appearanceSettings.appearanceMode {
        case .system:
            systemColorScheme
        case .light:
            .light
        case .dark:
            .dark
        }
    }

    private func setUpAnotherHome() {
        Task {
            await setupCoordinator.setUpAnotherHome(
                iCloud: iCloudSyncService,
                connectionSettings: connectionSettings,
                homeAssistantService: homeAssistantService
            )
        }
    }

    private func mainTabs(chrome: AppChromePresentation) -> some View {
        TabView(selection: Binding(
            get: { activeMainTab ?? (tabSettings.primaryTab == .home ? .home : .areas) },
            set: { nextTab in
                guard activeMainTab != nextTab else { return }
                activeMainTab = nextTab
                browseSearchPresented = nextTab == .browse
            }
        )) {
            if tabSettings.primaryTab == .home {
                Tab("Home", systemImage: "house.fill", value: MainTab.home) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        DashboardView()
                    }
                }

                Tab("Areas", systemImage: "square.split.bottomrightquarter", value: MainTab.areas) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        AreasView()
                    }
                }
            } else {
                Tab("Areas", systemImage: "square.split.bottomrightquarter", value: MainTab.areas) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        AreasView()
                    }
                }

                Tab("Home", systemImage: "house.fill", value: MainTab.home) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        DashboardView()
                    }
                }
            }

            if #available(iOS 27.0, *) {
                Tab("Browse", systemImage: "magnifyingglass", value: MainTab.browse, role: .prominent) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        DevicesView(searchPresented: $browseSearchPresented)
                    }
                }
            } else {
                Tab("Browse", systemImage: "magnifyingglass", value: MainTab.browse, role: .search) {
                    tabContent(statusAccessoryState: chrome.statusAccessoryState) {
                        DevicesView(searchPresented: $browseSearchPresented)
                    }
                }
            }
        }
        .id(connectionSettings.activeProfileID)
        .onChange(of: connectionSettings.activeProfileID) { _, _ in
            activeMainTab = nil
            browseSearchPresented = false
        }
    }

    private func tabContent<Content: View>(
        statusAccessoryState: AppStatusAccessoryState?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack {
            content()
        }
        .safeAreaInset(edge: .bottom, spacing: AppSpacing.small) {
            if let statusAccessoryState {
                AppStatusAccessory(state: statusAccessoryState) {
                    Task {
                        await homeAssistantService.refreshOrReconnect(settings: connectionSettings)
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(.bottom, AppSpacing.small)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func playServiceFeedbackHaptic() {
        guard let feedback = homeAssistantService.serviceFeedback else {
            return
        }

        HapticFeedback.notification(for: feedback.style)
    }

    @MainActor
    private func handleNotificationInteraction(_ interaction: NotificationInteraction) async {
        defer { nativeNotificationService.finishInteraction(id: interaction.id) }
        guard let profileID = homeAssistantService.notificationOrigin(interaction, settings: connectionSettings) else {
            // Old ordinary pushes without origin still open the app; never guess an action/link server.
            if interaction.action != nil || interaction.url != nil || interaction.entityID != nil {
                widgetLinkErrorMessage = "The Home Assistant server for this notification is no longer available."
            }
            return
        }
        guard !Task.isCancelled else { return }
        if profileID != connectionSettings.activeProfileID {
            guard await homeAssistantService.switchActiveProfile(to: profileID, settings: connectionSettings,
                dashboardConfiguration: dashboardConfiguration) else { return }
        }
        guard !Task.isCancelled, profileID == connectionSettings.activeProfileID,
              connectionSettings.profiles.contains(where: { $0.id == profileID }) else { return }
        if let link = interaction.url {
            switch NotificationLinkDestination.resolve(link, baseURL: connectionSettings.externalURL.isEmpty
                ? connectionSettings.baseURL : connectionSettings.externalURL) {
            case .entity(let entityID): widgetEntityDestination = WidgetEntityDestination(entityID: entityID)
            case .web(let url): notificationWebDestination = NotificationWebDestination(url: url)
            case nil: widgetLinkErrorMessage = "This notification link could not be opened."
            }
        } else if let entityID = interaction.entityID {
            widgetEntityDestination = WidgetEntityDestination(entityID: entityID)
        }
    }

    private var notificationSetupPromptEvaluationID: String {
        let onboarding = HomeAssistantOnboardingPresentation.make(
            hasServerURL: connectionSettings.hasServerURL,
            authState: homeAssistantService.authState,
            connectionStatus: homeAssistantService.connectionStatus,
            serviceError: homeAssistantService.lastErrorMessage,
            storageError: connectionSettings.authStorageErrorMessage
        )

        return [
            connectionSettings.hasServerURL.description,
            homeAssistantService.authState.title,
            mobileAppRegistrationPromptID,
            nativeNotificationService.status.authorizationStatus.promptID,
            hasHandledNotificationSetupPrompt.description,
            (presentedAppSheet != nil).description,
            onboarding.shouldShow.description
        ].joined(separator: "|")
    }

    private var notificationSetupRefreshTaskID: String {
        [
            connectionSettings.hasServerURL.description,
            homeAssistantService.authState.title,
            mobileAppRegistrationPromptID,
            nativeNotificationService.status.authorizationStatus.promptID,
            hasHandledNotificationSetupPrompt.description
        ].joined(separator: "|")
    }

    private var mobileAppRegistrationPromptID: String {
        switch homeAssistantService.mobileAppRegistrationState {
        case .unregistered:
            "unregistered"
        case .registering:
            "registering"
        case .registered(let summary):
            "registered-\(summary.registeredAt.timeIntervalSince1970)"
        case .failed(let message):
            "failed-\(message)"
        }
    }

    private func refreshNotificationSetupStatusIfNeeded() async {
        guard CompanionNotificationSetupPromptPresentation.shouldRefreshNotificationStatus(
            hasServerURL: connectionSettings.hasServerURL,
            authState: homeAssistantService.authState,
            mobileAppRegistrationState: homeAssistantService.mobileAppRegistrationState,
            notificationStatus: nativeNotificationService.status.authorizationStatus,
            hasHandledPrompt: hasHandledNotificationSetupPrompt
        ) else {
            presentNotificationSetupPromptIfNeeded()
            return
        }

        await nativeNotificationService.refreshAuthorizationStatus()
        presentNotificationSetupPromptIfNeeded()
    }

    private func presentNotificationSetupPromptIfNeeded() {
        let onboarding = HomeAssistantOnboardingPresentation.make(
            hasServerURL: connectionSettings.hasServerURL,
            authState: homeAssistantService.authState,
            connectionStatus: homeAssistantService.connectionStatus,
            serviceError: homeAssistantService.lastErrorMessage,
            storageError: connectionSettings.authStorageErrorMessage
        )

        guard CompanionNotificationSetupPromptPresentation.shouldShow(
            hasServerURL: connectionSettings.hasServerURL,
            authState: homeAssistantService.authState,
            mobileAppRegistrationState: homeAssistantService.mobileAppRegistrationState,
            notificationStatus: nativeNotificationService.status.authorizationStatus,
            hasHandledPrompt: hasHandledNotificationSetupPrompt,
            isShowingSettings: presentedAppSheet != nil || onboarding.shouldShow
        ) else {
            return
        }

        isShowingNotificationSetupPrompt = true
    }

}

private enum AppSheetDestination: Identifiable {
    case settings(SettingsRoute?)

    var id: String {
        switch self {
        case .settings(.dashboards):
            "settings-dashboards"
        case .settings(.plus):
            "settings-plus"
        case .settings(nil):
            "settings"
        }
    }
}

private struct SettingsSheet: View {
    let initialRoute: SettingsRoute?
    let close: () -> Void

    @ViewBuilder
    var body: some View {
        switch initialRoute {
        case .dashboards:
            NavigationStack {
                DashboardSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(action: close) {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("Close Dashboards")
                        }
                    }
            }
        case .plus:
            HomesteadPlusSheet()
        case nil:
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: close) {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("Close Settings")
                        }
                    }
            }
        }
    }
}

private struct WidgetEntityDestination: Identifiable {
    let entityID: String

    var id: String { entityID }
}

private extension NativeNotificationAuthorizationStatus {
    var promptID: String {
        switch self {
        case .unknown:
            "unknown"
        case .notDetermined:
            "notDetermined"
        case .denied:
            "denied"
        case .authorized:
            "authorized"
        case .provisional:
            "provisional"
        case .ephemeral:
            "ephemeral"
        }
    }
}

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue = OpenSettingsAction { _ in }
}

struct OpenSettingsAction {
    private let action: (SettingsRoute?) -> Void

    init(action: @escaping (SettingsRoute?) -> Void) {
        self.action = action
    }

    func callAsFunction(_ route: SettingsRoute? = nil) {
        action(route)
    }
}

extension EnvironmentValues {
    var openSettings: OpenSettingsAction {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }

}

struct SettingsAccountButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HomeAssistantAvatarContent { image in
            if let image {
                settingsButton {
                    image
                        .resizable()
                        .scaledToFit()
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .padding(-6)
                }
                .buttonStyle(.plain)
            } else {
                settingsButton {
                    Image(systemName: "person.crop.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.primary, .clear)
                        .scaleEffect(1.5)
                }
            }
        }
    }

    private func settingsButton<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Button {
            openSettings()
        } label: {
            label()
                .accessibilityHidden(true)
        }
        .accessibilityLabel("Settings")
    }
}

private struct ServerSwitchingOverlay: View {
    let serverName: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()

            VStack(spacing: AppSpacing.medium) {
                ProgressView()
                Text("Switching to \(serverName)")
                    .font(.headline)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LaunchContinuityView: View {
    var body: some View {
        Color("LaunchBackground")
            .ignoresSafeArea()
    }
}

// MARK: - Preview
#if DEBUG
#Preview("Sample Data") {
    ContentView()
        .withPreviewEnvironment(.dashboardPagingSample)
}

#Preview("Live Home Assistant") {
    if let dependencies = PreviewDependencies.liveHomeAssistant {
        ContentView()
            .withPreviewEnvironment(dependencies)
            .task {
                await dependencies.homeAssistantService.refreshAuthState()
                await dependencies.homeAssistantService.connectIfPossible(
                    settings: dependencies.connectionSettings
                )
            }
    } else {
        MissingLivePreviewCredentialsView()
    }
}
#endif

private struct NotificationWebDestination: Identifiable {
    let url: URL
    var id: URL { url }
}
