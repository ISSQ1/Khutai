import SwiftUI

/// صفحة «تعلّمت اليوم»: سطر أو أكثر كل يوم، محفوظة لكل شهر ولا تُحذف إلا بطلب صريح.
struct LearningsView: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var month = Date()
    @State private var isMonthPickerPresented = false
    @State private var editingID: UUID?
    @State private var editingText = ""
    @State private var entryPendingDeletion: LearningEntry?

    private var accent: Color { store.theme.accent }
    private var soft: Color { store.theme.soft }
    private var todayKey: String { PlannerStorage.dateKey(for: .now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            todayComposer
            Divider().overlay(accent.opacity(0.16))
            monthHeader
            monthList
        }
        .padding(24)
        .frame(width: 560, height: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
        .environment(\.calendar, PlannerCalendar.current)
        .environment(\.locale, PlannerCalendar.locale)
        .alert(
            "حذف ما كُتب؟",
            isPresented: Binding(
                get: { entryPendingDeletion != nil },
                set: { if !$0 { entryPendingDeletion = nil } }
            ),
            presenting: entryPendingDeletion
        ) { entry in
            Button("حذف", role: .destructive) { store.deleteLearning(entry.id) }
            Button("إلغاء", role: .cancel) {}
        } message: { entry in
            Text("سيُحذف «\(entry.text)» نهائيًا.")
        }
    }

    private var header: some View {
        HStack {
            Label("تعلّمت اليوم", systemImage: "book.closed.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(accent)
            Spacer()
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
            Text(dayTitle(for: key))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            ForEach(entries) { entry in
                entryRow(entry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func entryRow(_ entry: LearningEntry) -> some View {
        if editingID == entry.id {
            VStack(alignment: .leading, spacing: 6) {
                RTLTextEditor(text: $editingText)
                    .frame(minHeight: 56, maxHeight: 100)
                    .padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Spacer()
                    Button("إلغاء") { editingID = nil }
                    Button("حفظ") {
                        store.updateLearning(entry.id, text: editingText)
                        editingID = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(editingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .font(.callout)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                    .padding(.top, 7)
                Text(entry.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Menu {
                    Button("تعديل") {
                        editingText = entry.text
                        editingID = entry.id
                    }
                    Button("حذف", role: .destructive) { entryPendingDeletion = entry }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private func dayTitle(for key: String) -> String {
        guard let date = PlannerStorage.date(fromKey: key) else { return key }
        let calendar = PlannerCalendar.current
        if calendar.isDateInToday(date) { return "اليوم" }
        if calendar.isDateInYesterday(date) { return "أمس" }
        return PlannerCalendar.text(for: date, format: "EEEE d MMMM")
    }
}
