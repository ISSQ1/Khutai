import SwiftUI

/// نوع ما يُضاف من «اطلب».
enum SmartRequestKind: String, CaseIterable, Identifiable {
    case task = "مهمة"
    case reminder = "تذكير"
    case appointment = "موعد"

    var id: String { rawValue }
}

/// ما فهمه النموذج من طلب «اطلب»، يُعرض للتأكيد والتعديل قبل أي إضافة.
struct SmartRequestDraft: Identifiable {
    let id = UUID()
    let originalText: String
    var kind: SmartRequestKind
    var title: String
    var notes: String
    var category: TaskCategory
    var priority: TaskPriority
    /// اليوم والساعة معًا (الساعة تُستخدم إن كان `hasTime`).
    var date: Date
    /// هل ذُكر موعد في الطلب؟ إن لم يُذكر يُقترح الغد ويُنبَّه لذلك.
    var dateWasGiven: Bool
    var hasTime: Bool
    var durationMinutes: Int
    var reminders: [TaskReminder]
    /// سؤال توضيحي إن لم يتضح الطلب.
    var question: String?
}

/// بطاقة تأكيد «اطلب»: لا يُضاف شيء إلا بعد الضغط على «إضافة».
struct SmartRequestSheet: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SmartRequestDraft
    @State private var isConnectingCalendar = false
    let onAdded: (String) -> Void

    private var accent: Color { store.theme.accent }

    init(draft: SmartRequestDraft, onAdded: @escaping (String) -> Void) {
        _draft = State(initialValue: draft)
        self.onAdded = onAdded
    }

    private var calendarReady: Bool {
        store.settings.calendarSyncEnabled && store.calendarService.eventsAuthorized
    }

    private var showsTime: Bool {
        draft.kind == .appointment || draft.hasTime
    }

    private var canAdd: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (draft.kind != .appointment || calendarReady)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("تأكيد الطلب")
                .font(.title2.weight(.semibold))
            Text("«\(draft.originalText)»")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let question = draft.question {
                Label(question, systemImage: "questionmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("النوع", selection: $draft.kind) {
                ForEach(SmartRequestKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            RTLTextField(placeholder: "العنوان", text: $draft.title)
            if !draft.notes.isEmpty || draft.kind == .task {
                RTLTextField(placeholder: "تفاصيل (اختياري)", text: $draft.notes)
            }

            HStack(spacing: 14) {
                DatePicker(dateLabel, selection: $draft.date, displayedComponents: .date)
                    .fixedSize()
                if draft.kind != .appointment {
                    Toggle("ساعة محددة", isOn: $draft.hasTime)
                        .fixedSize()
                }
            }
            if showsTime {
                HStack(spacing: 14) {
                    DatePicker("الساعة", selection: $draft.date, displayedComponents: .hourAndMinute)
                        .fixedSize()
                    if draft.kind == .appointment {
                        Picker("المدة", selection: $draft.durationMinutes) {
                            ForEach(durationOptions, id: \.self) { minutes in
                                Text(TaskPlanningPreferences.durationText(minutes)).tag(minutes)
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            if !draft.dateWasGiven {
                Label("لم يُذكر موعد في الطلب، فاقترحت الغد. يمكن تغييره.", systemImage: "calendar.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if draft.kind != .appointment {
                HStack(spacing: 14) {
                    Picker("القسم", selection: $draft.category) {
                        ForEach(TaskCategory.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    Picker("الأولوية", selection: $draft.priority) {
                        ForEach(TaskPriority.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
            }

            summarySection

            if draft.kind == .appointment && !calendarReady {
                VStack(alignment: .leading, spacing: 6) {
                    Text("المواعيد تُحفظ في تطبيق «التقويم»، ويلزم السماح بالوصول إليه أولًا. أو يمكن اختيار «تذكير» بدلًا منه.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        isConnectingCalendar = true
                        Task {
                            await store.enableCalendar()
                            isConnectingCalendar = false
                        }
                    } label: {
                        Label("السماح بالوصول إلى التقويم", systemImage: "calendar.badge.checkmark")
                    }
                    .disabled(isConnectingCalendar)
                }
            }

            HStack {
                Button("إلغاء") { dismiss() }
                Spacer()
                Button("إضافة \(store.theme.symbol)") {
                    if let message = store.add(draft) {
                        onAdded(message)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canAdd)
            }
        }
        .padding(24)
        .frame(width: 480)
        .tint(accent)
        .environment(\.calendar, PlannerCalendar.current)
        .environment(\.locale, PlannerCalendar.locale)
    }

    private var dateLabel: String {
        switch draft.kind {
        case .task: "الموعد النهائي"
        case .reminder: "يوم التذكير"
        case .appointment: "يوم الموعد"
        }
    }

    private var durationOptions: [Int] {
        let base = [15, 30, 45, 60, 90, 120, 180, 240]
        return base.contains(draft.durationMinutes) ? base : (base + [draft.durationMinutes]).sorted()
    }

    /// ملخص ما سيحدث بعد الإضافة: متى يصل التنبيه، ومتى تظهر في القائمة.
    @ViewBuilder
    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if draft.kind == .reminder {
                Label(reminderText, systemImage: "bell.fill")
            }
            ForEach(draft.reminders) { reminder in
                HStack(spacing: 6) {
                    Label(reminder.label, systemImage: "bell")
                    Spacer(minLength: 0)
                    Button {
                        draft.reminders.removeAll { $0.id == reminder.id }
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("حذف هذا التنبيه")
                }
            }
            if draft.kind != .appointment,
               let appear = store.listAppearanceDay(forDeadline: draft.date, relativeTo: .now) {
                Label(
                    "تظهر في قائمة مهامك من \(PlannerCalendar.text(for: appear, format: "d MMMM yyyy"))، وتراها من الآن في التقويم الشهري.",
                    systemImage: "eye.slash"
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
        .foregroundStyle(accent)
    }

    private var reminderText: String {
        let day = PlannerCalendar.text(for: draft.date, format: "EEEE d MMMM yyyy")
        if draft.hasTime {
            return "يصلك تنبيه \(day)، الساعة \(PlannerCalendar.text(for: draft.date, format: "h:mm a"))"
        }
        let calendar = PlannerCalendar.current
        let time = calendar.date(
            byAdding: .minute,
            value: store.settings.reminderTimeMinutes,
            to: calendar.startOfDay(for: draft.date)
        ) ?? draft.date
        return "يصلك تنبيه \(day)، الساعة \(PlannerCalendar.text(for: time, format: "h:mm a")) (وقت التذكيرات اليومية)"
    }
}
