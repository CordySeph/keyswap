import Cocoa
import SwiftUI
import Translation

enum TranslationEngine: String {
    case apple
    case api
}

enum TargetLanguage: String, CaseIterable, Identifiable {
    case auto = "auto"
    case en = "en"
    case th = "th"
    case ja = "ja"
    case zh = "zh"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"
    case vi = "vi"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Auto (TH ↔ EN)"
        case .en: return "English"
        case .th: return "Thai (ไทย)"
        case .ja: return "Japanese (日本語)"
        case .zh: return "Chinese (中文)"
        case .ko: return "Korean (한국어)"
        case .fr: return "French"
        case .de: return "German"
        case .es: return "Spanish"
        case .vi: return "Vietnamese"
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .en: return "EN"
        case .th: return "TH"
        case .ja: return "JA"
        case .zh: return "ZH"
        case .ko: return "KO"
        case .fr: return "FR"
        case .de: return "DE"
        case .es: return "ES"
        case .vi: return "VI"
        }
    }

    func resolvedTarget(sourceIsThai: Bool) -> (code: String, name: String) {
        if self == .auto {
            return sourceIsThai ? ("en", "English") : ("th", "Thai")
        }
        return (rawValue, label)
    }
}

struct ExternalAPIConfig: Codable {
    var endpoint: String
    var apiKey: String
    var model: String

    static let url = WordLists.dir.appendingPathComponent("translate_api.json")

    static func ensureAndLoad() -> ExternalAPIConfig {
        let fm = FileManager.default
        try? fm.createDirectory(at: WordLists.dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            let sample = ExternalAPIConfig(
                endpoint: "https://api.openai.com/v1/chat/completions",
                apiKey: "",
                model: "gpt-4o-mini"
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(sample) {
                try? data.write(to: url)
            }
            return sample
        }
        guard let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(ExternalAPIConfig.self, from: data) else {
            return ExternalAPIConfig(endpoint: "https://api.openai.com/v1/chat/completions", apiKey: "", model: "gpt-4o-mini")
        }
        return cfg
    }
}

@MainActor
final class TranslationState: ObservableObject {
    @Published var sourceText = ""
    @Published var translatedText = ""
    @Published var errorMessage: String?
    @Published var isLoading = false
    @Published var directionLabel = "EN → TH"
    @Published var engine: TranslationEngine = .apple
    @Published var targetLang: TargetLanguage = .auto
    @Published var appleConfig: TranslationSession.Configuration?
    @Published var requestID = UUID()
    private var sourceIsThai = false

    var onCopy: ((String) -> Void)?
    var onReplace: ((String) -> Void)?
    var onClose: (() -> Void)?

    func start(text: String, engine: TranslationEngine, sourceIsThai: Bool, targetLang: TargetLanguage) {
        self.sourceText = text
        self.engine = engine
        self.sourceIsThai = sourceIsThai
        self.targetLang = targetLang
        runTranslation()
    }

    func changeTarget(_ lang: TargetLanguage) {
        targetLang = lang
        runTranslation()
    }

    private func runTranslation() {
        self.translatedText = ""
        self.errorMessage = nil
        self.isLoading = true
        let resolved = targetLang.resolvedTarget(sourceIsThai: sourceIsThai)
        self.directionLabel = "→ \(resolved.code.uppercased())"
        self.requestID = UUID()

        if engine == .apple {
            self.appleConfig = nil
            Task { await self.translateWithApple(text: sourceText, sourceCode: sourceIsThai ? "th" : "en", targetCode: resolved.code) }
        } else {
            self.appleConfig = nil
            Task { await self.translateWithAPI(text: sourceText, targetName: resolved.name) }
        }
    }

    private func translateWithApple(text: String, sourceCode: String, targetCode: String) async {
        let currentID = self.requestID
        let source = Locale.Language(identifier: sourceCode)
        let target = Locale.Language(identifier: targetCode)
        let status = await LanguageAvailability().status(from: source, to: target)
        guard self.requestID == currentID else { return }
        if status == .installed {
            do {
                let session = TranslationSession(installedSource: source, target: target)
                let response = try await session.translate(text)
                guard self.requestID == currentID else { return }
                self.translatedText = response.targetText
                self.isLoading = false
            } catch {
                guard self.requestID == currentID else { return }
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        } else if status == .supported {
            // Fall back to SwiftUI .translationTask so macOS can prompt to download the language pack.
            NSApp.activate(ignoringOtherApps: true)
            self.appleConfig = TranslationSession.Configuration(source: source, target: target)
        } else {
            self.errorMessage = "Language pair (\(sourceCode) → \(targetCode)) is not supported by Apple Translation on this Mac."
            self.isLoading = false
        }
    }

    private func translateWithAPI(text: String, targetName: String) async {
        let cfg = ExternalAPIConfig.ensureAndLoad()
        let isLocal = cfg.endpoint.contains("localhost") || cfg.endpoint.contains("127.0.0.1")
        guard !cfg.apiKey.isEmpty || isLocal else {
            self.isLoading = false
            self.errorMessage = "Please set your API key in translate_api.json (Menu → Translation → Configure External API…)."
            return
        }
        guard let url = URL(string: cfg.endpoint) else {
            self.isLoading = false
            self.errorMessage = "Invalid API endpoint URL."
            return
        }
        let targetLang = targetName
        let body: [String: Any] = [
            "model": cfg.model,
            "messages": [
                ["role": "system", "content": "Translate the user's text naturally into \(targetLang). Output only the translation, no explanations."],
                ["role": "user", "content": text]
            ],
            "temperature": 0.2
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.apiKey.isEmpty {
            req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 20
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                self.errorMessage = "API error (\(http.statusCode)): \(msg.prefix(160))"
            } else if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let message = choices.first?["message"] as? [String: Any],
                      let content = message["content"] as? String {
                self.translatedText = content.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                self.errorMessage = "Unexpected response format from API."
            }
        } catch {
            self.errorMessage = "Request failed: \(error.localizedDescription)"
        }
        self.isLoading = false
    }
}

struct TranslationView: View {
    @ObservedObject var state: TranslationState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Keyswap Translate")
                    .font(.system(size: 12, weight: .semibold))
                Picker("", selection: Binding(
                    get: { state.targetLang },
                    set: { state.changeTarget($0) }
                )) {
                    ForEach(TargetLanguage.allCases) { lang in
                        Text(lang.shortLabel).tag(lang)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.mini)
                .frame(width: 68)
                Text(state.engine == .apple ? "Apple" : "API")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12))
                    .cornerRadius(4)
                Spacer()
                Button(action: { state.onClose?() }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            Text(state.sourceText)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .lineLimit(3)
                .textSelection(.enabled)

            Divider()

            Group {
                if state.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Translating…").font(.system(size: 12)).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else if let err = state.errorMessage {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        Text(state.translatedText)
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
            }

            HStack {
                Spacer()
                Button("Copy") { state.onCopy?(state.translatedText) }
                    .disabled(state.translatedText.isEmpty)
                Button("Replace") { state.onReplace?(state.translatedText) }
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(state.translatedText.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 360)
        .translationTask(state.appleConfig) { session in
            let currentID = state.requestID
            do {
                let response = try await session.translate(state.sourceText)
                await MainActor.run {
                    guard state.requestID == currentID else { return }
                    state.translatedText = response.targetText
                    state.isLoading = false
                }
            } catch {
                await MainActor.run {
                    guard state.requestID == currentID else { return }
                    state.errorMessage = error.localizedDescription
                    state.isLoading = false
                }
            }
        }
    }
}

final class EscapePanel: NSPanel {
    var onEscape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
final class TranslationController {
    let state = TranslationState()
    private var panel: EscapePanel?

    func show(text: String, engine: TranslationEngine, sourceIsThai: Bool, targetLang: TargetLanguage,
              onCopy: @escaping (String) -> Void, onReplace: @escaping (String) -> Void) {
        state.onCopy = { [weak self] t in onCopy(t); self?.close() }
        state.onReplace = { [weak self] t in self?.close(); onReplace(t) }
        state.onClose = { [weak self] in self?.close() }

        if panel == nil {
            let host = NSHostingController(rootView: TranslationView(state: state))
            let p = EscapePanel(contentViewController: host)
            p.styleMask = [.titled, .closable, .fullSizeContentView, .nonactivatingPanel]
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isFloatingPanel = true
            p.hidesOnDeactivate = false
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            p.setContentSize(NSSize(width: 360, height: 220))
            p.onEscape = { [weak self] in self?.close() }
            panel = p
        }

        state.start(text: text, engine: engine, sourceIsThai: sourceIsThai, targetLang: targetLang)

        if let p = panel {
            let mouse = NSEvent.mouseLocation
            let size = p.frame.size
            var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 16)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
                let f = screen.visibleFrame
                origin.x = min(max(origin.x, f.minX + 8), f.maxX - size.width - 8)
                origin.y = min(max(origin.y, f.minY + 8), f.maxY - size.height - 8)
            }
            p.setFrameOrigin(origin)
            p.orderFrontRegardless()
        }
    }

    func close() {
        panel?.orderOut(nil)
    }
}
