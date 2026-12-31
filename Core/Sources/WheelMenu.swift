import CoreGraphics
import Foundation

/// What the wheel shows: up to 8 options in one ring, or groups that open an outer ring of options.
public struct WheelMenu {
    public enum Slice: Equatable {
        case option(WheelOption)
        case group(title: String, symbol: String, options: [WheelOption])
    }

    /// The most options a ring can show legibly.
    public static let ringLimit = 8

    public let slices: [Slice]

    /// `options` in wheel order. If there are too many for one ring, `favourites` get a group of their own at the top,
    /// and stay in their usual groups too, so that nothing is ever missing from its place.
    /// The bin is always the last of the folders or a slice of its own, and never changes how the others are arranged.
    public init(_ options: [WheelOption], favourites: Set<String> = []) {
        let arranged = Self.arrange(options.filter { !$0.isBin }, favourites)
        slices = options.first(where: \.isBin).map { Self.adding($0, to: arranged) } ?? arranged
    }

    private static func adding(_ bin: WheelOption, to slices: [Slice]) -> [Slice] {
        var slices = slices
        // Nothing but folders: they are the wheel, and the bin comes after them.
        let isOnlyFolders = slices.allSatisfy { if case .option(let option) = $0 { return option.group == .folders } else { return false } }
        if bin.group == .folders, !isOnlyFolders, let place = slices.lastIndex(where: { slice in
            switch slice {
            case .option(let option): return option.group == .folders
            case .group(_, _, let options): return options.first?.group == .folders
            }
        }) {
            let folders: [WheelOption]
            switch slices[place] {
            case .option(let option): folders = [option]
            case .group(_, _, let options): folders = options
            }
            slices[place] = .group(title: WheelGroup.folders.title, symbol: WheelGroup.folders.symbol, options: folders + [bin])
        } else {
            slices.insert(.option(bin), at: slices.last == .option(.share) ? slices.count - 1 : slices.count)
        }
        return slices
    }

    private static func arrange(_ options: [WheelOption], _ favourites: Set<String>) -> [Slice] {
        let folders = options.filter { $0.group == .folders }, others = options.filter { $0.group != .folders }
        guard others.count > (folders.isEmpty ? Self.ringLimit : 5) else {
            // Favourite folders stay together beside a few options, unless there is nothing else.
            var single = (others.isEmpty ? folders : others).map(Slice.option)
            if !others.isEmpty, !folders.isEmpty {
                let slice = folders.count == 1 ? Slice.option(folders[0]) : .group(title: WheelGroup.folders.title, symbol: WheelGroup.folders.symbol, options: folders)
                single.insert(slice, at: others.last == .share ? others.count - 1 : others.count)
            }
            return single
        }
        var groups: [WheelGroup] = []
        for option in options where !groups.contains(where: { $0.id == option.group.id }) { groups.append(option.group) }
        groups.sort { ($0.order, $0.id) < ($1.order, $1.id) }
        if options.contains(where: { favourites.contains($0.id) }) { groups.insert(.favourites, at: 0) }
        return groups.flatMap { group -> [Slice] in
            let members = options.filter { group == .favourites ? favourites.contains($0.id) : $0.group.id == group.id }
            // A group of one would only be an extra step.
            if members.count == 1 { return [.option(members[0])] }
            // Too many for one ring: continue in further slices.
            return stride(from: 0, to: members.count, by: Self.ringLimit).map { start in
                .group(title: start == 0 ? group.title : "More", symbol: start == 0 ? group.symbol : "ellipsis.circle",
                       options: Array(members[start..<min(start + Self.ringLimit, members.count)]))
            }
        }
    }

    public var hasGroups: Bool { slices.contains { if case .group = $0 { return true } else { return false } } }

    public func options(inGroup index: Int?) -> [WheelOption] {
        guard let index, slices.indices.contains(index), case .group(_, _, let options) = slices[index] else { return [] }
        return options
    }
}

/// Follows the pointer over the wheel: what it is on, and which group is open.
///
/// An open group stays open until another one replaces it, so moving outwards to an option can't close it. Another
/// group replaces it only after the pointer rests there briefly, because the way to an option at the end of the
/// outer ring may cut across a neighbour.
public struct WheelTracker {
    public static let hubRadius: CGFloat = 38
    /// How long the pointer must stay on another group before it opens.
    public static let switchDelay: TimeInterval = 0.12

    public let menu: WheelMenu
    public private(set) var openGroup: Int?
    public private(set) var hit = WheelGeometry.Hit.outside
    private var waiting: (group: Int, since: TimeInterval)?

    /// How recent files are shown, if this wheel shows them.
    public let style: RecentFilesStyle
    /// The folder whose recent files are shown, and how many there are.
    public private(set) var files: (slice: Int, count: Int)?

    public init(_ menu: WheelMenu, files style: RecentFilesStyle = .off) { (self.menu, self.style) = (menu, menu.hasGroups ? .off : style) }

    /// The slices lie on a sheet of their own, with room around them.
    public var hasOuterRing: Bool { menu.hasGroups || style == .ring }
    /// The slice that the outer ring or the list belongs to.
    public var openSlice: Int? { openGroup ?? files?.slice }

    /// The groups, or all options if there are no groups.
    public var ring: WheelGeometry {
        WheelGeometry(segmentCount: menu.slices.count, hubRadius: Self.hubRadius, outerRadius: menu.hasGroups ? (isTight ? 118 : 104) : singleRadius)
    }

    /// Radius of the whole wheel with a group open.
    public var fullRadius: CGFloat { menu.hasGroups ? (isTight ? 202 : 190) : style == .ring ? singleRadius + 106 : singleRadius }
    /// More slices than groups usually have, such as with the bin as a slice of its own.
    private var isTight: Bool { menu.slices.count > 6 }
    /// Seven or eight slices are narrow, so the ring grows a little to keep the labels clear of the lines.
    private var singleRadius: CGFloat { menu.slices.count > 8 ? 172 : menu.slices.count > 6 ? 156 : 130 }
    /// Radius of what is visible now.
    public var visibleRadius: CGFloat { openGroup == nil && (files == nil || style != .ring) ? ring.outerRadius : fullRadius }

    /// The outer ring of the open group.
    public var fan: WheelFan? {
        if let files, style == .ring {
            return WheelFan(count: files.count, middle: ring.midAngle(of: files.slice), atLeast: ring.sweep, each: 32, innerRadius: ring.outerRadius, outerRadius: fullRadius)
        }
        guard let openGroup else { return nil }
        return WheelFan(count: menu.options(inGroup: openGroup).count, middle: ring.midAngle(of: openGroup),
                        atLeast: ring.sweep, innerRadius: ring.outerRadius, outerRadius: fullRadius)
    }

    /// The option a drop would choose. Nil over a group, the hub or nothing: a drop there does nothing.
    public var option: WheelOption? {
        switch hit {
        case .segment(let index):
            if menu.slices.indices.contains(index), case .option(let option) = menu.slices[index] { return option }
            return nil
        case .outer(let index):
            let options = menu.options(inGroup: openGroup)
            return options.indices.contains(index) ? options[index] : nil
        case .hub, .outside: return nil
        }
    }

    /// The recent file that is highlighted.
    public var file: Int? {
        if case .outer(let index) = hit, let files, index < files.count { return index }
        return nil
    }

    /// Shows the recent files of the folder in this slice, or none.
    public mutating func show(files count: Int, of slice: Int) {
        files = count > 0 && style != .off ? (slice, count) : nil
        if case .outer = hit { hit = .segment(slice) }
    }

    /// `offset` is measured from the wheel's centre, y pointing up. Call it repeatedly, also while the pointer rests.
    public mutating func move(to offset: CGPoint, at time: TimeInterval) {
        let cameFromHub = hit == .hub
        hit = target(offset)
        guard let group = groupUnder(offset), group != openGroup else { return waiting = nil }
        if openGroup == nil || cameFromHub {
            open(group)
        } else if let waiting, waiting.group == group {
            if time - waiting.since >= Self.switchDelay { open(group) }
        } else {
            waiting = (group, time)
        }
        hit = target(offset)
    }

    public enum Step { case next, previous, outward, inward }

    /// With the arrow keys: around the ring, out into the open group, and back.
    public mutating func step(_ step: Step) {
        waiting = nil
        let count = menu.slices.count, inside = files?.count ?? menu.options(inGroup: openGroup).count
        guard count > 0 else { return }
        func around(_ index: Int, _ count: Int) -> Int { (index + (step == .next ? 1 : count - 1)) % count }
        switch (hit, step) {
        case (.segment(let index), .next), (.segment(let index), .previous): hit = .segment(around(index, count))
        case (.outer(let index), .next), (.outer(let index), .previous): hit = .outer(around(index, inside))
        case (.segment, .outward): return enterGroup()
        case (.outer, .inward): hit = .segment(openSlice ?? 0)
        case (.outer, .outward), (.segment, .inward): return
        case (.hub, _), (.outside, _): hit = .segment(step == .previous ? count - 1 : 0)
        }
        if case .segment(let index) = hit, !menu.options(inGroup: index).isEmpty { open(index) }
    }

    /// Goes to the first option of the group that is highlighted, if it is one.
    public mutating func enterGroup() {
        guard case .segment(let index) = hit else { return }
        if files?.slice == index { hit = .outer(0); return }
        guard !menu.options(inGroup: index).isEmpty else { return }
        open(index)
        hit = .outer(0)
    }

    /// Highlights this, for VoiceOver.
    public mutating func point(at target: WheelGeometry.Hit) {
        hit = target
        if case .segment(let index) = target, !menu.options(inGroup: index).isEmpty { open(index) }
    }

    /// True while the pointer waits on another group, which opens if `move` is called again after `switchDelay`.
    public var isWaiting: Bool { waiting != nil }

    /// Opens the group under the pointer at once: it was clicked.
    public mutating func openGroupHere() {
        if case .segment(let index) = hit, !menu.options(inGroup: index).isEmpty { open(index) }
    }

    /// The pointer left the wheel's window. The open group stays, in case it comes back.
    public mutating func leave() {
        hit = .outside
        waiting = nil
    }

    private mutating func open(_ group: Int) {
        openGroup = group
        waiting = nil
    }

    private func target(_ offset: CGPoint) -> WheelGeometry.Hit {
        let inner = ring.hit(offset)
        if inner == .outside, let index = fan?.hit(offset) { return .outer(index) }
        return inner
    }

    /// The group in the pointer's direction, on the inner ring or on an unused part of the outer one.
    private func groupUnder(_ offset: CGPoint) -> Int? {
        var index: Int?
        switch target(offset) {
        case .segment(let direct): index = direct
        case .outside where openGroup != nil && hypot(offset.x, offset.y) <= fullRadius: index = ring.index(towards: offset)
        default: break
        }
        return menu.options(inGroup: index).isEmpty ? nil : index
    }
}

/// Part of an outer ring, centred on the group it belongs to; options run clockwise.
public struct WheelFan {
    public let count: Int
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let sweep: CGFloat
    /// Where the first option starts, in radians, counter-clockwise from the right.
    private let start: CGFloat

    /// It spans at least `atLeast`, the group's own width, so going straight out always meets an option.
    init(count: Int, middle: CGFloat, atLeast: CGFloat, each degrees: CGFloat = 38, innerRadius: CGFloat, outerRadius: CGFloat) {
        self.count = count
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        let comfortable = CGFloat(count) * degrees * .pi / 180
        let span = min(max(comfortable, atLeast), 2 * .pi)
        sweep = span / CGFloat(max(count, 1))
        start = middle + span / 2
    }

    /// Middle of an option in radians, counter-clockwise from the right, as drawing code expects.
    public func midAngle(of index: Int) -> CGFloat { start - (CGFloat(index) + 0.5) * sweep }

    public func hit(_ offset: CGPoint) -> Int? {
        let distance = hypot(offset.x, offset.y)
        guard distance >= innerRadius, distance <= outerRadius, count > 0 else { return nil }
        var clockwise = (start - atan2(offset.y, offset.x)).truncatingRemainder(dividingBy: 2 * .pi)
        if clockwise < 0 { clockwise += 2 * .pi }
        let index = Int(clockwise / sweep)
        return index < count ? index : nil
    }
}
