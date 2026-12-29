#if os(iOS)
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// Brief 236, item 5: a task on the Lock Screen in every form, drawn offscreen as the widgets are (`WidgetRenderTests`): the
/// Lock Screen's card at the iPhone 16's 371 pt, the island's three forms round a camera of the HIG's measures, and StandBy, which is
/// the card at twice its size. iOS draws the rest itself; `LiveTaskUITests` has it all in a simulator.
@MainActor
final class LiveTaskRenderTests: XCTestCase {
    /// Wednesday 11 November 2026, 10:00.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 10))!
    static let cardWidth: CGFloat = 371
    /// iOS cuts a Lock Screen card here.
    static let tallest: CGFloat = 160

    private func task(_ title: String, priority: Int = 4, due: DateComponents? = nil, group: (String, String)? = nil,
                      repeats: Bool = false, theme: String = "slate", done: Bool = false) -> LiveTask {
        let date = due.flatMap { Calendar.current.date(byAdding: $0, to: Calendar.current.startOfDay(for: now)) }
        return LiveTask(id: UUID(), state: .init(title: title, priority: priority, due: date, hasTime: due?.hour != nil,
                                                 isRecurring: repeats, groupName: group?.0, groupColorHex: group?.1, themeID: theme,
                                                 isDone: done, now: now), now: now, isLive: false)
    }

    private var cases: [(String, LiveTask)] {
        let errands = ("Errands", "#F2994A"), home = ("Home", "#5E81F4")
        return [
            ("later today", task("Post the parcel", priority: 1, due: DateComponents(hour: 15), group: errands)),
            ("late", task("Call the plumber back", priority: 2, due: DateComponents(hour: 9, minute: 30), group: home)),
            ("done", task("Post the parcel", priority: 1, due: DateComponents(hour: 15), group: errands, done: true)),
            ("no date", task("Buy a birthday card", group: home)),
            ("no date, no Group", task("Buy a birthday card")),
            ("a day, no time", task("Water the plants", priority: 3, due: DateComponents(day: 0), group: home, repeats: true)),
            ("a long title", task("Compare the three quotes for the new kitchen window and write back to the one with the earliest date",
                                  priority: 2, due: DateComponents(day: 3, hour: 11),
                                  group: ("Renovation and everything that comes with it", "#27AE60"))),
        ]
    }

    private func card(_ task: LiveTask) -> some View {
        LiveTaskLockScreenView(task: task)
            .frame(width: Self.cardWidth)
            .background(task.palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func compact(_ task: LiveTask) -> some View {
        HStack(spacing: 0) {
            LiveTaskCompactLeading(task: task).frame(maxWidth: 52.33, alignment: .leading)
            Color.clear.frame(width: 126)
            LiveTaskCompactTrailing(task: task).frame(maxWidth: 52.33, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .frame(height: 36.67)
        .background(.black, in: Capsule())
    }

    private func minimal(_ task: LiveTask, _ side: CGFloat = 36.67) -> some View {
        LiveTaskMinimal(task: task).padding(3).frame(width: side, height: side).background(.black, in: Circle())
    }

    private func expanded(_ task: LiveTask) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                LiveTaskExpandedLeading(task: task).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 126, height: 36)
                LiveTaskExpandedTrailing(task: task).frame(maxWidth: .infinity, alignment: .trailing)
            }
            LiveTaskExpandedBottom(task: task)
        }
        .padding(EdgeInsets(top: 12, leading: 22, bottom: 14, trailing: 22))
        .frame(width: Self.cardWidth)
        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }

    private func keep(_ view: some View, _ name: String, scale: CGFloat = 2) throws {
        let ground = LinearGradient(colors: [Color(hex: "#4A4F5A"), Color(hex: "#2A2E36")], startPoint: .topLeading, endPoint: .bottomTrailing)
        let image = try XCTUnwrap(WidgetRenders.render(view.padding(20).background(ground).environment(\.colorScheme, .dark), scale: scale))
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func captioned(_ name: String, _ view: some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            view
            Text(name).font(HITFont.inter(11, .medium)).foregroundStyle(.white.opacity(0.75))
        }
    }

    func testPicturesOfTheLockScreen() throws {
        try keep(VStack(alignment: .leading, spacing: 14) {
            ForEach(cases, id: \.0) { name, task in self.captioned(name, self.card(task)) }
        }, "Lock Screen")
        let themes = ThemePalette.all.map { palette in
            (palette.name, task("Post the parcel", priority: 1, due: DateComponents(hour: 15), group: ("Errands", "#F2994A"), theme: palette.id))
        }
        try keep(VStack(alignment: .leading, spacing: 14) {
            ForEach(themes, id: \.0) { name, task in self.captioned(name, self.card(task)) }
        }, "Lock Screen, every theme")
    }

    func testPicturesOfTheIsland() throws {
        try keep(VStack(alignment: .leading, spacing: 16) {
            ForEach(cases, id: \.0) { name, task in
                self.captioned(name, HStack(spacing: 16) { self.compact(task); self.minimal(task); self.minimal(task, 28) })
            }
        }, "Dynamic Island, compact and minimal", scale: 3)
        try keep(VStack(alignment: .leading, spacing: 16) {
            ForEach(cases, id: \.0) { name, task in self.captioned(name, self.expanded(task)) }
        }, "Dynamic Island, expanded")
    }

    /// StandBy (iPhone 16 on its side): the card at twice its size on the palette's ground.
    func testPicturesOfStandBy() throws {
        try keep(VStack(spacing: 16) {
            ForEach(cases.filter { ["later today", "late", "a long title"].contains($0.0) }, id: \.0) { _, task in
                LiveTaskLockScreenView(task: task)
                    .frame(width: 392)
                    .scaleEffect(2)
                    .frame(width: 852, height: 393)
                    .background(task.palette.background)
                    .clipShape(RoundedRectangle(cornerRadius: 55, style: .continuous))
            }
        }, "StandBy", scale: 1)
    }

    /// The toasts beside the iPhone 16's "+", in the room `CalendarNoticeWindow` gives them.
    func testPicturesOfTheToasts() throws {
        let insets = PopoutHost.phoneToastInsets
        let room = 393 - insets.leading - insets.trailing
        let notices: [LiveTaskNotices.Notice] = [.shown(UUID()), .removed(UUID()), .refused(.switchedOff), .refused(.full), .refused(.notOnThisDevice),
                                                 .refused(.other)]
        try keep(VStack(alignment: .leading, spacing: 12) {
            ForEach([DynamicTypeSize.large, .xxxLarge, .accessibility3], id: \.self) { size in
                ForEach(notices.indices, id: \.self) { index in
                    LiveTaskToast(notice: notices[index])
                        .frame(maxWidth: room, alignment: .leading)
                        .environment(\.dynamicTypeSize, size)
                }
            }
        }
        .frame(width: room, alignment: .leading), "Toasts")
    }

    /// Settings → Reminders, with "Show on the Lock Screen first" under its master switch.
    func testPictureOfTheSwitch() throws {
        let container = ModelContainerFactory.preview()
        try keep(VStack(alignment: .leading, spacing: HITSpacing.xl) { RemindersSettingsSection() }
            .padding(HITSpacing.l).frame(width: 393).background(Theme.background).modelContainer(container), "Settings, Reminders")
    }

    func testPicturesOfTheLargestText() throws {
        try keep(VStack(alignment: .leading, spacing: 14) {
            ForEach(cases, id: \.0) { name, task in self.captioned(name, self.card(task).environment(\.dynamicTypeSize, .accessibility5)) }
            ForEach(cases, id: \.0) { name, task in self.captioned(name, self.expanded(task).environment(\.dynamicTypeSize, .accessibility5)) }
        }, "Largest text")
    }

    /// iOS cuts what is taller than 160 pt, at any text size.
    func testNoCardIsTallerThanIOSShows() throws {
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge, .accessibility1, .accessibility5] {
            for (name, task) in cases {
                let lock = UIHostingController(rootView: LiveTaskLockScreenView(task: task).environment(\.dynamicTypeSize, size))
                    .sizeThatFits(in: CGSize(width: Self.cardWidth, height: .greatestFiniteMagnitude)).height
                XCTAssertLessThanOrEqual(lock, Self.tallest, "\(name) at \(size)")
                let open = UIHostingController(rootView: expanded(task).environment(\.dynamicTypeSize, size))
                    .sizeThatFits(in: CGSize(width: Self.cardWidth, height: .greatestFiniteMagnitude)).height
                XCTAssertLessThanOrEqual(open, Self.tallest, "\(name), expanded, at \(size)")
            }
        }
        XCTAssertGreaterThanOrEqual(LiveTaskCheck.target, 44)
    }
}
#endif
