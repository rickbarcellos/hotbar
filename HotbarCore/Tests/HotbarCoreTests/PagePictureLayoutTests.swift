import Foundation
import HotbarCore
import Testing

struct PagePictureLayoutTests {
    private func layout(apps: Int, wraps: Bool) -> PagePictureLayout {
        PagePictureLayout(apps: Array(repeating: "Google Chrome", count: apps)) { _, _ in wraps ? .infinity : 0 }
    }

    @Test(arguments: 1...Page.capacity, [false, true])
    func everyPageFitsItsCardInAShapeXShowsWhole(apps: Int, wraps: Bool) {
        let layout = layout(apps: apps, wraps: wraps)
        #expect((258...688).contains(layout.height))
        #expect(layout.icons.count == apps)
        for (index, icon) in layout.icons.enumerated() {
            let name = CGRect(x: icon.midX - layout.nameWidth / 2, y: icon.minY, width: layout.nameWidth,
                              height: layout.nameBaseline(index, line: wraps ? 1 : 0).y - icon.minY)
            #expect(layout.names[index].count == (wraps ? 2 : 1))
            #expect(layout.card.contains(icon) && layout.card.contains(name))
            #expect(icon.minY > layout.titleBaseline.y)
            #expect(icon.width >= 48 && icon.width == icon.height)
            for other in layout.icons[(index + 1)...] { #expect(!name.intersects(other)) }
        }
        #expect(layout.mark.minY > layout.card.maxY && layout.mark.maxY < layout.height)
        #expect(layout.addressBaseline.x > layout.mark.maxX)
    }

    @Test(arguments: [(1, 1), (2, 2), (3, 3), (4, 2), (5, 3), (6, 3), (7, 4), (8, 4), (9, 3), (10, 4), (24, 4)])
    func readsLeftToRightAtMostFourAcross(apps: Int, across: Int) {
        let icons = layout(apps: apps, wraps: false).icons
        #expect(icons.prefix { $0.minY == icons[0].minY }.count == across)
        for (one, next) in zip(icons, icons.dropFirst()) {
            #expect(next.minY > one.minY || (next.minY == one.minY && next.minX > one.maxX))
        }
    }

    @Test(arguments: [(7, 463.48, 97.5), (12, 611.22, 97.5), (24, 688, 55.707)])
    func matchesTheApprovedPictures(apps: Int, height: CGFloat, icon: CGFloat) {
        let layout = layout(apps: apps, wraps: true)
        #expect(abs(layout.height - height) < 0.01)
        #expect(abs(layout.icons[0].width - icon) < 0.01)
    }

    @Test(arguments: [
        ("Mail", ["Mail"]),
        ("Google Chrome", ["Google", "Chrome"]),
        ("Visual Studio Code", ["Visual", "Studio Code"]),
        ("Adobe Photoshop 2027 Beta", ["Adobe", "Photoshop…"]),
        ("Superproductivity", ["Superprodu…"]),
        ("Superproductivity Pro", ["Superprodu…", "Pro"]),
        ("One Two Three Four Five", ["One Two", "Three Four…"]),
        ("", [""]),
    ])
    func breaksNamesAtSpacesBeforeCuttingThem(name: String, lines: [String]) {
        #expect(PagePictureLayout.lines(name, limit: 2) { $0.count <= 11 } == lines)
    }

    @Test func onlyASecondLineMakesRoomForOne() {
        let long = PagePictureLayout(apps: ["Superproductivity", "Mail"]) { name, _ in CGFloat(name.count) * 20 }
        #expect(long.names == [["Superprod…"], ["Mail"]])
        #expect(long.height == layout(apps: 2, wraps: false).height)
    }

    @Test func aLongTitleStaysOnOneLine() {
        #expect(PagePictureLayout.lines("Work and school", limit: 1) { $0.count <= 9 } == ["Work and…"])
        #expect(PagePictureLayout.lines("👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦", limit: 1) { $0.count <= 2 } == ["👩‍👩‍👧‍👦…"])
        #expect(PagePictureLayout.lines("Work", limit: 1) { _ in false } == ["W…"])
    }
}
