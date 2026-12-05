import Foundation
import Testing
@testable import Homestead

// Native peer setup competes for WebRTC threads when these tests run concurrently.
@Suite(.serialized)
struct CameraWebRTCTests {
    @Test func hevcAccessUnitsPreserveMixedAnnexBPrefixesAndBecomeLengthPrefixed() throws {
        let data = Data([0, 0, 0, 1, 0x40, 1, 0x12, 0, 0, 1, 0x42, 1, 0x34])
        let units = try #require(HEVCFramePayload.nalUnits(in: data))
        #expect(units == [Data([0x40, 1, 0x12]), Data([0x42, 1, 0x34])])
        #expect(HEVCFramePayload.lengthPrefixed(units) == Data([0, 0, 0, 3, 0x40, 1, 0x12, 0, 0, 0, 3, 0x42, 1, 0x34]))
    }

    @Test func malformedHEVCAccessUnitsAreRejected() {
        for bytes: [UInt8] in [[], [0, 0, 1], [0, 0, 1, 0x40], [0x40, 1], [0, 0, 1, 0x40, 1, 0, 0, 1]] {
            #expect(HEVCFramePayload.nalUnits(in: Data(bytes)) == nil)
        }
        #expect(HEVCFramePayload.lengthPrefixed([]) == nil)
        #expect(HEVCFramePayload.lengthPrefixed([Data([0x40])]) == nil)
    }

    @Test func hevcAnnexBPaddingDoesNotEnterParameterSets() {
        let padded = Data([0, 0, 0, 0, 0, 1, 0x40, 1, 0x12, 0, 0, 0, 0, 1, 0x42, 1, 0x34, 0, 0])
        #expect(HEVCFramePayload.nalUnits(in: padded) == [Data([0x40, 1, 0x12]), Data([0x42, 1, 0x34])])
    }

    @Test func cameraAudioDeviceCannotInitializeOrStartRecording() {
        let device = CameraPlaybackAudioDevice()
        #expect(!device.initializeRecording())
        #expect(!device.startRecording())
        #expect(!device.isRecordingInitialized)
        #expect(!device.isRecording)
        #expect(device.stopRecording())
        #expect(device.terminateDevice())
        #expect(!device.isInitialized)
    }

    @Test func capabilitiesRecognizeOfficialWebRTCAndRetainHLSFallback() throws {
        let capabilities = try JSONDecoder().decode(HACameraCapabilities.self,
            from: Data(#"{"frontend_stream_types":["web_rtc","hls"]}"#.utf8))
        #expect(capabilities.supportsWebRTCStream)
        #expect(capabilities.supportsHLSStream)
        let webRTCOnly = HACameraCapabilities(frontendStreamTypes: [.webRTC])
        #expect(webRTCOnly.supportsWebRTCStream && !webRTCOnly.supportsHLSStream)
        let unknown = try JSONDecoder().decode(HACameraCapabilities.self,
            from: Data(#"{"frontend_stream_types":["future_transport"]}"#.utf8))
        #expect(!unknown.supportsWebRTCStream && !unknown.supportsHLSStream)
    }

    @Test func hlsStreamRequestUsesCoreWebSocketShape() throws {
        let request = HAWebSocketRequest.cameraCommand(id: 5, type: "camera/stream", entityID: "camera.test", fields: [:])
        let encoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(request)).objectValue!
        #expect(encoded["type"] == .string("camera/stream"))
        #expect(encoded["entity_id"] == .string("camera.test"))
        #expect(encoded["webhook_id"] == nil)
    }

    @Test func signalingUsesAsyncOfferSubscriptionAndCandidateSession() throws {
        let offer = HAWebSocketRequest.cameraCommand(id: 7, type: "camera/webrtc/offer", entityID: "camera.test", fields: ["offer": .string("v=0\r\n")])
        let encodedOffer = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(offer)).objectValue!
        #expect(encodedOffer["id"] == .number(7))
        #expect(encodedOffer["type"] == .string("camera/webrtc/offer"))
        #expect(encodedOffer["entity_id"] == .string("camera.test"))
        #expect(encodedOffer["offer"] == .string("v=0\r\n"))
        let candidate: JSONValue = .object(["candidate": .string("candidate:test"), "sdpMid": .string("0"), "sdpMLineIndex": .number(0)])
        let request = HAWebSocketRequest.cameraCommand(id: 8, type: "camera/webrtc/candidate", entityID: "camera.test", fields: ["session_id": .string("session-1"), "candidate": candidate])
        let encoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(request)).objectValue!
        #expect(encoded["session_id"] == .string("session-1"))
        #expect(encoded["candidate"] == candidate)
        let cleanup = HAWebSocketRequest.unsubscribeEvents(id: 9, subscription: 7)
        let encodedCleanup = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(cleanup)).objectValue!
        #expect(encodedCleanup["subscription"] == .number(7))
    }

    @Test(arguments: [
        #"{"type":"session","session_id":"test-session"}"#,
        #"{"type":"answer","answer":"v=0\r\n"}"#,
        #"{"type":"candidate","candidate":{"candidate":"candidate:test"}}"#,
        #"{"type":"error","code":"failed","message":"Test failure"}"#
    ])
    func asynchronousEventsDecodeWithoutStateEventShape(event: String) throws {
        let envelope = "{\"id\":7,\"type\":\"event\",\"event\":\(event)}"
        let message = try JSONDecoder().decode(HAWebSocketIncomingMessage.self, from: Data(envelope.utf8))
        #expect(message.id == 7)
        #expect(message.cameraSignal != nil)
        #expect(message.event == nil)
    }

    @MainActor @Test func pooledICEOfferStillUsesOnlyReceiveOnlyMedia() async throws {
        let signaling = DelayedOfferSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .seconds(30))
        let start = Task { await playback.start(service: signaling, entityID: "camera.test") }
        defer {
            playback.stop()
            start.cancel()
            signaling.finish()
        }
        let offerWasSubmitted = try await waitForSignal { !signaling.offers.isEmpty }
        try #require(offerWasSubmitted, "The native peer did not submit an offer")
        let offer = try #require(signaling.offers.first)
        let lines = offer.split(whereSeparator: \.isNewline)
        #expect(lines.filter { $0 == "a=recvonly" }.count == 2)
        #expect(!lines.contains("a=sendrecv") && !lines.contains("a=sendonly"))
        #expect(lines.contains { $0.hasPrefix("a=ice-ufrag:") })
        #expect(lines.contains { $0.hasPrefix("a=fingerprint:") })
        playback.stop()
        #expect(await start.value == false)
        signaling.finish()
        let didClose = try await waitForSignal { !signaling.closed.isEmpty }
        try #require(didClose, "The late subscription was not closed")
        #expect(signaling.closed == [41])
    }

    @MainActor @Test func canceledOfferUnsubscribesLateAcknowledgement() async throws {
        let signaling = DelayedOfferSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .seconds(30))
        let start = Task { await playback.start(service: signaling, entityID: "camera.test") }
        defer {
            playback.stop()
            start.cancel()
            signaling.finish()
        }
        let offerWasSubmitted = try await waitForSignal { signaling.requested }
        try #require(offerWasSubmitted, "The native peer did not submit an offer")
        start.cancel()
        let started = await start.value
        #expect(!started)
        signaling.finish()
        let didClose = try await waitForSignal { !signaling.closed.isEmpty }
        try #require(didClose, "The late subscription was not closed")
        #expect(signaling.closed == [41])
        #expect(playback.videoView == nil)
    }

    @MainActor @Test func connectionLossDuringOfferClosesItsLateAcknowledgement() async throws {
        let signaling = DelayedOfferSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .seconds(30))
        let start = Task { await playback.start(service: signaling, entityID: "camera.test") }
        defer {
            playback.stop()
            start.cancel()
            signaling.finish()
        }
        let offerWasSubmitted = try await waitForSignal { !signaling.handlers.isEmpty }
        try #require(offerWasSubmitted, "The native peer did not submit an offer")
        let handler = try #require(signaling.handlers.first)
        await handler(.connectionClosed)
        let started = await start.value
        #expect(!started)
        #expect(playback.videoView == nil)
        signaling.finish()
        let didClose = try await waitForSignal { !signaling.closed.isEmpty }
        try #require(didClose, "The late subscription was not closed")
        #expect(signaling.closed == [41])
    }

    @MainActor @Test func oldCameraSignalCannotStopAReplacementCamera() async throws {
        let signaling = DelayedOfferSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .seconds(30))
        let first = Task { await playback.start(service: signaling, entityID: "camera.first") }
        defer {
            playback.stop()
            first.cancel()
            signaling.finish()
        }
        let firstOfferWasSubmitted = try await waitForSignal { !signaling.handlers.isEmpty }
        try #require(firstOfferWasSubmitted, "The first peer did not submit an offer")
        let oldHandler = try #require(signaling.handlers.first)
        playback.stop()
        #expect(await first.value == false)

        let replacement = Task { await playback.start(service: signaling, entityID: "camera.second") }
        defer { replacement.cancel() }
        signaling.finish()
        let replacementOfferWasSubmitted = try await waitForSignal { signaling.handlers.count >= 2 }
        try #require(replacementOfferWasSubmitted, "The replacement peer did not submit an offer")
        try #require(signaling.handlers.count == 2)
        await oldHandler(.connectionClosed)
        #expect(playback.videoView != nil)
        #expect(signaling.closed == [41])
        await signaling.handlers[1](.connectionClosed)
        #expect(await replacement.value == false)
        signaling.finish(subscriptionID: 42)
        let didCloseBoth = try await waitForSignal { signaling.closed.count >= 2 }
        try #require(didCloseBoth, "The replacement subscription was not closed")
        #expect(signaling.closed == [41, 42])
    }

    @MainActor @Test func replacementWaitsForPendingOfferCleanupAcrossRepeatedStops() async throws {
        let signaling = DelayedOfferSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .seconds(30))
        let first = Task { await playback.start(service: signaling, entityID: "camera.test") }
        defer {
            first.cancel()
            playback.stop()
            signaling.finish()
        }
        let offerWasSubmitted = try await waitForSignal { signaling.requested }
        try #require(offerWasSubmitted, "The first peer did not submit an offer")
        playback.stop()
        playback.stop()
        #expect(await first.value == false)

        let (replacementStarted, didStartReplacement) = AsyncStream<Void>.makeStream()
        let replacement = Task {
            didStartReplacement.yield(())
            didStartReplacement.finish()
            return await playback.start(service: signaling, entityID: "camera.test")
        }
        defer { replacement.cancel() }
        for await _ in replacementStarted {}
        #expect(signaling.configurationRequests == 1)

        signaling.finish()
        let replacementRequestedConfiguration = try await waitForSignal { signaling.configurationRequests >= 2 }
        try #require(replacementRequestedConfiguration, "The replacement did not request configuration")
        #expect(signaling.closed == [41])
        #expect(signaling.configurationRequests == 2)
        #expect(signaling.events == [.configuration, .close(41), .configuration])
        replacement.cancel()
        #expect(await replacement.value == false)
    }

    // Native certificate/peer work may take several seconds on a loaded simulator.
    // Sleep rather than rescheduling continuously on the same actor, and bound each phase separately.
    @MainActor
    private func waitForSignal(_ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(20))
        while !condition(), clock.now < deadline {
            try await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(10))))
        }
        return condition()
    }

    @MainActor @Test func stalledConfigurationHasBoundedStartupAndCannotInstallLateEngine() async {
        let signaling = DelayedCameraSignaling()
        let playback = CameraWebRTCPlayback(startupTimeout: .milliseconds(50))
        let start = Task { await playback.start(service: signaling, entityID: "camera.test") }
        while !signaling.requested { await Task.yield() }
        let started = await start.value
        #expect(!started)
        signaling.finish()
        await Task.yield()
        #expect(playback.videoView == nil)
    }

    @MainActor @Test func canceledConfigurationCannotInstallAPlaybackEngine() async {
        let signaling = DelayedCameraSignaling()
        let playback = CameraWebRTCPlayback()
        let start = Task { await playback.start(service: signaling, entityID: "camera.test") }
        while !signaling.requested { await Task.yield() }
        start.cancel()
        let started = await start.value
        #expect(!started)
        signaling.finish()
        await Task.yield()
        #expect(playback.videoView == nil)
        #expect(!playback.hasStarted)
    }
}

@MainActor private final class DelayedCameraSignaling: CameraWebRTCSignaling {
    var requested = false
    private var continuation: CheckedContinuation<JSONValue, Never>?
    func cameraWebRTCConfiguration(entityID: String) async throws -> JSONValue {
        await withCheckedContinuation {
            continuation = $0
            requested = true
        }
    }
    func finish() {
        continuation?.resume(returning: .object(["configuration": .object([:])]))
        continuation = nil
    }
    func subscribeCameraWebRTC(entityID: String, offer: String, handler: @escaping @Sendable (CameraWebRTCSignal) async -> Void) async throws -> Int { 1 }
    func sendCameraWebRTCCandidate(entityID: String, sessionID: String, candidate: JSONValue) async throws {}
    func closeCameraWebRTC(subscriptionID: Int) async {}
}

@MainActor private final class DelayedOfferSignaling: CameraWebRTCSignaling {
    enum Event: Equatable { case configuration, close(Int) }
    private(set) var events: [Event] = []
    var requested = false
    var closed: [Int] = []
    var configurationRequests = 0
    var offers: [String] = []
    var handlers: [@Sendable (CameraWebRTCSignal) async -> Void] = []
    private var continuation: CheckedContinuation<Int, Never>?
    func cameraWebRTCConfiguration(entityID: String) async throws -> JSONValue {
        configurationRequests += 1
        events.append(.configuration)
        return .object(["configuration": .object(["iceServers": .array([])])])
    }
    func subscribeCameraWebRTC(entityID: String, offer: String, handler: @escaping @Sendable (CameraWebRTCSignal) async -> Void) async throws -> Int {
        handlers.append(handler)
        offers.append(offer)
        return await withCheckedContinuation { continuation = $0; requested = true }
    }
    func finish(subscriptionID: Int = 41) { continuation?.resume(returning: subscriptionID); continuation = nil }
    func sendCameraWebRTCCandidate(entityID: String, sessionID: String, candidate: JSONValue) async throws {}
    func closeCameraWebRTC(subscriptionID: Int) async {
        closed.append(subscriptionID)
        events.append(.close(subscriptionID))
    }
}
