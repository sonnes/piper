import AppKit
import Notes
import Observation
import PiperCore
import SwiftUI
import WebKit

/// Metrics shared by the article loader and reader page.
enum ArticleReader {
    enum Metrics {
        /// The distance that Up Arrow or Down Arrow scrolls the Reader tab.
        static let arrowScrollStep: CGFloat = 40
        /// Seconds before Piper reads a page that has not finished loading.
        static let loadTimeout: Double = 20
        /// The wait after a load, for a page that draws its text with a script.
        static let settleMilliseconds = 300
        /// The size of the hidden web view that loads a page.
        static let loaderSize = NSSize(width: 1024, height: 768)
        /// The most articles that the reader keeps from this launch.
        static let cacheLimit = 64
    }
}

/// An action sent from the reader page selection bar.
enum ReaderAction: Decodable, Equatable {
    case capture(text: String)

    private enum Key: String, CodingKey { case action, text }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let action = try values.decode(String.self, forKey: .action)
        switch action {
        case "capture": self = .capture(text: try values.decode(String.self, forKey: .text))
        default:
            throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: "Unknown action \(action).")
        }
    }
}

/// What the reader page shows while the article loads.
struct ReaderPlaceholder: Codable, Equatable {
    let site: String
    let title: String?
}

// MARK: - Loading

/// Loads a page out of sight and reads its article text.
@MainActor @Observable
final class ArticleLoader: NSObject {

    enum State: Equatable {
        case loading
        case loaded(ReaderArticle)
        case failed(String)
    }

    // MARK: - Properties

    private(set) var state = State.loading
    @ObservationIgnored private var webView: WKWebView?
    @ObservationIgnored private var requested: URL?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var extracting = false
    @ObservationIgnored private var fallback: ReaderArticle?
    /// Articles read in this launch, so a second visit opens at once. The oldest go first.
    private static var cache: [URL: ReaderArticle] = [:]
    private static var cacheOrder: [URL] = []

    isolated deinit {
        cancel()
    }

    // MARK: - Loading

    /// Loads the article of a page. The page text that a browser showed is
    /// the article when the page does not load, or when the load gives much
    /// less text, as a page behind a login does.
    func load(_ url: URL, title: String? = nil, pageText: String? = nil) {
        guard requested != url else { return }
        requested = url
        fallback = pageText.flatMap { ReaderArticle(url: url, title: title, pageText: $0) }
        if let article = Self.cache[url] {
            state = .loaded(article)
            return
        }
        guard url.isWeb else {
            state = .failed("Piper can read only web pages.")
            return
        }
        state = .loading
        extracting = false
        let view = WKWebView(frame: NSRect(origin: .zero, size: ArticleReader.Metrics.loaderSize))
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: url))
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ArticleReader.Metrics.loadTimeout))
            guard !Task.isCancelled, let self, self.state == .loading else { return }
            await self.extract()
        }
    }

    /// Stops a load that runs and lets its hidden web view go. A later `load`
    /// of the same page starts again.
    func cancel() {
        timeout?.cancel()
        timeout = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        if state == .loading { requested = nil }
    }

    /// Keeps the article, and drops the oldest article past `Metrics.cacheLimit`.
    static func remember(_ article: ReaderArticle, for url: URL) {
        if cache.updateValue(article, forKey: url) != nil { cacheOrder.removeAll { $0 == url } }
        cacheOrder.append(url)
        while cacheOrder.count > ArticleReader.Metrics.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    static func cached(_ url: URL) -> ReaderArticle? { cache[url] }

    private func extract() async {
        guard !extracting, let view = webView, let url = requested else { return }
        extracting = true
        timeout?.cancel()
        // Some pages draw their text with a script after the load ends.
        try? await Task.sleep(for: .milliseconds(ArticleReader.Metrics.settleMilliseconds))
        do {
            let result = try await view.evaluateJavaScript(Self.script, in: nil, contentWorld: .defaultClient)
            guard let json = result as? String else { throw PiperError("Cannot read this page.") }
            let raw = try JSONDecoder().decode(RawArticle.self, from: Data(json.utf8))
            let blocks = raw.blocks.filter { !$0.text.isEmpty || $0.src != nil || $0.rows != nil }
            let texts = blocks.filter { !$0.text.isEmpty }
            guard texts.count >= 2 || texts.contains(where: { $0.text.count > 200 }) else {
                throw PiperError("Piper cannot find the article text on this page.")
            }
            var article = ReaderArticle(url: url, site: raw.site, title: raw.title, author: raw.author, blocks: blocks)
            if let fallback, fallback.words > article.words * 5 / 2 { article = fallback }
            Self.remember(article, for: url)
            if requested == url { state = .loaded(article) }
        } catch {
            if requested == url { state = fallback.map(State.loaded) ?? .failed(error.localizedDescription) }
        }
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled else { return }
        timeout?.cancel()
        state = fallback.map(State.loaded) ?? .failed(error.localizedDescription)
        webView = nil
    }

    private struct RawArticle: Decodable {
        let site: String
        let title: String
        let author: String
        let blocks: [ReaderArticle.Block]
    }

    /// Reads an article container before broader page containers.
    /// It runs in an isolated world, so the page scripts cannot see it.
    static let script = """
    (() => {
      const text = el => (el.innerText || '').replace(/\\s+/g, ' ').trim();
      const excluded = 'nav, header, footer, aside, form, [role=navigation], [hidden], [aria-hidden=true]';
      const length = el => [...el.querySelectorAll('p')].filter(p => !p.closest(excluded)).reduce((n, p) => n + text(p).length, 0);
      let root = null, best = 0;
      for (const el of document.querySelectorAll('article, [itemprop=articleBody], .post-content, .entry-content, .article-body, .markdown-body')) {
        if (el.closest(excluded)) continue;
        const n = length(el);
        if (n > best) { root = el; best = n; }
      }
      if (!root) {
        for (const el of document.querySelectorAll('main, [role=main], #content')) {
          const n = length(el);
          if (n > best) { root = el; best = n; }
        }
        const parents = new Map();
        for (const p of document.querySelectorAll('p')) {
          if (p.closest(excluded)) continue;
          const parent = p.parentElement;
          if (parent) parents.set(parent, (parents.get(parent) || 0) + text(p).length);
        }
        for (const [el, n] of parents) if (n > best * 1.5) { root = el; best = n; }
      }
      root = root || document.body;
      const meta = name => document.querySelector(`meta[property="${name}"], meta[name="${name}"]`)?.content?.trim() || '';
      // The first heading is the title when the document title names it, as in "Title | Site".
      const heading = text(document.querySelector('h1') || document.createElement('i'));
      const title = meta('og:title') || (heading && document.title.includes(heading) ? heading : document.title.trim()) || heading;
      const kinds = { H1: 'heading', H2: 'heading', H3: 'subheading', H4: 'subheading', LI: 'item', BLOCKQUOTE: 'quote', PRE: 'code' };
      const web = value => {
        try { const url = new URL(value || '', location.href); return /^https?:$/.test(url.protocol) ? url.href : ''; }
        catch { return ''; }
      };
      // The caption of a figure belongs to the first image, video, or frame in it.
      const caption = el => {
        const figure = el.closest('figure');
        if (!figure || figure.querySelector('img, video, iframe') !== el) return '';
        return text(figure.querySelector('figcaption') || document.createElement('i'));
      };
      // A table of data holds only text. Old pages lay out their text in tables.
      const dataTable = table => table.rows.length >= 2 && !table.querySelector('table, p, pre, img, h1, h2, h3, h4');
      // A lazy image keeps its address in a data attribute until it scrolls into view.
      const imageSource = img => {
        const current = img.currentSrc || img.getAttribute('src') || '';
        const lazy = img.getAttribute('data-src') || img.getAttribute('data-lazy-src') || img.getAttribute('data-original') || '';
        const set = (img.getAttribute('data-srcset') || img.getAttribute('srcset') || '').split(',')
          .map(part => part.trim().split(/\\s+/)[0]).filter(Boolean).pop() || '';
        return web(current && !current.startsWith('data:') ? current : lazy || set);
      };
      // A video player in a frame. The Reader tab shows it as a link with its poster.
      const embed = src => {
        const youtube = src.match(/(?:youtube(?:-nocookie)?\\.com\\/embed\\/|youtu\\.be\\/)([\\w-]{6,})/);
        if (youtube) return { src: 'https://www.youtube.com/watch?v=' + youtube[1], poster: 'https://i.ytimg.com/vi/' + youtube[1] + '/hqdefault.jpg' };
        if (/player\\.vimeo\\.com|loom\\.com\\/embed|fast\\.wistia\\.net/.test(src)) return { src, poster: '' };
        return null;
      };
      const blocks = [];
      const seen = new Set();
      for (const el of root.querySelectorAll('h1, h2, h3, h4, p, li, blockquote, pre, img, video, iframe, table')) {
        if (el.closest(excluded)) continue;
        const table = el.parentElement?.closest('table');
        if (table && dataTable(table)) continue;
        if (el.tagName === 'IMG') {
          const src = imageSource(el);
          const width = Number(el.getAttribute('width')) || el.naturalWidth || 0;
          if (!src || seen.has(src) || (width > 0 && width < 80)) continue;
          seen.add(src);
          blocks.push({ kind: 'image', text: caption(el), src, alt: (el.getAttribute('alt') || '').trim() });
          continue;
        }
        if (el.tagName === 'VIDEO') {
          const src = web(el.currentSrc || el.getAttribute('src') || el.querySelector('source')?.getAttribute('src'));
          const poster = web(el.getAttribute('poster'));
          if (src) blocks.push({ kind: 'video', text: caption(el), src, poster });
          else if (poster) blocks.push({ kind: 'image', text: caption(el), src: poster, alt: '' });
          continue;
        }
        if (el.tagName === 'IFRAME') {
          const found = embed(web(el.getAttribute('src') || el.getAttribute('data-src')));
          if (found) blocks.push({ kind: 'embed', text: caption(el), src: found.src, poster: found.poster });
          continue;
        }
        if (el.tagName === 'TABLE') {
          if (dataTable(el)) blocks.push({ kind: 'table', text: '', rows: [...el.rows].map(row => [...row.cells].map(text)) });
          continue;
        }
        if (el.closest('figcaption')) continue;
        if (el.parentElement?.closest('p, li, blockquote, pre')) continue;
        const value = el.tagName === 'PRE' ? (el.innerText || '').replace(/^\\n+|\\s+$/g, '') : text(el);
        // The line numbers beside a code block are a block of digits.
        if (el.tagName === 'PRE' && /^[\\d\\s]*$/.test(value)) continue;
        if (!value || (el.tagName === 'H1' && value === title)) continue;
        blocks.push({ kind: kinds[el.tagName] || 'paragraph', text: value });
      }
      // An old page breaks its text with <br> in place of paragraphs.
      if (blocks.length === 0) {
        const copy = root.cloneNode(true);
        copy.querySelectorAll(excluded + ', script, style').forEach(el => el.remove());
        copy.querySelectorAll('br').forEach(el => el.replaceWith('\\n\\n'));
        copy.querySelectorAll('div, section').forEach(el => el.append('\\n\\n'));
        for (const chunk of (copy.textContent || '').split(/\\n\\s*\\n/)) {
          const value = chunk.replace(/\\s+/g, ' ').trim();
          if (value.length >= 40 && value !== title) blocks.push({ kind: 'paragraph', text: value });
        }
      }
      return JSON.stringify({
        site: meta('og:site_name') || location.hostname.replace(/^www\\./, ''),
        title, author: meta('author'), blocks
      });
    })()
    """
}

extension ArticleLoader: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await extract() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }
}

// MARK: - Page

/// A message of the reader page, `Resources/reader.html`.
enum ReaderPageMessage: Decodable, Equatable {
    case ready
    /// A letter that the page does not use. The paper runs it.
    case key(String)
    /// Ignored scroll position report from `reader.html`.
    case position(block: Int, progress: Double)
    case link(URL)
    /// An uncaught error or an unhandled rejection of the page.
    case error(message: String)
    case mark(ReaderAction)

    private enum Key: String, CodingKey { case action, key, block, progress, url, message }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .action) {
        case "ready":
            self = .ready
        case "key":
            self = .key(try values.decode(String.self, forKey: .key))
        case "position":
            self = .position(block: try values.decode(Int.self, forKey: .block), progress: try values.decode(Double.self, forKey: .progress))
        case "link":
            self = .link(try values.decode(URL.self, forKey: .url))
        case "error":
            self = .error(message: try values.decode(String.self, forKey: .message))
        default:
            self = .mark(try ReaderAction(from: decoder))
        }
    }
}

/// The reader page in a web view.
struct ReaderPageView: NSViewRepresentable {
    let messages: Messages
    let state: ArticleLoader.State
    let placeholder: ReaderPlaceholder
    let perform: (ReaderAction) -> Void
    /// Receives the bridge of the page, so that the reader paper can send keys to it and scroll it.
    let attach: (WebPageBridge) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: "piper")
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.underPageBackgroundColor = PiperTheme.paperNS
        view.setAccessibilityLabel("Article")
        let bridge = WebPageBridge(view: view, page: "reader", report: { [weak messages] in messages?.report($0) })
        bridge.reloaded = { [weak coordinator = context.coordinator] in coordinator?.reload() }
        context.coordinator.bridge = bridge
        attach(bridge)
        bridge.load()
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.perform = perform
        context.coordinator.placeholder = placeholder
        context.coordinator.show(state)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "piper")
        view.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var bridge: WebPageBridge?
        var perform: (ReaderAction) -> Void = { _ in }
        var placeholder = ReaderPlaceholder(site: "", title: nil)
        private var shownState: ArticleLoader.State?
        private var lastState: ArticleLoader.State?

        func show(_ state: ArticleLoader.State) {
            lastState = state
            guard let bridge else { return }
            if state != shownState {
                shownState = state
                switch state {
                case .loading:
                    bridge.call("loading", placeholder)
                case .failed(let reason):
                    bridge.call("message", String(localized: "Cannot Read Article"), reason)
                case .loaded(let article):
                    bridge.call("render", article)
                }
            }
        }

        /// Shows the last state again on a page that loaded again.
        func reload() {
            shownState = nil
            if let lastState { show(lastState) }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let bridge, let decoded: ReaderPageMessage = bridge.decode(message) else { return }
            switch decoded {
            case .ready:
                bridge.pageReady()
            case .key(let key):
                (bridge.view?.window as? PaperWindow)?.perform(CommandKey(key, []))
            case .position:
                break
            case .link(let url):
                if url.isWeb { NSWorkspace.shared.open(url) }
            case .error(let message):
                bridge.report(PiperError("The reader page failed. \(message)"))
            case .mark(let action):
                perform(action)
            }
        }
    }
}

