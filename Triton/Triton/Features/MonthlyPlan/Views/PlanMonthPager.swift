import SwiftUI

struct PlanMonthPager<MonthPage: View>: View {
    let budget: Budget
    let months: [BudgetMonth]
    let accessibilityID: String
    let page: (BudgetMonth) -> MonthPage

    @State private var phase = ScrollPhase.idle
    @State private var pendingSnap: Task<Void, Never>?
    @State private var visiblePages = 0..<0
    @State private var viewport = MonthScrollTargetBehavior.Viewport()

    init(budget: Budget, months: [BudgetMonth]? = nil, accessibilityID: String = "plan-month-pager",
         @ViewBuilder page: @escaping (BudgetMonth) -> MonthPage) {
        self.budget = budget
        self.months = months ?? budget.months
        self.accessibilityID = accessibilityID
        self.page = page
    }

    var body: some View {
        GeometryReader { geometry in
            pages(viewportHeight: geometry.size.height)
        }
    }

    @ViewBuilder
    private func pages(viewportHeight: CGFloat) -> some View {
        if months.count == 1, let month = months.first {
            page(month)
        } else if let last = months.last {
            let selectedIndex = months.firstIndex { $0.periodKey == budget.month.periodKey } ?? months.count - 1
            let anchor = UnitPoint(x: CGFloat(selectedIndex) / CGFloat(months.count - 1), y: 0.5)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    // Size every scroll target without eagerly building its page content.
                    HStack(spacing: 0) {
                        ForEach(months.enumerated(), id: \.element.periodKey) { index, month in
                            let isCurrent = index == selectedIndex
                            ZStack {
                                if isCurrent || visiblePages.contains(index) {
                                    page(month)
                                }
                            }
                            .containerRelativeFrame(.horizontal)
                            .frame(height: viewportHeight)
                            .accessibilityHidden(!isCurrent)
                            .allowsHitTesting(isCurrent)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(MonthScrollTargetBehavior(selectedIndex: selectedIndex, viewport: viewport))
                .defaultScrollAnchor(anchor, for: .initialOffset)
                .scrollPosition(id: Binding<Date?>(
                    get: {
                        months.contains { $0.periodKey == budget.month.periodKey } ? budget.month.periodKey : last.periodKey
                    },
                    set: { start in
                        guard let start, months.contains(where: { $0.periodKey == start }) else { return }
                        budget.selectMonth(start)
                    }
                ), anchor: .center)
                .onScrollGeometryChange(for: PageOffset.self, of: PageOffset.init) { previous, offset in
                    // macOS wheel events can move the scroll view without changing its phase.
                    let sameViewport = previous.width == offset.width && previous.leadingInset == offset.leadingInset
                    visiblePages = phase != .idle || sameViewport ? offset.visiblePages(count: months.count) : 0..<0
                    if phase == .idle {
                        snapWhenIdle(offset, using: proxy)
                    }
                }
                .onScrollPhaseChange { _, newPhase, context in
                    phase = newPhase
                    let offset = PageOffset(context.geometry)
                    visiblePages = offset.visiblePages(count: months.count)
                    if newPhase == .idle {
                        snapWhenIdle(offset, using: proxy)
                    } else {
                        pendingSnap?.cancel()
                    }
                }
                .onDisappear {
                    pendingSnap?.cancel()
                    phase = .idle
                    visiblePages = 0..<0
                }
                .accessibilityIdentifier(accessibilityID)
                .frame(height: viewportHeight)
            }
        }
    }

    private struct PageOffset: Equatable {
        let width: CGFloat
        let leadingInset: CGFloat
        let x: CGFloat

        init(_ geometry: ScrollGeometry) {
            width = geometry.containerSize.width
            leadingInset = geometry.contentInsets.leading
            x = geometry.contentOffset.x + leadingInset
        }

        func visiblePages(count: Int) -> Range<Int> {
            guard width > 0 else { return 0..<0 }
            let first = max(0, min(count - 1, Int(floor((x + 0.5) / width))))
            let end = min(count, max(first + 1, Int(ceil((x + width - 0.5) / width))))
            return first..<end
        }
    }

    private func snapWhenIdle(_ offset: PageOffset, using proxy: ScrollViewProxy) {
        pendingSnap?.cancel()
        guard offset.width > 0,
              let index = months.firstIndex(where: { $0.periodKey == budget.month.periodKey }),
              abs(offset.x - CGFloat(index) * offset.width) > 0.5 else { return }

        // Layout and wheel events can arrive during idle without a scroll-phase transition.
        pendingSnap = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, phase == .idle else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(budget.month.periodKey, anchor: .leading)
            }
        }
    }
}

private struct MonthScrollTargetBehavior: ScrollTargetBehavior {
    final class Viewport {
        var width: CGFloat?
    }

    let selectedIndex: Int
    let viewport: Viewport
    private let paging = ViewAlignedScrollTargetBehavior(limitBehavior: .alwaysByOne)

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let width = context.containerSize.width
        guard width > 0, width != viewport.width else {
            paging.updateTarget(&target, context: context)
            return
        }

        // A resize can move the old offset closer to the neighboring month.
        viewport.width = width
        target.rect.origin.x = CGFloat(selectedIndex) * width
    }

    func properties(context: PropertiesContext) -> Properties {
        paging.properties(context: context)
    }
}
