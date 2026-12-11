import Cocoa
import Carbon.HIToolbox
import ServiceManagement
import CKeyswap

/// Character tables derived from the installed macOS keyboard layouts (so Dvorak,
/// Pattachote, etc. work): same physical key -> Latin char <-> Thai char.
final class LayoutMap {
    var enToTh: [UInt32: UInt32] = [:]
    var thToEn: [UInt32: UInt32] = [:]

    static func isThai(_ c: UInt32) -> Bool { (0x0E00...0x0E7F).contains(c) }

    static func source(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue(),
              CFArrayGetCount(list) > 0 else { return nil }
        return Unmanaged<TISInputSource>.fromOpaque(CFArrayGetValueAtIndex(list, 0)).takeUnretainedValue()
    }

    /// All installed keyboard layouts as (id, name).
    static func allLayouts() -> [(id: String, name: String, ascii: Bool)] {
        guard let list = TISCreateInputSourceList(nil, true)?.takeRetainedValue() else { return [] }
        var out: [(String, String, Bool)] = []
        for i in 0..<CFArrayGetCount(list) {
            let src = Unmanaged<TISInputSource>.fromOpaque(CFArrayGetValueAtIndex(list, i)).takeUnretainedValue()
            guard let idp = TISGetInputSourceProperty(src, kTISPropertyInputSourceID),
                  TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) != nil else { continue }
            let id = Unmanaged<CFString>.fromOpaque(idp).takeUnretainedValue() as String
            guard id.hasPrefix("com.apple.keylayout.") else { continue }
            var name = id
            if let np = TISGetInputSourceProperty(src, kTISPropertyLocalizedName) {
                name = Unmanaged<CFString>.fromOpaque(np).takeUnretainedValue() as String
            }
            var ascii = false
            if let ap = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsASCIICapable) {
                ascii = CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ap).takeUnretainedValue())
            }
            out.append((id, name, ascii))
        }
        return out.sorted { $0.1 < $1.1 }
    }

    /// keyCode*2 + (shift ? 1 : 0) -> produced character.
    static func keyTable(_ src: TISInputSource) -> [Int: UInt32] {
        guard let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue()
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
        var table: [Int: UInt32] = [:]
        for key in 0...50 where ![36, 48, 49].contains(key) {
            for shift in 0...1 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let st = UCKeyTranslate(layout, UInt16(key), UInt16(kUCKeyActionDown),
                                        UInt32(shift == 1 ? (shiftKey >> 8) & 0xFF : 0),
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &dead, 4, &len, &chars)
                if st == 0, len == 1, chars[0] >= 0x20 { table[key * 2 + shift] = UInt32(chars[0]) }
            }
        }
        return table
    }

    func rebuild(latinID: String, thaiID: String) {
        enToTh = [:]; thToEn = [:]
        guard let l = LayoutMap.source(id: latinID), let t = LayoutMap.source(id: thaiID) else { return }
        let lt = LayoutMap.keyTable(l), tt = LayoutMap.keyTable(t)
        for (k, lc) in lt.sorted(by: { $0.key < $1.key }) {
            guard let tc = tt[k], LayoutMap.isThai(tc), !LayoutMap.isThai(lc) else { continue }
            if enToTh[lc] == nil { enToTh[lc] = tc }
            if thToEn[tc] == nil { thToEn[tc] = lc }
        }
    }

    /// dir: 1 = Latin -> Thai, 2 = Thai -> Latin. Unmapped characters are returned unchanged.
    func map(dir: Int32, _ c: UInt32) -> UInt32 {
        (dir == 1 ? enToTh[c] : dir == 2 ? thToEn[c] : nil) ?? c
    }
}

/// User word lists, stored as plain text files (one word per line, `#` for comments).
///  - always.txt: words typed on the wrong layout that must always be converted
///  - never.txt:  words that must never be converted (auto-learned when you undo a correction)
final class WordLists {
    var always = Set<String>()
    var never = Set<String>()
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Keyswap")

    func load() {
        let fm = FileManager.default
        try? fm.createDirectory(at: WordLists.dir, withIntermediateDirectories: true)
        for (name, header) in [("always.txt", "# Words that are ALWAYS converted (as you typed them), one per line.\n"),
                               ("never.txt", "# Words that are NEVER converted, one per line.\n")] {
            let url = WordLists.dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: url.path) { try? header.write(to: url, atomically: true, encoding: .utf8) }
        }
        always = WordLists.read("always.txt")
        never = WordLists.read("never.txt")
    }

    static func read(_ name: String) -> Set<String> {
        let url = dir.appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }

    func addNever(_ w: String) {
        guard never.insert(w).inserted else { return }
        let url = WordLists.dir.appendingPathComponent("never.txt")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write((w + "\n").data(using: .utf8)!); try? h.close()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = keyswap_new()
    var statusItem: NSStatusItem!
    var tap: CFMachPort?
    /// One entry per recent keystroke (the characters it produced), for Shift+Backspace fixing.
    var typed: [String] = []
    static let marker: Int64 = 0x4B53 // tags our own synthetic events
    static let repoURL = "https://github.com/CordySeph/keyswap"
    let layouts = LayoutMap()
    let lists = WordLists()
    let defaults = UserDefaults.standard
    var autoMode: Bool { didSet { defaults.set(autoMode, forKey: "auto") } }
    var latinID: String { didSet { defaults.set(latinID, forKey: "latinID") } }
    var thaiID: String { didSet { defaults.set(thaiID, forKey: "thaiID") } }
    /// The last automatic correction, so Shift+Backspace right after it can undo it exactly.
    var lastAuto: (original: String, converted: String, dir: Int32)?
    var autoItem: NSMenuItem!
    var enabledItem: NSMenuItem!
    var latinMenu: NSMenu!
    var thaiMenu: NSMenu!
    var translateEngine: TranslationEngine { didSet { defaults.set(translateEngine.rawValue, forKey: "translateEngine") } }
    var targetLang: TargetLanguage { didSet { defaults.set(targetLang.rawValue, forKey: "targetLang") } }
    var beepOnRevoke: Bool { didSet { defaults.set(beepOnRevoke, forKey: "beepOnRevoke") } }
    var excludedApps: [String] { didSet { defaults.set(excludedApps, forKey: "excludedApps") } }
    var appleTranslateItem: NSMenuItem!
    var apiTranslateItem: NSMenuItem!
    var translator: TranslationController?
    var settingsWindow: SettingsWindowController?
    var settingsModel: SettingsModel?
    var donateWindow: DonateWindowController?

    override init() {
        let d = UserDefaults.standard
        autoMode = d.object(forKey: "auto") as? Bool ?? true
        translateEngine = TranslationEngine(rawValue: d.string(forKey: "translateEngine") ?? "") ?? .apple
        targetLang = TargetLanguage(rawValue: d.string(forKey: "targetLang") ?? "") ?? .auto
        beepOnRevoke = d.object(forKey: "beepOnRevoke") as? Bool ?? true
        excludedApps = d.stringArray(forKey: "excludedApps") ?? SettingsModel.defaultExcluded
        let all = LayoutMap.allLayouts()
        latinID = d.string(forKey: "latinID")
            ?? (all.first { $0.id.hasSuffix(".ABC") }?.id ?? "com.apple.keylayout.US")
        thaiID = d.string(forKey: "thaiID")
            ?? (all.first { $0.id == "com.apple.keylayout.Thai" }?.id ?? all.first { $0.id.contains("Thai") }?.id ?? "com.apple.keylayout.Thai")
        super.init()
        enabled = d.object(forKey: "enabled") as? Bool ?? true
        layouts.rebuild(latinID: latinID, thaiID: thaiID)
        lists.load()
    }

    func isThai(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }
    }

    // MARK: - Word-level language detection

    /// A run of plain letters (>= 3) that the English spell checker accepts is a real English word.
    func isEnglishWord(_ w: String) -> Bool {
        guard w.count >= 3, w.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0 == "'") })
        else { return false }
        let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound
    }

    /// Does this string look like real Thai? Uses macOS's Thai word segmenter: gibberish falls
    /// apart into single characters, real words stay in chunks of 2+. Also rejects words that
    /// start with a vowel/tone mark, which Thai spelling never allows.
    func looksLikeThai(_ w: String) -> Bool {
        // Strip leading/trailing punctuation or digits so "ทดสอบ." or "(ไทย)" still counts as valid Thai.
        let trimmed = w.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.decimalDigits).union(.symbols))
        let scalars = Array(trimmed.unicodeScalars)
        guard let first = scalars.first, scalars.allSatisfy({ (0x0E00...0x0E7F).contains($0.value) }) else { return false }
        let v = first.value
        if v == 0x0E31 || (0x0E34...0x0E3A).contains(v) || (0x0E47...0x0E4E).contains(v) { return false }
        let ns = trimmed as NSString
        let tok = CFStringTokenizerCreate(nil, trimmed as CFString, CFRangeMake(0, ns.length),
                                          kCFStringTokenizerUnitWord, CFLocaleCreate(nil, CFLocaleIdentifier("th" as CFString)))
        var lengths: [Int] = []
        while CFStringTokenizerAdvanceToNextToken(tok).rawValue != 0 {
            lengths.append(CFStringTokenizerGetCurrentTokenRange(tok).length)
        }
        return lengths.count <= 1 || lengths.allSatisfy { $0 >= 2 }
    }

    /// Latin word that is not English but turns into plausible Thai: Thai typed on the English layout.
    func isMisTypedLatin(_ word: String) -> Bool {
        if lists.never.contains(word) { return false }
        if lists.always.contains(word) { return true }
        guard !isThai(word), !isEnglishWord(word) else { return false }
        return looksLikeThai(String(convertWord(word, dir: 1)))
    }

    /// Thai word that is gibberish as Thai: English typed on the Thai layout.
    func isMisTypedThai(_ word: String) -> Bool {
        if lists.never.contains(word) { return false }
        if lists.always.contains(word) { return isThai(word) }
        return isThai(word) && !looksLikeThai(word)
    }

    /// Split into runs of Thai vs non-Thai non-whitespace so Thai+English without a space
    /// (e.g. "เปิดฟรีผ่github") are evaluated separately instead of corrupting each other.
    func tokens(_ s: String) -> [(text: String, isSpace: Bool)] {
        var out: [(String, Bool)] = []
        var cur = String.UnicodeScalarView()
        var curKind = -1 // 0 = space, 1 = thai, 2 = other
        func flush() {
            if !cur.isEmpty { out.append((String(cur), curKind == 0)); cur = String.UnicodeScalarView() }
        }
        for u in s.unicodeScalars {
            let kind = u.properties.isWhitespace ? 0 : ((0x0E00...0x0E7F).contains(u.value) ? 1 : 2)
            if kind != curKind { flush(); curKind = kind }
            cur.append(u)
        }
        flush()
        return out
    }

    func words(_ s: String) -> [String] {
        tokens(s).filter { !$0.isSpace }.map { $0.text }
    }

    /// If any word looks like Thai typed on the English layout, fix just those words and leave
    /// the rest. Otherwise any Thai text is assumed to be English typed on the Thai layout.
    func wantsEnglish(_ s: String) -> Bool {
        let ws = words(s)
        if ws.contains(where: isMisTypedLatin) { return false }
        return ws.contains(where: isThai)
    }

    func convert(_ s: String, dir: Int32) -> String {
        let toks = tokens(s)
        let ws = toks.filter { !$0.isSpace }.map { $0.text }
        // Convert only words that are clearly mistyped; if none are, convert every source-script word.
        let flagged = dir == 1 ? ws.contains(where: isMisTypedLatin) : ws.contains(where: isMisTypedThai)
        func shouldConvert(_ w: String) -> Bool {
            if flagged { return dir == 1 ? isMisTypedLatin(w) : isMisTypedThai(w) }
            return dir == 1 ? !isEnglishWord(w) : true
        }
        var out = String.UnicodeScalarView()
        for t in toks {
            if t.isSpace { out.append(contentsOf: t.text.unicodeScalars) }
            else { out.append(contentsOf: shouldConvert(t.text) ? convertWord(t.text, dir: dir) : t.text.unicodeScalars) }
        }
        return String(out)
    }

    func convertWord(_ s: String, dir: Int32) -> String.UnicodeScalarView {
        String.UnicodeScalarView(s.unicodeScalars.compactMap { u in
            let thai = (0x0E00...0x0E7F).contains(u.value)
            if dir == 2 && !thai { return u }
            if dir == 1 && thai { return u }
            return Unicode.Scalar(layouts.map(dir: dir, u.value))
        })
    }

    func selectInputSource(thai: Bool) {
        if let src = LayoutMap.source(id: thai ? thaiID : latinID) {
            let r = TISSelectInputSource(src)
            NSLog("keyswap: select %@ -> %d", thai ? thaiID : latinID, r)
        } else {
            NSLog("keyswap: input source not found (thai=%d)", thai ? 1 : 0)
        }
    }

    var enabled = true { didSet { defaults.set(enabled, forKey: "enabled") } }

    @objc func toggleEnabled(_ item: NSMenuItem) {
        enabled.toggle()
        typed.removeAll()
        refreshUI()
    }

    @objc func pickLatin(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { latinID = id; layouts.rebuild(latinID: latinID, thaiID: thaiID); refreshUI() }
    }

    @objc func pickThai(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { thaiID = id; layouts.rebuild(latinID: latinID, thaiID: thaiID); refreshUI() }
    }

    @objc func openLists() {
        lists.load()
        NSWorkspace.shared.open(WordLists.dir)
    }

    @objc func reloadLists() { lists.load() }

    @objc func pickAppleTranslate() { translateEngine = .apple; refreshUI() }
    @objc func pickAPITranslate() { translateEngine = .api; refreshUI() }
    @objc func configureTranslateAPI() {
        _ = ExternalAPIConfig.ensureAndLoad()
        NSWorkspace.shared.open(ExternalAPIConfig.url)
    }

    @objc func reportBug() {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let body = """
        **Describe the bug**
        (What happened? If it's a wrong conversion, please include an example.)

        **Environment**
        - Keyswap: \(ver)
        - macOS: \(os)
        - Auto-correct: \(autoMode ? "On" : "Off")
        - Layouts: \(latinID) / \(thaiID)
        - Translation: \(translateEngine.rawValue)
        """
        var comps = URLComponents(string: "\(AppDelegate.repoURL)/issues/new")
        comps?.queryItems = [
            URLQueryItem(name: "title", value: "[Bug] "),
            URLQueryItem(name: "body", value: body)
        ]
        if let url = comps?.url { NSWorkspace.shared.open(url) }
    }

    @objc func openDonate() {
        Task { @MainActor in
            let win = self.donateWindow ?? DonateWindowController()
            self.donateWindow = win
            win.show(repoURL: AppDelegate.repoURL)
        }
    }

    @objc func openSettings() {
        Task { @MainActor in
            let model = self.settingsModel ?? SettingsModel(
                enabled: self.enabled,
                autoMode: self.autoMode,
                beepOnRevoke: self.beepOnRevoke,
                translateEngine: self.translateEngine,
                targetLang: self.targetLang,
                excludedApps: self.excludedApps
            )
            model.enabled = self.enabled
            model.autoMode = self.autoMode
            model.beepOnRevoke = self.beepOnRevoke
            model.translateEngine = self.translateEngine
            model.targetLang = self.targetLang
            model.excludedApps = self.excludedApps
            model.onSync = { [weak self, weak model] in
                guard let self, let model else { return }
                self.enabled = model.enabled
                self.autoMode = model.autoMode
                self.beepOnRevoke = model.beepOnRevoke
                self.translateEngine = model.translateEngine
                self.targetLang = model.targetLang
                self.excludedApps = model.excludedApps
                self.refreshUI()
            }
            self.settingsModel = model
            let win = self.settingsWindow ?? SettingsWindowController()
            self.settingsWindow = win
            win.show(model: model)
        }
    }

    /// Ctrl+Shift+T: copy selected text and show floating translation popup.
    @objc func translateSelection() {
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        let before = pb.changeCount
        post(keyCode: 8, flags: .maskCommand) // Cmd+C
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            guard pb.changeCount != before, let text = pb.string(forType: .string), !text.isEmpty else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            // Restore clipboard immediately so we don't clobber the user's clipboard.
            pb.clearContents()
            if let saved { pb.setString(saved, forType: .string) }
            let sourceIsThai = isThai(trimmed)
            Task { @MainActor in
                let ctrl = self.translator ?? TranslationController()
                self.translator = ctrl
                ctrl.show(
                    text: trimmed,
                    engine: self.translateEngine,
                    sourceIsThai: sourceIsThai,
                    targetLang: self.targetLang,
                    onCopy: { translated in
                        let p = NSPasteboard.general
                        p.clearContents()
                        p.setString(translated, forType: .string)
                    },
                    onReplace: { [weak self] translated in
                        guard let self else { return }
                        let p = NSPasteboard.general
                        let prev = p.string(forType: .string)
                        p.clearContents()
                        p.setString(translated, forType: .string)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            self.post(keyCode: 9, flags: .maskCommand) // Cmd+V
                            self.typed.removeAll()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                let p2 = NSPasteboard.general
                                p2.clearContents()
                                if let prev { p2.setString(prev, forType: .string) }
                            }
                        }
                    }
                )
            }
        }
    }

    /// Sync menu check marks and the menu bar icon with the current settings.
    func refreshUI() {
        autoItem?.state = autoMode ? .on : .off
        enabledItem?.state = enabled ? .on : .off
        appleTranslateItem?.state = translateEngine == .apple ? .on : .off
        apiTranslateItem?.state = translateEngine == .api ? .on : .off
        for it in latinMenu?.items ?? [] { it.state = (it.representedObject as? String) == latinID ? .on : .off }
        for it in thaiMenu?.items ?? [] { it.state = (it.representedObject as? String) == thaiID ? .on : .off }
        refreshTitle()
    }


    @objc func toggleLogin(_ item: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSLog("keyswap: launch-at-login failed: %@", "\(error)") }
        item.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    /// Ctrl+Shift+Space: convert the selected text (copy -> convert -> paste) and flip layout.
    func convertSelection() {
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        let before = pb.changeCount
        post(keyCode: 8, flags: .maskCommand) // Cmd+C
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            guard pb.changeCount != before, let text = pb.string(forType: .string), !text.isEmpty else { return }
            let toEnglish = wantsEnglish(text)
            let converted = convert(text, dir: toEnglish ? 2 : 1)
            pb.clearContents()
            pb.setString(converted, forType: .string)
            post(keyCode: 9, flags: .maskCommand) // Cmd+V
            typed.removeAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
                selectInputSource(thai: !toEnglish)
                pb.clearContents()
                if let saved { pb.setString(saved, forType: .string) }
            }
        }
    }

    func post(keyCode: CGKeyCode, text: String? = nil, flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: AppDelegate.marker)
            if let t = text, down {
                var u = Array(t.utf16)
                e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
            }
            e.post(tap: .cghidEventTap)
        }
    }

    /// Replace the last typed text with its other-language equivalent and flip the keyboard layout.
    func fixLastTyped() {
        let text = typed.joined()
        NSLog("keyswap: fix %d keys: %@", typed.count, text)
        var toEnglish = wantsEnglish(text)
        var converted = convert(text, dir: toEnglish ? 2 : 1)
        if let la = lastAuto, text.hasSuffix(la.converted + " ") {
            // Undo an automatic correction exactly, and remember the word so it isn't corrected again.
            converted = String(text.dropLast(la.converted.count + 1)) + la.original + " "
            toEnglish = la.dir == 1
            lists.addNever(la.original)
        }
        lastAuto = nil
        let oldScalars = Array(text.unicodeScalars)
        let newScalars = Array(converted.unicodeScalars)
        var prefix = 0
        while prefix < oldScalars.count && prefix < newScalars.count && oldScalars[prefix] == newScalars[prefix] {
            prefix += 1
        }
        let deleteCount = oldScalars.count - prefix
        let insertText = String(String.UnicodeScalarView(newScalars[prefix...]))
        guard deleteCount > 0 || !insertText.isEmpty else { return }
        for _ in 0..<deleteCount { post(keyCode: 51) }
        typed = newScalars.map { String($0) }
        // Brief pause after Backspaces so target apps finish deleting before receiving the replacement text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [self] in
            let units = Array(insertText.utf16)
            var i = 0
            while i < units.count {
                let end = min(i + 16, units.count)
                post(keyCode: 0, text: String(utf16CodeUnits: Array(units[i..<end]), count: end - i))
                i = end
            }
            // Switch layout only after the text is in, so the new layout can't interfere.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
                selectInputSource(thai: !toEnglish)
            }
        }
    }

    /// Called when Space is pressed: if the word just typed looks like the wrong layout, replace it.
    /// Returns true if the space was handled (the corrected word + space were typed instead).
    func autoCorrect() -> Bool {
        if let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, excludedApps.contains(bid) {
            return false
        }
        guard let spaceIdx = typed.lastIndex(of: " ").map({ $0 + 1 }) ?? Optional(0) else { return false }
        let entries = Array(typed[spaceIdx...])
        let word = entries.joined()
        guard word.unicodeScalars.count >= 3, entries.count == word.unicodeScalars.count else { return false }
        let lower = word.lowercased()
        if word.contains("@") || lower.contains("http") || lower.contains("www") { return false }
        if lists.never.contains(word) { return false }
        let forced = lists.always.contains(word)
        var dir: Int32 = 0
        if forced { dir = isThai(word) ? 2 : 1 }
        else if isMisTypedLatin(word) {
            // Skip acronyms and anything with digits.
            if word.unicodeScalars.contains(where: { $0.properties.numericType != nil }) { return false }
            if word.count <= 5, word == word.uppercased(), word.contains(where: { $0.isLetter }) { return false }
            dir = 1
        } else if isMisTypedThai(word) {
            // Only trust Thai -> English if the result is a real English word.
            if !isEnglishWord(String(convertWord(word, dir: 2))) { return false }
            dir = 2
        }
        guard dir != 0 else { return false }
        let converted = String(convertWord(word, dir: dir))
        guard converted != word else { return false }
        NSLog("keyswap: auto-correct %d keys", entries.count)
        for _ in 0..<entries.count { post(keyCode: 51) }
        typed.removeSubrange(spaceIdx...)
        typed.append(contentsOf: (converted + " ").unicodeScalars.map { String($0) })
        lastAuto = (word, converted, dir)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [self] in
            let units = Array((converted + " ").utf16)
            var i = 0
            while i < units.count {
                let end = min(i + 16, units.count)
                post(keyCode: 0, text: String(utf16CodeUnits: Array(units[i..<end]), count: end - i))
                i = end
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
                selectInputSource(thai: dir == 1)
            }
        }
        return true
    }

    @objc func toggleAuto() {
        autoMode.toggle()
        refreshUI()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshTitle()
        let menu = NSMenu()
        menu.addItem(withTitle: "About Keyswap", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        autoItem = menu.addItem(withTitle: "Auto-correct while typing", action: #selector(toggleAuto), keyEquivalent: "")
        autoItem.target = self
        enabledItem = menu.addItem(withTitle: "Enabled", action: #selector(toggleEnabled(_:)), keyEquivalent: "")
        enabledItem.target = self
        menu.addItem(withTitle: "Toggle remap mode", action: #selector(toggle), keyEquivalent: "t").target = self
        menu.addItem(.separator())
        latinMenu = NSMenu(); thaiMenu = NSMenu()
        let all = LayoutMap.allLayouts()
        for l in all where l.ascii && !l.id.contains("Thai") {
            let it = latinMenu.addItem(withTitle: l.name, action: #selector(pickLatin(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = l.id
        }
        for l in all where l.id.contains("Thai") {
            let it = thaiMenu.addItem(withTitle: l.name, action: #selector(pickThai(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = l.id
        }
        menu.addItem(withTitle: "English layout", action: nil, keyEquivalent: "").submenu = latinMenu
        menu.addItem(withTitle: "Thai layout", action: nil, keyEquivalent: "").submenu = thaiMenu
        let trMenu = NSMenu()
        trMenu.addItem(withTitle: "Translate selection (⌃⇧T)", action: #selector(translateSelection), keyEquivalent: "").target = self
        trMenu.addItem(.separator())
        appleTranslateItem = trMenu.addItem(withTitle: "Use Apple Translation (Offline)", action: #selector(pickAppleTranslate), keyEquivalent: "")
        appleTranslateItem.target = self
        apiTranslateItem = trMenu.addItem(withTitle: "Use External API", action: #selector(pickAPITranslate), keyEquivalent: "")
        apiTranslateItem.target = self
        trMenu.addItem(.separator())
        trMenu.addItem(withTitle: "Configure External API…", action: #selector(configureTranslateAPI), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Translation", action: nil, keyEquivalent: "").submenu = trMenu
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open word lists…", action: #selector(openLists), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reload word lists", action: #selector(reloadLists), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Launch at login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        permItem = menu.addItem(withTitle: "", action: #selector(openAccessibility), keyEquivalent: "")
        permItem.target = self
        menu.addItem(withTitle: "Report a Bug…", action: #selector(reportBug), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Support / Donate…", action: #selector(openDonate), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // No prompt at launch: the user grants it from the menu. A timer keeps state in sync.
        NSLog("keyswap: started, trusted=%d", AXIsProcessTrusted() ? 1 : 0)
        refreshUI()
        checkPermission()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkPermission()
        }
    }

    @objc func showAbout() {
        let credits = """
        Fixes text typed in the wrong keyboard layout (English ↔ Thai).

        Shortcuts
        • Auto-correct — fixes a word when you press Space
        • Shift+Backspace — convert the text you just typed (or undo an auto-correction)
        • Ctrl+Shift+Space — convert the selected text
        • Ctrl+Shift+T — translate the selected text
        • Ctrl+Option+Space — turn auto-correct on/off
        """
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Keyswap",
            .applicationIcon: NSApp.applicationIconImage as Any,
            .credits: NSAttributedString(string: credits, attributes: [.font: NSFont.systemFont(ofSize: 11)])
        ])
    }

    var permItem: NSMenuItem!
    var wasTrusted = false

    /// Install the tap when permission appears; tear it down and warn when it is revoked.
    func checkPermission() {
        let trusted = AXIsProcessTrusted()
        if trusted && tap == nil { installTap() }
        if !trusted && tap != nil {
            CGEvent.tapEnable(tap: tap!, enable: false)
            CFMachPortInvalidate(tap!)
            tap = nil
            typed.removeAll()
            if wasTrusted && beepOnRevoke { NSSound.beep() }
        }
        wasTrusted = trusted
        permItem.title = trusted ? "Accessibility: Granted ✓" : "Accessibility: Not granted — click to fix"
        refreshTitle()
    }

    @objc func openAccessibility() {
        if AXIsProcessTrusted() { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggle() {
        _ = keyswap_toggle(state)
        refreshTitle()
    }

    /// Monochrome template icon (two overlapping tiles: A and ก) for light/dark menu bars.
    static func makeMenuIcon(auto: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            func glyph(_ t: String, _ box: NSRect) {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 7.5, weight: .bold),
                                                             .foregroundColor: NSColor.black]
                let s = NSAttributedString(string: t, attributes: attrs)
                s.draw(at: NSPoint(x: box.midX - s.size().width / 2, y: box.midY - s.size().height / 2))
            }
            let back = NSRect(x: 1, y: 6.5, width: 9, height: 9)
            let front = NSRect(x: 8.5, y: 0.5, width: 9, height: 9)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: back, xRadius: 2, yRadius: 2).fill()
            // Cut a gap around the front tile, then draw it outlined.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(roundedRect: front.insetBy(dx: -1.2, dy: -1.2), xRadius: 3, yRadius: 3).fill()
            glyph("A", back)
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            let o = NSBezierPath(roundedRect: front.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            o.lineWidth = 1; NSColor.black.setStroke(); o.stroke()
            glyph("ก", front)
            if auto { NSColor.black.setFill(); NSBezierPath(ovalIn: NSRect(x: 14.5, y: 11.5, width: 4.5, height: 4.5)).fill() }
            return true
        }
        img.isTemplate = true
        return img
    }
    static let menuIcon = makeMenuIcon(auto: false)
    static let menuIconAuto = makeMenuIcon(auto: true)

    func refreshTitle() {
        let titles = ["", "EN→TH", "TH→EN"]
        let m = Int(keyswap_get_mode(state))
        let warn = AXIsProcessTrusted() ? "" : " ⚠"
        statusItem.button?.image = autoMode ? AppDelegate.menuIconAuto : AppDelegate.menuIcon
        statusItem.button?.appearsDisabled = !enabled
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.title = (titles[min(max(m, 0), 2)] + warn).trimmingCharacters(in: .whitespaces)
    }

    func installTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
            let app = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = app.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type != .keyDown {
                app.typed.removeAll() // mouse click: cursor moved
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == AppDelegate.marker {
                return Unmanaged.passUnretained(event)
            }
            if !app.enabled { return Unmanaged.passUnretained(event) }
            let flags = event.flags
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == 49, flags.contains(.maskControl), flags.contains(.maskShift),
               !flags.contains(.maskCommand), !flags.contains(.maskAlternate) {
                app.convertSelection()
                return nil
            }
            if keyCode == 17, flags.contains(.maskControl), flags.contains(.maskShift),
               !flags.contains(.maskCommand), !flags.contains(.maskAlternate) {
                app.translateSelection() // Ctrl+Shift+T
                return nil
            }
            if keyCode == 49, flags.contains(.maskControl), flags.contains(.maskAlternate),
               !flags.contains(.maskCommand) {
                app.toggleAuto() // Ctrl+Option+Space
                return nil
            }
            if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
                app.typed.removeAll()
                return Unmanaged.passUnretained(event)
            }
            if keyCode == 51 { // Backspace
                NSLog("keyswap: backspace shift=%d buffered=%d", flags.contains(.maskShift) ? 1 : 0, app.typed.count)
                if flags.contains(.maskShift) {
                    if app.typed.isEmpty { return Unmanaged.passUnretained(event) }
                    app.fixLastTyped()
                    return nil // swallow
                }
                if !app.typed.isEmpty { app.typed.removeLast() }
                return Unmanaged.passUnretained(event)
            }
            if keyCode == 49, app.autoMode, keyswap_get_mode(app.state) == 0, app.autoCorrect() {
                return nil // space was typed by autoCorrect
            }
            // Read produced characters from the event and remap them.
            var len = 0
            var buf = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &buf)
            guard len > 0, buf[0] >= 0x20, !(0xF700...0xF8FF).contains(buf[0]) else {
                app.typed.removeAll() // return/tab/arrows/etc.
                return Unmanaged.passUnretained(event)
            }
            let s = String(utf16CodeUnits: buf, count: len)
            if app.typed.last == " " {
                app.typed.removeAll()
                app.lastAuto = nil
            }
            if keyswap_get_mode(app.state) == 0 {
                app.typed.append(s)
                if app.typed.count > 500 { app.typed.removeFirst() }
                return Unmanaged.passUnretained(event)
            }
            let mapped = String(String.UnicodeScalarView(s.unicodeScalars.compactMap {
                Unicode.Scalar(app.layouts.map(dir: keyswap_get_mode(app.state), $0.value))
            }))
            app.typed.append(mapped)
            if app.typed.count > 500 { app.typed.removeFirst() }
            var out = Array(mapped.utf16)
            event.keyboardSetUnicodeString(stringLength: out.count, unicodeString: &out)
            return Unmanaged.passUnretained(event)
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: callback, userInfo: refcon) else {
            NSLog("keyswap: failed to create event tap (missing permission?)")
            return
        }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }
}

@main
struct KeyswapMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
