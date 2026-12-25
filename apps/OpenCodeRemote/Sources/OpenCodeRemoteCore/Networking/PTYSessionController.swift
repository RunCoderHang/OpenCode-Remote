import Foundation

/// Interactive WebSocket PTY controller speaking OpenCode's `PtyProtocol` (TERM-02).
@MainActor
public final class PTYSessionController: ObservableObject {
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var isConnecting: Bool = false
    @Published public private(set) var activePtyID: String?
    @Published public var transcript: String = ""
    @Published public var inputLine: String = ""
    @Published public var lastError: String?

    private var commandHistory: [String] = []
    private var historyIndex: Int?
    private var wsTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private let urlSession: URLSession
    private let maxTranscriptChars = 64_000

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 3600
        self.urlSession = URLSession(configuration: cfg)
    }

    public func connect(using apiClient: OpenCodeAPIClient, directory: String) async {
        guard !isConnecting else { return }
        await disconnect(using: apiClient, directory: directory)

        isConnecting = true
        lastError = nil
        defer { isConnecting = false }

        do {
            let pty = try await apiClient.createPtySession(directory: directory, title: "OpenCode Remote PTY")
            let ticket = try await apiClient.createPtyConnectTicket(directory: directory, ptyID: pty.id)
            let wsURL = try await apiClient.makePtyWebSocketURL(
                directory: directory,
                ptyID: pty.id,
                ticket: ticket.ticket
            )

            let task = urlSession.webSocketTask(with: wsURL)
            self.wsTask = task
            self.activePtyID = pty.id
            task.resume()
            self.isConnected = true

            receiveLoopTask = Task { [weak self] in
                await self?.receiveLoop(task: task)
            }
        } catch {
            lastError = error.localizedDescription
            isConnected = false
        }
    }

    public func sendCurrentLine() async {
        let line = inputLine
        inputLine = ""
        if !line.trimmingCharacters(in: .whitespaces).isEmpty {
            commandHistory.append(line)
            if commandHistory.count > 100 {
                commandHistory.removeFirst()
            }
        }
        historyIndex = nil
        await sendRaw(line + "\n")
    }

    public func sendCtrlC() async {
        await sendRaw("\u{03}")
    }

    public func sendCtrlD() async {
        await sendRaw("\u{04}")
    }

    public func recallPreviousCommand() {
        guard !commandHistory.isEmpty else { return }
        if let idx = historyIndex {
            historyIndex = max(0, idx - 1)
        } else {
            historyIndex = commandHistory.count - 1
        }
        if let idx = historyIndex {
            inputLine = commandHistory[idx]
        }
    }

    public func recallNextCommand() {
        guard !commandHistory.isEmpty, let idx = historyIndex else { return }
        if idx + 1 < commandHistory.count {
            historyIndex = idx + 1
            inputLine = commandHistory[idx + 1]
        } else {
            historyIndex = nil
            inputLine = ""
        }
    }

    public func clearTranscript() {
        transcript = ""
    }

    public func sendRaw(_ text: String) async {
        guard let task = wsTask, isConnected else { return }
        do {
            try await task.send(.string(text))
        } catch {
            lastError = error.localizedDescription
            isConnected = false
        }
    }

    public func disconnect(using apiClient: OpenCodeAPIClient? = nil, directory: String? = nil) async {
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        isConnected = false

        if let ptyID = activePtyID {
            activePtyID = nil
            if let apiClient = apiClient, let directory = directory {
                try? await apiClient.removePtySession(directory: directory, ptyID: ptyID)
            }
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                switch message {
                case .string(let str):
                    appendCleanedOutput(str)
                case .data(let data):
                    // `PtyProtocol.metaFrame` starts with a 0x00 control byte followed by JSON `{"cursor":...}`
                    if data.first == 0 {
                        continue
                    }
                    if let str = String(data: data, encoding: .utf8) {
                        appendCleanedOutput(str)
                    }
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled {
                    isConnected = false
                }
                break
            }
        }
    }

    private func appendCleanedOutput(_ raw: String) {
        let cleaned = ANSITextCleaner.clean(raw)
        guard !cleaned.isEmpty else { return }
        transcript += cleaned
        if transcript.count > maxTranscriptChars {
            transcript = String(transcript.suffix(maxTranscriptChars))
        }
    }
}
