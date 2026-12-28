@testable import ConverterCore
import XCTest

final class WheelMenuTests: XCTestCase {
    private func options(_ count: Int, _ groups: [WheelGroup] = [.convert, .pages, .tools]) -> [WheelOption] {
        (0..<count).map { WheelOption(id: "o\($0)", title: "O\($0)", symbol: "doc", order: $0, group: groups[$0 % groups.count]) }
    }

    /// Degrees clockwise from the top.
    private func at(_ degrees: Double, _ distance: Double) -> CGPoint {
        CGPoint(x: sin(degrees * .pi / 180) * distance, y: cos(degrees * .pi / 180) * distance)
    }

    func testUpToEightStayInOneRing() {
        for count in [1, 6, 8] {
            var wheel = WheelTracker(WheelMenu(options(count)))
            XCTAssertFalse(wheel.menu.hasGroups)
            XCTAssertEqual(wheel.fullRadius, wheel.menu.slices.count > 6 ? 156 : 130)
            for index in 0..<count {
                wheel.move(to: at(Double(index) * 360 / Double(count), 87), at: 0)
                XCTAssertEqual(wheel.option?.id, "o\(index)")
            }
            XCTAssertNil(wheel.openGroup)
        }
        var nothing = WheelTracker(WheelMenu([]))
        nothing.move(to: at(0, 87), at: 0)
        XCTAssertNil(nothing.option)
    }

    func testFavouritesComeFirst() {
        let all = options(12), ranking = WheelRanking(starred: ["o7", "o4", "gone"], uses: ["o9": 3, "o4": 1, "o2": 3])
        let sorted = ranking.sorted(all).map(\.id)
        XCTAssertEqual(sorted, ["o4", "o7", "o2", "o9", "o0", "o1", "o3", "o5", "o6", "o8", "o10", "o11"])
        XCTAssertEqual(WheelRanking().sorted(all), all)

        let menu = WheelMenu(ranking.sorted(all), favourites: ranking.starred)
        XCTAssertEqual(menu.slices.count, 4)
        guard case .group("Favourites", _, let starred) = menu.slices[0] else { return XCTFail() }
        XCTAssertEqual(starred.map(\.id), ["o4", "o7"])
        XCTAssertEqual(menu.options(inGroup: 1).map(\.id), ["o9", "o0", "o3", "o6"], "the most used first")
        XCTAssertEqual(menu.options(inGroup: 2).first?.id, "o4", "also in its own group")
        // One star needs no group, few options no groups at all, and a star for something else changes nothing.
        XCTAssertEqual(WheelMenu(all, favourites: ["o3"]).slices.first, .option(all[3]))
        XCTAssertFalse(WheelMenu(Array(all.prefix(8)), favourites: ["o1", "o2"]).hasGroups)
        XCTAssertEqual(WheelMenu(all, favourites: ["other"]).slices, WheelMenu(all).slices)
        XCTAssertEqual(WheelMenu(all, favourites: Set(all.map(\.id))).slices.count, 5, "more than 8 stars continue under More")
    }

    func testEveryOptionIsReachableThroughItsGroup() {
        for count in [9, 12, 16, 24, 40] {
            for groups in [[WheelGroup.convert, .pages, .tools], [.convert], [.tools, .convert]] {
                let all = options(count, groups), menu = WheelMenu(all)
                XCTAssertTrue(menu.hasGroups)
                var found: [String] = []
                for (slice, _) in menu.slices.enumerated() {
                    let direction = Double(slice) * 360 / Double(menu.slices.count)
                    var wheel = WheelTracker(menu)
                    wheel.move(to: at(direction, 70), at: 0)
                    if let single = wheel.option { found.append(single.id); continue }
                    XCTAssertEqual(wheel.openGroup, slice)
                    let fan = wheel.fan!
                    XCTAssertGreaterThanOrEqual(fan.sweep * 147, 95, "too narrow to hit or label")
                    for index in 0..<fan.count {
                        let angle = fan.midAngle(of: index)
                        wheel.move(to: CGPoint(x: cos(angle) * 150, y: sin(angle) * 150), at: 0)
                        XCTAssertEqual(wheel.hit, .outer(index))
                        found.append(wheel.option!.id)
                    }
                }
                XCTAssertEqual(found.sorted(), all.map(\.id).sorted(), "\(count) options")
            }
        }
    }

    func testGroupOrderTitlesAndSingles() {
        let menu = WheelMenu(options(8, [.tools, .convert]) + [WheelOption(id: "merge", title: "Merge", symbol: "m", order: 99, group: .pages)])
        XCTAssertEqual(menu.slices.count, 3)
        guard case .group("Convert", _, let first) = menu.slices[0], case .option(let merge) = menu.slices[1], case .group("Tools", _, _) = menu.slices[2] else {
            return XCTFail("\(menu.slices)")
        }
        XCTAssertEqual(first.map(\.id), ["o1", "o3", "o5", "o7"])
        XCTAssertEqual(merge.id, "merge", "a group of one is shown as the option itself")
    }

    func testGoingStraightOutAlwaysMeetsAnOption() {
        let menu = WheelMenu(options(9))
        for degrees in stride(from: 0.5, to: 360, by: 5) {
            var wheel = WheelTracker(menu)
            for distance in stride(from: 45.0, through: 185, by: 5) { wheel.move(to: at(degrees, distance), at: 0) }
            XCTAssertNotNil(wheel.option, "\(degrees)°")
        }
    }

    func testCrossingANeighbourQuicklyKeepsTheGroupOpen() {
        // Seven options in Convert reach far past its own third of the ring.
        let menu = WheelMenu(options(7, [.convert]) + options(3, [.pages]).map { WheelOption(id: "p" + $0.id, title: "", symbol: "", order: 50, group: .pages) }
            + options(2, [.tools]).map { WheelOption(id: "t" + $0.id, title: "", symbol: "", order: 60, group: .tools) })
        var wheel = WheelTracker(menu)
        wheel.move(to: at(30, 70), at: 0)
        wheel.move(to: at(75, 80), at: 0.02)
        wheel.move(to: at(95, 100), at: 0.08)
        XCTAssertEqual(wheel.openGroup, 0)
        wheel.move(to: at(105, 150), at: 0.10)
        XCTAssertEqual(wheel.option?.id, "o6")
        // Resting on the neighbour does open it, without any movement in between.
        wheel.move(to: at(120, 70), at: 1)
        XCTAssertNil(wheel.option, "a group never takes a drop")
        wheel.move(to: at(120, 70), at: 1.05)
        XCTAssertEqual(wheel.openGroup, 0)
        wheel.move(to: at(120, 70), at: 1.13)
        XCTAssertEqual(wheel.openGroup, 1)
    }

    func testSwitchingFromTheCentreIsImmediateAndLeavingKeepsTheGroup() {
        var wheel = WheelTracker(WheelMenu(options(12)))
        wheel.move(to: at(0, 70), at: 0)
        wheel.move(to: at(0, 10), at: 0.01)
        XCTAssertEqual(wheel.hit, .hub)
        XCTAssertNil(wheel.option)
        XCTAssertEqual(wheel.openGroup, 0, "crossing the centre must not make the ring blink")
        wheel.move(to: at(240, 50), at: 0.02)
        XCTAssertEqual(wheel.openGroup, 2)
        wheel.leave()
        XCTAssertNil(wheel.option)
        XCTAssertEqual(wheel.openGroup, 2)
        wheel.move(to: at(240, 191), at: 0.03)
        XCTAssertEqual(wheel.hit, .outside)
    }

    func testUnusedPartOfTheOuterRingOpensTheGroupBehindIt() {
        var wheel = WheelTracker(WheelMenu(options(9)))
        wheel.move(to: at(0, 150), at: 0)
        XCTAssertNil(wheel.openGroup, "the outer ring isn't there yet")
        wheel.move(to: at(0, 70), at: 0)
        wheel.move(to: at(120, 150), at: 1)
        XCTAssertNil(wheel.option)
        wheel.move(to: at(120, 150), at: 1.2)
        XCTAssertEqual(wheel.openGroup, 1)
        XCTAssertNotNil(wheel.option)
    }
}
