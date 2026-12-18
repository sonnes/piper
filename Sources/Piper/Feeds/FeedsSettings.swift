import AppKit
import History
import SwiftUI

/// The Feeds pane of Settings: OPML import/export, the history sources, and the blocked sites of
/// Sites You Read Often.
struct FeedsSettings: View {
    let model: AppModel
    @Bindable var scan: SiteScan

    @State private var blockedText = ""

    private static let privacySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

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
                }
                ForEach(scan.sources) { source in
                    if source.needsAccess {
                        LabeledContent(title(of: source)) {
                            Button("Open Privacy Settings") {
                                if let url = URL(string: Self.privacySettings) { NSWorkspace.shared.open(url) }
                            }
                        }
                    } else {
                        Toggle(title(of: source), isOn: Binding(
                            get: { !scan.disabledSources.contains(source.id) },
                            set: { isOn in
                                if isOn { scan.disabledSources.remove(source.id) } else { scan.disabledSources.insert(source.id) }
                            }))
                    }
                }
                Button("Check Again") { scan.refreshSources() }
            } header: {
                Text("History for Sites You Read Often")
            } footer: {
                Text("Sources reads the last \(HistoryDigest.days) days of history on this Mac. The history does not leave your Mac. A source with Open Privacy Settings needs Full Disk Access. Agent sessions that Piper starts can get the same access.")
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

    private func title(of source: HistorySource) -> String {
        source.profile.map { "\(source.name) · \($0)" } ?? source.name
    }
}

extension FeedsSettings {
    enum Metrics {
        static let buttonSpacing: CGFloat = 8
        /// The field of the blocked sites.
        static let blockedSitesHeight: CGFloat = 130
    }
}
