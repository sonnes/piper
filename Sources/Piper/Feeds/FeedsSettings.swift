import AppKit
import History
import SwiftUI

/// The Feeds pane of Settings: OPML import/export, the switch of browser
/// history, and blocked sites.
struct FeedsSettings: View {
    let model: AppModel
    @Bindable var scan: SiteScan

    @State private var blockedText = ""

    private static let privacySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

    /// Opens the Full Disk Access list of System Settings.
    static func openPrivacySettings() {
        if let url = URL(string: privacySettings) { NSWorkspace.shared.open(url) }
    }

    private var historyFooter: String {
        if let browser = scan.browser, !browser.isSupported {
            return "Piper cannot read the history of \(browser.name), your default browser."
        }
        let browser = scan.browser.map { "\($0.name), your default browser" } ?? "your default browser"
        return "Piper reads the last \(HistoryDigest.days) days of history from \(browser). The history does not leave your Mac."
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: Metrics.buttonSpacing) {
                    Button("Import from NetNewsWire") { model.importNetNewsWire() }
                    Button("Import OPML File…") { model.chooseAndImportOPML() }
                    Spacer()
                    Button("Export OPML File…") { model.chooseAndExportOPML() }
                        .disabled(model.feeds.feeds.isEmpty)
                }
            } header: {
                Text("Subscriptions")
            } footer: {
                Text("Import subscriptions from NetNewsWire or any OPML 2.0 file, or export your current subscriptions.")
                    .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperMuted)
            }
            Section {
                Toggle("Use Browser History", isOn: $scan.usesHistory)
                if scan.usesHistory, let source = scan.source, source.needsAccess {
                    LabeledContent("\(source.displayName) requires Full Disk Access") {
                        Button("Open Privacy Settings") { Self.openPrivacySettings() }
                    }
                }
                if scan.usesHistory {
                    HStack(spacing: Metrics.buttonSpacing) {
                        Button("Check Again") { scan.refreshSource() }
                        if scan.source != nil {
                            Button("Scan Again") { scan.scan() }
                                .disabled(scan.state == .scanning)
                        }
                    }
                }
            } header: {
                Text("Browser History")
            } footer: {
                Text(historyFooter)
                    .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperMuted)
            }
            Section {
                TextEditor(text: $blockedText)
                    .font(PiperTheme.paperUI(.body))
                    .frame(height: Metrics.blockedSitesHeight)
                    .onChange(of: blockedText) { _, text in
                        scan.blockedSites = BlockedSites.normalized(text.components(separatedBy: .newlines))
                    }
            } header: {
                Text("Blocked Sites")
            } footer: {
                Text("Enter one host on each line. A block also covers each subdomain. Piper always blocks private addresses.")
                    .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperMuted)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            blockedText = scan.blockedSites.joined(separator: "\n")
            scan.refreshSource()
        }
    }
}

extension FeedsSettings {
    enum Metrics {
        static let buttonSpacing: CGFloat = 8
        /// The field of the blocked sites.
        static let blockedSitesHeight: CGFloat = 130
    }
}
