import AppKit
import PiperCore
import SwiftUI

/// Inline title-bar address field for a browser paper or article Web tab.
///
/// Shows the compact host when idle and switches to an editable field holding
/// the full URL (selected) on click, Command-L, or when a blank browser opens.
struct BrowserAddressField: View {
    @Bindable var page: BrowserPage

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Metrics.spacing) {
            if page.isEditingAddress {
                TextField(BrowserAddress.placeholder, text: $draft)
                    .textFieldStyle(.plain)
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PiperTheme.paperInk)
                    .focused($focused)
                    .onSubmit {
                        let submitted = draft
                        focused = false
                        page.submitAddress(submitted)
                    }
                    .onExitCommand {
                        focused = false
                        page.cancelEditingAddress()
                    }
            } else {
                Button {
                    page.beginEditingAddress()
                } label: {
                    Text(idleLabel)
                        .font(PiperTheme.paperUI(.body, weight: .medium))
                        .foregroundStyle(page.hasURL ? PiperTheme.paperMuted : PiperTheme.paperFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(page.currentURL?.absoluteString ?? BrowserAddress.placeholder)
                .accessibilityLabel("Address")
                .accessibilityValue(idleLabel)

                if page.hasURL {
                    Button {
                        if page.isLoading {
                            page.stopLoading()
                        } else {
                            page.reload()
                        }
                    } label: {
                        Image(systemName: page.isLoading ? "xmark" : "arrow.clockwise")
                            .font(.system(size: Metrics.actionGlyph, weight: .semibold))
                            .foregroundStyle(PiperTheme.paperFaint)
                            .frame(width: Metrics.actionSize, height: Metrics.actionSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(page.isLoading ? "Stop Loading · Command-." : "Reload Page · Command-R")
                    .accessibilityLabel(page.isLoading ? "Stop Loading" : "Reload Page")
                }
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .frame(height: Metrics.height)
        .background(
            page.isEditingAddress ? PiperTheme.paper : Metrics.idleFill,
            in: RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous)
                .strokeBorder(page.isEditingAddress ? PiperTheme.focusRing : .clear, lineWidth: Metrics.focusLineWidth)
        )
        .onAppear {
            if page.isEditingAddress { startEditing() }
        }
        .onChange(of: page.isEditingAddress) { _, editing in
            if editing {
                startEditing()
            } else if focused {
                focused = false
            }
        }
        .onChange(of: page.addressEditToken) { _, _ in
            if page.isEditingAddress { startEditing() }
        }
        .onChange(of: focused) { wasFocused, isFocused in
            if wasFocused, !isFocused, page.isEditingAddress {
                page.cancelEditingAddress()
            }
        }
    }

    private var idleLabel: String {
        let title = page.displayTitle
        return title.isEmpty ? BrowserAddress.placeholder : title
    }

    private func startEditing() {
        draft = page.currentURL?.absoluteString ?? ""
        focused = true
        DispatchQueue.main.async {
            guard page.isEditingAddress else { return }
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }
}

extension BrowserAddressField {
    enum Metrics {
        static let height: CGFloat = 30
        static let cornerRadius: CGFloat = 8
        static let horizontalPadding: CGFloat = 10
        static let spacing: CGFloat = 6
        static let actionGlyph: CGFloat = 11
        static let actionSize: CGFloat = 20
        static let focusLineWidth: CGFloat = 1.5
        static let idleFill = PiperTheme.paperInk.opacity(0.05)
    }
}
