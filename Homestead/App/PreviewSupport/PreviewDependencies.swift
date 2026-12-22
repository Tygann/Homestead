#if DEBUG
import CryptoKit
import SwiftUI

@MainActor
struct PreviewDependencies {
    let stateStore: HAStateStore
    let connectionSettings: HAConnectionSettings
    let homeAssistantService: HomeAssistantService
    let nativeNotificationService: NativeNotificationService
    let nativePermissionService: NativePermissionService
    let dashboardConfiguration: DashboardConfiguration
    let actionConfirmationSettings: ActionConfirmationSettings
    let appearanceSettings: HomesteadAppearanceSettings
    let tabSettings: HomesteadTabSettings
    let iCloudSyncService: HomesteadICloudSyncService

    static var sample: PreviewDependencies {
        makeSample()
    }

    static var dashboardPagingSample: PreviewDependencies {
        if ["app-store", "app-store-areas", "app-store-history"].contains(RuntimeEnvironment.dashboardCardReferenceState) {
            return appStoreDashboardSample
        }
        let dependencies = dashboardSample(pageCount: 3)
        if RuntimeEnvironment.dashboardCardReferenceState == "resize" {
            let contacts = (1...40).map { index in
                HAEntityDTO(
                    entityID: "binary_sensor.preview_window_\(index)",
                    state: "off",
                    attributes: ["friendly_name": .string("Window \(index)"), "device_class": .string("window")],
                    lastUpdated: .now
                )
            }
            dependencies.stateStore.applySnapshot(PreviewData.entities + contacts)
        }
        let screenshotAreas: [(id: String, name: String, entityIDs: [String])] = [
            ("living-room", "Living Room", [
                "light.living_room_lamps",
                "sensor.living_room_humidity",
                "media_player.living_room",
                "scene.movie_night"
            ]),
            ("kitchen", "Kitchen", [
                "light.kitchen_pendants",
                "script.good_morning"
            ]),
            ("primary-bedroom", "Primary Bedroom", [
                "light.bedroom",
                "fan.bedroom"
            ]),
            ("entryway", "Entryway", [
                "binary_sensor.front_door",
                "lock.front_door",
                "sensor.front_door_battery",
                "alarm_control_panel.home"
            ]),
            ("downstairs", "Downstairs", [
                "climate.downstairs",
                "vacuum.downstairs",
                "cover.primary_shades"
            ]),
            ("outdoors", "Outdoors", [
                "camera.driveway",
                "weather.home"
            ])
        ]
        let areaIDByEntityID = Dictionary(
            uniqueKeysWithValues: screenshotAreas.flatMap { area in
                area.entityIDs.map { ($0, area.id) }
            }
        )
        dependencies.stateStore.applyRegistryMetadata(
            entities: dependencies.stateStore.allEntityBoxes().map { entityBox in
                HAEntityRegistryDisplayDTO(
                    entityID: entityBox.entityID,
                    deviceID: nil,
                    areaID: areaIDByEntityID[entityBox.entityID] ?? "utility-room",
                    originalName: entityBox.homeEntity.displayName
                )
            },
            devices: [],
            areas: screenshotAreas.map { area in
                HAAreaRegistryDTO(id: area.id, name: area.name)
            } + [HAAreaRegistryDTO(id: "utility-room", name: "Utility Room")]
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("person.alex"),
            presentation: .chip
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("person.alex"),
            presentation: .card(.status(layout: .mini))
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("light.bedroom"),
            presentation: .card(.control(layout: .mini))
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("light.kitchen_pendants"),
            presentation: .card(.status(layout: .mini))
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("scene.movie_night"),
            presentation: .card(.action(layout: .mini))
        )
        if ["app-store", "resize"].contains(RuntimeEnvironment.dashboardCardReferenceState) {
            // Curate screenshot content without the repeated tiles used to exercise paging.
            let cards: [(String, DashboardCardConfiguration)] = [
                ("sensor.living_room_humidity", .circularGauge(layout: .square)),
                ("sensor.hallway_temperature", .chart(layout: .square)),
                ("media_player.living_room", .media(layout: .wide)),
                ("vacuum.downstairs", .control(layout: .square)),
                ("sensor.front_door_battery", .barGauge(layout: .square)),
                ("alarm_control_panel.home", .alarm(layout: .wide)),
                ("select.house_mode", .control(layout: .square)),
                ("script.good_morning", .action(layout: .square))
            ]
            for (entityID, card) in cards {
                _ = dependencies.dashboardConfiguration.add(
                    source: .entity(entityID),
                    presentation: .card(card)
                )
            }
        } else {
            for index in 0..<8 {
                let entityID = index.isMultiple(of: 2) ? "light.bedroom" : "light.kitchen"
                _ = dependencies.dashboardConfiguration.add(
                    source: .entity(entityID),
                    presentation: .card(.control(layout: .square))
                )
            }
        }
        if RuntimeEnvironment.dashboardCardReferenceState == "resize" {
            _ = dependencies.dashboardConfiguration.add(source: .summary(.security), presentation: .chip)
        }
        return dependencies
    }

    private static var appStoreDashboardSample: PreviewDependencies {
        let isHistory = RuntimeEnvironment.dashboardCardReferenceState == "app-store-history"
        let dependencies = makeSample(
            entityOverrides: [
                HAEntityDTO(entityID: "climate.downstairs", state: "heat_cool", attributes: [
                    "friendly_name": .string("Thermostat"), "current_temperature": .number(72),
                    "supported_features": .number(2),
                    "target_temp_low": .number(68), "target_temp_high": .number(74),
                    "temperature_unit": .string("°F"), "min_temp": .number(50),
                    "max_temp": .number(90), "target_temp_step": .number(1),
                    "hvac_modes": .array([.string("off"), .string("heat"), .string("cool"), .string("heat_cool")])
                ]),
                HAEntityDTO(entityID: "alarm_control_panel.home", state: "disarmed", attributes: [
                    "friendly_name": .string("Home Alarm"), "supported_features": .number(55),
                    "code_arm_required": .bool(false)
                ]),
                HAEntityDTO(entityID: "light.living_room_lamps", state: "on", attributes: [
                    "friendly_name": .string("Office Light"), "brightness": .number(135),
                    "supported_color_modes": .array([.string("brightness")]), "color_mode": .string("brightness")
                ]),
                HAEntityDTO(entityID: "sensor.living_room_humidity", state: "52", attributes: [
                    "friendly_name": .string("Humidity"), "device_class": .string("humidity"),
                    "unit_of_measurement": .string("%")
                ]),
                HAEntityDTO(entityID: "sensor.preview_living_room_temperature", state: "72.7", attributes: [
                    "friendly_name": .string("Living Room Temperature"), "device_class": .string("temperature"),
                    "unit_of_measurement": .string("°F"), "display_precision": .number(1)
                ]),
                HAEntityDTO(entityID: "binary_sensor.preview_garage_entry", state: "off", attributes: [
                    "friendly_name": .string("Garage Entry"), "device_class": .string("door")
                ]),
                HAEntityDTO(entityID: "binary_sensor.preview_entryway", state: "off", attributes: [
                    "friendly_name": .string("Entryway"), "device_class": .string("motion")
                ]),
                HAEntityDTO(entityID: "binary_sensor.preview_garage", state: "off", attributes: [
                    "friendly_name": .string("Garage"), "device_class": .string("motion")
                ]),
                HAEntityDTO(entityID: "binary_sensor.preview_driveway", state: "on", attributes: [
                    "friendly_name": .string("Driveway"), "device_class": .string("motion")
                ])
            ].filter { isHistory || $0.entityID != "sensor.preview_living_room_temperature" },
            serviceRegistry: HAServiceRegistry(domains: [
                "climate": ["set_temperature"],
                "lock": ["lock", "unlock"],
                "light": ["turn_on", "turn_off"],
                "alarm_control_panel": ["alarm_disarm", "alarm_arm_home", "alarm_arm_away"]
            ].mapValues { services in
                Dictionary(uniqueKeysWithValues: services.map { ($0, HAServiceDescription()) })
            }),
            httpClient: PreviewEntityDetailHTTPClient(state: .loaded)
        )
        if RuntimeEnvironment.dashboardCardReferenceState == "app-store-areas" {
            applyAppStoreAreas(to: dependencies)
        }
        let dashboard = dependencies.dashboardConfiguration
        for item in dashboard.items { dashboard.removeItem(id: item.id) }
        for summary: DashboardSummaryKind in [.climate, .lights, .security, .media] {
            _ = dashboard.add(source: .summary(summary), presentation: .chip)
        }
        let cards: [(String, DashboardCardConfiguration)] = [
            ("climate.downstairs", .control(layout: .row)),
            ("alarm_control_panel.home", .alarm(layout: .row)),
            ("lock.front_door", .control(layout: .square)),
            ("light.living_room_lamps", .control(layout: .square)),
            ("sensor.living_room_humidity", .circularGauge(layout: .square)),
            (isHistory ? "sensor.preview_living_room_temperature" : "sensor.living_room_humidity", .chart(layout: .square)),
            ("binary_sensor.preview_garage_entry", .status(layout: .mini)),
            ("binary_sensor.preview_entryway", .status(layout: .mini)),
            ("binary_sensor.preview_garage", .status(layout: .mini)),
            ("binary_sensor.preview_driveway", .status(layout: .mini))
        ]
        for (entity, card) in cards {
            let id = dashboard.add(source: .entity(entity), presentation: .card(card))
            if case .circularGauge = card, let id {
                dashboard.renameDisplayItem(id: id, displayNameOverride: "Living Room Humidity")
                dashboard.setGaugeZoneConfiguration(
                    GaugeZoneConfiguration(lowerBound: 0, upperBound: 100, boundaries: [28, 39, 63, 75],
                                           colors: [.red, .orange, .green, .orange, .red]), forItemID: id
                )
            }
        }
        return dependencies
    }

    private static func applyAppStoreAreas(to dependencies: PreviewDependencies) {
        let rooms: [(String, String, String, String, [String])] = [
            ("kids-room", "Kids’ Room", "mdi:teddy-bear", "upstairs", ["light.bedroom"]),
            ("landing", "Landing", "mdi:stairs", "upstairs", ["sensor.hallway_temperature"]),
            ("office", "Office", "mdi:desk", "upstairs", ["light.living_room_lamps"]),
            ("primary", "Primary Bedroom", "mdi:bed-king", "upstairs", ["fan.bedroom", "cover.primary_shades"]),
            ("living", "Living Room", "mdi:sofa", "downstairs", ["media_player.living_room", "sensor.living_room_humidity"]),
            ("dining", "Dining Room", "mdi:table-chair", "downstairs", ["light.kitchen_pendants"]),
            ("entry", "Entryway", "mdi:door", "downstairs", ["lock.front_door", "binary_sensor.preview_entryway"]),
            ("garage", "Garage", "mdi:garage", "downstairs", ["binary_sensor.preview_garage", "binary_sensor.preview_garage_entry"])
        ]
        let mapping = Dictionary(uniqueKeysWithValues: rooms.flatMap { room in room.4.map { ($0, room.0) } })
        dependencies.stateStore.applyRegistryMetadata(
            entities: dependencies.stateStore.allEntityBoxes().map { entity in
                HAEntityRegistryDisplayDTO(entityID: entity.entityID, deviceID: nil, areaID: mapping[entity.entityID],
                                           originalName: entity.homeEntity.displayName)
            },
            devices: [],
            areas: rooms.map { HAAreaRegistryDTO(id: $0.0, name: $0.1, icon: $0.2, floorID: $0.3) },
            floors: [HAFloorRegistryDTO(id: "upstairs", name: "Upstairs", level: 2),
                     HAFloorRegistryDTO(id: "downstairs", name: "Downstairs", level: 1)]
        )
    }

    static func dashboardSample(
        pageCount: Int,
        disablesLastDashboard: Bool = false,
        selectedPageIndex: Int = 0
    ) -> PreviewDependencies {
        let dependencies = makeSample(
            httpClient: ["app-store", "resize"].contains(RuntimeEnvironment.dashboardCardReferenceState)
                ? PreviewEntityDetailHTTPClient(
                    state: .loaded,
                    includesResizeActivity: RuntimeEnvironment.dashboardCardReferenceState == "resize"
                )
                : nil
        )
        guard pageCount > 1 else { return dependencies }

        let climateDashboardID = dependencies.dashboardConfiguration.createDashboard(named: "Climate")
        dependencies.dashboardConfiguration.setDashboardDisplayTitle(
            id: climateDashboardID,
            title: "Climate"
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("climate.downstairs"),
            presentation: .card(.control(layout: .wide)),
            to: climateDashboardID
        )
        _ = dependencies.dashboardConfiguration.add(
            source: .entity("sensor.hallway_temperature"),
            presentation: .card(.chart(layout: .wide)),
            to: climateDashboardID
        )

        if pageCount > 2 {
            let emptyDashboardID = dependencies.dashboardConfiguration.createDashboard(named: "Quiet Room")
            dependencies.dashboardConfiguration.setDashboardDisplayTitle(
                id: emptyDashboardID,
                title: "Quiet Room"
            )
        }

        if pageCount > 3 {
            let additionalNames = ["Energy", "Security", "Media", "Upstairs", "Outdoors"]
            for index in 3..<pageCount {
                let name = additionalNames[(index - 3) % additionalNames.count]
                let dashboardID = dependencies.dashboardConfiguration.createDashboard(named: name)
                dependencies.dashboardConfiguration.setDashboardDisplayTitle(
                    id: dashboardID,
                    title: name
                )
            }
        }

        let enabledDashboards = dependencies.dashboardConfiguration.enabledDashboards
        if disablesLastDashboard, let lastDashboardID = enabledDashboards.last?.id {
            _ = dependencies.dashboardConfiguration.setDashboardEnabled(false, id: lastDashboardID)
        }

        let visibleDashboards = dependencies.dashboardConfiguration.enabledDashboards
        if visibleDashboards.indices.contains(selectedPageIndex) {
            _ = dependencies.dashboardConfiguration.selectDashboard(
                id: visibleDashboards[selectedPageIndex].id
            )
        }

        return dependencies
    }

    static func settingsSample(_ scenario: PreviewSettingsScenario) -> PreviewDependencies {
        let isDegraded = scenario == .degraded
        let base = makeSample(
            dataFreshness: isDegraded
                ? .cached(Date(timeIntervalSince1970: 1_753_200_000))
                : .live(Date(timeIntervalSince1970: 1_753_286_400)),
            connectionStatus: isDegraded
                ? .failed("Preview connection failure")
                : .connected
        )

        base.connectionSettings.internalURL = "http://homeassistant.local:8123"
        base.connectionSettings.externalURL = "https://ha.example.com"
        if isDegraded {
            base.connectionSettings.baseURL = "https://configured.example.com"
        }

        let config = HAConfigDTO(
            version: "2026.7.3",
            locationName: "Lake House",
            timeZone: "America/Chicago",
            internalURL: "http://homeassistant.local:8123",
            externalURL: "https://ha.example.com",
            state: "RUNNING",
            configSource: "storage",
            unitSystem: nil
        )
        let serverConfiguration = HAServerConfigurationSnapshot(
            dto: config,
            loadedAt: Date(timeIntervalSince1970: 1_753_286_400)
        )
        let serverEnvironment = HAServerEnvironmentSnapshot(
            config: config,
            supervisorInfo: HASupervisorInfoDTO(version: "2026.07.3"),
            operatingSystemInfo: HAOperatingSystemInfoDTO(version: "18.1")
        )
        let registrationInfo = HAMobileAppRegistrationInfo(
            serverIdentifier: "preview",
            deviceID: "preview-device",
            appVersion: "1.0",
            deviceName: "Homestead • iPhone",
            webhookID: "preview-webhook",
            supportsCloudPushNotifications: true,
            registeredAt: Date(timeIntervalSince1970: 1_752_600_000)
        )
        base.homeAssistantService.applySettingsPreviewState(
            currentUserDisplayName: "Taylor",
            isNetworkAvailable: !isDegraded,
            mobileAppRegistrationState: isDegraded
                ? .failed("Registration needs to be restored.")
                : .registered(HAMobileAppRegistrationSummary(info: registrationInfo)),
            serverConfiguration: serverConfiguration,
            serverEnvironment: serverEnvironment,
            stateCacheMetadata: HAStateCacheMetadata(
                scopeIdentifier: "preview-settings",
                savedAt: Date(timeIntervalSince1970: 1_753_286_400),
                entityCount: 1_093,
                entityRegistryCount: 1_204,
                deviceRegistryCount: 214,
                areaRegistryCount: 18,
                floorRegistryCount: 3
            ),
            activeRouteSummary: HAConnectionRouteSummary(
                route: .externalURL,
                baseURLString: "https://ha.example.com"
            )
        )

        let permissionStatus: NativePermissionStatusSnapshot = switch scenario {
        case .healthy, .degraded, .permissionsAllowed:
            .previewAllowed
        case .permissionsNotRequested:
            NativePermissionStatusSnapshot(
                location: .notDetermined,
                localNetwork: .managedBySystem
            )
        case .permissionsDenied:
            NativePermissionStatusSnapshot(
                location: .denied,
                localNetwork: .managedBySystem
            )
        }
        let nativePermissionService = NativePermissionService(
            client: PreviewNativePermissionClient(status: permissionStatus)
        )

        return PreviewDependencies(
            stateStore: base.stateStore,
            connectionSettings: base.connectionSettings,
            homeAssistantService: base.homeAssistantService,
            nativeNotificationService: base.nativeNotificationService,
            nativePermissionService: nativePermissionService,
            dashboardConfiguration: base.dashboardConfiguration,
            actionConfirmationSettings: base.actionConfirmationSettings,
            appearanceSettings: base.appearanceSettings,
            tabSettings: base.tabSettings,
            iCloudSyncService: base.iCloudSyncService
        )
    }

    static func entityDetailSample(
        entityOverrides: [HAEntityDTO] = [],
        dataFreshness: HADataFreshness = .live(Date()),
        connectionStatus: HAConnectionStatus = .connected,
        serviceFeedback: HAServiceFeedback? = nil,
        pendingCommand: HAEntityPendingCommand? = nil,
        contentState: PreviewEntityDetailContentState = .loaded
    ) -> PreviewDependencies {
        makeSample(
            entityOverrides: entityOverrides,
            dataFreshness: dataFreshness,
            connectionStatus: connectionStatus,
            serviceFeedback: serviceFeedback,
            pendingCommand: pendingCommand,
            httpClient: PreviewEntityDetailHTTPClient(state: contentState)
        )
    }

    private static func makeSample(
        entityOverrides: [HAEntityDTO] = [],
        dataFreshness: HADataFreshness = .live(Date()),
        connectionStatus: HAConnectionStatus = .connected,
        serviceFeedback: HAServiceFeedback? = nil,
        pendingCommand: HAEntityPendingCommand? = nil,
        serviceRegistry: HAServiceRegistry? = nil,
        httpClient: (any HAHTTPClientProtocol)? = nil
    ) -> PreviewDependencies {
        let previewDefaults = UserDefaults.samplePreview
        let stateStore = HAStateStore()
        let overridesByID = Dictionary(uniqueKeysWithValues: entityOverrides.map { ($0.entityID, $0) })
        let baseEntities = PreviewData.entities.map { overridesByID[$0.entityID] ?? $0 }
        let baseEntityIDs = Set(baseEntities.map(\.entityID))
        let appendedOverrides = entityOverrides.filter { !baseEntityIDs.contains($0.entityID) }
        let entities = baseEntities + appendedOverrides
        stateStore.applyInitialStates(entities)
        if let pendingCommand {
            stateStore.setPendingCommand(pendingCommand)
        }
        let dashboardConfiguration = DashboardConfiguration(defaults: previewDefaults)
        let actionConfirmationSettings = ActionConfirmationSettings(defaults: previewDefaults)
        let tabSettings = HomesteadTabSettings(defaults: previewDefaults)
        let iCloudSyncService = HomesteadICloudSyncService(defaults: previewDefaults)
        _ = dashboardConfiguration.applySuggestedSetup(using: stateStore.dashboardSuggestionCandidates())

        // Marketing capture is a Debug preview, not a live Home Assistant session.
        let fixtureURL = ProcessInfo.processInfo.arguments.contains("--marketing-capture-fictional")
            ? "https://homestead-capture.invalid"
            : "http://homeassistant.local:8123"
        let credential = PreviewCredentialProvider.sampleCredential(
            baseURL: fixtureURL,
            accessToken: "preview-token"
        )
        let tokenStore = InMemoryHAOAuthTokenStore(credential: credential)
        let settings = HAConnectionSettings(
            baseURL: fixtureURL,
            defaults: previewDefaults,
            tokenStore: tokenStore
        )
        let appearanceSettings = HomesteadAppearanceSettings(
            profileID: settings.activeProfileID,
            defaults: previewDefaults
        )

        let nativeNotificationService = NativeNotificationService(
            client: PreviewNativeNotificationPermissionClient(status: .previewAuthorized)
        )
        let nativePermissionService = NativePermissionService(
            client: PreviewNativePermissionClient(status: .previewAllowed)
        )
        let service = HomeAssistantService(
            stateStore: stateStore,
            connectionStatus: connectionStatus,
            dataFreshness: dataFreshness,
            serviceFeedback: serviceFeedback,
            serviceRegistry: serviceRegistry ?? PreviewData.controlServices,
            authState: .signedIn(HAAuthSessionSummary(credential: credential)),
            httpClient: httpClient,
            mobileAppRegistrationStore: InMemoryHAMobileAppRegistrationStore(),
            pushRelayTokenStore: InMemoryPushRelayTokenStore(),
            nativeNotificationService: nativeNotificationService,
            authManager: HAOAuthManager(tokenStore: tokenStore),
            currentUserIsAdmin: true
        )

        return PreviewDependencies(
            stateStore: stateStore,
            connectionSettings: settings,
            homeAssistantService: service,
            nativeNotificationService: nativeNotificationService,
            nativePermissionService: nativePermissionService,
            dashboardConfiguration: dashboardConfiguration,
            actionConfirmationSettings: actionConfirmationSettings,
            appearanceSettings: appearanceSettings,
            tabSettings: tabSettings,
            iCloudSyncService: iCloudSyncService
        )
    }

    static var liveHomeAssistant: PreviewDependencies? {
        let previewDefaults = UserDefaults.livePreview
        let dashboardDefaults = LivePreviewDashboardPersistence.dashboardDefaults(fallback: previewDefaults)
        let stateStore = HAStateStore()
        let actionConfirmationSettings = ActionConfirmationSettings(defaults: previewDefaults)
        let tabSettings = HomesteadTabSettings(defaults: previewDefaults)
        let iCloudSyncService = HomesteadICloudSyncService(defaults: previewDefaults)

        let previewCredentials = PreviewCredentialProvider.liveCredentials()
        if !previewCredentials.isEmpty {
            let profiles = previewCredentials.map(\.profile)
            let profileStore = HAConnectionProfileStore(
                defaults: previewDefaults,
                legacyBaseURL: profiles[0].baseURL
            )
            profileStore.replaceForPreview(profiles)
            LivePreviewDashboardPersistence.prepare(
                legacyDefaults: previewDefaults,
                dashboardDefaults: dashboardDefaults,
                profileIDs: profiles.map { Optional($0.id) },
                backupData: LivePreviewDashboardPersistence.bundledBackupData()
            )
            let tokenStores = Dictionary(uniqueKeysWithValues: previewCredentials.map {
                ($0.profile.id, InMemoryHAOAuthTokenStore(credential: $0.credential))
            })
            let settings = HAConnectionSettings(
                defaults: previewDefaults,
                tokenStore: tokenStores[profileStore.activeProfileID],
                profileStore: profileStore
            )
            let dashboardConfiguration = DashboardConfiguration(
                defaults: dashboardDefaults,
                profileID: profileStore.activeProfileID
            )
            let appearanceSettings = HomesteadAppearanceSettings(
                profileID: profileStore.activeProfileID,
                defaults: previewDefaults
            )
            let activeCredential = previewCredentials.first {
                $0.profile.id == profileStore.activeProfileID
            }?.credential ?? previewCredentials[0].credential
            let nativeNotificationService = NativeNotificationService(
                client: PreviewNativeNotificationPermissionClient(status: .previewAuthorized)
            )
            let nativePermissionService = NativePermissionService(
                client: PreviewNativePermissionClient(status: .previewAllowed)
            )
            let service = HomeAssistantService(
                stateStore: stateStore,
                authState: .signedIn(HAAuthSessionSummary(credential: activeCredential)),
                mobileAppRegistrationStore: InMemoryHAMobileAppRegistrationStore(),
                mobileAppDeviceIDStore: InMemoryHAMobileAppDeviceIDStore(),
                pushRelayTokenStore: InMemoryPushRelayTokenStore(),
                nativeNotificationService: nativeNotificationService,
                authManager: HAOAuthManager(
                    tokenStore: tokenStores[profileStore.activeProfileID],
                    profileID: profileStore.activeProfileID
                ),
                authManagerProvider: { profileID in
                    HAOAuthManager(tokenStore: tokenStores[profileID], profileID: profileID)
                },
                automaticallyRegistersMobileApp: false
            )

            return PreviewDependencies(
                stateStore: stateStore,
                connectionSettings: settings,
                homeAssistantService: service,
                nativeNotificationService: nativeNotificationService,
                nativePermissionService: nativePermissionService,
                dashboardConfiguration: dashboardConfiguration,
                actionConfirmationSettings: actionConfirmationSettings,
                appearanceSettings: appearanceSettings,
                tabSettings: tabSettings,
                iCloudSyncService: iCloudSyncService
            )
        }

        LivePreviewDashboardPersistence.prepare(
            legacyDefaults: previewDefaults,
            dashboardDefaults: dashboardDefaults,
            profileIDs: [nil],
            backupData: LivePreviewDashboardPersistence.bundledBackupData()
        )
        let dashboardConfiguration = DashboardConfiguration(defaults: dashboardDefaults)
        let settings = HAConnectionSettings(defaults: previewDefaults)
        let appearanceSettings = HomesteadAppearanceSettings(
            profileID: settings.activeProfileID,
            defaults: previewDefaults
        )

        guard settings.hasServerURL else {
            return nil
        }

        let nativeNotificationService = NativeNotificationService(
            client: PreviewNativeNotificationPermissionClient(status: .previewNotDetermined)
        )
        let nativePermissionService = NativePermissionService(
            client: PreviewNativePermissionClient(status: .previewMixed)
        )
        let service = HomeAssistantService(
            stateStore: stateStore,
            mobileAppRegistrationStore: InMemoryHAMobileAppRegistrationStore(),
            mobileAppDeviceIDStore: InMemoryHAMobileAppDeviceIDStore(),
            pushRelayTokenStore: InMemoryPushRelayTokenStore(),
            nativeNotificationService: nativeNotificationService,
            automaticallyRegistersMobileApp: false
        )

        return PreviewDependencies(
            stateStore: stateStore,
            connectionSettings: settings,
            homeAssistantService: service,
            nativeNotificationService: nativeNotificationService,
            nativePermissionService: nativePermissionService,
            dashboardConfiguration: dashboardConfiguration,
            actionConfirmationSettings: actionConfirmationSettings,
            appearanceSettings: appearanceSettings,
            tabSettings: tabSettings,
            iCloudSyncService: iCloudSyncService
        )
    }
}

enum PreviewSettingsScenario: Equatable, Sendable {
    case healthy
    case degraded
    case permissionsNotRequested
    case permissionsAllowed
    case permissionsDenied
}

// MARK: - Entity Detail Fixtures

enum PreviewEntityDetailContentState: Sendable {
    case loaded
    case loading
    case empty
    case failed
}

private actor PreviewEntityDetailHTTPClient: HAHTTPClientProtocol {
    let state: PreviewEntityDetailContentState
    let includesResizeActivity: Bool

    init(state: PreviewEntityDetailContentState, includesResizeActivity: Bool = false) {
        self.state = state
        self.includesResizeActivity = includesResizeActivity
    }

    func fetchCameraSnapshot(configuration: HAConnectionConfiguration, entityID: String) async throws -> Data {
        throw HAWebSocketError.missingResult
    }

    func fetchLogbook(
        configuration: HAConnectionConfiguration,
        request: HALogbookRequest
    ) async throws -> [HALogbookEntryDTO] {
        guard includesResizeActivity else { return [] }
        let end = request.endDate ?? .now
        return (0..<80).map { index in
            HALogbookEntryDTO(
                when: end.addingTimeInterval(-Double(index * 120)),
                name: "Front Door",
                state: index.isMultiple(of: 2) ? "on" : "off",
                domain: "binary_sensor",
                entityID: "binary_sensor.front_door"
            )
        }
    }

    func fetchHistory(
        configuration: HAConnectionConfiguration,
        request: HAHistoryRequest
    ) async throws -> HAHistoryResponseDTO {
        switch state {
        case .loaded:
            return loadedResponse(for: request)
        case .loading:
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        case .empty:
            return HAHistoryResponseDTO(series: [])
        case .failed:
            throw HAWebSocketError.requestFailed("Deterministic preview failure")
        }
    }

    private func loadedResponse(for request: HAHistoryRequest) -> HAHistoryResponseDTO {
        let states: [String]
        switch EntityDomain(entityID: request.entityID) {
        case .cover:
            states = [
                "closed", "opening", "open", "closing",
                "closed", "opening", "open", "closing",
                "closed", "opening", "open", "closing"
            ]
        case .person, .deviceTracker:
            states = ["not_home", "home"]
        case .sensor, .number:
            if request.entityID == "sensor.preview_living_room_temperature" {
                states = ["69.4", "70.1", "69.0", "69.8", "68.4", "68.8", "69.5", "70.5", "72.5", "72.4", "72.7"]
            } else if RuntimeEnvironment.dashboardCardReferenceState == "app-store",
                      request.entityID == "sensor.living_room_humidity" {
                states = ["51", "46", "49", "54", "49", "51", "58", "55", "48", "50", "52"]
            } else {
                states = ["sensor.living_room_temperature", "sensor.hallway_temperature"].contains(request.entityID)
                    ? ["72.2", "71.6", "72.8", "73.4", "72.9", "73.4"]
                    : ["12", "18", "15"]
            }
        default:
            states = ["off", "on"]
        }

        let duration = request.endDate.timeIntervalSince(request.startDate)
        let rows = states.enumerated().map { index, state in
            HAHistoryStateDTO(
                entityID: request.entityID,
                state: state,
                lastChanged: request.startDate.addingTimeInterval(
                    duration * Double(index + 1) / Double(states.count + 1)
                )
            )
        }
        return HAHistoryResponseDTO(series: [rows])
    }
}

extension View {
    @MainActor
    func withPreviewAccentColor() -> some View {
        withPreviewAccentColor(HomesteadAppearanceSettings(
            profileID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            defaults: .samplePreview
        ))
    }

    @MainActor
    func withPreviewAccentColor(_ appearanceSettings: HomesteadAppearanceSettings) -> some View {
        PreviewAccentColorView(content: self, appearanceSettings: appearanceSettings)
    }

    @MainActor
    func withPreviewEnvironment() -> some View {
        withPreviewEnvironment(.sample)
    }

    @MainActor
    func withPreviewEnvironment(_ dependencies: PreviewDependencies) -> some View {
        let setupCoordinator = HomesteadSetupCoordinator(initialPhase: .ready)
        let entitlementStore = HomesteadEntitlementStore(previewPlan: .free)
        return environment(dependencies.stateStore)
            .environment(dependencies.connectionSettings)
            .environment(dependencies.homeAssistantService)
            .environment(dependencies.nativeNotificationService)
            .environment(dependencies.nativePermissionService)
            .environment(dependencies.dashboardConfiguration)
            .environment(dependencies.actionConfirmationSettings)
            .environment(dependencies.tabSettings)
            .environment(dependencies.iCloudSyncService)
            .environment(entitlementStore)
            .environment(setupCoordinator)
            .environment(setupCoordinator.discoveryService)
            .withPreviewAccentColor(dependencies.appearanceSettings)
    }
}

private struct PreviewAccentColorView<Content: View>: View {
    let content: Content
    let appearanceSettings: HomesteadAppearanceSettings

    var body: some View {
        content
            .environment(appearanceSettings)
            .accentColor(Color(appearanceSettings.appColor.uiColor))
    }
}

private struct PreviewNativeNotificationPermissionClient: NativeNotificationPermissionClient {
    var status: NativeNotificationStatusSnapshot

    func currentStatus() async throws -> NativeNotificationStatusSnapshot {
        status
    }

    func requestAuthorization() async throws -> Bool {
        true
    }

    func presentNotification(_ request: NativeNotificationRequest) async throws {}
}

private struct PreviewNativePermissionClient: NativePermissionClient {
    var status: NativePermissionStatusSnapshot

    func currentStatus() async throws -> NativePermissionStatusSnapshot {
        status
    }

    func requestLocationAccess() async throws -> NativeCapabilityAuthorizationStatus {
        .allowed
    }
}

private extension NativeNotificationStatusSnapshot {
    static let previewAuthorized = NativeNotificationStatusSnapshot(
        authorizationStatus: .authorized,
        alertSetting: .enabled,
        soundSetting: .enabled,
        badgeSetting: .enabled
    )

    static let previewNotDetermined = NativeNotificationStatusSnapshot(
        authorizationStatus: .notDetermined,
        alertSetting: .unknown,
        soundSetting: .unknown,
        badgeSetting: .unknown
    )
}

private extension NativePermissionStatusSnapshot {
    static let previewAllowed = NativePermissionStatusSnapshot(
        location: .allowed,
        localNetwork: .managedBySystem
    )

    static let previewMixed = NativePermissionStatusSnapshot(
        location: .denied,
        localNetwork: .managedBySystem
    )
}

private enum PreviewData {
    static let controlServices = HAServiceRegistry(domains: [
        "cover": ["open_cover", "close_cover", "stop_cover", "set_cover_position"],
        "fan": ["turn_on", "turn_off", "set_percentage", "set_preset_mode"],
        "climate": ["set_temperature", "set_hvac_mode", "set_fan_mode", "set_preset_mode"]
    ].mapValues { services in
        Dictionary(uniqueKeysWithValues: services.map { ($0, HAServiceDescription()) })
    })

    static let entities: [HAEntityDTO] = [
        HAEntityDTO(
            entityID: "light.living_room_lamps",
            state: "on",
            attributes: [
                "friendly_name": .string("Living Room"),
                "brightness": .number(196)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "light.kitchen_pendants",
            state: "off",
            attributes: [
                "friendly_name": .string("Kitchen")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "light.bedroom",
            state: "on",
            attributes: [
                "friendly_name": .string("Bedroom"),
                "brightness": .number(88)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "sensor.hallway_temperature",
            state: "72",
            attributes: [
                "friendly_name": .string("Hallway"),
                "device_class": .string("temperature"),
                "unit_of_measurement": .string("F")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "sensor.living_room_humidity",
            state: "44",
            attributes: [
                "friendly_name": .string("Humidity"),
                "device_class": .string("humidity"),
                "unit_of_measurement": .string("%")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "sensor.front_door_battery",
            state: "18",
            attributes: [
                "friendly_name": .string("Front Door Battery"),
                "device_class": .string("battery"),
                "unit_of_measurement": .string("%")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "sensor.laundry_leak",
            state: "off",
            attributes: [
                "friendly_name": .string("Laundry Leak"),
                "device_class": .string("water")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "binary_sensor.front_door",
            state: "on",
            attributes: [
                "friendly_name": .string("Front Door"),
                "device_class": .string("door")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "media_player.living_room",
            state: "playing",
            attributes: [
                "friendly_name": .string("Living Room TV"),
                "supported_features": .number(18_437),
                "volume_level": .number(0.42),
                "source": .string("Apple TV"),
                "source_list": .array([.string("Apple TV"), .string("Music"), .string("Game Console")]),
                "media_title": .string("Morning Mix"),
                "media_artist": .string("Homestead Radio")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "fan.bedroom",
            state: "on",
            attributes: [
                "supported_features": .number(57),
                "friendly_name": .string("Bedroom Fan"),
                "percentage": .number(45),
                "percentage_step": .number(5),
                "preset_mode": .string("normal"),
                "preset_modes": .array([.string("sleep"), .string("normal"), .string("boost")])
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "lock.front_door",
            state: "locked",
            attributes: [
                "friendly_name": .string("Front Door")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "camera.driveway",
            state: "idle",
            attributes: [
                "friendly_name": .string("Driveway")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "vacuum.downstairs",
            state: "docked",
            attributes: [
                "friendly_name": .string("Downstairs Vacuum")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "cover.primary_shades",
            state: "open",
            attributes: [
                "supported_features": .number(15),
                "friendly_name": .string("Primary Shades"),
                "current_position": .number(72)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "climate.downstairs",
            state: "heat",
            attributes: [
                "supported_features": .number(25),
                "friendly_name": .string("Downstairs"),
                "current_temperature": .number(68),
                "temperature": .number(70),
                "temperature_unit": .string("°F"),
                "min_temp": .number(50),
                "max_temp": .number(90),
                "target_temp_step": .number(1),
                "hvac_modes": .array([
                    .string("off"),
                    .string("heat"),
                    .string("cool"),
                    .string("heat_cool")
                ]),
                "fan_mode": .string("auto"),
                "fan_modes": .array([.string("auto"), .string("low"), .string("high")]),
                "preset_mode": .string("home"),
                "preset_modes": .array([.string("home"), .string("away"), .string("sleep")])
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "weather.home",
            state: "partlycloudy",
            attributes: [
                "friendly_name": .string("Home Weather"),
                "temperature": .number(73),
                "temperature_unit": .string("°F"),
                "humidity": .number(56),
                "wind_speed": .number(8),
                "wind_speed_unit": .string("mph"),
                "wind_bearing": .number(225),
                "supported_features": .number(3),
                "attribution": .string("Weather forecast from met.no, delivered by the Norwegian Meteorological Institute.")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "sun.sun",
            state: "above_horizon",
            attributes: [
                "friendly_name": .string("Sun"),
                "elevation": .number(24)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "scene.movie_night",
            state: "scening",
            attributes: [
                "friendly_name": .string("Movie Night")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "script.good_morning",
            state: "off",
            attributes: [
                "friendly_name": .string("Good Morning")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "button.restart_router",
            state: "unknown",
            attributes: [
                "friendly_name": .string("Restart Router"),
                "device_class": .string("restart")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "select.house_mode",
            state: "Home",
            attributes: [
                "friendly_name": .string("House Mode"),
                "options": .array([.string("Home"), .string("Away"), .string("Sleep")])
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "number.target_humidity",
            state: "45",
            attributes: [
                "friendly_name": .string("Target Humidity"),
                "device_class": .string("humidity"),
                "unit_of_measurement": .string("%"),
                "min": .number(30),
                "max": .number(60),
                "step": .number(1)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "input_text.guest_message",
            state: "Welcome home",
            attributes: [
                "friendly_name": .string("Guest Message"),
                "min": .number(0),
                "max": .number(64),
                "mode": .string("text")
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "input_datetime.quiet_hours_start",
            state: "22:30:00",
            attributes: [
                "friendly_name": .string("Quiet Hours Start"),
                "has_date": .bool(false),
                "has_time": .bool(true)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "alarm_control_panel.home",
            state: "armed_home",
            attributes: [
                "friendly_name": .string("Home Alarm"),
                "supported_features": .number(55),
                "code_format": .string("number"),
                "code_arm_required": .bool(false)
            ],
            lastUpdated: .now
        ),
        HAEntityDTO(
            entityID: "person.alex",
            state: "home",
            attributes: [
                "friendly_name": .string("Alex"),
                "source": .string("device_tracker.tylers_iphone"),
                "entity_picture": .string("/api/image/preview-person")
            ],
            lastChanged: .now.addingTimeInterval(-1_200),
            lastUpdated: .now.addingTimeInterval(-180)
        ),
        HAEntityDTO(
            entityID: "device_tracker.tylers_iphone",
            state: "home",
            attributes: [
                "friendly_name": .string("Alex's iPhone"),
                "source_type": .string("gps"),
                "tracking_type": .string("position"),
                "location_accuracy": .number(8)
            ],
            lastChanged: .now.addingTimeInterval(-1_200),
            lastUpdated: .now.addingTimeInterval(-180)
        )
    ]
}

struct MissingLivePreviewCredentialsView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Preview Credentials Missing", systemImage: "key.slash")
        } description: {
            Text("Add PreviewCredentials.json or save Home Assistant sign-in data in the app Settings screen before using the live preview.")
        }
        .padding()
    }
}

private enum PreviewCredentialProvider {
    private static let bundledCredentialsResource = "PreviewCredentials"

    struct LiveCredential {
        let profile: HAConnectionProfile
        let credential: HAOAuthCredential
    }

    static func liveCredentials() -> [LiveCredential] {
        guard let url = Bundle.main.url(forResource: bundledCredentialsResource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return []
        }

        let decoder = JSONDecoder()
        let entries = (try? decoder.decode(PreviewCredentialsCollection.self, from: data).servers)
            ?? (try? decoder.decode(PreviewCredentialsFile.self, from: data)).map { [$0] }
            ?? []

        return entries.compactMap { credentials in
            let baseURL = credentials.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let accessToken = credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !baseURL.isEmpty, !accessToken.isEmpty else { return nil }
            let profileID = deterministicProfileID(for: baseURL)
            return LiveCredential(
                profile: HAConnectionProfile(
                    id: profileID,
                    serverName: credentials.name,
                    baseURL: baseURL
                ),
                credential: sampleCredential(baseURL: baseURL, accessToken: accessToken)
            )
        }
    }

    private static func deterministicProfileID(for baseURL: String) -> UUID {
        let digest = SHA256.hash(data: Data(baseURL.lowercased().utf8))
        let bytes = Array(digest.prefix(16))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    static func sampleCredential(baseURL: String, accessToken: String) -> HAOAuthCredential {
        HAOAuthCredential(
            baseURLString: baseURL,
            clientID: HAOAuthClientMetadata.clientID,
            refreshToken: "preview-refresh-token",
            accessToken: accessToken,
            accessTokenExpiresAt: Date().addingTimeInterval(60 * 60 * 24 * 365),
            tokenType: "Bearer",
            updatedAt: Date()
        )
    }

    private struct PreviewCredentialsFile: Decodable {
        let name: String?
        let baseURL: String
        let accessToken: String
    }

    private struct PreviewCredentialsCollection: Decodable {
        let servers: [PreviewCredentialsFile]
    }
}

private extension UserDefaults {
    static var samplePreview: UserDefaults {
        let defaults = UserDefaults(suiteName: "com.tyler.Homestead.preview.sample") ?? .standard
        defaults.removeObject(forKey: "homeAssistantBaseURL")
        defaults.removeObject(forKey: "dashboardItems")
        defaults.removeObject(forKey: "dashboardEntityIDs")
        defaults.removeObject(forKey: "dashboardCardSizes")
        defaults.removeObject(forKey: "homestead.dashboard.configuration.v2")
        defaults.removeObject(forKey: "homestead.dashboard.selectedDashboardID.v2")
        defaults.removeObject(forKey: "homestead.dashboard.configuration.v3")
        defaults.removeObject(forKey: "homestead.dashboard.selectedDashboardID.v3")
        defaults.removeObject(forKey: "homestead.dashboard.enabledDashboardIDs.v1")
        return defaults
    }

    static var livePreview: UserDefaults {
        UserDefaults(suiteName: "com.tyler.Homestead.preview.live") ?? .standard
    }
}
#endif
