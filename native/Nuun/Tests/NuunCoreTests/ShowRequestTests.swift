import Foundation
import Testing
@testable import NuunCore

/// `nuun://show` (nu9ve-mcp-v1 §2, «Mostrar»): a closed list of places, and anything else is refused.
struct ShowRequestTests {
    private func request(_ text: String) -> ShowRequest? { URL(string: text).flatMap(ShowRequest.init(url:)) }

    @Test func everyViewOpens() {
        for view in ShowRequest.View.allCases {
            #expect(request("nuun://show?view=\(view.rawValue)") == ShowRequest(view: view))
        }
    }

    @Test func eachViewTakesItsOwnValues() {
        #expect(request("nuun://show?view=files&query=terra%206") == ShowRequest(view: .files, query: "terra 6"))
        #expect(request("nuun://show?view=projects&query=finales")?.query == "finales")
        #expect(request("nuun://show?view=disks&target=work-1&path=001_proyectos/terra")
                == ShowRequest(view: .disks, target: "work-1", path: "001_proyectos/terra"))
        #expect(request("nuun://show?view=disks&target=work-1") == ShowRequest(view: .disks, target: "work-1"))
        #expect(request("nuun://show?view=home&query=x") == nil)
        #expect(request("nuun://show?view=files&target=x") == nil)
        #expect(request("nuun://show?view=disks&path=a") == nil)
    }

    /// §2.1: `note` goes with any view, as visible text of 300 characters at most.
    @Test func aNoteGoesWithAnyView() {
        #expect(request("nuun://show?view=home&note=Tu%20cola%20de%20hoy") == ShowRequest(view: .home, note: "Tu cola de hoy"))
        #expect(request("nuun://show?view=files&query=terra&note=Aqu%C3%AD")
                == ShowRequest(view: .files, query: "terra", note: "Aquí"))
        for text in ["nuun://show?view=home&note=a%0Ab", "nuun://show?view=home&note=a%E2%80%AEb",
                     "nuun://show?view=home&note=x&note=y",
                     "nuun://show?view=home&note=\(String(repeating: "x", count: 301))"] {
            #expect(request(text) == nil, "\(text)")
        }
        #expect(request("nuun://show?view=home&note=\(String(repeating: "x", count: 300))") != nil)
    }

    @Test func anythingElseIsRefused() {
        for text in ["other://show?view=home", "nuun://apply?view=home", "nuun://show/x?view=home", "nuun://show",
                     "nuun://show?view=trash", "nuun://show?view=home&view=files", "nuun://show?view=home&plan=1",
                     "nuun://show?view=disks&target=a&path=/etc", "nuun://show?view=disks&target=a&path=a/../b",
                     "nuun://show?view=files&query=a%0Ab", "nuun://show?view=files&query=a%E2%80%AEb",
                     "nuun://show?view=files&query=\(String(repeating: "x", count: 301))"] {
            #expect(request(text) == nil, "\(text)")
        }
    }
}
