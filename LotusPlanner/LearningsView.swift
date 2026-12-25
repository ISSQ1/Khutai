import AppKit
import SwiftUI

/// طرق عرض صفحة «تعلّمت اليوم».
enum LearningsMode: String, CaseIterable, Identifiable {
    case month = "بالشهر"
    case topics = "بالأقسام"
    case drafts = "مسوداتي"

    var id: String { rawValue }
}

/// صفحة «تعلّمت اليوم»: سطر أو أكثر كل يوم، محفوظة لكل شهر ولا تُحذف إلا بطلب صريح.
struct LearningsView: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var month = Date()
    @State private var isMonthPickerPresented = false
    @State private var mode = LearningsMode.month
    /// شهر مفتوح للمراجعة (yyyy-MM)، ويحل محل العرض حتى إغلاقه.
    @State private var reviewMonthKey: String?
    @State private var openDraftID: UUID?
    @State private var focusedEntryID: UUID?
    /// طلب مقال ينتظر اختيار الطول والأسلوب واللغة.
    @State private var articleRequest: LearningDraftRequest?

    private var accent: Color { store.theme.accent }
    private var soft: Color { store.theme.soft }
    private var todayKey: String { PlannerStorage.dateKey(for: .now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let reviewMonthKey {
                LearningReviewView(monthKey: reviewMonthKey) { self.reviewMonthKey = nil }
            } else {
                Picker("العرض", selection: $mode) {
                    ForEach(LearningsMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                notices
                switch mode {
                case .month:
                    todayComposer
                    Divider().overlay(accent.opacity(0.16))
                    monthHeader
                    monthList
                case .topics:
                    LearningTopicsView(focusedEntryID: $focusedEntryID, onRequest: start)
                case .drafts:
                    LearningDraftsView(openDraftID: $openDraftID)
                }
            }
        }
        .padding(24)
        .frame(width: 600, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
        .environment(\.calendar, PlannerCalendar.current)
        .environment(\.locale, PlannerCalendar.locale)
        .onAppear { openPendingTarget() }
        .onChange(of: store.learningTarget) { _, _ in openPendingTarget() }
        .sheet(item: $store.learningProposal) { proposal in
            LearningProposalSheet(proposal: proposal)
                .environmentObject(store)
        }
        .sheet(item: $articleRequest) { request in
            LearningPostOptionsSheet(title: "مسودة مقال", options: store.learningPostOptions) { options in
                var ready = request
                ready.options = options
                create(ready)
            }
            .environmentObject(store)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label("تعلّمت اليوم", systemImage: "book.closed.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(accent)
            Spacer()
            if store.settings.learningBookEnabled {
                Button {
                    openBook()
                } label: {
                    Label("افتح كتابي", systemImage: "book.pages")
                }
                .buttonStyle(.bordered)
                .help("يفتح «كتابي» في المتصفح")
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("إغلاق")
        }
    }

    // MARK: - التنبيهات داخل الصفحة

    @ViewBuilder
    private var notices: some View {
        if let activity = store.learningActivity {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(activity.title)
                    .font(.callout)
                    .foregroundStyle(accent)
            }
        }
        if let message = store.learningMessage {
            HStack(alignment: .top, spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    store.learningMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("إخفاء الرسالة")
            }
            .padding(10)
            .background(soft.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        }
        if let message = store.bookMessage {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if store.settings.learningMonthlyReviewEnabled,
           let monthKey = LearningLogic.pendingReviewMonth(on: .now, entries: store.learnings, library: store.learningLibrary) {
            Button {
                reviewMonthKey = monthKey
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark")
                    Text("مراجعة شهر \(LearningReviewView.monthTitle(monthKey)) بانتظارك")
                        .font(.callout.weight(.medium))
                    Spacer(minLength: 0)
                    Text("ابدأ المراجعة")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(accent)
                .padding(10)
                .background(soft, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - الأفعال

    /// يفتح ما طلبه تنبيه: مراجعة شهر، أو ملاحظة في قسمها.
    private func openPendingTarget() {
        guard let target = store.learningTarget else { return }
        store.learningTarget = nil
        switch target {
        case .review(let monthKey):
            reviewMonthKey = monthKey
        case .entry(let entryID):
            reviewMonthKey = nil
            mode = .topics
            focusedEntryID = entryID
        }
    }

    private func openBook() {
        Task {
            // نضمن أن المفتوح يحمل آخر ما كُتب.
            await store.rebuildBook()
            if let url = store.bookFileURL { NSWorkspace.shared.open(url) }
        }
    }

    private func start(_ request: LearningDraftRequest) {
        if request.kind == .article {
            articleRequest = request
        } else {
            create(request)
        }
    }

    private func create(_ request: LearningDraftRequest) {
        Task {
            if let created = await store.createLearningDraft(request) {
                openDraftID = created.id
                mode = .drafts
            }
        }
    }

    // MARK: - العرض بالشهر

    private var todayComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PlannerCalendar.text(for: .now, format: "EEEE، d MMMM yyyy"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            RTLTextEditor(text: $draft)
                .font(.body)
                .frame(minHeight: 70, maxHeight: 110)
                .padding(8)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("ما الشيء الذي تعلّمته اليوم؟")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(12)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                let todayCount = store.learnings(onDayKey: todayKey).count
                if todayCount > 0 {
                    Label(todayCount == 1 ? "سجّلت اليوم شيئًا واحدًا" : "سجّلت اليوم \(todayCount) أشياء", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(accent)
                }
                Spacer()
                Button {
                    store.addLearning(draft)
                    draft = ""
                    month = .now
                } label: {
                    Text("حفظ \(store.theme.symbol)")
                        .frame(minWidth: 90)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("حفظ (⌘ + Return)")
            }
        }
    }

    private var monthHeader: some View {
        let entries = store.learnings(in: month)
        let days = Set(entries.map(\.dayKey)).count
        return HStack(spacing: 10) {
            Button { shiftMonth(by: -1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.plain)
                .help("الشهر السابق")
            Button {
                isMonthPickerPresented = true
            } label: {
                HStack(spacing: 4) {
                    Text(PlannerCalendar.text(for: month, format: "MMMM yyyy"))
                        .font(.headline)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isMonthPickerPresented, arrowEdge: .bottom) {
                MonthYearPicker(selectedDate: $month, years: store.learningYears, accent: accent) {
                    isMonthPickerPresented = false
                }
            }
            Button { shiftMonth(by: 1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.plain)
                .disabled(isCurrentMonth)
                .help("الشهر التالي")
            Spacer()
            if !entries.isEmpty {
                Text("\(entries.count) \(entries.count == 1 ? "شيء" : "أشياء") في \(days) \(days == 1 ? "يوم" : "أيام")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("مراجعة") { reviewMonthKey = LearningLogic.monthKey(for: month) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("مراجعة ملاحظات هذا الشهر بأقسامها")
            }
        }
    }

    private var isCurrentMonth: Bool {
        PlannerCalendar.current.isDate(month, equalTo: .now, toGranularity: .month)
    }

    private func shiftMonth(by value: Int) {
        if let next = PlannerCalendar.current.date(byAdding: .month, value: value, to: month) {
            month = next
        }
    }

    private var monthList: some View {
        let entries = store.learnings(in: month)
        let dayKeys = entries.map(\.dayKey).reduce(into: [String]()) { keys, key in
            if keys.last != key { keys.append(key) }
        }
        return ScrollView {
            if entries.isEmpty {
                Text(isCurrentMonth ? "لا شيء مسجّل في هذا الشهر بعد. أول سطر يبدأ اليوم." : "لا شيء مسجّل في هذا الشهر.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 30)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(dayKeys, id: \.self) { key in
                        dayGroup(key: key, entries: entries.filter { $0.dayKey == key })
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func dayGroup(key: String, entries: [LearningEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LearningEntryRow.dayTitle(for: key))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            ForEach(entries) { entry in
                LearningEntryRow(entry: entry, showsDate: false, onRequest: start)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// ملاحظة واحدة مع قسمها وتعديلها وحذفها. تُستخدم في العرض بالشهر وبالأقسام.
struct LearningEntryRow: View {
    @EnvironmentObject private var store: PlannerStore
    let entry: LearningEntry
    let showsDate: Bool
    var isHighlighted = false
    let onRequest: (LearningDraftRequest) -> Void

    @State private var isEditing = false
    @State private var editingText = ""
    @State private var isDeletionPresented = false
    @State private var isNewTopicPresented = false

    private var accent: Color { store.theme.accent }

    var body: some View {
        Group {
            if isEditing {
                editor
            } else {
                content
            }
        }
        .alert("حذف ما كُتب؟", isPresented: $isDeletionPresented) {
            Button("حذف", role: .destructive) { store.deleteLearning(entry.id) }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("سيُحذف «\(entry.text)» نهائيًا.")
        }
        .sheet(isPresented: $isNewTopicPresented) {
            LearningTopicEditorSheet(purpose: .newTopic(for: entry))
                .environmentObject(store)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            RTLTextEditor(text: $editingText)
                .frame(minHeight: 56, maxHeight: 100)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("إلغاء") { isEditing = false }
                Button("حفظ") {
                    store.updateLearning(entry.id, text: editingText)
                    isEditing = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(editingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.callout)
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(accent)
                .frame(width: 6, height: 6)
                .padding(.top, 7)
            VStack(alignment: .leading, spacing: 3) {
                if showsDate {
                    Text(Self.dayTitle(for: entry.dayKey, withYear: true))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(entry.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                topicBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("تعديل") {
                    editingText = entry.text
                    isEditing = true
                }
                Button("كيف أطبّقه") {
                    onRequest(LearningDraftRequest(
                        kind: .apply,
                        topicID: LearningLogic.topic(of: entry, in: store.learningLibrary)?.id,
                        topicTitle: LearningLogic.excerpt(entry.text, limit: 60),
                        entries: [entry]
                    ))
                }
                .disabled(store.learningActivity != nil)
                Button("حذف", role: .destructive) { isDeletionPresented = true }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(isHighlighted ? 8 : 0)
        .background(accent.opacity(isHighlighted ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
    }

    /// شارة القسم؛ والضغط عليها ينقل الملاحظة إلى قسم آخر.
    private var topicBadge: some View {
        let library = store.learningLibrary
        let topic = LearningLogic.topic(of: entry, in: library)
        return Menu {
            ForEach(LearningLogic.mainTopics(in: library)) { main in
                let subtopics = LearningLogic.subtopics(of: main.id, in: library)
                if subtopics.isEmpty {
                    Button(main.title) { assign(to: main.id) }
                } else {
                    Menu(main.title) {
                        Button("في «\(main.title)» مباشرة") { assign(to: main.id) }
                        Divider()
                        ForEach(subtopics) { sub in
                            Button(sub.title) { assign(to: sub.id) }
                        }
                    }
                }
            }
            Divider()
            Button("قسم جديد…") { isNewTopicPresented = true }
        } label: {
            Text(topic.map { LearningLogic.path(of: $0, in: library) } ?? "غير مصنّف")
                .font(.caption2.weight(.medium))
                .foregroundStyle(topic == nil ? Color.secondary : accent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("نقل الملاحظة إلى قسم آخر")
    }

    private func assign(to topicID: UUID) {
        store.updateLearningLibrary { LearningLogic.assignManually(entry, to: topicID, in: &$0) }
    }

    static func dayTitle(for key: String, withYear: Bool = false) -> String {
        guard let date = PlannerStorage.date(fromKey: key) else { return key }
        let calendar = PlannerCalendar.current
        if calendar.isDateInToday(date) { return "اليوم" }
        if calendar.isDateInYesterday(date) { return "أمس" }
        return PlannerCalendar.text(for: date, format: withYear ? "EEEE d MMMM yyyy" : "EEEE d MMMM")
    }
}

/// مراجعة شهر: ملاحظاته مجمّعة بالأقسام، مع تأشير ما رُوجع.
struct LearningReviewView: View {
    @EnvironmentObject private var store: PlannerStore
    let monthKey: String
    let onClose: () -> Void

    private var accent: Color { store.theme.accent }
    private var entries: [LearningEntry] { LearningLogic.entries(inMonth: monthKey, from: store.learnings) }
    private var isComplete: Bool { store.learningLibrary.reviewedMonths.contains(monthKey) }

    var body: some View {
        let entries = self.entries
        let reviewed = Set(store.learningLibrary.reviewedEntryIDs)
        let reviewedCount = entries.filter { reviewed.contains($0.id.uuidString) }.count
        let days = Set(entries.map(\.dayKey)).count

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    onClose()
                } label: {
                    Label("رجوع", systemImage: "chevron.right")
                }
                .buttonStyle(.borderless)
                Text("مراجعة شهر \(Self.monthTitle(monthKey))")
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                Text("\(LearningBook.countText(entries.count)) في \(days) \(days == 1 ? "يوم" : "أيام")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if entries.isEmpty {
                Text("لا شيء مسجّل في هذا الشهر.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                HStack(spacing: 10) {
                    ProgressView(value: Double(reviewedCount), total: Double(entries.count))
                        .tint(accent)
                    Text("\(reviewedCount) من \(entries.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(groups(of: entries)) { group in
                            groupView(group, reviewed: reviewed)
                        }
                    }
                    .padding(.vertical, 4)
                }
                HStack {
                    if isComplete {
                        Label("اكتملت مراجعة هذا الشهر", systemImage: "checkmark.seal.fill")
                            .font(.callout)
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    Button(isComplete ? "تم" : "أنهيت المراجعة") {
                        completeReview()
                        onClose()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private struct EntryGroup: Identifiable {
        let id: String
        let title: String
        let entries: [LearningEntry]
    }

    private func groups(of entries: [LearningEntry]) -> [EntryGroup] {
        let library = store.learningLibrary
        let grouped = LearningLogic.entriesByTopic(entries, in: library)
        var result: [EntryGroup] = []
        for main in LearningLogic.mainTopics(in: library) {
            for topic in [main] + LearningLogic.subtopics(of: main.id, in: library) {
                if let items = grouped[topic.id] {
                    result.append(EntryGroup(id: topic.id.uuidString, title: LearningLogic.path(of: topic, in: library), entries: items))
                }
            }
        }
        if let loose = grouped[nil] {
            result.append(EntryGroup(id: "none", title: "غير مصنّف", entries: loose))
        }
        return result
    }

    private func groupView(_ group: EntryGroup, reviewed: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            ForEach(group.entries) { entry in
                let isReviewed = reviewed.contains(entry.id.uuidString)
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LearningEntryRow.dayTitle(for: entry.dayKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(entry.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        toggle(entry)
                    } label: {
                        Label(isReviewed ? "رُوجعت" : "راجعتها", systemImage: isReviewed ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isReviewed ? accent : Color.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(store.theme.soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func toggle(_ entry: LearningEntry) {
        let key = entry.id.uuidString
        let monthIDs = entries.map(\.id.uuidString)
        store.updateLearningLibrary { library in
            if library.reviewedEntryIDs.contains(key) {
                library.reviewedEntryIDs.removeAll { $0 == key }
            } else {
                library.reviewedEntryIDs.append(key)
            }
            // المرور على كل ملاحظات الشهر يُنهي مراجعته.
            let reviewed = Set(library.reviewedEntryIDs)
            if monthIDs.allSatisfy(reviewed.contains), !library.reviewedMonths.contains(monthKey) {
                library.reviewedMonths.append(monthKey)
            }
        }
    }

    private func completeReview() {
        store.updateLearningLibrary { library in
            if !library.reviewedMonths.contains(monthKey) { library.reviewedMonths.append(monthKey) }
        }
    }

    static func monthTitle(_ monthKey: String) -> String {
        guard let date = PlannerStorage.date(fromKey: "\(monthKey)-01") else { return monthKey }
        return PlannerCalendar.text(for: date, format: "MMMM yyyy")
    }
}
