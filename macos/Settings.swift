import Cocoa
import CoreImage.CIFilterBuiltins
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            excludedAppsTab
                .tabItem { Label("Excluded Apps", systemImage: "app.dashed") }
            translationTab
                .tabItem { Label("Translation", systemImage: "globe") }
        }
        .padding(16)
        .frame(width: 440, height: 300)
    }

    private var generalTab: some View {
        Form {
            Toggle("Enable Keyswap", isOn: $model.enabled)
            Toggle("Auto-correct while typing (on Space)", isOn: $model.autoMode)
            Toggle("Beep when Accessibility permission is revoked", isOn: $model.beepOnRevoke)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Shortcuts").font(.headline)
                Text("• Shift + Backspace — Fix last typed / Undo auto-correct").font(.caption).foregroundColor(.secondary)
                Text("• Ctrl + Shift + Space — Convert selected text").font(.caption).foregroundColor(.secondary)
                Text("• Ctrl + Shift + T — Translate selected text").font(.caption).foregroundColor(.secondary)
                Text("• Ctrl + Option + Space — Toggle Auto-correct").font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var excludedAppsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Auto-correct is paused in these apps (manual Shift+Backspace still works):")
                .font(.caption)
                .foregroundColor(.secondary)

            List {
                ForEach(model.excludedApps, id: \.self) { bid in
                    HStack {
                        Text(bid).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(action: { model.removeExcluded(bid) }) {
                            Image(systemName: "trash").foregroundColor(.red)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                Menu("+ Add Running App") {
                    ForEach(model.runningApps(), id: \.bundleID) { app in
                        Button("\(app.name) (\(app.bundleID))") {
                            model.addExcluded(app.bundleID)
                        }
                    }
                }
                Spacer()
                Button("Reset Defaults") { model.resetExcludedDefaults() }
            }
        }
    }

    private var translationTab: some View {
        Form {
            Picker("Engine", selection: $model.translateEngine) {
                Text("Apple Translation (Offline)").tag(TranslationEngine.apple)
                Text("External API (OpenAI-compatible)").tag(TranslationEngine.api)
            }
            Picker("Default Target", selection: $model.targetLang) {
                ForEach(TargetLanguage.allCases) { lang in
                    Text(lang.label).tag(lang)
                }
            }
            if model.translateEngine == .api {
                Divider()
                TextField("Endpoint URL", text: $model.apiEndpoint)
                SecureField("API Key", text: $model.apiKey)
                TextField("Model", text: $model.apiModel)
                HStack {
                    Spacer()
                    Button("Save API Config") { model.saveAPIConfig() }
                    if model.apiSaved {
                        Text("Saved ✓").font(.caption).foregroundColor(.green)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var enabled: Bool { didSet { onSync?() } }
    @Published var autoMode: Bool { didSet { onSync?() } }
    @Published var beepOnRevoke: Bool { didSet { onSync?() } }
    @Published var translateEngine: TranslationEngine { didSet { onSync?() } }
    @Published var targetLang: TargetLanguage { didSet { onSync?() } }
    @Published var excludedApps: [String] { didSet { onSync?() } }

    @Published var apiEndpoint: String
    @Published var apiKey: String
    @Published var apiModel: String
    @Published var apiSaved = false

    var onSync: (() -> Void)?

    static let defaultExcluded = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.microsoft.VSCode",
        "dev.warp.Warp-Stable"
    ]

    init(enabled: Bool, autoMode: Bool, beepOnRevoke: Bool,
         translateEngine: TranslationEngine, targetLang: TargetLanguage,
         excludedApps: [String]) {
        self.enabled = enabled
        self.autoMode = autoMode
        self.beepOnRevoke = beepOnRevoke
        self.translateEngine = translateEngine
        self.targetLang = targetLang
        self.excludedApps = excludedApps
        let cfg = ExternalAPIConfig.ensureAndLoad()
        self.apiEndpoint = cfg.endpoint
        self.apiKey = cfg.apiKey
        self.apiModel = cfg.model
    }

    func addExcluded(_ bundleID: String) {
        guard !bundleID.isEmpty, !excludedApps.contains(bundleID) else { return }
        excludedApps.append(bundleID)
        excludedApps.sort()
    }

    func removeExcluded(_ bundleID: String) {
        excludedApps.removeAll { $0 == bundleID }
    }

    func resetExcludedDefaults() {
        excludedApps = SettingsModel.defaultExcluded
    }

    func runningApps() -> [(name: String, bundleID: String)] {
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bid = app.bundleIdentifier, bid != own, let name = app.localizedName else { return nil }
                return (name, bid)
            }
            .sorted { $0.name < $1.name }
    }

    func saveAPIConfig() {
        let cfg = ExternalAPIConfig(endpoint: apiEndpoint.trimmingCharacters(in: .whitespaces),
                                    apiKey: apiKey.trimmingCharacters(in: .whitespaces),
                                    model: apiModel.trimmingCharacters(in: .whitespaces))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: ExternalAPIConfig.url)
            apiSaved = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.apiSaved = false }
        }
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(model: SettingsModel) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            let w = NSWindow(contentViewController: host)
            w.title = "Keyswap Settings"
            w.styleMask = [.titled, .closable]
            w.center()
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum DonateMethod: String, CaseIterable, Identifiable {
    case promptPay = "PromptPay"
    case eth = "ETH"
    case bnb = "BNB"
    case btc = "BTC"

    var id: String { rawValue }

    var address: String? {
        switch self {
        case .promptPay: return nil
        case .eth: return "0x077A974dE5bF89B98d9E6031e20C1AeFfe73e3D5"
        case .bnb: return "0x077A974dE5bF89B98d9E6031e20C1AeFfe73e3D5"
        case .btc: return "bc1qg5z9z9cmuye7e8ls7qqc7szurecwxm6xqlg9mk"
        }
    }

    var subtitle: String {
        switch self {
        case .promptPay: return "Scan this Thai QR (PromptPay) to support development."
        case .eth: return "Ethereum (ERC-20)"
        case .bnb: return "BNB Smart Chain (BEP-20)"
        case .btc: return "Bitcoin (Native SegWit)"
        }
    }
}

private func makeQRCode(_ string: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(string.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    let rep = NSCIImageRep(ciImage: scaled)
    let img = NSImage(size: rep.size)
    img.addRepresentation(rep)
    return img
}

@MainActor
final class DonateState: ObservableObject {
    @Published var method: DonateMethod = .promptPay { didSet { copied = false } }
    @Published var copied = false

    func copy(_ addr: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(addr, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.copied = false }
    }
}

struct DonateView: View {
    @ObservedObject var state: DonateState
    let repoURL: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Support Keyswap")
                .font(.headline)

            Picker("", selection: $state.method) {
                ForEach(DonateMethod.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(state.method.subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            if let addr = state.method.address {
                if let qr = makeQRCode(addr) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 200, height: 200)
                        .padding(10)
                        .background(Color.white)
                        .cornerRadius(10)
                }
                Text(addr)
                    .font(.system(size: 10.5, design: .monospaced))
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                Button(state.copied ? "Copied ✓" : "Copy Address") {
                    state.copy(addr)
                }
                .controlSize(.small)
            } else if let path = Bundle.main.path(forResource: "donate-qr", ofType: "jpg"),
                      let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 240, height: 270)
                    .cornerRadius(10)
            }

            HStack(spacing: 10) {
                Button("GitHub") {
                    if let url = URL(string: repoURL) { NSWorkspace.shared.open(url) }
                }
                Button("Close") { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 340)
    }
}

@MainActor
final class DonateWindowController {
    private var window: NSWindow?
    private let state = DonateState()

    func show(repoURL: String) {
        if window == nil {
            let host = NSHostingController(rootView: DonateView(state: state, repoURL: repoURL) { [weak self] in
                self?.window?.orderOut(nil)
            })
            let w = NSWindow(contentViewController: host)
            w.title = "Support Keyswap"
            w.styleMask = [.titled, .closable]
            w.center()
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
