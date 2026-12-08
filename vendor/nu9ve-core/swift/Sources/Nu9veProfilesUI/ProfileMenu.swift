import Nu9veProfiles
import SwiftUI

// The texts are Spanish keys looked up in the app's own strings (`Bundle.main`), like the rest of the
// shared views: each app translates them in its catalog. Names of profiles go verbatim.

/// The items of the profile picker, for a `Menu` in the title bar or for the app's own menu (`CommandMenu`,
/// a submenu): the app's profiles with the open one checked, «Otros perfiles en esta Mac», «Nuevo perfil…»,
/// «Gestionar perfiles…», what the app adds, and why switching is off. Every action is the app's: the core
/// only calls the closure. An action left nil hides its item.
public struct ProfileMenuItems<Extra: View>: View {
    let state: ProfileMenuState
    let hidingSingle: Bool
    let switchTo: (String) -> Void
    let adopt: ((String) -> Void)?
    let create: (() -> Void)?
    let manage: (() -> Void)?
    let extra: Extra

    /// - Parameters:
    ///   - hidingSingle: leave the list out when there is nothing to choose (one profile, and it is open).
    ///   - switchTo: open another of the app's profiles (its id). Not called for the open one.
    ///   - adopt: use in this app a profile another app made (its id). Nil hides «Otros perfiles en esta Mac».
    ///   - create: «Nuevo perfil…»; the app shows its own sheet.
    ///   - manage: «Gestionar perfiles…»; the app shows its own list, settings or editor.
    ///   - extra: items of the app's own, after «Gestionar perfiles…» (settings, edit the open one…).
    public init(_ state: ProfileMenuState, hidingSingle: Bool = false, switchTo: @escaping (String) -> Void,
                adopt: ((String) -> Void)? = nil, create: (() -> Void)? = nil, manage: (() -> Void)? = nil,
                @ViewBuilder extra: () -> Extra) {
        self.state = state
        self.hidingSingle = hidingSingle
        self.switchTo = switchTo
        self.adopt = adopt
        self.create = create
        self.manage = manage
        self.extra = extra()
    }

    public var body: some View {
        if let problem = state.problem {
            Text(verbatim: problem)
        }
        let lists = state.listsProfiles(hidingSingle: hidingSingle)
        if lists {
            ForEach(state.rows) { row in
                Toggle(isOn: Binding(get: { row.isCurrent }, set: { on in if on && !row.isCurrent { switchTo(row.id) } })) {
                    Label { Text(verbatim: row.choice.displayName) } icon: { Image(systemName: row.choice.symbol) }
                }
                .disabled(!state.canSwitch)
            }
        }
        let adopts = adopt != nil && !state.others.isEmpty
        if adopts, let adopt {
            Menu("Otros perfiles en esta Mac") {
                ForEach(state.others) { other in
                    Button { adopt(other.id) } label: {
                        Label { Text(verbatim: other.displayName) } icon: { Image(systemName: other.symbol) }
                    }
                }
            }
            .disabled(!state.canSwitch)
        }
        if lists || adopts {
            Divider()
        }
        if let create {
            Button("Nuevo perfil…", action: create).disabled(!state.canSwitch)
        }
        if let manage {
            Button("Gestionar perfiles…", action: manage)
        }
        extra
        if let blocker = state.blocker {
            Text(verbatim: blocker)
        }
    }
}

extension ProfileMenuItems where Extra == EmptyView {
    public init(_ state: ProfileMenuState, hidingSingle: Bool = false, switchTo: @escaping (String) -> Void,
                adopt: ((String) -> Void)? = nil, create: (() -> Void)? = nil, manage: (() -> Void)? = nil) {
        self.init(state, hidingSingle: hidingSingle, switchTo: switchTo, adopt: adopt, create: create,
                  manage: manage) { EmptyView() }
    }
}

/// The default label of the picker: the open profile's kind symbol and, with `showsName`, its name, or
/// «Sin perfil» with a question mark.
public struct ProfileMenuLabel: View {
    let state: ProfileMenuState
    let showsName: Bool

    public init(_ state: ProfileMenuState, showsName: Bool = true) {
        self.state = state
        self.showsName = showsName
    }

    public var body: some View {
        if showsName {
            Label { name } icon: { Image(systemName: state.labelSymbol) }.labelStyle(.titleAndIcon)
        } else {
            Image(systemName: state.labelSymbol)
        }
    }

    private var name: Text {
        state.current.map { Text(verbatim: $0.displayName) } ?? Text("Sin perfil")
    }
}

/// The profile picker as a `Menu`, for a title bar or a toolbar: `ProfileMenuLabel` (or the app's label)
/// over `ProfileMenuItems`. The app sets the menu style, the width and the help text, which say what a
/// profile holds in that app.
public struct ProfileMenu<LabelContent: View, Extra: View>: View {
    let state: ProfileMenuState
    let items: ProfileMenuItems<Extra>
    let label: LabelContent

    public init(_ state: ProfileMenuState, hidingSingle: Bool = false, switchTo: @escaping (String) -> Void,
                adopt: ((String) -> Void)? = nil, create: (() -> Void)? = nil, manage: (() -> Void)? = nil,
                @ViewBuilder extra: () -> Extra, @ViewBuilder label: () -> LabelContent) {
        self.state = state
        self.items = ProfileMenuItems(state, hidingSingle: hidingSingle, switchTo: switchTo, adopt: adopt,
                                      create: create, manage: manage, extra: extra)
        self.label = label()
    }

    public var body: some View {
        Menu { items } label: { label }
            .accessibilityLabel(state.current.map { Text("Perfil: \($0.displayName)") } ?? Text("Elegir un perfil"))
    }
}

extension ProfileMenu where LabelContent == ProfileMenuLabel {
    public init(_ state: ProfileMenuState, showsName: Bool = true, hidingSingle: Bool = false,
                switchTo: @escaping (String) -> Void, adopt: ((String) -> Void)? = nil, create: (() -> Void)? = nil,
                manage: (() -> Void)? = nil, @ViewBuilder extra: () -> Extra) {
        self.init(state, hidingSingle: hidingSingle, switchTo: switchTo, adopt: adopt, create: create,
                  manage: manage, extra: extra) { ProfileMenuLabel(state, showsName: showsName) }
    }
}

extension ProfileMenu where LabelContent == ProfileMenuLabel, Extra == EmptyView {
    public init(_ state: ProfileMenuState, showsName: Bool = true, hidingSingle: Bool = false,
                switchTo: @escaping (String) -> Void, adopt: ((String) -> Void)? = nil, create: (() -> Void)? = nil,
                manage: (() -> Void)? = nil) {
        self.init(state, showsName: showsName, hidingSingle: hidingSingle, switchTo: switchTo, adopt: adopt,
                  create: create, manage: manage) { EmptyView() }
    }
}
