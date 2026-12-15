import Foundation
import Network
import Observation

/// Connection state of a device link, for the UI.
nonisolated enum DeviceLinkState: Equatable, Sendable {
    case stopped
    case starting
    /// UDP listener ready on `port`.
    case listening(port: UInt16)
    /// TCP connection being established.
    case connecting
    /// TCP connection established.
    case connected
    /// Waiting for the network (e.g. not on the receiver's Wi-Fi). Retries automatically.
    case waiting(String)
    /// Failed; a restart is scheduled automatically.
    case failed(String)

    /// Short human-readable status.
    var displayText: String {
        switch self {
        case .stopped: return String(localized: "Off")
        case .starting: return String(localized: "Starting…")
        case .listening(let port): return String(localized: "Listening on UDP \(Int(port))")
        case .connecting: return String(localized: "Connecting…")
        case .connected: return String(localized: "Connected")
        case .waiting(let reason): return String(localized: "Waiting: \(reason)")
        case .failed(let reason): return String(localized: "Failed: \(reason)")
        }
    }

    /// Whether data can currently flow.
    var isUp: Bool {
        switch self {
        case .listening, .connected: return true
        case .stopped, .starting, .connecting, .waiting, .failed: return false
        }
    }
}

/// Thread-safe fan-out of received bytes to any number of `AsyncStream` consumers.
/// Yields directly from the network queue without hopping to the main actor.
nonisolated final class ByteBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Data>.Continuation] = [:]

    init() {}

    /// A new stream of every chunk delivered after the call.
    func stream(bufferingNewest limit: Int = 256) -> AsyncStream<Data> {
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(limit))
        let id = UUID()
        lock.lock()
        continuations[id] = continuation
        lock.unlock()
        continuation.onTermination = { [weak self] _ in
            self?.remove(id)
        }
        return stream
    }

    /// Delivers a chunk to every consumer.
    func yield(_ data: Data) {
        lock.lock()
        let targets = Array(continuations.values)
        lock.unlock()
        for continuation in targets {
            continuation.yield(data)
        }
    }

    private func remove(_ id: UUID) {
        lock.lock()
        continuations[id] = nil
        lock.unlock()
    }
}

/// UDP datagram receiver (GDL90 on port 4000). All Network.framework work happens on a
/// private serial queue; the class is not main-actor isolated.
nonisolated final class UDPDatagramReceiver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "be.skycontrol.devicelink.udp")
    private let onData: @Sendable (Data) -> Void
    private let onState: @Sendable (DeviceLinkState) -> Void
    // Mutable state below is only touched on `queue`.
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var port: UInt16 = 4000
    private var shouldRun = false
    private var restartDelay: TimeInterval = 2

    init(onData: @escaping @Sendable (Data) -> Void, onState: @escaping @Sendable (DeviceLinkState) -> Void) {
        self.onData = onData
        self.onState = onState
    }

    /// Starts (or restarts) listening on `port`.
    func start(port: UInt16) {
        queue.async {
            self.port = port
            self.shouldRun = true
            self.restartDelay = 2
            self.startListener()
        }
    }

    /// Stops listening and closes every flow.
    func stop() {
        queue.async {
            self.shouldRun = false
            self.tearDown()
            self.onState(.stopped)
        }
    }

    private func startListener() {
        tearDown()
        guard shouldRun else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            onState(.failed("Invalid port \(port)"))
            return
        }
        onState(.starting)
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: nwPort)
            listener.stateUpdateHandler = { [weak self] state in
                self?.handleListenerState(state)
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            onState(.failed(error.localizedDescription))
            scheduleRestart()
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .setup:
            onState(.starting)
        case .ready:
            restartDelay = 2
            onState(.listening(port: listener?.port?.rawValue ?? port))
        case .waiting(let error):
            onState(.waiting(error.localizedDescription))
        case .failed(let error):
            onState(.failed(error.localizedDescription))
            scheduleRestart()
        case .cancelled:
            break
        @unknown default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled:
                self.connections.removeAll { $0 === connection }
            case .setup, .waiting, .preparing, .ready:
                break
            @unknown default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.onData(data)
            }
            if error == nil, self.shouldRun {
                self.receive(on: connection)
            } else {
                connection.cancel()
            }
        }
    }

    private func tearDown() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for connection in connections { connection.cancel() }
        connections.removeAll()
    }

    private func scheduleRestart() {
        guard shouldRun else { return }
        let delay = restartDelay
        restartDelay = min(30, restartDelay * 2)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.shouldRun else { return }
            self.startListener()
        }
    }
}

/// TCP byte-stream client (FLARM / NMEA servers, e.g. port 2000). Reconnects automatically.
nonisolated final class TCPByteClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "be.skycontrol.devicelink.tcp")
    private let onData: @Sendable (Data) -> Void
    private let onState: @Sendable (DeviceLinkState) -> Void
    // Mutable state below is only touched on `queue`.
    private var connection: NWConnection?
    private var host = ""
    private var port: UInt16 = 2000
    private var shouldRun = false
    private var restartDelay: TimeInterval = 2

    init(onData: @escaping @Sendable (Data) -> Void, onState: @escaping @Sendable (DeviceLinkState) -> Void) {
        self.onData = onData
        self.onState = onState
    }

    /// Connects (or reconnects) to `host:port`.
    func start(host: String, port: UInt16) {
        queue.async {
            self.host = host
            self.port = port
            self.shouldRun = true
            self.restartDelay = 2
            self.connect()
        }
    }

    /// Disconnects.
    func stop() {
        queue.async {
            self.shouldRun = false
            self.tearDown()
            self.onState(.stopped)
        }
    }

    private func connect() {
        tearDown()
        guard shouldRun else { return }
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            onState(.failed("No host configured"))
            return
        }
        onState(.connecting)
        let connection = NWConnection(host: NWEndpoint.Host(trimmed), port: nwPort, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            self?.handleState(state)
        }
        self.connection = connection
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .setup, .preparing:
            onState(.connecting)
        case .ready:
            restartDelay = 2
            onState(.connected)
        case .waiting(let error):
            onState(.waiting(error.localizedDescription))
            scheduleRestart()
        case .failed(let error):
            onState(.failed(error.localizedDescription))
            scheduleRestart()
        case .cancelled:
            break
        @unknown default:
            break
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.onData(data)
            }
            if isComplete || error != nil {
                guard self.connection === connection else { return }
                self.onState(.failed(error?.localizedDescription ?? "Connection closed"))
                self.scheduleRestart()
            } else if self.shouldRun, self.connection === connection {
                self.receive(on: connection)
            }
        }
    }

    private func tearDown() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func scheduleRestart() {
        guard shouldRun else { return }
        tearDown()
        let delay = restartDelay
        restartDelay = min(30, restartDelay * 2)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.shouldRun, self.connection == nil else { return }
            self.connect()
        }
    }
}

/// Network links to cockpit devices: a UDP listener for GDL90 (SkyEcho, Stratux,
/// PilotAware-compatible; default port 4000) and a TCP client for FLARM/NMEA servers.
///
/// Consumers (the future `TrafficController`) read raw bytes from `udpDatagrams()` /
/// `tcpBytes()` and parse them with SkyTraffic. Links restart automatically after errors.
@Observable
final class DeviceLinkService {
    private(set) var udpState: DeviceLinkState = .stopped
    private(set) var tcpState: DeviceLinkState = .stopped
    /// Datagrams received since start (diagnostics).
    private(set) var udpPacketCount = 0
    /// Bytes received over TCP since start (diagnostics).
    private(set) var tcpByteCount = 0
    private(set) var lastUDPPacketAt: Date?
    private(set) var lastTCPDataAt: Date?

    @ObservationIgnored private let udpBroadcaster = ByteBroadcaster()
    @ObservationIgnored private let tcpBroadcaster = ByteBroadcaster()
    @ObservationIgnored private var udpReceiver: UDPDatagramReceiver?
    @ObservationIgnored private var tcpClient: TCPByteClient?
    @ObservationIgnored private var udpPort: UInt16?
    @ObservationIgnored private var tcpEndpoint: String?
    /// Incremented per (re)start so late callbacks of a stopped link are ignored.
    @ObservationIgnored private var udpGeneration = 0
    @ObservationIgnored private var tcpGeneration = 0

    init() {}

    // MARK: Streams

    /// Every UDP datagram received while the listener runs (one `Data` per datagram).
    func udpDatagrams() -> AsyncStream<Data> { udpBroadcaster.stream() }

    /// Raw bytes received over TCP, in arbitrary chunks (reassemble lines yourself).
    func tcpBytes() -> AsyncStream<Data> { tcpBroadcaster.stream() }

    // MARK: Control

    /// Applies the device settings: starts, restarts or stops each link as needed.
    func apply(_ settings: DeviceSettings) {
        if settings.gdl90Enabled {
            if udpPort != settings.gdl90Port || udpReceiver == nil { startUDP(port: settings.gdl90Port) }
        } else {
            stopUDP()
        }
        let host = settings.flarmHost.trimmingCharacters(in: .whitespaces)
        if settings.flarmTCPEnabled, !host.isEmpty {
            let endpoint = "\(host):\(settings.flarmPort)"
            if tcpEndpoint != endpoint || tcpClient == nil { startTCP(host: host, port: settings.flarmPort) }
        } else {
            stopTCP()
        }
    }

    /// Starts listening for UDP datagrams on `port`.
    func startUDP(port: UInt16 = 4000) {
        stopUDP()
        udpPort = port
        udpPacketCount = 0
        udpGeneration += 1
        let generation = udpGeneration
        let broadcaster = udpBroadcaster
        let receiver = UDPDatagramReceiver(
            onData: { [weak self] data in
                broadcaster.yield(data)
                Task { @MainActor in self?.recordUDP(generation: generation) }
            },
            onState: { [weak self] state in
                Task { @MainActor in
                    guard let self, self.udpGeneration == generation else { return }
                    self.udpState = state
                }
            })
        udpReceiver = receiver
        udpState = .starting
        receiver.start(port: port)
    }

    /// Stops the UDP listener.
    func stopUDP() {
        udpGeneration += 1
        udpReceiver?.stop()
        udpReceiver = nil
        udpPort = nil
        udpState = .stopped
    }

    /// Connects to a TCP byte stream at `host:port`.
    func startTCP(host: String, port: UInt16 = 2000) {
        stopTCP()
        tcpEndpoint = "\(host):\(port)"
        tcpByteCount = 0
        tcpGeneration += 1
        let generation = tcpGeneration
        let broadcaster = tcpBroadcaster
        let client = TCPByteClient(
            onData: { [weak self] data in
                broadcaster.yield(data)
                let count = data.count
                Task { @MainActor in self?.recordTCP(bytes: count, generation: generation) }
            },
            onState: { [weak self] state in
                Task { @MainActor in
                    guard let self, self.tcpGeneration == generation else { return }
                    self.tcpState = state
                }
            })
        tcpClient = client
        tcpState = .connecting
        client.start(host: host, port: port)
    }

    /// Disconnects the TCP client.
    func stopTCP() {
        tcpGeneration += 1
        tcpClient?.stop()
        tcpClient = nil
        tcpEndpoint = nil
        tcpState = .stopped
    }

    /// Stops every link.
    func stopAll() {
        stopUDP()
        stopTCP()
    }

    private func recordUDP(generation: Int) {
        guard generation == udpGeneration else { return }
        udpPacketCount += 1
        lastUDPPacketAt = Date()
    }

    private func recordTCP(bytes: Int, generation: Int) {
        guard generation == tcpGeneration else { return }
        tcpByteCount += bytes
        lastTCPDataAt = Date()
    }
}
