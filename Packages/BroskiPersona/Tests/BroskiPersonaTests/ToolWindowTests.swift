import Foundation
import Testing
@testable import BroskiPersona

@MainActor
struct ToolWindowTests {
    @Test func selectionZoomAndClosingAreIndependent() {
        let windows = ToolWindows()
        let a = windows.openMarkdown("A", title: "One")
        let b = windows.openMarkdown("B", title: "Two")
        let c = windows.openMarkdown("C", title: "Three")
        windows.move(by: -1)
        #expect(windows.selected == b)
        windows.setZoom(12)
        #expect(windows.current?.zoom == 4)
        windows.select(a)
        #expect(windows.current?.zoom == 1)
        windows.close(a)
        #expect(windows.selected == b)
        #expect(windows.current?.zoom == 4)
        windows.close(c)
        windows.move(by: 1)
        #expect(windows.selected == b)
        windows.closeAll()
        #expect(windows.selected == nil)
    }

    @Test func orbitKeepsUniqueNeighboursAndFitsDifferentScreens() {
        for size in [CGSize(width: 320, height: 710), CGSize(width: 828, height: 315),
                     CGSize(width: 1200, height: 800)] {
            for n in [1, 2, 3, 4, 5, 10, 23, 1000] {
                for index in Set([0, n / 2, n - 1]) {
                    for placement in WindowPlacement.allCases {
                        let orbit = WindowOrbit(size: size, count: n, index: index, placement: placement, zoom: 1)
                        #expect(Set(orbit.visible).count == min(n, 2 + 2 * WindowOrbit.maxDepth))
                        #expect(orbit.visible.contains(index))
                        #expect(orbit.visible.filter { orbit.depth($0) == 0 }.count <= 2)
                        #expect(orbit.wing(index) == 0)
                        for i in orbit.visible {
                            for aspect in [0.56, 1, 1.78] {
                                let rect = orbit.frame(i) { _ in aspect }
                                #expect(CGRect(origin: .zero, size: size).contains(rect))
                                #expect(abs(rect.width / rect.height - aspect) < 0.001)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func wingsOverlapBehindSeparateFrontPairAndZoomFillsStage() {
        let size = CGSize(width: 900, height: 700)
        let orbit = WindowOrbit(size: size, count: 4, index: 0, placement: .below, zoom: 1)
        let frames = (0..<4).map { orbit.frame($0, aspect: { _ in 1 }) }
        #expect(!frames[0].intersects(frames[1]))
        #expect(frames[3].intersects(frames[0]))
        #expect(frames[2].intersects(frames[1]))
        #expect(frames[2].midY < frames[1].midY)
        #expect(frames[2].width < frames[1].width)
        let full = WindowOrbit(size: size, count: 4, index: 0, placement: .below, zoom: 4)
        #expect(full.frame(0, aspect: { _ in 0.6 }) == CGRect(x: 0, y: 0, width: 900, height: 648))
    }

    @Test func portraitFrontPullsItsWingInward() {
        let orbit = WindowOrbit(size: CGSize(width: 828, height: 315), count: 4,
                                index: 0, placement: .below, zoom: 1)
        let ratios = [1.5, 0.76, 0.86, 1.7]
        let frames = ratios.indices.map { i in orbit.frame(i) { ratios[$0] } }
        #expect(frames[2].intersects(frames[1]))
        #expect(frames[2].maxX > frames[1].maxX)
        #expect(frames[3].intersects(frames[0]))
    }

    @Test func tenWindowsRecedeAndAnyWindowCanLead() {
        let size = CGSize(width: 1280, height: 768)
        for index in 0..<10 {
            let orbit = WindowOrbit(size: size, count: 10, index: index, placement: .below, zoom: 1)
            #expect(Set(orbit.visible) == Set(0..<10))
            #expect(orbit.depth(index) == 0)
            for side in [-1.0, 1.0] {
                let wing = orbit.visible.filter { orbit.wing($0) == side }.sorted { orbit.depth($0) < orbit.depth($1) }
                let frames = wing.map { orbit.frame($0) { _ in 1.55 } }
                for (near, far) in zip(frames, frames.dropFirst()) {
                    #expect(far.width < near.width)
                    #expect(far.minY < near.minY)
                    #expect(abs(far.midX - 640) < abs(near.midX - 640))
                }
            }
            let full = WindowOrbit(size: size, count: 10, index: index, placement: .below, zoom: 2.5)
            #expect(full.visible == [index])
        }
    }

    @Test func pagingWrapsInBothDirections() {
        let windows = ToolWindows()
        let first = windows.openMarkdown("A", title: "One")
        let last = windows.openMarkdown("B", title: "Two")
        windows.move(by: 1)
        #expect(windows.selected == first)
        windows.move(by: -1)
        #expect(windows.selected == last)
    }

    @Test func webAddressesStaySeparateFromLocalFileAccess() {
        #expect(ToolWindows.webURL(" example.org/a ")?.absoluteString == "https://example.org/a")
        #expect(ToolWindows.webURL("file:///etc/hosts") == nil)
        #expect(ToolWindows.webURL("javascript:alert(1)") == nil)
        #expect(ToolWindows.webURL("") == nil)
    }

    @Test func navigationTargetsOnlyTheRequestedBrowser() throws {
        let windows = ToolWindows()
        let url = try #require(URL(string: "https://example.org/"))
        let id = try #require(windows.openWeb(url))
        let notes = windows.openMarkdown("Notes", title: "Notes")
        #expect(!windows.navigate(notes, to: url))
        #expect(!windows.navigate(id, to: URL(fileURLWithPath: "/tmp/example")))
        #expect(windows.navigate(id, to: url))
        #expect(windows.selected == id)
        #expect(windows.current?.lastURL == url)
        windows.close(id)
        #expect(!windows.navigate(id, to: url))
    }
}
