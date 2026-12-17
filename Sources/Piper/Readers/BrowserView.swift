import SwiftUI
import WebKit

/// Renders a live `BrowserPage` using macOS 26 `WebView`, with a top progress bar,
/// failure overlay with retry, and SwiftUI alerts for JavaScript dialogs.
struct BrowserView: View {
    @Bindable var page: BrowserPage

    var body: some View {
        ZStack(alignment: .top) {
            if page.hasURL {
                WebView(page.webPage)
                    .webViewBackForwardNavigationGestures(.enabled)
                    .webViewMagnificationGestures(.enabled)
            } else {
                PiperTheme.paper
            }

            if page.isLoading {
                GeometryReader { proxy in
                    PiperTheme.brand
                        .frame(
                            width: proxy.size.width * max(Metrics.minimumProgress, min(1, page.progress)),
                            height: Metrics.progressHeight
                        )
                        .animation(.easeOut(duration: Metrics.progressAnimation), value: page.progress)
                }
                .frame(height: Metrics.progressHeight)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if let failure = page.failure {
                VStack(spacing: Metrics.errorSpacing) {
                    Text("Cannot Open Page")
                        .font(PiperTheme.paperUI(.row, weight: .semibold))
                        .foregroundStyle(PiperTheme.paperInk)
                    Text(failure)
                        .font(PiperTheme.paperUI(.body))
                        .foregroundStyle(PiperTheme.paperMuted)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        page.reload()
                    }
                    .font(PiperTheme.paperUI(.body, weight: .medium))
                }
                .padding(Metrics.errorPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PiperTheme.paper)
            }
        }
        .alert(
            dialogTitle,
            isPresented: Binding(
                get: { page.activeDialog != nil },
                set: { presented in
                    if !presented { page.dismissDialog() }
                }
            ),
            presenting: page.activeDialog
        ) { dialog in
            switch dialog {
            case .alert:
                Button("OK") { page.confirmDialog() }
            case .confirm:
                Button("Cancel", role: .cancel) { page.dismissDialog() }
                Button("OK") { page.confirmDialog() }
            case .prompt:
                TextField("", text: $page.promptText)
                Button("Cancel", role: .cancel) { page.dismissDialog() }
                Button("OK") { page.confirmDialog() }
            }
        } message: { dialog in
            Text(dialog.message)
        }
        .onAppear {
            page.markVisible()
        }
    }

    private var dialogTitle: String {
        let host = page.displayTitle
        return host.isEmpty ? "Page Message" : host
    }
}

extension BrowserView {
    enum Metrics {
        static let progressHeight: CGFloat = 2
        static let minimumProgress: Double = 0.08
        static let progressAnimation: Double = 0.2
        static let errorSpacing: CGFloat = 10
        static let errorPadding: CGFloat = 24
    }
}
