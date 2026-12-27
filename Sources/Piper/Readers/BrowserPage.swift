import AppKit
import Observation
import PiperCore
import WebKit

/// Identifies a live browser page managed by `BrowserRegistry`.
enum BrowserPageID: Hashable {
    case paper(UUID)
    case article(String)
    case note(String)
}

/// Owns live `BrowserPage` instances so they stay alive across layout updates
/// and are released when a paper closes or leaves the web route.
@MainActor @Observable
final class BrowserRegistry {

    @ObservationIgnored var urlChanged: ((BrowserPageID, URL?) -> Void)?
    private var pages: [BrowserPageID: BrowserPage] = [:]

    func page(for id: BrowserPageID, initialURL: URL? = nil) -> BrowserPage {
        if let existing = pages[id] { return existing }
        let created = BrowserPage(initialURL: initialURL)
        created.urlChanged = { [weak self] url in
            self?.urlChanged?(id, url)
        }
        pages[id] = created
        return created
    }

    func existingPage(for id: BrowserPageID) -> BrowserPage? {
        pages[id]
    }

    func release(_ id: BrowserPageID) {
        guard let page = pages.removeValue(forKey: id) else { return }
        page.urlChanged = nil
        page.close()
    }

    func releaseAll() {
        let all = Array(pages.values)
        pages.removeAll()
        for page in all {
            page.urlChanged = nil
            page.close()
        }
    }
}

/// A pending JavaScript dialog surfaced to SwiftUI.
enum BrowserDialog: Identifiable {
    case alert(id: UUID, message: String, resume: () -> Void)
    case confirm(id: UUID, message: String, resume: (Bool) -> Void)
    case prompt(id: UUID, message: String, defaultText: String, resume: (String?) -> Void)

    var id: UUID {
        switch self {
        case .alert(let id, _, _), .confirm(let id, _, _), .prompt(let id, _, _, _):
            return id
        }
    }

    var message: String {
        switch self {
        case .alert(_, let message, _), .confirm(_, let message, _), .prompt(_, let message, _, _):
            return message
        }
    }

    func cancel() {
        switch self {
        case .alert(_, _, let resume): resume()
        case .confirm(_, _, let resume): resume(false)
        case .prompt(_, _, _, let resume): resume(nil)
        }
    }
}

/// Owns one WebKit `WebPage`, its back/forward history, zoom state, and dialog queue.
@MainActor @Observable
final class BrowserPage {

    // MARK: - Constants

    nonisolated static let zoomRange: ClosedRange<Double> = 0.5...3.0
    nonisolated static let zoomStep: Double = 0.1

    // MARK: - Properties

    let webPage: WebPage
    var history = BrowserHistory()
    var currentURL: URL? {
        didSet {
            if oldValue != currentURL { urlChanged?(currentURL) }
        }
    }
    var title: String = ""
    var failure: String?
    var zoomFactor: Double = 1.0
    var isEditingAddress: Bool
    var addressEditToken = UUID()
    var activeDialog: BrowserDialog?
    var promptText: String = ""

    @ObservationIgnored var urlChanged: ((URL?) -> Void)?

    @ObservationIgnored private var pendingURL: URL?
    @ObservationIgnored private var explicitNavigationURL: URL?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var hasStartedLoading = false
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var navigationTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    var isLoading: Bool { webPage.isLoading }
    var progress: Double { webPage.estimatedProgress }
    var hasURL: Bool { currentURL != nil || pendingURL != nil }
    var canGoBack: Bool { history.canGoBack || !webPage.backForwardList.backList.isEmpty }
    var canGoForward: Bool { history.canGoForward || !webPage.backForwardList.forwardList.isEmpty }

    var displayTitle: String {
        if let url = currentURL ?? pendingURL {
            return BrowserAddress.displayTitle(for: url)
        }
        return ""
    }

    // MARK: - Initialization

    init(initialURL: URL?) {
        let decider = NavigationDecider()
        let presenter = DialogPresenter()
        let configuration = WebPage.Configuration()
        self.webPage = WebPage(configuration: configuration, navigationDecider: decider, dialogPresenter: presenter)
        self.pendingURL = initialURL
        self.currentURL = initialURL
        self.isEditingAddress = (initialURL == nil)
        decider.owner = self
        presenter.owner = self
        observeNavigations()
    }

    deinit {
        navigationTask?.cancel()
        loadTask?.cancel()
    }

    // MARK: - Lifecycle

    /// Starts loading the initial URL the first time the view appears.
    func markVisible() {
        isVisible = true
        guard !hasStartedLoading, let url = pendingURL else { return }
        startLoad(url)
    }

    /// Stops loading and resolves any waiting dialog so WebKit continuations never leak.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        navigationTask?.cancel()
        navigationTask = nil
        loadTask?.cancel()
        loadTask = nil
        webPage.stopLoading()
        dismissDialog()
    }

    // MARK: - Address Editing

    func beginEditingAddress() {
        isEditingAddress = true
        addressEditToken = UUID()
    }

    func cancelEditingAddress() {
        isEditingAddress = false
    }

    func submitAddress(_ input: String) {
        guard let url = BrowserAddress.resolve(input) else {
            isEditingAddress = false
            return
        }
        isEditingAddress = false
        load(url)
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        guard BrowserAddress.isAllowed(url) else {
            NSWorkspace.shared.open(url)
            return
        }
        pendingURL = url
        currentURL = url
        failure = nil
        if !isVisible && !hasStartedLoading {
            return
        }
        startLoad(url)
    }

    func reload() {
        guard !isClosed else { return }
        failure = nil
        if webPage.url == nil, let url = currentURL ?? pendingURL {
            startLoad(url)
            return
        }
        explicitNavigationURL = currentURL ?? webPage.url
        let stream = webPage.reload()
        trackLoad(stream)
    }

    func stopLoading() {
        webPage.stopLoading()
    }

    func goBack() {
        guard canGoBack else { return }
        failure = nil
        if let item = webPage.backForwardList.backList.last {
            history.sync(to: item.url)
            currentURL = item.url
            explicitNavigationURL = item.url
            trackLoad(webPage.load(item))
        } else if let url = history.goBack() {
            currentURL = url
            explicitNavigationURL = url
            trackLoad(webPage.load(url))
        }
    }

    func goForward() {
        guard canGoForward else { return }
        failure = nil
        if let item = webPage.backForwardList.forwardList.first {
            history.sync(to: item.url)
            currentURL = item.url
            explicitNavigationURL = item.url
            trackLoad(webPage.load(item))
        } else if let url = history.goForward() {
            currentURL = url
            explicitNavigationURL = url
            trackLoad(webPage.load(url))
        }
    }

    // MARK: - Zoom & Find

    func zoomIn() {
        setZoom(Self.clampZoom(zoomFactor + Self.zoomStep))
    }

    func zoomOut() {
        setZoom(Self.clampZoom(zoomFactor - Self.zoomStep))
    }

    func resetZoom() {
        setZoom(1.0)
    }

    func presentFind() {
        let sender = NSMenuItem()
        sender.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        NSApp.sendAction(#selector(NSTextView.performFindPanelAction(_:)), to: nil, from: sender)
    }

    nonisolated static func clampZoom(_ value: Double) -> Double {
        let rounded = (value * 10).rounded() / 10
        return min(max(rounded, zoomRange.lowerBound), zoomRange.upperBound)
    }

    // MARK: - Extraction

    func extractReadableText() async -> String? {
        guard let raw = try? await webPage.callJavaScript(
            "return document.body ? document.body.innerText : '';",
            contentWorld: .defaultClient
        ) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func extractPageMetadata() async -> (title: String?, text: String?) {
        let result = try? await webPage.callJavaScript(
            """
            return {
                title: document.title || '',
                text: document.body ? document.body.innerText : ''
            };
            """,
            contentWorld: .defaultClient
        ) as? [String: Any]
        let rawTitle = (result?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawText = (result?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (rawTitle?.isEmpty == false ? rawTitle : nil) ?? (title.isEmpty ? nil : title)
        let resolvedText = rawText?.isEmpty == false ? rawText : nil
        return (resolvedTitle, resolvedText)
    }

    // MARK: - Dialog Resolution

    func dismissDialog() {
        guard let dialog = activeDialog else { return }
        activeDialog = nil
        promptText = ""
        dialog.cancel()
    }

    func confirmDialog() {
        guard let dialog = activeDialog else { return }
        let text = promptText
        activeDialog = nil
        promptText = ""
        switch dialog {
        case .alert(_, _, let resume): resume()
        case .confirm(_, _, let resume): resume(true)
        case .prompt(_, _, _, let resume): resume(text)
        }
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return true }
        // WebKit frame load interrupted by policy change (e.g. download handoff or target="_blank" redirect).
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return true }
        if case WebPage.NavigationError.failedProvisionalNavigation(let underlying) = error {
            return isCancellation(underlying)
        }
        return false
    }
}

// MARK: - Private

private extension BrowserPage {

    func startLoad(_ url: URL) {
        hasStartedLoading = true
        pendingURL = nil
        currentURL = url
        explicitNavigationURL = url
        failure = nil
        history.sync(to: url)
        trackLoad(webPage.load(url))
    }

    func trackLoad<S: AsyncSequence>(_ stream: S) where S.Element == WebPage.NavigationEvent {
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            do {
                for try await event in stream {
                    guard let self, !isClosed else { return }
                    handle(event)
                }
            } catch {
                guard let self, !isClosed else { return }
                handleError(error)
            }
        }
    }

    func observeNavigations() {
        navigationTask = Task { @MainActor [weak self] in
            while let self, !isClosed, !Task.isCancelled {
                do {
                    for try await event in webPage.navigations {
                        guard !isClosed else { return }
                        handle(event)
                    }
                    return
                } catch {
                    guard !isClosed else { return }
                    handleError(error)
                }
            }
        }
    }

    func handle(_ event: WebPage.NavigationEvent) {
        switch event {
        case .startedProvisionalNavigation:
            failure = nil
        case .receivedServerRedirect:
            if let url = webPage.url {
                currentURL = url
                history.replaceCurrent(with: url)
            }
        case .committed:
            failure = nil
            syncFromWebPage()
            if zoomFactor != 1.0 { applyZoom() }
        case .finished:
            syncFromWebPage()
            explicitNavigationURL = nil
            if zoomFactor != 1.0 { applyZoom() }
        @unknown default:
            break
        }
    }

    func syncFromWebPage() {
        if let url = webPage.url {
            currentURL = url
            history.sync(to: url)
        }
        if !webPage.title.isEmpty {
            title = webPage.title
        }
    }

    func handleError(_ error: Error) {
        if Self.isCancellation(error) { return }
        switch error {
        case WebPage.NavigationError.failedProvisionalNavigation(let underlying):
            failure = underlying.localizedDescription
        case WebPage.NavigationError.webContentProcessTerminated:
            failure = "The page stopped unexpectedly."
        case WebPage.NavigationError.invalidURL:
            failure = "This address is not valid."
        case WebPage.NavigationError.pageClosed:
            return
        default:
            failure = error.localizedDescription
        }
    }

    func setZoom(_ value: Double) {
        guard zoomFactor != value else { return }
        zoomFactor = value
        applyZoom()
    }

    func applyZoom() {
        let zoom = zoomFactor
        Task { @MainActor [weak self] in
            guard let self, !isClosed else { return }
            _ = try? await webPage.callJavaScript(
                "if (document.documentElement) { document.documentElement.style.zoom = zoom === 1 ? '' : String(zoom); }",
                arguments: ["zoom": zoom],
                contentWorld: .defaultClient
            )
        }
    }

    // MARK: - Policy & Dialog Helpers

    func decidePolicy(for action: WebPage.NavigationAction) -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.shouldPerformDownload {
            NSWorkspace.shared.open(url)
            if explicitNavigationURL == url || history.entries.isEmpty {
                failure = "Opened download in your default browser."
            }
            return .cancel
        }
        if !BrowserAddress.isAllowed(url) {
            if action.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }
        // Popup links (e.g. target="_blank") load inside the same paper.
        if action.target == nil {
            load(url)
            return .cancel
        }
        return .allow
    }

    func decidePolicy(for response: WebPage.NavigationResponse) -> WKNavigationResponsePolicy {
        if !response.canShowMimeType {
            if let url = response.response.url {
                NSWorkspace.shared.open(url)
                if explicitNavigationURL == url || history.entries.isEmpty {
                    failure = "Opened download in your default browser."
                }
            }
            return .cancel
        }
        return .allow
    }

    func presentAlert(message: String) async {
        guard !isClosed else { return }
        dismissDialog()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            activeDialog = .alert(id: UUID(), message: message) {
                continuation.resume()
            }
        }
    }

    func presentConfirm(message: String) async -> WebPage.JavaScriptConfirmResult {
        guard !isClosed else { return .cancel }
        dismissDialog()
        let accepted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            activeDialog = .confirm(id: UUID(), message: message) { result in
                continuation.resume(returning: result)
            }
        }
        return accepted ? .ok : .cancel
    }

    func presentPrompt(message: String, defaultText: String?) async -> WebPage.JavaScriptPromptResult {
        guard !isClosed else { return .cancel }
        dismissDialog()
        let initial = defaultText ?? ""
        promptText = initial
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            activeDialog = .prompt(id: UUID(), message: message, defaultText: initial) { value in
                continuation.resume(returning: value)
            }
        }
        return result.map { .ok($0) } ?? .cancel
    }

    func presentFileInput(parameters: WKOpenPanelParameters) async -> WebPage.FileInputPromptResult {
        guard !isClosed else { return .cancel }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        let response = await panel.begin()
        return response == .OK ? .selected(panel.urls) : .cancel
    }
}

// MARK: - WebKit Adapters

private extension BrowserPage {
    final class NavigationDecider: WebPage.NavigationDeciding {
        weak var owner: BrowserPage?

        @MainActor
        func decidePolicy(for action: WebPage.NavigationAction,
                          preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
            owner?.decidePolicy(for: action) ?? .cancel
        }

        @MainActor
        func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy {
            owner?.decidePolicy(for: response) ?? .cancel
        }
    }

    final class DialogPresenter: WebPage.DialogPresenting {
        weak var owner: BrowserPage?

        @MainActor
        func handleJavaScriptAlert(message: String, initiatedBy frame: WebPage.FrameInfo) async {
            await owner?.presentAlert(message: message)
        }

        @MainActor
        func handleJavaScriptConfirm(message: String, initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptConfirmResult {
            await owner?.presentConfirm(message: message) ?? .cancel
        }

        @MainActor
        func handleJavaScriptPrompt(message: String, defaultText: String?,
                                    initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptPromptResult {
            await owner?.presentPrompt(message: message, defaultText: defaultText) ?? .cancel
        }

        @MainActor
        func handleFileInputPrompt(parameters: WKOpenPanelParameters,
                                   initiatedBy frame: WebPage.FrameInfo) async -> WebPage.FileInputPromptResult {
            await owner?.presentFileInput(parameters: parameters) ?? .cancel
        }
    }
}
