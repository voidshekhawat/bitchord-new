import Foundation

@MainActor
final class ListenTogetherClient: ObservableObject {
    static let shared = ListenTogetherClient()

    enum ConnectionState: String {
        case disconnected = "Offline"
        case connecting = "Connecting…"
        case live = "Live"
    }

    @Published var serverUrl: String = "https://bitchord-listen-together.onrender.com"
    @Published var connectionState: ConnectionState = .disconnected
    @Published var partyCode: String?
    @Published var members: [PartyMember] = []
    @Published var playback: PartyPlayback = PartyPlayback()
    @Published var queue: PartyQueue = PartyQueue()
    @Published var roundTripMs: Int64 = 0
    @Published var errorMessage: String?

    private let clock = ServerClock()
    private var webSocket: URLSessionWebSocketTask?
    private var pingTask: Task<Void, Never>?

    func createParty(displayName: String) async {
        await joinOrCreate(path: "/party", displayName: displayName)
    }

    func joinParty(code: String, displayName: String) async {
        let clean = JamInvite.parse(code) ?? code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        await joinOrCreate(path: "/party/\(clean)/join", displayName: displayName)
    }

    func leaveParty() {
        pingTask?.cancel()
        pingTask = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        connectionState = .disconnected
        partyCode = nil
        members = []
        clock.reset()
    }

    private func joinOrCreate(path: String, displayName: String) async {
        connectionState = .connecting
        errorMessage = nil
        guard let url = URL(string: "\(serverUrl)\(path)") else {
            errorMessage = "Invalid server URL"
            connectionState = .disconnected
            return
        }
        let body = JoinRequest(
            userId: UUID().uuidString,
            deviceId: UUID().uuidString,
            displayName: displayName.isEmpty ? "iOS Listener" : displayName
        )
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(body)

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let membership = try JSONDecoder().decode(PartyMembership.self, from: data)
            self.partyCode = membership.code
            self.members = membership.party.members
            self.playback = membership.party.playback
            self.queue = membership.party.queue
            connectWebSocket(code: membership.code, token: membership.token)
        } catch {
            errorMessage = error.localizedDescription
            connectionState = .disconnected
        }
    }

    private func connectWebSocket(code: String, token: String) {
        let wsBase = serverUrl
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        guard let url = URL(string: "\(wsBase)/ws?code=\(code)&token=\(token)") else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        self.webSocket = task
        task.resume()
        connectionState = .live
        receiveLoop(task: task)
        startPingLoop()
    }

    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task {
            while !Task.isCancelled {
                let sentAt = clock.nowMs()
                sendJSON(["type": "ping", "clientMs": sentAt])
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message {
                        self.handleFrame(text)
                    }
                    self.receiveLoop(task: task)
                case .failure(let err):
                    self.errorMessage = err.localizedDescription
                    self.connectionState = .disconnected
                }
            }
        }
    }

    private func handleFrame(_ text: String) {
        let received = clock.nowMs()
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "pong":
            if let sent = json["clientMs"] as? Int64, let srv = json["serverMs"] as? Int64 {
                clock.record(sentAtLocalMs: sent, serverMs: srv, receivedAtLocalMs: received)
                roundTripMs = clock.roundTripMs
            }
        case "state":
            if let pb = json["playback"],
               let pbData = try? JSONSerialization.data(withJSONObject: pb),
               let decoded = try? JSONDecoder().decode(PartyPlayback.self, from: pbData),
               decoded.seq >= playback.seq {
                playback = decoded
            }
        case "queue":
            if let q = json["queue"],
               let qData = try? JSONSerialization.data(withJSONObject: q),
               let decoded = try? JSONDecoder().decode(PartyQueue.self, from: qData),
               decoded.seq >= queue.seq {
                queue = decoded
            }
        case "members":
            if let m = json["members"],
               let mData = try? JSONSerialization.data(withJSONObject: m),
               let decoded = try? JSONDecoder().decode([PartyMember].self, from: mData) {
                members = decoded
            }
        default:
            break
        }
    }

    private func sendJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        webSocket?.send(.string(text)) { _ in }
    }
}
