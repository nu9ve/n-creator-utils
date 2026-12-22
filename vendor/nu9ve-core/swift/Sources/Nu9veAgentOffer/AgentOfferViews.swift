#if os(macOS)
import AppKit
import Nu9vePeriod
import Nu9veTheme
import SwiftUI

extension View {
    /// Presents «Funciones de la suite» when `offer` asks for it. On the root of the main window, below the skin's
    /// environment (`skinControls`, `skinHeadingFont`). It starts nothing: the app calls `offer.start()` once, outside
    /// the views.
    ///
    /// While `when` is false (the app records, or its window is not there yet) the sheet waits. If it was open it goes
    /// away, which answers nothing, and it comes back when `when` is true again. Right before opening it looks again
    /// for an agent.
    public func agentOfferSheet(_ offer: AgentOffer, when allowed: Bool = true) -> some View {
        modifier(AgentOfferSheetModifier(offer: offer, allowed: allowed))
    }
}

private struct AgentOfferSheetModifier: ViewModifier {
    let offer: AgentOffer
    let allowed: Bool
    @State private var open = false

    private struct Turn: Equatable { var wanted, installing: Bool }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { open && allowed && offer.isPresented }, set: { shown in
                // Only a dismissal of an open sheet: not the one `allowed` takes away.
                if !shown, open, allowed { offer.close() }
            })) {
                AgentOfferSheet(offer: offer).interactiveDismissDisabled(offer.phase == .installing)
            }
            .task(id: Turn(wanted: allowed && offer.isPresented, installing: offer.phase == .installing)) {
                guard allowed, offer.isPresented else { return open = false }
                guard !open else { return }
                let may = await offer.maySheetOpen()
                if !Task.isCancelled { open = may }
            }
    }
}

/// The sheet «Funciones de la suite» (nu9ve-agent-v1 §3.2), drawn by the skin: what it enables, first in this app;
/// what it installs; what the system may ask. Return activates and Escape is «Ahora no». The result, or why it
/// failed, shows in the same sheet and is announced to VoiceOver.
public struct AgentOfferSheet: View {
    let offer: AgentOffer
    @Environment(\.skinControls) private var colors
    @Environment(\.skinHeadingFont) private var headingFont

    public init(offer: AgentOffer) { self.offer = offer }

    public var body: some View {
        let text = offer.text
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: text.title).font(headingFont).accessibilityAddTraits(.isHeader)
            section(text.enablesTitle) {
                item(text.here).fontWeight(.semibold)
                ForEach(text.common(carriesAccount: offer.carriesAccount), id: \.self) { item($0) }
            }
            section(text.installsTitle) { paragraph(text.installs) }
            section(text.permissionsTitle) { paragraph(text.permissions) }
            AgentOfferStatus(offer: offer)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                buttons
            }
        }
        .font(colors.skin == .terminal ? .callout.monospaced() : .callout)
        .foregroundStyle(colors.ink)
        .padding(22)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background { AgentOfferPanel() }
    }

    @ViewBuilder private var buttons: some View {
        switch offer.phase {
        case .unknown, .offered, .installing, .failed:
            Button(offer.text.notNow) { offer.decline() }
                .buttonStyle(Nu9veButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(offer.phase == .installing)
            Button(offer.text.activate) { Task { await offer.activate() } }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(offer.phase == .installing)
        case .activated, .present, .unavailable:
            // Escape closes it too: nothing is left to answer.
            Button(offer.text.close) { offer.close() }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .background {
                    Button("") { offer.close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title).fontWeight(.semibold).foregroundStyle(colors.muted).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func paragraph(_ words: String) -> some View {
        Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
    }

    private func item(_ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: colors.skin == .terminal ? ">" : "•").foregroundStyle(colors.accentText).accessibilityHidden(true)
            paragraph(words)
        }
    }
}

/// The offer where something needs the agent (Settings › Account, the other machines, «Instalar el agente»): the
/// short explanation and the same «Activar», also after «Ahora no». Draws nothing when there is an agent. Appearing
/// only looks: it installs and updates nothing.
public struct AgentOfferInline: View {
    let offer: AgentOffer
    @Environment(\.skinControls) private var colors

    public init(offer: AgentOffer) { self.offer = offer }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch offer.phase {
            case .unknown, .present: EmptyView()
            case .activated: AgentOfferStatus(offer: offer)
            case .unavailable:
                explanation
                AgentOfferStatus(offer: offer)
            case .offered, .installing, .failed:
                explanation
                AgentOfferStatus(offer: offer)
                Button(offer.text.activate) {
                    // Answered here: a sheet that was waiting has nothing to say.
                    offer.close()
                    Task { await offer.activate() }
                }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .disabled(offer.phase == .installing)
            }
        }
        .font(colors.skin == .terminal ? .callout.monospaced() : .callout)
        .foregroundStyle(colors.ink)
        .task { await offer.look() }
    }

    private var explanation: some View {
        Text(verbatim: offer.text.short).fixedSize(horizontal: false, vertical: true)
    }
}

/// How it goes: activating, done, why it failed or why it cannot be. VoiceOver hears each change.
struct AgentOfferStatus: View {
    let offer: AgentOffer
    @Environment(\.skinControls) private var colors

    var body: some View {
        Group {
            switch offer.phase {
            case .unknown, .offered, .present: EmptyView()
            case .installing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(verbatim: offer.text.installing).foregroundStyle(colors.muted)
                }
            case .activated: Nu9veBanner(.success, message: offer.text.done)
            case .failed(let error): Nu9veBanner(.danger, message: offer.text.failed(error))
            case .unavailable(let reason): Nu9veBanner(.info, message: offer.text.unavailable(reason))
            }
        }
        .onChange(of: offer.phase) { _, phase in
            if let words = Self.announcement(phase, offer.text) { AccessibilityNotification.Announcement(words).post() }
        }
    }

    static func announcement(_ phase: AgentOffer.Phase, _ text: AgentOfferText) -> String? {
        switch phase {
        case .installing: text.installing
        case .activated: text.done
        case .failed(let error): text.failed(error)
        case .unavailable(let reason): text.unavailable(reason)
        case .unknown, .offered, .present: nil
        }
    }
}

/// The sheet's background by skin. The era's frame goes inside, so the window's rounded corners do not cut it.
private struct AgentOfferPanel: View {
    @Environment(\.skinControls) private var c

    var body: some View {
        switch c.skin {
        case .classicMac: c.surface.overlay(Rectangle().strokeBorder(c.ink, lineWidth: 1).padding(8))
        case .win9x: c.canvas.overlay(Win9xBevel(isRaised: true, palette: c.bevel).padding(8))
        case .terminal: c.canvas.overlay(Rectangle().strokeBorder(c.line, lineWidth: 1).padding(8))
        case .gothic: c.surface.overlay(Rectangle().strokeBorder(c.line, lineWidth: 1).padding(8))
        case .glass: c.surface
        }
    }
}
#endif
