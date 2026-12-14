import UIKit

/// Minimal custom iOS keyboard extension for AgentFlick (Adv Pilot).
/// The user keeps their normal Japanese flick keyboard for everyday typing; only when an AI agent
/// calls `phone.type`, Adv Pilot briefly cycles here via `Ctrl+Space`, this extension pulls the
/// pending UTF-8 text from `http://127.0.0.1:47821/next`, inserts it directly via
/// `textDocumentProxy.insertText(...)`, acknowledges `/ack`, and immediately calls
/// `advanceToNextInputMode()` so the normal keyboard comes right back — zero app switching.
final class KeyboardViewController: UIInputViewController {
    private struct IncomingRequest: Decodable {
        let id: String
        let text: String
        let returnToPrevious: Bool
        let createdAt: Double
        let expiresAt: Double
    }

    private struct OutgoingAck: Encodable {
        let id: String
        let ok: Bool
        let insertedLength: Int
        let at: Double
    }

    private static let baseURL = "http://127.0.0.1:47821"
    private let statusLabel = UILabel()
    private let switchButton = UIButton(type: .system)
    private var pollTimer: Timer?
    private var inFlight = false
    private var handledIDs = Set<String>()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 2.0
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateAccessBanner()
        pollNow()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateAccessBanner()
        pollNow()
        startPolling()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopPolling()
    }

    deinit {
        pollTimer?.invalidate()
    }

    // MARK: - Compact UI

    private func buildUI() {
        guard let root = view else { return }
        root.backgroundColor = .secondarySystemBackground

        let container = UIStackView()
        container.axis = .horizontal
        container.alignment = .center
        container.spacing = 12
        container.translatesAutoresizingMaskIntoConstraints = false

        let badge = UILabel()
        badge.text = "AgentFlick"
        badge.font = .systemFont(ofSize: 13, weight: .semibold)
        badge.textColor = .systemBlue
        badge.setContentHuggingPriority(.required, for: .horizontal)

        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 2
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.text = "自動入力待機中..."

        var config = UIButton.Configuration.tinted()
        config.title = "🌐 戻る"
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        switchButton.configuration = config
        switchButton.setContentHuggingPriority(.required, for: .horizontal)
        switchButton.addTarget(self, action: #selector(handleSwitchKeyboard), for: .touchUpInside)

        container.addArrangedSubview(badge)
        container.addArrangedSubview(statusLabel)
        container.addArrangedSubview(switchButton)
        root.addSubview(container)

        let heightConstraint = root.heightAnchor.constraint(equalToConstant: 64)
        heightConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heightConstraint,
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            container.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
    }

    private func updateAccessBanner() {
        if !hasFullAccess {
            statusLabel.text = "設定 → キーボード → AgentFlick で「フルアクセスを許可」をオンにしてください"
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.textColor = .secondaryLabel
        }
    }

    @objc private func handleSwitchKeyboard() {
        advanceToNextInputMode()
    }

    // MARK: - Loopback IPC

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.pollNow()
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollNow() {
        guard hasFullAccess, !inFlight else { return }
        guard let url = URL(string: Self.baseURL + "/next") else { return }
        inFlight = true

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.0

        session.dataTask(with: req) { [weak self] data, response, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                guard let http = response as? HTTPURLResponse else {
                    self.statusLabel.text = "Adv Pilot 待機中に自動入力します"
                    return
                }
                if http.statusCode == 204 {
                    self.statusLabel.text = "Adv Pilot 接続済み（待機中）"
                    return
                }
                guard http.statusCode == 200,
                      let data,
                      let item = try? JSONDecoder().decode(IncomingRequest.self, from: data) else {
                    return
                }
                self.apply(item)
            }
        }.resume()
    }

    private func apply(_ item: IncomingRequest) {
        let now = Date().timeIntervalSince1970
        guard now < item.expiresAt else { return }
        guard !handledIDs.contains(item.id) else { return }
        handledIDs.insert(item.id)
        if handledIDs.count > 32 { handledIDs.removeAll() }

        textDocumentProxy.insertText(item.text)
        statusLabel.text = "入力完了（\(item.text.count)文字）"
        sendAck(id: item.id, length: item.text.count)

        if item.returnToPrevious {
            stopPolling()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.advanceToNextInputMode()
            }
        }
    }

    private func sendAck(id: String, length: Int) {
        guard let url = URL(string: Self.baseURL + "/ack"),
              let body = try? JSONEncoder().encode(
                OutgoingAck(id: id, ok: true, insertedLength: length, at: Date().timeIntervalSince1970)
              ) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 1.0
        session.dataTask(with: req) { _, _, _ in }.resume()
    }
}
