#if os(macOS)
// A sample app for the screens catalog (nu9ve-screens-v1): a library, a detail, a player with glass, Metal and motion,
// and settings in a window of their own, in every theme of the package. Its catalog is
// data/screens-fixture-v1/screens.json. It has no data of anyone: everything it shows is written here.
//
//   NuMacShellFixture                         opens it
//   NuMacShellFixture --qa-screens <folder>   captures the plan in the folder and quits

import AppKit
import NuMacShell

let app = NSApplication.shared
ScreenRun.prepare()
let delegate = FixtureApp()
app.delegate = delegate
app.run()
#endif
