import AppKit
import History
import SwiftUI

/// The Feeds pane of Settings: OPML import/export, the single browser source for
/// Sites You Read Often, and blocked sites.
struct FeedsSettings: View {
    let model: AppModel
    @Bindable var scan: SiteScan

    @State private var blockedText = ""

    private static let privacySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

    private var pickerSelection: Binding<String> {
        Binding(
            get: {
                let id = scan.selectedSourceID
                if id == SiteScan.automaticSourceID || id == SiteScan.disabledSourceID { return id }
                return scan.sources.contains(where: { $0.id == id }) ? id : SiteScan.automaticSourceID
            },
            set: { scan.selectedSourceID = $0 }
        )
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
                if scan.sources.isEmpty {
                    Text("Piper found no browser history on this Mac.")
                        .foregroundStyle(PiperTheme.paperMuted)
                } else {
                    let autoSource = BrowserCatalog.autoDetectedSource(
                        from: scan.sources,
                        defaultBrowserName: SiteScan.defaultBrowserName()
                    )
                    let autoTitle = autoSource.map { "Automatic (\($0.displayName))" } ?? "Automatic"
                    Picker("Browser", selection: pickerSelection) {
                        Text(autoTitle).tag(SiteScan.automaticSourceID)
                        Text("None").tag(SiteScan.disabledSourceID)
                        Divider()
                        ForEach(scan.sources) { source in
                            Text(source.displayName).tag(source.id)
                        }
                    }
                    if let active = scan.activeSource(), active.needsAccess {
                        LabeledContent("\(active.displayName) requires Full Disk Access") {
                            Button("Open Privacy Settings") {
                                if let url = URL(string: Self.privacySettings) { NSWorkspace.shared.open(url) }
                            }
                        }
                    }
                }
                HStack(spacing: Metrics.buttonSpacing) {
                    Button("Check Again") { scan.refreshSources() }
                    if !scan.sources.isEmpty, scan.selectedSourceID != SiteScan.disabledSourceID {
                        Button("Scan Again") { scan.scan() }
                            .disabled(scan.state == .scanning)
                    }
                }
            } header: {
                Text("History for Sites You Read Often")
            } footer: {
                Text("Piper auto-detects and reads the last \(HistoryDigest.days) days of history from one browser on this Mac. The history does not leave your Mac. Safari and protected browsers require Full Disk Access.")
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
            scan.refreshSources()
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
