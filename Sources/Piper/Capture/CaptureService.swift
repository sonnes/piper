import AppKit
import ApplicationServices
import Feeds
import Notes
import Observation
import PiperCore

struct ShiftGesture {
    var pressTime: TimeInterval?
    var previousRelease: TimeInterval?
    var threshold: TimeInterval = 0.35

    mutating func cancel() { pressTime = nil; previousRelease = nil }

    mutating func shift(down: Bool, time: TimeInterval, otherModifier: Bool) -> Bool {
        if otherModifier { cancel(); return false }
        if down {
            if pressTime != nil { cancel(); return false }
            pressTime = time
            return false
        }
        guard let pressTime, time - pressTime < threshold else { cancel(); return false }
        self.pressTime = nil
        if let previousRelease, time - previousRelease < threshold {
            self.previousRelease = nil
            return true
        }
        previousRelease = time
        return false
    }
}

/// The keys that capture the selection of the app in front. Settings sets it.
enum CaptureShortcut: String, CaseIterable {
    case shiftShift = "Shift, Shift"
    case controlOptionSpace = "Control-Option-Space"

    /// Reads a stored value. Piper stored "Control-Option-C" before Control-Option-Space replaced it.
    init(stored: String?) {
        self = stored == "Control-Option-C" ? .controlOptionSpace : CaptureShortcut(rawValue: stored ?? "") ?? .shiftShift
    }

    /// The Carbon hotkey of Control-Option-Space.
    static let spaceKey = CommandKey(" ", [.control, .option])

    var glyph: String {
        switch self {
        case .shiftShift: return "⇧⇧"
        case .controlOptionSpace: return Self.spaceKey.glyph
        }
    }

    /// The name in a sentence, for example in an error message.
    var name: String {
        switch self {
        case .shiftShift: return "Shift twice"
        case .controlOptionSpace: return Self.spaceKey.name
        }
    }

    /// The title of the shortcut in Settings.
    var title: String {
        switch self {
        case .shiftShift: return "\(glyph) (\(name))"
        case .controlOptionSpace: return glyph
        }
    }
}

@MainActor @Observable
final class CaptureService {
    /// True when Piper has Accessibility access. The service updates it each time it checks the access.
    private(set) var isAccessibilityEnabled: Bool
    @ObservationIgnored private var global: Any?
    @ObservationIgnored private var local: Any?
    @ObservationIgnored private lazy var hotkey = GlobalHotkey(key: CaptureShortcut.spaceKey) { [weak self] in self?.capture() }
    /// Checks the Accessibility access until Piper has it.
    private var accessibilityPoll: Timer?
    /// True while the service checks the Accessibility access every `accessibilityInterval`.
    var waitsForAccessibility: Bool { accessibilityPoll != nil }
    private var monitoredShortcut: CaptureShortcut?
    private var gesture = ShiftGesture()
    private let notes: NotesStore
    private let feeds: FeedStore
    private let messages: Messages
    private let shortcut: () -> CaptureShortcut
    private let isTrusted: () -> Bool
    private let queue = DispatchQueue(label: "piper.capture")
    private var busy = false
    /// Reports what a capture saved.
    var didCapture: ((CaptureOutcome) -> Void)?

    /// - Parameters:
    ///   - shortcut: The capture shortcut that Settings shows.
    ///   - isTrusted: Reads the Accessibility access of Piper.
    init(notes: NotesStore, feeds: FeedStore, messages: Messages, shortcut: @escaping () -> CaptureShortcut,
         isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.notes = notes
        self.feeds = feeds
        self.messages = messages
        self.shortcut = shortcut
        self.isTrusted = isTrusted
        isAccessibilityEnabled = isTrusted()
    }

    /// The time between two checks of the Accessibility access.
    static let accessibilityInterval: TimeInterval = 4

    /// Checks the Accessibility access, and starts the chosen shortcut when Piper
    /// has it. Without access, the service checks again every
    /// `accessibilityInterval` until Piper has it. A user can take the access
    /// away at any time, so Piper calls this again when it becomes active,
    /// when Settings shows, and when a capture finds no access.
    func start() {
        isAccessibilityEnabled = isTrusted()
        guard isAccessibilityEnabled else {
            stop()
            if accessibilityPoll == nil {
                accessibilityPoll = Timer.scheduledTimer(withTimeInterval: Self.accessibilityInterval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.start() }
                }
            }
            return
        }
        accessibilityPoll?.invalidate()
        accessibilityPoll = nil
        let shortcut = shortcut()
        guard monitoredShortcut != shortcut else { return }
        stop()
        monitoredShortcut = shortcut
        if shortcut == .controlOptionSpace {
            if !hotkey.register() {
                messages.report(PiperError("\(CaptureShortcut.controlOptionSpace.name) is unavailable. Choose \(CaptureShortcut.shiftShift.name) or release the shortcut in the other application."))
            }
            return
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.handle(event)
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.gesture.cancel()
            return event
        }
    }

    /// Asks macOS for Accessibility access and opens its pane in System Settings.
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isAccessibilityEnabled = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func stop() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
        hotkey.unregister()
        monitoredShortcut = nil
        gesture.cancel()
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .command, .control, .option])
        if event.type == .keyDown {
            gesture.cancel()
            return
        }
        guard shortcut() == .shiftShift, [56, 60].contains(event.keyCode) else { gesture.cancel(); return }
        if gesture.shift(down: flags.contains(.shift), time: event.timestamp, otherModifier: !flags.subtracting(.shift).isEmpty) { capture() }
    }

    /// Captures the selection of the application in front.
    ///
    /// - Parameter frontmost: The application in front. Piper itself has no selection to capture.
    func capture(frontmost: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
        guard !busy else { return }
        guard isTrusted() else {
            start()
            messages.show("Enable Accessibility in Settings")
            return
        }
        guard let app = frontmost, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            messages.show("Select text in another app first")
            return
        }
        busy = true
        let pid = app.processIdentifier
        queue.async { [weak self] in
            let result = Self.selection(pid: pid)
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.busy = false }
                do {
                    let outcome = try await Self.save(result.get(), notes: self.notes, feeds: self.feeds)
                    self.didCapture?(outcome)
                } catch {
                    self.messages.report(error)
                }
            }
        }
    }

    /// The result of saving a web link to the built-in `saved` feed.
    struct SavedLink: Equatable {
        let article: Article
        let isNew: Bool
        let isTweet: Bool
    }

    /// Saves a web link into the built-in `saved` feed, deduplicating by canonical URL.
    ///
    /// When `text` is non-empty, caches it in `pages` (capped at `pageTextLimit`) and
    /// stores it on the saved article. When `text` is empty on a tweet URL, tries
    /// `fetchOEmbed` and saves the returned author, text, and HTML; if oEmbed fails,
    /// the link is still saved.
    static func saveExternalLink(
        url: URL,
        title: String? = nil,
        text: String? = nil,
        notes: NotesStore,
        feeds: FeedStore,
        fetchOEmbed: (URL) async -> TweetOEmbed? = { await TweetCapture.fetchOEmbed(for: $0) }
    ) async throws -> SavedLink {
        guard url.isWeb else {
            throw PiperError("Only web pages can be saved.")
        }
        let canonical = CaptureLinks.canonical(url)
        var resolvedTitle = trimmed(title)
        var resolvedText = trimmed(text).map { String($0.prefix(pageTextLimit)) }
        var resolvedHTML: String?
        var resolvedAuthors: String?
        let isTweet = TweetCapture.isTweetURL(url)

        if let resolvedText {
            try notes.savePage(url: url, text: resolvedText)
        } else if isTweet, let oEmbed = await fetchOEmbed(url) {
            let capped = String(oEmbed.text.prefix(pageTextLimit))
            if !capped.isEmpty {
                try notes.savePage(url: url, text: capped)
                resolvedText = capped
            }
            resolvedHTML = oEmbed.html
            resolvedAuthors = oEmbed.authorsJSON
            if resolvedTitle == nil { resolvedTitle = oEmbed.authorName }
        }

        let summary = resolvedText.map { String(CaptureText.normalized($0).prefix(Article.summaryLimit)) } ?? ""
        guard let saved = feeds.saveLink(
            url: url.absoluteString,
            uniqueID: canonical,
            title: resolvedTitle,
            contentText: resolvedText,
            contentHTML: resolvedHTML,
            authors: resolvedAuthors,
            summary: summary
        ) else {
            throw PiperError("Cannot save the web page.")
        }
        return SavedLink(article: saved.article, isNew: saved.isNew, isTweet: isTweet)
    }

    /// Saves a capture. On a web page, saves the page to the built-in `saved` feed,
    /// using the selected text when non-empty or else the web area text.
    /// Otherwise, saves the selected text as a note in `Notes`.
    static func save(
        _ selection: CapturedSelection,
        notes: NotesStore,
        feeds: FeedStore,
        fetchOEmbed: (URL) async -> TweetOEmbed? = { await TweetCapture.fetchOEmbed(for: $0) }
    ) async throws -> CaptureOutcome {
        if let url = selection.sourceURL.flatMap(URL.init(string:)), url.isWeb {
            let text = trimmed(selection.text) ?? selection.pageText
            let saved = try await saveExternalLink(
                url: url,
                title: selection.title,
                text: text,
                notes: notes,
                feeds: feeds,
                fetchOEmbed: fetchOEmbed
            )
            return .article(saved.article.id, isNew: saved.isNew, isTweet: saved.isTweet)
        }
        guard !CaptureText.normalized(selection.text).isEmpty else {
            throw PiperError("Select text in another app first")
        }
        return .note(try notes.add(body: selection.text))
    }

    /// Reads the selection of an application, and the web page that holds it.
    ///
    /// A web page needs no selection: the capture then saves the page. The
    /// text of the page comes along, for a page that Piper cannot load itself.
    nonisolated static func selection(pid: pid_t) -> Result<CapturedSelection, Error> {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        let element = axElement(attribute(kAXFocusedUIElementAttribute, on: app))
        if let element {
            AXUIElementSetMessagingTimeout(element, 0.4)
            guard attribute(kAXSubroleAttribute, on: element) as? String != kAXSecureTextFieldSubrole else {
                return .failure(PiperError("Secure text cannot be captured."))
            }
        }
        let text = element.flatMap(selectedText) ?? ""
        let window = axElement(attribute(kAXFocusedWindowAttribute, on: app))
        let area = webArea(from: element, in: window)
        let sourceURL = [element.flatMap { attribute(kAXDocumentAttribute, on: $0) }, area.flatMap { attribute("AXURL", on: $0) },
                         window.flatMap { attribute(kAXDocumentAttribute, on: $0) }]
            .compactMap { value -> String? in
                let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
                guard let url, url.isWeb else { return nil }
                return url.absoluteString
            }.first
        guard sourceURL != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(PiperError("Select text in another app first"))
        }
        let title = window.flatMap { attribute(kAXTitleAttribute, on: $0) as? String }
        let page = sourceURL == nil ? nil : area.flatMap(pageText)
        return .success(CapturedSelection(text: text, sourceURL: sourceURL, title: title, pageText: page))
    }

    nonisolated private static func selectedText(of element: AXUIElement) -> String? {
        var text = attribute(kAXSelectedTextAttribute, on: element) as? String
        if text?.isEmpty != false,
           let value = attribute(kAXSelectedTextRangeAttribute, on: element), CFGetTypeID(value) == AXValueGetTypeID() {
            let axRange = unsafeBitCast(value, to: AXValue.self)
            var range = CFRange()
            if AXValueGetType(axRange) == .cfRange, AXValueGetValue(axRange, .cfRange, &range), range.length > 0 {
                var selected: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, value, &selected) == .success {
                    text = selected as? String
                } else if let fullText = attribute(kAXValueAttribute, on: element) as? String {
                    text = CapturedSelection.substring(fullText, range: range)
                }
            }
        }
        return text
    }

    /// The web area that holds the focus, or else the first web area in the window.
    nonisolated private static func webArea(from element: AXUIElement?, in window: AXUIElement?) -> AXUIElement? {
        var current = element
        for _ in 0..<60 {
            guard let node = current else { break }
            if attribute(kAXRoleAttribute, on: node) as? String == webAreaRole { return node }
            current = axElement(attribute(kAXParentAttribute, on: node))
        }
        guard let window else { return nil }
        var queue = [(window, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let (node, depth) = queue.removeFirst()
            visited += 1
            if attribute(kAXRoleAttribute, on: node) as? String == webAreaRole { return node }
            guard depth < 10, let children = attribute(kAXChildrenAttribute, on: node) as? [AXUIElement] else { continue }
            queue += children.map { ($0, depth + 1) }
        }
        return nil
    }

    /// The text of a whole web area, through the text markers of WebKit and Chromium.
    nonisolated private static func pageText(of area: AXUIElement) -> String? {
        AXUIElementSetMessagingTimeout(area, 1.5)
        var range: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(area, "AXTextMarkerRangeForUIElement" as CFString, area, &range) == .success,
              let range else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(area, "AXStringForTextMarkerRange" as CFString, range, &value) == .success,
              let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(pageTextLimit))
    }

    nonisolated private static let webAreaRole = "AXWebArea"
    /// The most page text that Piper keeps for one page.
    nonisolated static let pageTextLimit = 400_000

    private static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    nonisolated private static func attribute(_ name: String, on element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    nonisolated private static func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }
}

/// What one capture saved.
enum CaptureOutcome: Equatable {
    /// A plain note.
    case note(Note)
    /// A web page saved to the built-in `saved` feed.
    case article(String, isNew: Bool, isTweet: Bool = false)
}

struct CapturedSelection {
    let text: String
    let sourceURL: String?
    var title: String?
    /// The text of the whole web page, as the browser shows it.
    var pageText: String?

    /// The reading time of the page text.
    var minutes: Int? {
        pageText.map { ReadingTime.minutes(words: ReadingTime.words(in: $0)) }
    }

    static func substring(_ text: String, range: CFRange) -> String? {
        let source = text as NSString
        guard range.location >= 0, range.length > 0,
              range.location <= source.length, range.length <= source.length - range.location else { return nil }
        return source.substring(with: NSRange(location: range.location, length: range.length))
    }
}
