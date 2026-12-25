import Combine
import Foundation
import WidgetKit

/// خطوات يوم واحد مجمّعة تحت مهمتها الأم، حتى لا تختلط خطوات المهام ببعضها.
struct DayTaskGroup: Identifiable {
    let task: PlannerTask
    let steps: [PlannerSubtask]

    var id: UUID { task.id }
}

/// مهمة رئيسية مقترح العمل عليها اليوم.
struct FocusItem: Identifiable {
    let task: PlannerTask
    let info: TaskScheduleInfo

    var id: UUID { task.id }
}

/// ما يعمل عليه المساعد في صفحة «تعلّمت اليوم».
enum LearningActivity: Equatable {
    case organizing(done: Int, total: Int)
    case answering
    case writing(LearningDraftKind)
    case rewriting

    var title: String {
        switch self {
        case .organizing(let done, let total): "أنظّم الملاحظات… \(done) من \(total)"
        case .answering: "أبحث في الملاحظات…"
        case .writing(.article): "أكتب المسودة…"
        case .writing(.apply): "أجهّز خطوات التطبيق…"
        case .writing: "أكتب الشرح…"
        case .rewriting: "أعيد الصياغة…"
        }
    }
}

/// طلب نص جديد من ملاحظات قسم أو ملاحظة واحدة.
struct LearningDraftRequest: Identifiable {
    let id = UUID()
    let kind: LearningDraftKind
    let topicID: UUID?
    let topicTitle: String
    let entries: [LearningEntry]
    var options: LearningPostOptions?
}

@MainActor
final class PlannerStore: ObservableObject {
    @Published private(set) var tasks: [PlannerTask] = []
    /// قوائم المهام بترتيب عرضها، ومنها المخفية.
    @Published private(set) var lists: [TaskList] = TaskList.originals
    @Published private(set) var dailyPlan: DailyPlan?
    @Published private(set) var storedAchievements: [PlannerAchievement] = []
    /// «تعلّمت اليوم»: محفوظة في ملف خاص بها، ولا تُحذف إلا بطلب صريح.
    @Published private(set) var learnings: [LearningEntry] = []
    /// أقسام الملاحظات وحالة المراجعة، في ملف جانبي منفصل عن نصوص الملاحظات.
    @Published private(set) var learningLibrary = LearningLibrary()
    /// نصوص كتبها النموذج من الملاحظات، منفصلة عنها دائمًا.
    @Published private(set) var learningDrafts: [LearningDraft] = []
    /// ما يعمل عليه المساعد الآن في صفحة «تعلّمت اليوم».
    @Published private(set) var learningActivity: LearningActivity?
    @Published var learningMessage: String?
    /// تنظيم مقترح ينتظر الموافقة. لا يُحفظ منه شيء قبلها.
    @Published var learningProposal: LearningProposal?
    /// سبب تعذر تحديث «كتابي»، إن وُجد.
    @Published private(set) var bookMessage: String?
    /// وجهة تفتحها صفحة «تعلّمت اليوم» بعد الضغط على تنبيه.
    @Published var learningTarget: LearningTarget?
    @Published private(set) var isPlanning = false
    @Published private(set) var connectionMessage: String?
    @Published private(set) var theme: PlannerTheme = .lotus
    @Published private(set) var settings = PlannerSettings()
    /// اقتراحات الجدولة لكل مهمة رئيسية (تُحسب ولا تُحفظ).
    @Published private(set) var scheduleInfo: [UUID: TaskScheduleInfo] = [:]
    /// مواعيد التقويم مجمّعة بحسب اليوم (yyyy-MM-dd).
    @Published private(set) var appointmentsByDay: [String: [CalendarAppointment]] = [:]
    @Published var calendarMessage: String?
    /// هل أداة المساعد المختارة مثبتة؟ (تُفحص عند التغيير لا عند كل رسم).
    @Published private(set) var isConnected = false
    /// فهرس المواعيد النهائية بحسب اليوم، لرسم التقويم بسرعة.
    private var deadlineIndex: [String: [PlannerTask]] = [:]
    /// تذكيرات حُذفت مهامها في هذه الجلسة، حتى لا تُستورد من جديد.
    private var removedReminderIDs: Set<String> = []
    /// وقت تنبيه كل موعد يُثبَّت أول مرة، فلا يتكرر التنبيه عند إعادة الحساب.
    private var appointmentFireDates: [String: Date] = [:]
    /// أول جدولة بعد التشغيل لا تضيف تنبيهات متأخرة (قد تكون أُرسلت قبل الإغلاق).
    private var hasScheduledNotifications = false

    let calendarService: CalendarService
    private var appointmentFocusMonth = Date()
    private var reminderSyncTask: Task<Void, Never>?
    private var isSyncingReminders = false
    /// ملاحظات جديدة تنتظر تصنيفها في الخلفية.
    private var pendingClassificationIDs: Set<UUID> = []
    private var isClassifyingInBackground = false
    private var bookTask: Task<Void, Never>?
    private var bookWriteTask: Task<String?, Never>?

    init(calendarService: CalendarService) {
        self.calendarService = calendarService
        theme = PlannerStorage.loadTheme()
        settings = PlannerStorage.loadSettings()
        tasks = PlannerStorage.loadTasks()
        lists = TaskListLogic.normalized(PlannerStorage.loadLists() ?? [])
        dailyPlan = PlannerStorage.loadDailyPlan()
        storedAchievements = PlannerStorage.loadAchievements()
        learnings = PlannerStorage.loadLearnings()
        learningLibrary = PlannerStorage.loadLearningLibrary()
        learningDrafts = PlannerStorage.loadLearningDrafts()
        migrateLegacyPlanIntoSubtasks()
        markExistingBreakdownsAsInterpreted()
        restoreMissingCompletionDates()
        restoreStoredAchievements()
        refreshAssistantAvailability()
        recompute()
        scheduleBookUpdate()
    }

    private func refreshAssistantAvailability() {
        let available = PlannerAssistant.isAvailable(settings.provider)
        if available != isConnected { isConnected = available }
    }

    var providerName: String {
        settings.provider == .codex ? "Codex" : "Claude"
    }

    // MARK: - الإعدادات

    func updateSettings(_ newSettings: PlannerSettings) {
        let oldSettings = settings
        guard newSettings != oldSettings else { return }
        settings = newSettings
        PlannerStorage.saveSettings(newSettings)
        refreshAssistantAvailability()
        if newSettings.appointmentLeadMinutes != oldSettings.appointmentLeadMinutes {
            appointmentFireDates = [:]
        }
        // وقت التذكيرات أو تفعيلها تغيّر: تُحدَّث التنبيهات في «التذكيرات» أيضًا.
        if newSettings.reminderTimeMinutes != oldSettings.reminderTimeMinutes
            || newSettings.remindersOnIPhone != oldSettings.remindersOnIPhone
            || newSettings.deadlineRemindersEnabled != oldSettings.deadlineRemindersEnabled
            || newSettings.notificationsEnabled != oldSettings.notificationsEnabled {
            scheduleReminderSync()
        }
        if newSettings.notificationsEnabled && !oldSettings.notificationsEnabled {
            NotificationService.shared.activate()
        }
        if newSettings.learningBookEnabled != oldSettings.learningBookEnabled
            || newSettings.learningBookFolderPath != oldSettings.learningBookFolderPath
            || newSettings.learningEnabled != oldSettings.learningEnabled {
            bookMessage = nil
            scheduleBookUpdate()
        }
        recompute()
    }

    /// يمسح كل المهام والخطوات والسجل ويبدأ من جديد (السمة والإعدادات تبقى).
    /// مواعيد «التقويم» وعناصر «التذكيرات» لا تُمس.
    func resetAllData() {
        reminderSyncTask?.cancel()
        // نوقف مزامنة «التذكيرات» حتى لا تعود العناصر القديمة كمهام جديدة.
        // نتجاهل تذكيرات المهام الممسوحة إن فُعّلت المزامنة لاحقًا، فلا تعود كمهام.
        let linkedReminderIDs = tasks.flatMap { [$0.reminderItemID, $0.reminderExternalID] }
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if settings.remindersSyncEnabled || !linkedReminderIDs.isEmpty {
            var newSettings = settings
            newSettings.remindersSyncEnabled = false
            newSettings.ignoredReminderIDs = Array(Set(newSettings.ignoredReminderIDs + linkedReminderIDs))
            settings = newSettings
            PlannerStorage.saveSettings(newSettings)
        }
        PlannerStorage.resetAllTaskData()
        tasks = []
        storedAchievements = []
        dailyPlan = nil
        connectionMessage = nil
        PlannerStorage.saveTasks(tasks)
        recompute()
    }

    /// يطلب إذن التقويم ثم يفعّل عرض المواعيد.
    func enableCalendar() async {
        var granted = calendarService.eventsAuthorized
        if !granted {
            granted = await calendarService.requestEventsAccess()
        }
        var newSettings = settings
        newSettings.calendarSyncEnabled = granted
        calendarMessage = granted ? nil : "لم يُمنح الإذن. يمكن السماح من إعدادات النظام ← الخصوصية والأمان ← التقاويم."
        updateSettings(newSettings)
        recompute()
    }

    /// يطلب إذن التذكيرات ثم يفعّل المزامنة مع قائمة «خُطاي».
    func enableReminders() async {
        var granted = calendarService.remindersAuthorized
        if !granted {
            granted = await calendarService.requestRemindersAccess()
        }
        var newSettings = settings
        newSettings.remindersSyncEnabled = granted
        calendarMessage = granted ? nil : "لم يُمنح الإذن. يمكن السماح من إعدادات النظام ← الخصوصية والأمان ← التذكيرات."
        updateSettings(newSettings)
        if granted { await syncReminders() }
    }

    /// يبدّل سمة الألوان ويحفظها، ثم يُحدّث الودجت ليطابق التطبيق.
    func toggleTheme() {
        theme = theme.next
        PlannerStorage.saveTheme(theme)
        WidgetCenter.shared.reloadAllTimelines()
        scheduleBookUpdate()
    }

    // MARK: - المهام الرئيسية

    var pendingTasks: [PlannerTask] {
        let calendar = PlannerCalendar.current
        return tasks
            .filter { !$0.isDone }
            .sorted { lhs, rhs in
                if calendar.isDateInToday(lhs.deadline) != calendar.isDateInToday(rhs.deadline) {
                    return calendar.isDateInToday(lhs.deadline)
                }
                return lhs.deadline < rhs.deadline
            }
    }

    /// المهام الظاهرة في القائمة النشطة. المنجزة تختفي من هنا بعد يوم،
    /// لكنها تبقى محفوظة في السجل ولا تُحذف تلقائيًا أبدًا.
    /// والمهام البعيدة لا تظهر هنا حتى يقترب موعدها (وتبقى في التقويم الشهري).
    func visibleTasks(at date: Date) -> [PlannerTask] {
        tasks
            .filter { $0.isVisible(at: date) && !isHiddenUntilLater($0, at: date) }
            .sorted { $0.deadline < $1.deadline }
    }

    /// المهام البعيدة المخفية مؤقتًا من القائمة، الأقرب أولًا.
    func laterTasks(at date: Date) -> [PlannerTask] {
        tasks
            .filter { isHiddenUntilLater($0, at: date) }
            .sorted { $0.deadline < $1.deadline }
    }

    func isHiddenUntilLater(_ task: PlannerTask, at date: Date) -> Bool {
        guard let key = listVisibilityDateKey(for: task) else { return false }
        return PlannerStorage.dateKey(for: date) < key
    }

    /// أول يوم تظهر فيه المهمة في القائمة: قبل موعدها بالمدة المختارة في الإعدادات،
    /// أو يوم البدء المقترح، أو يوم أقرب خطوة أو تنبيه لها، أيها أبكر.
    /// nil = تظهر دائمًا (الإخفاء مطفأ، أو المهمة منجزة).
    func listVisibilityDateKey(for task: PlannerTask) -> String? {
        guard settings.hideFarTasks, !task.isDone,
              let leadStart = listAppearanceDay(forDeadline: task.deadline, relativeTo: nil) else { return nil }
        var keys = [PlannerStorage.dateKey(for: leadStart)]
        if let start = scheduleInfo[task.id]?.startDateKey { keys.append(start) }
        keys += task.subtasks.filter { !$0.isDone }.compactMap(\.scheduledDate)
        keys += task.reminders.compactMap { fireDate(for: $0, of: task) }.map { PlannerStorage.dateKey(for: $0) }
        return keys.min()
    }

    /// يوم ظهور مهمة بهذا الموعد في القائمة بحسب الإعدادات.
    /// مع `relativeTo`: يعيد nil إن كانت ستظهر من ذلك اليوم أصلًا (للمعاينة قبل الإضافة).
    func listAppearanceDay(forDeadline deadline: Date, relativeTo now: Date?) -> Date? {
        guard settings.hideFarTasks else { return nil }
        let calendar = PlannerCalendar.current
        guard let day = calendar.date(
            byAdding: .day,
            value: -max(1, settings.farTaskLeadDays),
            to: calendar.startOfDay(for: deadline)
        ) else { return nil }
        if let now, day <= calendar.startOfDay(for: now) { return nil }
        return day
    }

    func task(withID id: UUID) -> PlannerTask? {
        tasks.first { $0.id == id }
    }

    func add(title: String, notes: String, deadline: Date, listID: String, priority: TaskPriority = .normal) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }

        appendTask(
            PlannerTask(
                title: cleanTitle,
                deadline: deadline,
                category: .personal,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                priority: priority
            ),
            toList: listID
        )
        persist()
    }

    /// يضيف مهمة جديدة في قائمتها.
    private func appendTask(_ task: PlannerTask, toList listID: String) {
        var task = task
        TaskListLogic.place(&task, in: validListID(listID))
        tasks.append(task)
    }

    func toggle(_ task: PlannerTask) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        setCompletion(at: index, done: !tasks[index].isDone)
        persist()
    }

    /// نقل المهمة بين القوائم في أي وقت.
    func moveTask(_ taskID: UUID, toList listID: String) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }),
              lists.contains(where: { $0.id == listID }),
              self.listID(for: tasks[index]) != listID else { return }
        TaskListLogic.place(&tasks[index], in: listID)
        persist()
    }

    // MARK: - القوائم

    /// القوائم المعروضة بترتيبها. قائمة مخفية تعود للظهور إن وصلتها مهمة.
    var visibleLists: [TaskList] {
        TaskListLogic.visibleLists(lists, tasks: tasks, at: .now)
    }

    func listID(for task: PlannerTask) -> String {
        TaskListLogic.listID(of: task, in: lists)
    }

    /// المعرّف نفسه إن كانت قائمته ظاهرة، وإلا فأول قائمة ظاهرة.
    func validListID(_ listID: String) -> String {
        let visible = visibleLists
        return visible.contains { $0.id == listID } ? listID : (visible.first?.id ?? TaskCategory.personal.rawValue)
    }

    func capacity(of list: TaskList) -> Int {
        TaskCategory(rawValue: list.id).map(settings.capacity(for:)) ?? list.capacityMinutes
    }

    func setCapacity(_ minutes: Int, for listID: String) {
        if let original = TaskCategory(rawValue: listID) {
            var newSettings = settings
            if original == .work {
                newSettings.workCapacityMinutes = minutes
            } else {
                newSettings.personalCapacityMinutes = minutes
            }
            updateSettings(newSettings)
        } else if let index = lists.firstIndex(where: { $0.id == listID }) {
            lists[index].capacityMinutes = minutes
            persistLists()
        }
    }

    /// يعيد false إن كان الاسم مستخدمًا أو بلغ العدد حده.
    func addList(_ title: String) -> Bool {
        guard TaskListLogic.add(title, to: &lists) else { return false }
        persistLists()
        return true
    }

    func renameList(_ listID: String, to title: String) -> Bool {
        guard TaskListLogic.rename(listID, to: title, in: &lists) else { return false }
        persistLists()
        return true
    }

    func moveList(_ listID: String, by offset: Int) {
        TaskListLogic.move(listID, by: offset, visibleIDs: visibleLists.map(\.id), in: &lists)
        persistLists()
    }

    /// تُخفى القائمة وهي فارغة من المهام الظاهرة، ومع بقاء قائمة أخرى.
    func canHideList(_ listID: String) -> Bool {
        visibleLists.count > 1 && !tasks.contains { $0.isVisible(at: .now) && self.listID(for: $0) == listID }
    }

    func setListHidden(_ isHidden: Bool, listID: String) {
        guard !isHidden || canHideList(listID), let index = lists.firstIndex(where: { $0.id == listID }) else { return }
        lists[index].isHidden = isHidden
        persistLists()
    }

    func taskCount(inList listID: String) -> Int {
        tasks.filter { self.listID(for: $0) == listID }.count
    }

    /// يحذف قائمة مضافة بعد نقل مهامها كلها. لا تُحذف أي مهمة.
    func deleteList(_ listID: String, movingTasksTo targetID: String) {
        var newLists = lists
        var newTasks = tasks
        guard TaskListLogic.delete(listID, movingTasksTo: targetID, lists: &newLists, tasks: &newTasks) else { return }
        // المهام تُحفظ في قائمتها الجديدة قبل أن تختفي القديمة. إن تعذر الحفظ فلا يتغير شيء.
        guard PlannerStorage.saveTasks(newTasks) else { return }
        tasks = newTasks
        lists = newLists
        persistLists()
    }

    private func persistLists() {
        PlannerStorage.saveLists(lists)
        recompute()
    }

    private func setCompletion(at index: Int, done: Bool, completedAt: Date = .now) {
        guard tasks[index].isDone != done else { return }
        tasks[index].isDone = done
        tasks[index].completedAt = done ? completedAt : nil
        if !done { tasks[index].startReminderDateKey = nil }
        syncAchievement(for: tasks[index])
        if done { spawnNextOccurrenceIfNeeded(afterTaskAt: index) }
    }

    /// المهمة المتكررة: عند إنجازها تُنشأ نسختها التالية بموعد جديد،
    /// بخطوات غير منجزة، وتبقى المنجزة في السجل.
    private func spawnNextOccurrenceIfNeeded(afterTaskAt index: Int) {
        let task = tasks[index]
        guard task.recurrence != .none, task.nextOccurrenceID == nil else { return }
        let calendar = PlannerCalendar.current
        let component: Calendar.Component = task.recurrence == .weekly ? .weekOfYear : .month
        guard let nextDeadline = calendar.date(byAdding: component, value: 1, to: task.deadline) else { return }
        let shiftedSteps = task.subtasks.map { step in
            PlannerSubtask(
                title: step.title,
                note: step.note,
                estimatedMinutes: step.estimatedMinutes,
                scheduledDate: step.scheduledDate
                    .flatMap(PlannerStorage.date(fromKey:))
                    .flatMap { calendar.date(byAdding: component, value: 1, to: $0) }
                    .map(PlannerStorage.dateKey(for:)),
                fromNotes: step.fromNotes
            )
        }
        var next = PlannerTask(
            title: task.title,
            deadline: nextDeadline,
            category: task.category,
            notes: task.notes,
            subtasks: shiftedSteps,
            planning: task.planning.map { planning in
                var copy = planning
                copy.earliestStart = nil
                return copy
            },
            reminders: task.reminders.map { reminder in
                TaskReminder(
                    label: reminder.label,
                    minutesBeforeDeadline: reminder.minutesBeforeDeadline,
                    dateTime: reminder.dateTime.flatMap { Self.shiftReminderDateTime($0, by: component) },
                    fromNotes: reminder.fromNotes
                )
            },
            interpretedNotes: task.interpretedNotes ?? task.trimmedNotes,
            priority: task.priority,
            recurrence: task.recurrence
        )
        next.interpretedNotes = task.trimmedNotes
        next.listID = task.listID
        tasks[index].nextOccurrenceID = next.id
        tasks.append(next)
    }

    private static func shiftReminderDateTime(_ text: String, by component: Calendar.Component) -> String? {
        let formatter = DateFormatter()
        formatter.calendar = PlannerCalendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        guard let date = formatter.date(from: text),
              let shifted = PlannerCalendar.current.date(byAdding: component, value: 1, to: date) else { return nil }
        return formatter.string(from: shifted)
    }

    /// يحدّث الحقول القابلة للتعديل فقط، حتى لا يكتب محرر مفتوح منذ مدة
    /// نسخة قديمة فوق خطوات وُلدت أو أُنجزت في أثناء ذلك.
    func update(_ updatedTask: PlannerTask) {
        guard let index = tasks.firstIndex(where: { $0.id == updatedTask.id }) else { return }
        if tasks[index].deadline != updatedTask.deadline || tasks[index].priority != updatedTask.priority {
            tasks[index].startReminderDateKey = nil
        }
        tasks[index].title = updatedTask.title
        tasks[index].notes = updatedTask.notes
        tasks[index].deadline = updatedTask.deadline
        tasks[index].category = updatedTask.category
        tasks[index].listID = updatedTask.listID
        tasks[index].priority = updatedTask.priority
        tasks[index].recurrence = updatedTask.recurrence
        // إن مُسحت التفاصيل تُمسح معها الطلبات المستخرجة منها.
        if tasks[index].trimmedNotes.isEmpty {
            tasks[index].planning = nil
            tasks[index].reminders = []
            tasks[index].interpretedNotes = ""
        }
        syncAchievement(for: tasks[index])
        persist()

        // إن تغيّرت التفاصيل تُقرأ من جديد كتعليمات لهذه المهمة وحدها.
        let task = tasks[index]
        if task.needsInterpretation, isConnected {
            Task { await runAssistant(for: [task], mode: .interpretNotes) }
        }
    }

    /// الحذف لا يحدث إلا بطلب صريح من المستخدمة.
    func delete(_ task: PlannerTask) {
        if let reminderID = task.reminderItemID, !reminderID.isEmpty {
            removedReminderIDs.insert(reminderID)
            calendarService.removeReminder(id: reminderID)
        }
        tasks.removeAll { $0.id == task.id }
        removeAchievement(taskID: task.id.uuidString)
        persist()
    }

    // MARK: - الخطوات الفرعية

    /// خطوات يوم معيّن مجمّعة بحسب المهمة الأم.
    func dayGroups(on date: Date) -> [DayTaskGroup] {
        let dateKey = PlannerStorage.dateKey(for: date)
        return tasks
            .compactMap { task -> DayTaskGroup? in
                let steps = task.subtasks.filter { $0.scheduledDate == dateKey }
                return steps.isEmpty ? nil : DayTaskGroup(task: task, steps: steps)
            }
            .sorted { $0.task.deadline < $1.task.deadline }
    }

    func plannedSteps(on date: Date) -> [PlannerSubtask] {
        dayGroups(on: date).flatMap(\.steps)
    }

    /// تأشير خطوة. إن كانت آخر خطوة غير منجزة في المهمة تكتمل المهمة الأم معها.
    /// (الإكمال التلقائي يحدث هنا فقط، فلا يُعاد إكمال مهمة ألغت المستخدمة إنجازها.)
    func toggleSubtask(_ subtaskID: UUID, in taskID: UUID) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskID }),
              let subtaskIndex = tasks[taskIndex].subtasks.firstIndex(where: { $0.id == subtaskID }) else { return }
        tasks[taskIndex].subtasks[subtaskIndex].isDone.toggle()
        let isNowDone = tasks[taskIndex].subtasks[subtaskIndex].isDone
        tasks[taskIndex].subtasks[subtaskIndex].completedAt = isNowDone ? .now : nil
        if isNowDone, !tasks[taskIndex].isDone, tasks[taskIndex].subtasks.allSatisfy(\.isDone) {
            setCompletion(at: taskIndex, done: true)
        }
        persist()
    }

    /// تنبيهات المهمة الرئيسية كما ضبطتها المستخدمة من زر الجرس.
    func setReminders(_ reminders: [TaskReminder], for taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].reminders = reminders
        persist()
    }

    /// تنبيهات خطوة فرعية (تعدّل التنبيهات وحدها دون بقية الخطوة).
    func setReminders(_ reminders: [TaskReminder], forStep stepID: UUID, in taskID: UUID) {
        modifySubtask(stepID, in: taskID) { step in
            step.reminders = reminders
        }
    }

    /// إشعار تجريبي بعد ثوانٍ للتأكد من وصول التنبيه وصوته.
    func sendTestNotification() {
        NotificationService.shared.sendTest(playsSound: settings.notificationSound, symbol: theme.symbol)
    }

    func updateSubtask(_ updatedSubtask: PlannerSubtask, in taskID: UUID) {
        modifySubtask(updatedSubtask.id, in: taskID) { subtask in
            subtask = updatedSubtask
        }
    }

    func addSubtask(to taskID: UUID, title: String, scheduledDate: Date?, dueMinutes: Int? = nil) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty,
              let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].subtasks.append(
            PlannerSubtask(
                title: cleanTitle,
                scheduledDate: scheduledDate.map(PlannerStorage.dateKey(for:)),
                dueMinutes: scheduledDate == nil ? nil : dueMinutes
            )
        )
        persist()
    }

    func deleteSubtask(_ subtaskID: UUID, from taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].subtasks.removeAll { $0.id == subtaskID }
        persist()
    }

    private func modifySubtask(_ subtaskID: UUID, in taskID: UUID, change: (inout PlannerSubtask) -> Void) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskID }),
              let subtaskIndex = tasks[taskIndex].subtasks.firstIndex(where: { $0.id == subtaskID }) else { return }
        change(&tasks[taskIndex].subtasks[subtaskIndex])
        persist()
    }

    /// خطوات حُدد لها يوم مضى ولم تُنجز بعد (لا تُنقل تلقائيًا).
    var overdueStepGroups: [DayTaskGroup] {
        let todayKey = PlannerStorage.dateKey(for: .now)
        return tasks
            .filter { !$0.isDone }
            .compactMap { task -> DayTaskGroup? in
                let steps = task.subtasks.filter { !$0.isDone && ($0.scheduledDate ?? "9999-99-99") < todayKey }
                return steps.isEmpty ? nil : DayTaskGroup(task: task, steps: steps)
            }
            .sorted { $0.task.deadline < $1.task.deadline }
    }

    /// ينقل خطوة إلى يوم آخر، أو يزيل يومها إن كان nil. بطلب صريح فقط.
    func reschedule(stepID: UUID, in taskID: UUID, to date: Date?) {
        modifySubtask(stepID, in: taskID) { subtask in
            subtask.scheduledDate = date.map(PlannerStorage.dateKey(for:))
        }
    }

    /// تُستدعى عند عودة التطبيق للواجهة، لتحديث العرض إن تغيّر اليوم.
    func refreshOnActivate() {
        refreshAssistantAvailability()
        recompute()
        scheduleReminderSync()
    }

    // MARK: - الجدولة المقترحة

    func info(for task: PlannerTask) -> TaskScheduleInfo? {
        scheduleInfo[task.id]
    }

    /// المهام الرئيسية التي حان وقت العمل عليها اليوم بحسب الجدولة المقترحة.
    var focusItems: [FocusItem] {
        let todayKey = PlannerStorage.dateKey(for: .now)
        return pendingTasks.compactMap { task -> FocusItem? in
            guard let info = scheduleInfo[task.id],
                  let start = info.startDateKey, start <= todayKey else { return nil }
            return FocusItem(task: task, info: info)
        }
    }

    var atRiskItems: [FocusItem] {
        pendingTasks.compactMap { task -> FocusItem? in
            guard let info = scheduleInfo[task.id], info.isAtRisk else { return nil }
            return FocusItem(task: task, info: info)
        }
    }

    /// حمل اليوم المقترح بالدقائق: العمل المقترح + الخطوات المحددة لليوم + المواعيد.
    var todayLoadMinutes: Int {
        let suggested = scheduleInfo.values.reduce(0) { $0 + $1.todayMinutes }
        let steps = plannedSteps(on: .now).filter { !$0.isDone }.compactMap(\.estimatedMinutes).reduce(0, +)
        let busy = appointments(on: .now).filter { !$0.isAllDay }.reduce(0) { $0 + $1.durationMinutes }
        return suggested + steps + busy
    }

    var todayCapacityMinutes: Int {
        visibleLists.reduce(0) { $0 + capacity(of: $1) }
    }

    var isTodayOverloaded: Bool {
        todayLoadMinutes > todayCapacityMinutes
    }

    // MARK: - المواعيد (التقويم)

    func appointments(on date: Date) -> [CalendarAppointment] {
        guard settings.calendarSyncEnabled else { return [] }
        return appointmentsByDay[PlannerStorage.dateKey(for: date)] ?? []
    }

    /// يحمّل مواعيد الشهر المعروض في التقويم إضافة إلى الأسابيع القادمة.
    func focusAppointments(onMonthOf date: Date) {
        appointmentFocusMonth = date
        refreshAppointments()
    }

    func addAppointment(title: String, start: Date, durationMinutes: Int, notes: String, recurrence: TaskRecurrence) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        do {
            try calendarService.addAppointment(
                title: cleanTitle,
                start: start,
                durationMinutes: durationMinutes,
                notes: notes,
                recurrence: recurrence
            )
            calendarMessage = nil
        } catch {
            calendarMessage = error.localizedDescription
        }
        recompute()
    }

    func deleteAppointment(_ appointment: CalendarAppointment) {
        do {
            try calendarService.deleteAppointment(appointment)
        } catch {
            calendarMessage = error.localizedDescription
        }
        recompute()
    }

    /// تغيّرت قاعدة بيانات التقويم أو التذكيرات (من التطبيق أو من خارجه).
    func calendarStoreDidChange() {
        calendarService.resetCaches()
        recompute()
        scheduleReminderSync()
    }

    private func refreshAppointments() {
        guard settings.calendarSyncEnabled, calendarService.eventsAuthorized else {
            if !appointmentsByDay.isEmpty { appointmentsByDay = [:] }
            return
        }
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: .now)
        let monthStart = calendar.dateInterval(of: .month, for: appointmentFocusMonth)?.start ?? today
        // نافذتان منفصلتان: الأيام القادمة (للجدولة والإشعارات) والشهر المعروض في التقويم.
        let windows = [
            (calendar.date(byAdding: .day, value: -1, to: today) ?? today,
             calendar.date(byAdding: .day, value: 60, to: today) ?? today),
            (calendar.date(byAdding: .day, value: -7, to: monthStart) ?? monthStart,
             calendar.date(byAdding: .day, value: 45, to: monthStart) ?? monthStart)
        ]
        var fetched: [CalendarAppointment] = []
        var seenOccurrences = Set<String>()
        for (start, end) in windows {
            for appointment in calendarService.appointments(from: start, to: end, calendarIDs: settings.selectedCalendarIDs) {
                let key = "\(appointment.id)|\(appointment.start.timeIntervalSince1970)"
                if seenOccurrences.insert(key).inserted { fetched.append(appointment) }
            }
        }

        var grouped: [String: [CalendarAppointment]] = [:]
        for appointment in fetched.sorted(by: { $0.start < $1.start }) {
            // الموعد الممتد لعدة أيام يظهر في كل يوم منها (حتى أسبوع).
            var day = calendar.startOfDay(for: appointment.start)
            var count = 0
            repeat {
                grouped[PlannerStorage.dateKey(for: day), default: []].append(appointment)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
                count += 1
            } while day < appointment.end && count < 7
        }
        if grouped != appointmentsByDay { appointmentsByDay = grouped }
    }

    // MARK: - إعادة الحساب

    /// يعيد حساب الجدولة والإشعارات والودجت من البيانات الحالية.
    func recompute() {
        refreshAppointments()

        var index: [String: [PlannerTask]] = [:]
        for task in tasks {
            index[PlannerStorage.dateKey(for: task.deadline), default: []].append(task)
        }
        deadlineIndex = index.mapValues { $0.sorted { $0.title < $1.title } }

        var busy: [String: Int] = [:]
        for (key, items) in appointmentsByDay {
            busy[key] = items.filter { !$0.isAllDay }.reduce(0) { $0 + min($1.durationMinutes, 24 * 60) }
        }
        scheduleInfo = TaskScheduler.plan(
            SchedulerInput(
                tasks: tasks,
                busyMinutesByDay: busy,
                capacityByList: Dictionary(visibleLists.map { ($0.id, capacity(of: $0)) }) { first, _ in first },
                today: .now
            )
        )
        recordStartReminderDates()
        rescheduleNotifications()
        writeWidgetSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// يسجّل أول يوم بدء مقترح لكل مهمة، فيُرسل تذكير البدء مرة واحدة لا كل يوم.
    /// إن صار اليوم المقترح أبكر (زاد الجهد مثلًا) يُحدَّث التذكير إلى اليوم الأبكر.
    private func recordStartReminderDates() {
        let todayKey = PlannerStorage.dateKey(for: .now)
        var changed = false
        for index in tasks.indices where !tasks[index].isDone {
            guard let info = scheduleInfo[tasks[index].id], !info.isAtRisk,
                  let startKey = info.startDateKey, startKey >= todayKey else { continue }
            if let recorded = tasks[index].startReminderDateKey, recorded <= startKey { continue }
            tasks[index].startReminderDateKey = startKey
            changed = true
        }
        if changed { PlannerStorage.saveTasks(tasks) }
    }

    private func writeWidgetSnapshot() {
        let now = Date()
        let nextAppointment = appointmentsByDay.values
            .flatMap { $0 }
            .filter { !$0.isAllDay && $0.start > now }
            .min { $0.start < $1.start }
        let focus = focusItems.first?.task ?? pendingTasks.first(where: { !isHiddenUntilLater($0, at: now) })
        // الودجت يقارن هذه الأيام بتاريخه هو، فتظهر المهمة في يومها حتى لو لم يُفتح التطبيق.
        var visibleFrom: [String: String] = [:]
        for task in pendingTasks {
            if let key = listVisibilityDateKey(for: task) { visibleFrom[task.id.uuidString] = key }
        }
        PlannerStorage.saveWidgetSnapshot(
            WidgetSnapshot(
                nextAppointmentTitle: nextAppointment?.title,
                nextAppointmentStart: nextAppointment?.start,
                focusTaskTitle: focus?.title,
                taskVisibleFrom: visibleFrom
            )
        )
    }

    // MARK: - الإشعارات

    private func rescheduleNotifications() {
        let service = NotificationService.shared
        // تنبيه «تعلّمت اليوم» منفصل: له تشغيله الخاص ولا يتبع مفتاح إشعارات المهام.
        let learningItems = learningNotifications()
        guard settings.notificationsEnabled else {
            if learningItems.isEmpty {
                service.removeAll()
            } else {
                service.replaceAll(with: learningItems, playsSound: settings.notificationSound)
            }
            return
        }
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: .now)
        func at(_ day: Date, minutes: Int) -> Date {
            calendar.date(byAdding: .minute, value: minutes, to: calendar.startOfDay(for: day)) ?? day
        }
        var items: [PlannedNotification] = []

        if settings.dailySummaryEnabled {
            for offset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
                items.append(
                    PlannedNotification(
                        id: "summary-\(PlannerStorage.dateKey(for: day))",
                        title: "\(theme.symbol) خطة اليوم",
                        body: morningSummary(for: day),
                        fireDate: at(day, minutes: settings.dailySummaryMinutes),
                        isMorningSummary: true
                    )
                )
            }
        }

        if settings.appointmentRemindersEnabled {
            let lead = max(0, settings.appointmentLeadMinutes)
            var seen = Set<String>()
            for offset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
                for appointment in appointments(on: day) where !appointment.isAllDay {
                    let key = "\(appointment.id)-\(Int(appointment.start.timeIntervalSince1970))"
                    guard seen.insert(key).inserted else { continue }
                    let now = Date()
                    let normalFire = appointment.start.addingTimeInterval(TimeInterval(-lead * 60))
                    let fireDate: Date
                    if let recorded = appointmentFireDates[key] {
                        fireDate = recorded // ثابت؛ إن مضى وقته لا يُعاد إرساله
                    } else if normalFire > now || !hasScheduledNotifications {
                        fireDate = normalFire
                        appointmentFireDates[key] = fireDate
                    } else {
                        // موعد جديد أُضيف قبل بدايته بأقل من مدة التنبيه: نذكّر بعد دقيقة.
                        fireDate = min(now.addingTimeInterval(60), appointment.start)
                        appointmentFireDates[key] = fireDate
                    }
                    let minutesLeft = max(0, Int(appointment.start.timeIntervalSince(fireDate) / 60))
                    items.append(
                        PlannedNotification(
                            id: "appointment-\(key)",
                            title: minutesLeft > 0 ? "موعد بعد \(minutesLeft) دقيقة" : "حان الموعد",
                            body: "\(appointment.title) · \(PlannerCalendar.text(for: appointment.start, format: "h:mm a"))",
                            fireDate: fireDate,
                            isMorningSummary: false
                        )
                    )
                }
            }
        }

        let todayKey = PlannerStorage.dateKey(for: today)
        for task in pendingTasks {
            let deadlineText = PlannerCalendar.text(for: task.deadline, format: "d MMMM")
            if settings.startRemindersEnabled,
               scheduleInfo[task.id]?.isAtRisk == false,
               let startKey = task.startReminderDateKey, startKey >= todayKey,
               let startDay = PlannerStorage.date(fromKey: startKey) {
                items.append(
                    PlannedNotification(
                        id: "start-\(task.id.uuidString)",
                        title: "حان وقت البدء",
                        body: "«\(task.title)» · الموعد النهائي \(deadlineText)",
                        fireDate: at(startDay, minutes: settings.reminderTimeMinutes),
                        isMorningSummary: false
                    )
                )
            }
            // تنبيهات خُطاي تصل دائمًا على الماك بصوت. (نسخة الآيفون تأتي من «التذكيرات».)
            if settings.deadlineRemindersEnabled {
                for reminder in task.reminders {
                    guard let alertDate = self.fireDate(for: reminder, of: task) else { continue }
                    items.append(
                        PlannedNotification(
                            id: "deadline-\(task.id.uuidString)-\(reminder.id.uuidString)",
                            title: "تذكير: \(task.title)",
                            body: "\(reminder.label) · الموعد النهائي \(deadlineText)",
                            fireDate: alertDate,
                            isMorningSummary: false
                        )
                    )
                }
                // تنبيهات الخطوات الفرعية.
                for step in task.subtasks where !step.isDone {
                    let dueText = step.dueDate(defaultMinutes: settings.reminderTimeMinutes)
                        .map { stepDueText(step, date: $0) }
                    for reminder in step.reminders {
                        guard let alertDate = fireDate(for: reminder, of: step) else { continue }
                        items.append(
                            PlannedNotification(
                                id: "step-\(step.id.uuidString)-\(reminder.id.uuidString)",
                                title: "تذكير: \(step.title)",
                                body: [task.title, reminder.label, dueText].compactMap { $0 }.joined(separator: " · "),
                                fireDate: alertDate,
                                isMorningSummary: false
                            )
                        )
                    }
                }
            }
        }
        items += learningItems
        service.replaceAll(with: items, playsSound: settings.notificationSound)
        hasScheduledNotifications = true
    }

    /// كل تنبيهات «تعلّمت اليوم»، وتتوقف كلها عند إيقاف الميزة.
    private func learningNotifications() -> [PlannedNotification] {
        guard settings.learningEnabled else { return [] }
        return dailyLearningNotifications() + monthlyReviewNotifications() + recallNotifications()
    }

    /// تنبيه مراجعة الشهر الحالي في آخر يوم منه، مرة واحدة، وفي وقت تنبيه «تعلّمت اليوم».
    private func monthlyReviewNotifications() -> [PlannedNotification] {
        guard settings.learningMonthlyReviewEnabled else { return [] }
        let now = Date()
        let monthKey = LearningLogic.monthKey(for: now)
        let count = LearningLogic.entries(inMonth: monthKey, from: learnings).count
        guard count > 0, !learningLibrary.reviewedMonths.contains(monthKey),
              let lastDay = LearningLogic.lastDayOfMonth(containing: now),
              let fire = PlannerCalendar.current.date(byAdding: .minute, value: settings.learningReminderMinutes, to: lastDay)
        else { return [] }
        return [
            PlannedNotification(
                id: "learning-review-\(monthKey)",
                title: "📖 مراجعة شهر \(PlannerCalendar.text(for: now, format: "MMMM"))",
                body: "\(LearningBook.countText(count)) من هذا الشهر بانتظار المراجعة.",
                fireDate: fire,
                isMorningSummary: false,
                opensLearning: true,
                learningTarget: .review(monthKey: monthKey)
            )
        ]
    }

    /// تنبيه «مما تعلّمت» للأيام السبعة القادمة، في الأيام التي لها ملاحظة قديمة مطابقة فقط.
    private func recallNotifications() -> [PlannedNotification] {
        guard settings.learningRecallEnabled else { return [] }
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<7).compactMap { offset -> PlannedNotification? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let entry = LearningLogic.recallEntry(on: day, entries: learnings),
                  let fire = calendar.date(byAdding: .minute, value: settings.learningRecallMinutes, to: day) else { return nil }
            return PlannedNotification(
                id: "learning-recall-\(PlannerStorage.dateKey(for: day))",
                title: "📖 مما تعلّمت",
                body: LearningLogic.excerpt(entry.text),
                fireDate: fire,
                isMorningSummary: false,
                opensLearning: true,
                learningTarget: .entry(entry.id)
            )
        }
    }

    /// تنبيه «تعلّمت اليوم» مساءً للأيام السبعة القادمة. يُتخطّى اليوم إن سُجّل فيه شيء.
    private func dailyLearningNotifications() -> [PlannedNotification] {
        guard settings.learningEnabled, settings.learningReminderEnabled else { return [] }
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: .now)
        let todayKey = PlannerStorage.dateKey(for: today)
        let wroteToday = learnings.contains { $0.dayKey == todayKey }
        return (0..<7).compactMap { offset -> PlannedNotification? in
            if offset == 0 && wroteToday { return nil }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(byAdding: .minute, value: settings.learningReminderMinutes, to: day) else { return nil }
            return PlannedNotification(
                id: "learning-\(PlannerStorage.dateKey(for: day))",
                title: "📖 تعلّمت اليوم",
                body: "ما الشيء الذي تعلّمته اليوم؟ سطر واحد يكفي.",
                fireDate: fire,
                isMorningSummary: false,
                opensLearning: true
            )
        }
    }

    /// وقت تنبيه تذكير مطلوب في التفاصيل: وقت محدد، أو قبل الموعد النهائي
    /// محسوبًا من «وقت التذكيرات اليومية» في يوم الموعد.
    private func fireDate(for reminder: TaskReminder, of task: PlannerTask) -> Date? {
        if let text = reminder.dateTime {
            return Self.reminderDate(from: text)
        }
        guard let minutes = reminder.minutesBeforeDeadline else { return nil }
        let calendar = PlannerCalendar.current
        guard let base = calendar.date(
            byAdding: .minute,
            value: settings.reminderTimeMinutes,
            to: calendar.startOfDay(for: task.deadline)
        ) else { return nil }
        return base.addingTimeInterval(TimeInterval(-minutes * 60))
    }

    /// وقت تنبيه خطوة فرعية: وقت محدد، أو قبل موعد تسليمها.
    private func fireDate(for reminder: TaskReminder, of step: PlannerSubtask) -> Date? {
        if let text = reminder.dateTime {
            return Self.reminderDate(from: text)
        }
        guard let minutes = reminder.minutesBeforeDeadline,
              let due = step.dueDate(defaultMinutes: settings.reminderTimeMinutes) else { return nil }
        return due.addingTimeInterval(TimeInterval(-minutes * 60))
    }

    private func stepDueText(_ step: PlannerSubtask, date: Date) -> String {
        step.dueMinutes == nil
            ? "التسليم \(PlannerCalendar.text(for: date, format: "d MMMM"))"
            : "التسليم \(PlannerCalendar.text(for: date, format: "d MMMM، h:mm a"))"
    }

    /// تنبيهات التذكير المطلوبة للمهمة في «التذكيرات» (القادمة فقط).
    /// nil = المهمة بلا تذكيرات من التفاصيل، فلا نمس تنبيهات وضعتها المستخدمة بنفسها هناك.
    private func reminderAlarmDates(for task: PlannerTask) -> [Date]? {
        guard !task.reminders.isEmpty else { return nil }
        guard settings.notificationsEnabled, settings.deadlineRemindersEnabled,
              settings.remindersOnIPhone, !task.isDone else { return [] }
        let now = Date()
        return task.reminders.compactMap { fireDate(for: $0, of: task) }.filter { $0 > now }.sorted()
    }

    /// نص ملخص الصباح ليوم معيّن.
    func morningSummary(for day: Date) -> String {
        let calendar = PlannerCalendar.current
        let dayKey = PlannerStorage.dateKey(for: day)
        var parts: [String] = []

        let dayAppointments = appointments(on: day)
        if !dayAppointments.isEmpty {
            parts.append(dayAppointments.count == 1 ? "موعد واحد" : "\(dayAppointments.count) مواعيد")
        }
        let due = pendingTasks.filter { calendar.isDate($0.deadline, inSameDayAs: day) }
        if !due.isEmpty {
            parts.append("تسليم: " + due.prefix(2).map(\.title).joined(separator: "، "))
        }
        let starting = pendingTasks.filter { scheduleInfo[$0.id]?.startDateKey == dayKey }
        if !starting.isEmpty {
            parts.append("البدء في: " + starting.prefix(2).map(\.title).joined(separator: "، "))
        }
        let steps = plannedSteps(on: day).filter { !$0.isDone }
        if !steps.isEmpty {
            parts.append(steps.count == 1 ? "خطوة واحدة مجدولة" : "\(steps.count) خطوات مجدولة")
        }
        if calendar.isDateInToday(day) {
            let overdueCount = overdueStepGroups.reduce(0) { $0 + $1.steps.count }
            if overdueCount > 0 { parts.append("\(overdueCount) خطوات متأخرة") }
            if !atRiskItems.isEmpty { parts.append("\(atRiskItems.count) مهام تحتاج انتباهًا") }
        }
        return parts.isEmpty
            ? "يوم هادئ: لا مواعيد ولا مهام مستحقة."
            : parts.joined(separator: " · ") + ". اضغط للمراجعة."
    }

    private static func reminderDate(from text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = PlannerCalendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)
    }

    // MARK: - مزامنة «التذكيرات»

    private func scheduleReminderSync() {
        guard settings.remindersSyncEnabled else { return }
        reminderSyncTask?.cancel()
        reminderSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncReminders()
        }
    }

    /// مزامنة المهام الرئيسية مع قائمة «خُطاي» في «التذكيرات» في الاتجاهين:
    /// الإنجاز يُزامن من الطرفين، والتذكير الجديد في القائمة يصبح مهمة.
    func syncReminders() async {
        guard settings.remindersSyncEnabled, calendarService.remindersAuthorized, !isSyncingReminders else { return }
        isSyncingReminders = true
        defer { isSyncingReminders = false }

        // nil = تعذرت القراءة؛ لا نغيّر شيئًا حتى لا تُفك الروابط خطأً.
        guard let snapshots = await calendarService.fetchKhutaiReminders(),
              settings.remindersSyncEnabled, !Task.isCancelled else { return }
        let byID = Dictionary(snapshots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byExternalID = Dictionary(
            snapshots.compactMap { snapshot in snapshot.externalID.map { ($0, snapshot) } },
            uniquingKeysWith: { first, _ in first }
        )
        let calendar = PlannerCalendar.current
        var changed = mergeReminderDuplicates()

        /// التذكير والمهمة يمثّلان الشيء نفسه إن تطابق العنوان ويوم الموعد.
        func isSameItem(_ snapshot: ReminderSnapshot, _ task: PlannerTask) -> Bool {
            guard normalizedTitle(snapshot.title) == normalizedTitle(task.title),
                  let due = snapshot.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: task.deadline)
        }
        // التذكيرات المرتبطة فعلًا بمعرّفها، فلا تُنسب لمهمة أخرى عند المطابقة بالعنوان.
        var claimedIDs = Set(tasks.compactMap { task in task.reminderItemID.flatMap { byID[$0]?.id } })

        for index in tasks.indices {
            guard let reminderID = tasks[index].reminderItemID, !reminderID.isEmpty else { continue }
            var matched = byID[reminderID]
            // قد يتغير معرّف التذكير بعد رفعه إلى iCloud؛ نعيد الربط بالمعرّف الخارجي،
            // ثم بالعنوان ويوم الموعد، قبل أن نعدّه محذوفًا.
            if matched == nil, let externalID = tasks[index].reminderExternalID {
                matched = byExternalID[externalID]
            }
            if matched == nil {
                matched = snapshots.first { !claimedIDs.contains($0.id) && isSameItem($0, tasks[index]) }
            }
            if let relinked = matched, relinked.id != reminderID {
                tasks[index].reminderItemID = relinked.id
                tasks[index].reminderExternalID = relinked.externalID ?? tasks[index].reminderExternalID
                claimedIDs.insert(relinked.id)
                changed = true
            }
            guard let snapshot = matched else {
                // حُذف من «التذكيرات»: نُبقي المهمة ونوقف ربطها.
                tasks[index].reminderItemID = ""
                changed = true
                continue
            }
            if let externalID = snapshot.externalID, tasks[index].reminderExternalID != externalID {
                tasks[index].reminderExternalID = externalID
                changed = true
            }
            let lastSynced = tasks[index].reminderLastSyncedDone ?? tasks[index].isDone
            let remoteChanged = snapshot.isCompleted != lastSynced
            let localChanged = tasks[index].isDone != lastSynced
            if remoteChanged && !localChanged {
                setCompletion(at: index, done: snapshot.isCompleted)
                changed = true
            }
            let dueDiffers = snapshot.dueDate.map { !calendar.isDate($0, inSameDayAs: tasks[index].deadline) } ?? true
            let wantedAlarms = reminderAlarmDates(for: tasks[index])
            let currentAlarms = snapshot.alarmDates.filter { $0 > Date() }
            let alarmsDiffer = wantedAlarms.map { wanted in
                Set(wanted.map { Int($0.timeIntervalSince1970 / 60) })
                    != Set(currentAlarms.map { Int($0.timeIntervalSince1970 / 60) })
            } ?? false
            if snapshot.isCompleted != tasks[index].isDone || snapshot.title != tasks[index].title || dueDiffers || alarmsDiffer {
                if let saved = try? calendarService.upsertReminder(for: tasks[index], alarmDates: wantedAlarms) {
                    tasks[index].reminderExternalID = saved.externalID ?? tasks[index].reminderExternalID
                }
            }
            if tasks[index].reminderLastSyncedDone != tasks[index].isDone {
                tasks[index].reminderLastSyncedDone = tasks[index].isDone
                changed = true
            }
        }

        // تذكيرات جديدة أُضيفت إلى القائمة من «التذكيرات» أو من الهاتف.
        let linkedIDs = Set(tasks.compactMap(\.reminderItemID))
        let linkedExternalIDs = Set(tasks.compactMap(\.reminderExternalID))
        for snapshot in snapshots where !snapshot.isCompleted {
            guard !linkedIDs.contains(snapshot.id),
                  !removedReminderIDs.contains(snapshot.id),
                  !settings.ignoredReminderIDs.contains(snapshot.id),
                  !(snapshot.externalID.map { settings.ignoredReminderIDs.contains($0) } ?? false),
                  !(snapshot.externalID.map { linkedExternalIDs.contains($0) } ?? false) else { continue }
            // مهمة موجودة بالعنوان واليوم نفسيهما: نربطها بدل إنشاء نسخة مكررة.
            if let existingIndex = tasks.firstIndex(where: { !$0.isDone && isSameItem(snapshot, $0) && ($0.reminderItemID ?? "").isEmpty }) {
                tasks[existingIndex].reminderItemID = snapshot.id
                tasks[existingIndex].reminderExternalID = snapshot.externalID
                tasks[existingIndex].reminderLastSyncedDone = tasks[existingIndex].isDone
                changed = true
                continue
            }
            if tasks.contains(where: { isSameItem(snapshot, $0) }) { continue }
            let title = snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            var task = PlannerTask(
                title: title,
                deadline: snapshot.dueDate ?? calendar.startOfDay(for: .now),
                category: .personal,
                notes: snapshot.notes
            )
            task.interpretedNotes = task.trimmedNotes
            task.reminderItemID = snapshot.id
            task.reminderExternalID = snapshot.externalID
            task.reminderLastSyncedDone = false
            appendTask(task, toList: TaskCategory.personal.rawValue)
            changed = true
        }

        // مهام لم تُربط بعد.
        for index in tasks.indices where tasks[index].reminderItemID == nil && !tasks[index].isDone {
            if let saved = try? calendarService.upsertReminder(for: tasks[index], alarmDates: reminderAlarmDates(for: tasks[index])) {
                tasks[index].reminderItemID = saved.id
                tasks[index].reminderExternalID = saved.externalID
                tasks[index].reminderLastSyncedDone = tasks[index].isDone
                changed = true
            }
        }

        if changed { persist(syncReminders: false) }
    }

    /// يعالج نسخًا مكررة نشأت سابقًا: إن فقدت مهمة ربطها بالتذكير ثم استُورد التذكير
    /// نفسه كمهمة جديدة فارغة، ننقل الربط إلى المهمة الأصلية ونحذف النسخة المستوردة فقط
    /// (دون حذف التذكير نفسه).
    private func mergeReminderDuplicates() -> Bool {
        let calendar = PlannerCalendar.current
        var duplicateIDs = Set<UUID>()
        for duplicate in tasks {
            guard let reminderID = duplicate.reminderItemID, !reminderID.isEmpty,
                  !duplicate.isDone,
                  duplicate.subtasks.isEmpty, duplicate.suggestedSubtasks.isEmpty,
                  let originalIndex = tasks.firstIndex(where: { original in
                      original.id != duplicate.id
                          && !original.isDone
                          && !duplicateIDs.contains(original.id)
                          && (original.reminderItemID ?? "").isEmpty
                          && normalizedTitle(original.title) == normalizedTitle(duplicate.title)
                          && calendar.isDate(original.deadline, inSameDayAs: duplicate.deadline)
                          && (original.createdAt ?? .distantPast) <= (duplicate.createdAt ?? .distantFuture)
                  }) else { continue }
            tasks[originalIndex].reminderItemID = reminderID
            tasks[originalIndex].reminderExternalID = duplicate.reminderExternalID
            tasks[originalIndex].reminderLastSyncedDone = duplicate.reminderLastSyncedDone
            duplicateIDs.insert(duplicate.id)
        }
        guard !duplicateIDs.isEmpty else { return false }
        tasks.removeAll { duplicateIDs.contains($0.id) }
        for id in duplicateIDs { removeAchievement(taskID: id.uuidString) }
        return true
    }

    // MARK: - تعلّمت اليوم

    func addLearning(_ text: String, on date: Date = .now) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let entry = LearningEntry(text: clean, dayKey: PlannerStorage.dateKey(for: date))
        learnings.append(entry)
        persistLearnings()
        classifyInBackground(entry.id)
    }

    func updateLearning(_ id: UUID, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = learnings.firstIndex(where: { $0.id == id }) else { return }
        let textChanged = learnings[index].text != clean
        learnings[index].text = clean
        learnings[index].updatedAt = .now
        persistLearnings()
        if textChanged { classifyInBackground(id) }
    }

    /// الحذف لا يحدث إلا بطلب صريح من المستخدمة.
    func deleteLearning(_ id: UUID) {
        learnings.removeAll { $0.id == id }
        persistLearnings()
        if learningLibrary.assignments[id.uuidString] != nil || learningLibrary.reviewedEntryIDs.contains(id.uuidString) {
            updateLearningLibrary { library in
                library.assignments[id.uuidString] = nil
                library.reviewedEntryIDs.removeAll { $0 == id.uuidString }
            }
        }
    }

    /// ما سُجّل في شهر معيّن، الأحدث يومًا أولًا، وداخل اليوم بترتيب الكتابة.
    func learnings(in month: Date) -> [LearningEntry] {
        let calendar = PlannerCalendar.current
        return learnings
            .filter { entry in
                guard let day = PlannerStorage.date(fromKey: entry.dayKey) else { return false }
                return calendar.isDate(day, equalTo: month, toGranularity: .month)
            }
            .sorted { $0.dayKey == $1.dayKey ? $0.createdAt < $1.createdAt : $0.dayKey > $1.dayKey }
    }

    func learnings(onDayKey dayKey: String) -> [LearningEntry] {
        learnings.filter { $0.dayKey == dayKey }.sorted { $0.createdAt < $1.createdAt }
    }

    /// السنوات المتاحة لتصفح «تعلّمت اليوم».
    var learningYears: [Int] {
        let calendar = PlannerCalendar.current
        let currentYear = calendar.component(.year, from: .now)
        let earliest = learnings
            .compactMap { PlannerStorage.date(fromKey: $0.dayKey) }
            .map { calendar.component(.year, from: $0) }
            .min() ?? currentYear
        return Array(min(earliest, currentYear)...currentYear)
    }

    private func persistLearnings() {
        PlannerStorage.saveLearnings(learnings)
        // تنبيه المساء يُتخطّى إن سُجّل شيء اليوم.
        recompute()
        scheduleBookUpdate()
    }

    // MARK: - أقسام «تعلّمت اليوم»

    /// يعدّل الأقسام وحالة المراجعة ثم يحفظها. لا يصل إلى نصوص الملاحظات.
    @discardableResult
    func updateLearningLibrary<Result>(_ change: (inout LearningLibrary) -> Result) -> Result {
        var library = learningLibrary
        let result = change(&library)
        guard library != learningLibrary else { return result }
        let reviewChanged = library.reviewedMonths != learningLibrary.reviewedMonths
        learningLibrary = library
        PlannerStorage.saveLearningLibrary(library)
        // تنبيه مراجعة الشهر يُلغى بعد إنهائها.
        if reviewChanged { recompute() }
        scheduleBookUpdate()
        return result
    }

    /// ملاحظات بلا قسم، أو عُدّل نصها بعد تصنيفها تلقائيًا.
    var learningsNeedingTopic: [LearningEntry] {
        let grouped = LearningLogic.entriesByTopic(learnings, in: learningLibrary)
        let unclassified = Set((grouped[nil] ?? []).map(\.id))
        return learnings.filter { entry in
            if unclassified.contains(entry.id) { return true }
            guard let assignment = learningLibrary.assignments[entry.id.uuidString] else { return true }
            return !assignment.isManual && assignment.classifiedText != entry.text
        }
    }

    var canUndoOrganization: Bool {
        learningLibrary.assignments.values.contains { !$0.isManual }
    }

    private func outline(of library: LearningLibrary) -> [LearningOutlineItem] {
        LearningLogic.mainTopics(in: library).map { main in
            LearningOutlineItem(main: main.title, subs: LearningLogic.subtopics(of: main.id, in: library).map(\.title))
        }
    }

    private var learningAssistant: PlannerAssistant {
        PlannerAssistant(provider: settings.provider, model: settings.model(for: settings.provider))
    }

    /// يمنع بدء طلبين معًا، ويتحقق من توفر المزوّد. يعيد false مع رسالة إن تعذر البدء.
    private func beginLearningActivity(_ activity: LearningActivity) -> Bool {
        guard learningActivity == nil else { return false }
        refreshAssistantAvailability()
        guard isConnected else {
            learningMessage = PlannerAssistantError.unavailable(settings.provider).errorDescription
            return false
        }
        learningMessage = nil
        learningActivity = activity
        return true
    }

    /// «نظّم ملاحظاتي»: يطلب أقسام الملاحظات غير المصنّفة على دفعات، ويعرضها للموافقة قبل أي حفظ.
    func organizeLearnings() async {
        let targets = LearningLogic.sorted(learningsNeedingTopic)
        guard !targets.isEmpty, beginLearningActivity(.organizing(done: 0, total: targets.count)) else { return }
        defer { learningActivity = nil }
        let assistant = learningAssistant
        // نسخة عمل، لتعرف كل دفعة الأقسام التي اقترحتها الدفعات قبلها.
        var workingLibrary = learningLibrary
        var items: [ClassifiedLearning] = []
        var sentTexts: [UUID: String] = [:]
        var failure: String?
        let batchSize = 60
        for start in stride(from: 0, to: targets.count, by: batchSize) {
            let batch = Array(targets[start..<min(start + batchSize, targets.count)])
            do {
                let result = try await assistant.classifyLearnings(entries: batch, outline: outline(of: workingLibrary))
                let texts = Dictionary(batch.map { ($0.id, $0.text) }) { first, _ in first }
                items += result
                sentTexts.merge(texts) { _, new in new }
                LearningLogic.apply(result, sentTexts: texts, entries: batch, to: &workingLibrary)
                learningActivity = .organizing(done: start + batch.count, total: targets.count)
            } catch {
                failure = error.localizedDescription
                break
            }
        }
        guard !items.isEmpty else {
            learningMessage = failure ?? "لم يصل تصنيف للملاحظات. يرجى المحاولة مرة أخرى."
            return
        }
        if let failure {
            learningMessage = "نُظم جزء من الملاحظات، والباقي يمكن تنظيمه لاحقًا. \(failure)"
        }
        learningProposal = LearningLogic.makeProposal(from: items, sentTexts: sentTexts, library: learningLibrary)
    }

    /// يحفظ التنظيم بعد الموافقة، ثم يقارن نصوص الملاحظات في ملفها قبله وبعده.
    func approveLearningProposal(_ proposal: LearningProposal) {
        let before = savedLearningTexts()
        let count = updateLearningLibrary { library in
            LearningLogic.apply(proposal, entries: learnings, to: &library)
        }
        let after = savedLearningTexts()
        learningProposal = nil
        learningMessage = before == after
            ? "نُظمت \(LearningBook.countText(count))، ولم يتغير نص أي منها."
            : "نُظمت \(LearningBook.countText(count))، لكن نصوص الملاحظات المحفوظة اختلفت أثناء التنظيم. النسخ الاحتياطية في مجلد KhutayPlanner-Backups."
    }

    private func savedLearningTexts() -> [UUID: String] {
        Dictionary(PlannerStorage.loadLearnings().map { ($0.id, $0.text) }) { first, _ in first }
    }

    func undoLearningOrganization() {
        updateLearningLibrary { LearningLogic.undoOrganization(in: &$0) }
        learningMessage = "تم التراجع عن التنظيم. الملاحظات كما هي، والأقسام التي اخترتها يدويًا باقية."
    }

    /// يصنّف ملاحظة جديدة بهدوء. الحفظ تم قبله، والفشل يبقيها «غير مصنّف» بلا رسالة خطأ.
    private func classifyInBackground(_ entryID: UUID) {
        guard settings.learningEnabled, settings.learningAutoClassify,
              learningLibrary.assignments[entryID.uuidString]?.isManual != true else { return }
        // قبل التنظيم الأول لا تُنشأ أقسام من ملاحظة واحدة وغيرها ينتظر؛ يتولاها «نظّم ملاحظاتي».
        if learningLibrary.topics.isEmpty, learnings.contains(where: { $0.id != entryID }) { return }
        pendingClassificationIDs.insert(entryID)
        guard !isClassifyingInBackground else { return }
        isClassifyingInBackground = true
        Task {
            await drainPendingClassifications()
            isClassifyingInBackground = false
        }
    }

    private func drainPendingClassifications() async {
        while !pendingClassificationIDs.isEmpty {
            let batch = Array(learnings.filter { pendingClassificationIDs.contains($0.id) }.prefix(60))
            guard !batch.isEmpty, PlannerAssistant.isAvailable(settings.provider) else {
                pendingClassificationIDs = []
                return
            }
            pendingClassificationIDs.subtract(batch.map(\.id))
            guard let items = try? await learningAssistant.classifyLearnings(
                entries: batch, outline: outline(of: learningLibrary)
            ) else {
                pendingClassificationIDs = []
                return
            }
            let texts = Dictionary(batch.map { ($0.id, $0.text) }) { first, _ in first }
            updateLearningLibrary { library in
                LearningLogic.apply(items, sentTexts: texts, entries: learnings, to: &library)
            }
        }
    }

    // MARK: - مساعد «تعلّمت اليوم»

    /// «اسأل ملاحظاتي». الجواب يُعرض ولا يُحفظ إلا بطلب.
    func askLearnings(_ question: String) async -> LearningAnswer? {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !learnings.isEmpty, beginLearningActivity(.answering) else { return nil }
        defer { learningActivity = nil }
        do {
            let assistant = learningAssistant
            var relevant = LearningLogic.sorted(learnings)
            if relevant.count > LearningLogic.questionEntryLimit {
                relevant = try await relevantLearnings(for: clean, assistant: assistant)
            }
            return try await assistant.answer(clean, from: relevant)
        } catch {
            learningMessage = error.localizedDescription
            return nil
        }
    }

    /// حين تكثر الملاحظات: يختار النموذج الأقسام المناسبة أولًا، ثم تُرسل ملاحظاتها وحدها.
    private func relevantLearnings(for question: String, assistant: PlannerAssistant) async throws -> [LearningEntry] {
        let topics = learningLibrary.topics
        let loose = LearningLogic.unclassified(learnings, in: learningLibrary)
        var titles = topics.map { LearningLogic.path(of: $0, in: learningLibrary) }
        if !loose.isEmpty { titles.append("ملاحظات غير مصنّفة") }
        let picked = try await assistant.pickTopics(for: question, titles: titles)
        var ids: Set<UUID> = []
        for index in picked {
            let entries = index < topics.count
                ? LearningLogic.entries(inTopic: topics[index].id, from: learnings, library: learningLibrary)
                : loose
            ids.formUnion(entries.map(\.id))
        }
        let chosen = learnings.filter { ids.contains($0.id) }
        return Array(LearningLogic.sorted(chosen.isEmpty ? learnings : chosen).prefix(LearningLogic.questionEntryLimit))
    }

    /// يكتب شرحًا أو منشورًا أو خطوات من ملاحظات مختارة، ويحفظها كمسودة منفصلة.
    func createLearningDraft(_ request: LearningDraftRequest) async -> LearningDraft? {
        let entries = Array(LearningLogic.sorted(request.entries).prefix(LearningLogic.questionEntryLimit))
        guard !entries.isEmpty, beginLearningActivity(.writing(request.kind)) else { return nil }
        defer { learningActivity = nil }
        do {
            let assistant = learningAssistant
            var language = LearningPostLanguage.arabic
            let title: String
            let body: String
            switch request.kind {
            case .article:
                let options = request.options ?? learningPostOptions
                language = options.language
                let text = try await assistant.writeArticle(topic: request.topicTitle, entries: entries, options: options)
                (title, body) = (text.title, text.body)
            case .apply:
                let steps = try await assistant.applySteps(topic: request.topicTitle, entries: entries)
                (title, body) = (steps.title, LearningLogic.numberedSteps(steps.steps))
            case .deepDive, .answer:
                let text = try await assistant.deepDive(topic: request.topicTitle, entries: entries)
                (title, body) = (text.title, text.body)
            }
            guard !body.isEmpty else { throw PlannerAssistantError.invalidResponse(settings.provider) }
            let draft = LearningDraft(
                kind: request.kind,
                topicID: request.topicID,
                title: title.isEmpty ? request.topicTitle : title,
                body: body,
                sourceEntryIDs: entries.map(\.id),
                language: language.rawValue
            )
            addLearningDraft(draft)
            return draft
        } catch {
            learningMessage = error.localizedDescription
            return nil
        }
    }

    /// «أعد الصياغة»: الصياغة الجديدة تُحفظ بجانب الحالية حتى يُختار بينهما.
    func rewriteLearningDraft(_ draftID: UUID, options: LearningPostOptions) async {
        guard let draft = learningDrafts.first(where: { $0.id == draftID }),
              beginLearningActivity(.rewriting) else { return }
        defer { learningActivity = nil }
        let sources = Set(draft.sourceEntryIDs)
        let topicTitle = draft.topicID
            .flatMap { id in learningLibrary.topics.first { $0.id == id }?.title } ?? draft.title
        do {
            let text = try await learningAssistant.writeArticle(
                topic: topicTitle,
                entries: LearningLogic.sorted(learnings.filter { sources.contains($0.id) }),
                options: options,
                previous: draft.body
            )
            guard !text.body.isEmpty else { throw PlannerAssistantError.invalidResponse(settings.provider) }
            updateLearningDraft(draftID) { draft in
                draft.alternativeTitle = text.title
                draft.alternativeBody = text.body
            }
        } catch {
            learningMessage = error.localizedDescription
        }
    }

    /// آخر اختيارات المنشور المحفوظة في الإعدادات.
    var learningPostOptions: LearningPostOptions {
        LearningPostOptions(
            length: LearningPostLength(rawValue: settings.learningPostLength) ?? .medium,
            style: LearningPostStyle(rawValue: settings.learningPostStyle) ?? .educational,
            language: LearningPostLanguage(rawValue: settings.learningArticleLanguage) ?? .arabic,
            voice: settings.learningWritingVoice
        )
    }

    func rememberPostOptions(_ options: LearningPostOptions) {
        var newSettings = settings
        newSettings.learningPostLength = options.length.rawValue
        newSettings.learningPostStyle = options.style.rawValue
        newSettings.learningArticleLanguage = options.language.rawValue
        updateSettings(newSettings)
    }

    // MARK: - مسودات «تعلّمت اليوم»

    func addLearningDraft(_ draft: LearningDraft) {
        learningDrafts.append(draft)
        persistLearningDrafts()
    }

    func updateLearningDraft(_ draftID: UUID, change: (inout LearningDraft) -> Void) {
        guard let index = learningDrafts.firstIndex(where: { $0.id == draftID }) else { return }
        var draft = learningDrafts[index]
        change(&draft)
        guard draft != learningDrafts[index] else { return }
        draft.updatedAt = .now
        learningDrafts[index] = draft
        persistLearningDrafts()
    }

    /// الحذف لا يحدث إلا بطلب صريح مع تأكيد.
    func deleteLearningDraft(_ draftID: UUID) {
        learningDrafts.removeAll { $0.id == draftID }
        persistLearningDrafts()
    }

    private func persistLearningDrafts() {
        PlannerStorage.saveLearningDrafts(learningDrafts)
        scheduleBookUpdate()
    }

    /// يحفظ المسودة ملفًا نصيًا في مجلد الكتاب، ولا يستبدل ملفًا موجودًا.
    func exportLearningDraft(_ draft: LearningDraft) -> URL? {
        guard let folder = bookFolderURL else {
            learningMessage = "يلزم اختيار مجلد الكتاب من الإعدادات أولًا."
            return nil
        }
        do {
            return try LearningBook.export(draft, to: folder)
        } catch {
            learningMessage = error.localizedDescription
            return nil
        }
    }

    /// يضيف خطة «كيف أطبّقه» مهمةً بعد التأكيد. الخطوات تدخل خطوات فرعية بلا تواريخ.
    func addTask(fromSteps steps: [String], title: String, deadline: Date, listID: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        appendTask(
            PlannerTask(
                title: cleanTitle,
                deadline: deadline,
                category: .personal,
                notes: "",
                subtasks: steps.map { PlannerSubtask(title: $0) }
            ),
            toList: listID
        )
        persist()
    }

    // MARK: - «كتابي»

    var bookFolderURL: URL? {
        guard settings.learningBookEnabled, let path = settings.learningBookFolderPath, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// ملف الكتاب إن كان مبنيًا.
    var bookFileURL: URL? {
        guard let url = bookFolderURL?.appendingPathComponent(LearningBook.htmlName),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// يحدّث الكتاب بعد ثانيتين من آخر تغيير، خارج الخيط الرئيسي وبلا نموذج.
    func scheduleBookUpdate(after delay: Duration = .seconds(2)) {
        bookTask?.cancel()
        guard settings.learningEnabled, bookFolderURL != nil else { return }
        bookTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await rebuildBook()
        }
    }

    func rebuildBook() async {
        guard let folder = bookFolderURL else { return }
        let input = LearningBookInput(entries: learnings, library: learningLibrary, drafts: learningDrafts, theme: theme)
        let dataFiles = PlannerStorage.learningFileURLs
        // كتابة واحدة في كل مرة، حتى لا تسبق نسخةٌ أقدم نسخةً أحدث.
        let previous = bookWriteTask
        let write = Task.detached(priority: .utility) { () -> String? in
            _ = await previous?.value
            do {
                try LearningBook.write(input, to: folder, dataFiles: dataFiles)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        bookWriteTask = write
        let failure = await write.value
        if bookMessage != failure { bookMessage = failure }
    }

    // MARK: - «اطلب»

    /// يفهم طلبًا مكتوبًا بجملة عادية ويعيد مسودة تُعرض للتأكيد. لا يضيف شيئًا بنفسه.
    func draftRequest(_ text: String) async -> SmartRequestDraft? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isPlanning else { return nil }
        refreshAssistantAvailability()
        guard isConnected else {
            connectionMessage = PlannerAssistantError.unavailable(settings.provider).errorDescription
            return nil
        }
        isPlanning = true
        connectionMessage = nil
        defer { isPlanning = false }
        let now = Date()
        let requestLists = visibleLists
        do {
            let provider = settings.provider
            let request = try await PlannerAssistant(provider: provider, model: settings.model(for: provider))
                .understandRequest(clean, date: now, lists: requestLists)
            return makeDraft(from: request, text: clean, now: now, lists: requestLists)
        } catch {
            connectionMessage = error.localizedDescription
            return nil
        }
    }

    /// يحوّل ما فهمه النموذج إلى مسودة. التواريخ النسبية («بعد ٦ أشهر») تُحسب هنا بدقة لا في النموذج.
    private func makeDraft(from request: AIRequest, text: String, now: Date, lists: [TaskList]) -> SmartRequestDraft {
        let calendar = PlannerCalendar.current
        let today = calendar.startOfDay(for: now)
        var day: Date?
        var timeMinutes = request.time.flatMap(Self.minutes(fromTime:))

        switch request.whenType {
        case "relative":
            let amount = max(0, request.amount ?? 0)
            switch request.unit {
            case "minute", "hour":
                let component: Calendar.Component = request.unit == "minute" ? .minute : .hour
                if let exact = calendar.date(byAdding: component, value: amount, to: now) {
                    day = calendar.startOfDay(for: exact)
                    let parts = calendar.dateComponents([.hour, .minute], from: exact)
                    timeMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                }
            case "day":
                day = calendar.date(byAdding: .day, value: amount, to: today)
            case "week":
                day = calendar.date(byAdding: .day, value: amount * 7, to: today)
            case "month":
                day = calendar.date(byAdding: .month, value: amount, to: today)
            case "year":
                day = calendar.date(byAdding: .year, value: amount, to: today)
            default:
                day = nil
            }
        case "date":
            day = request.date.flatMap(PlannerStorage.date(fromKey:))
        default:
            day = nil
        }

        let kind: SmartRequestKind
        switch request.kind {
        case "appointment": kind = .appointment
        case "reminder": kind = .reminder
        default: kind = .task
        }
        let baseDay = day ?? calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let date = calendar.date(byAdding: .minute, value: timeMinutes ?? settings.reminderTimeMinutes, to: baseDay) ?? baseDay
        let reminders = makeReminders(request.reminders).map { reminder -> TaskReminder in
            var manual = reminder
            manual.fromNotes = false
            return manual
        }

        return SmartRequestDraft(
            originalText: text,
            kind: kind,
            title: cleanedAssistantText(request.title),
            notes: cleanedAssistantText(request.notes),
            // رقم غير معروف: أول قائمة. والاختيار قابل للتعديل في بطاقة التأكيد.
            listID: lists.indices.contains(request.list - 1)
                ? lists[request.list - 1].id
                : (lists.first?.id ?? TaskCategory.personal.rawValue),
            priority: TaskPriority(rawValue: request.priority ?? "") ?? .normal,
            date: date,
            dateWasGiven: day != nil,
            hasTime: timeMinutes != nil || kind == .appointment,
            durationMinutes: request.durationMinutes.map { min(max($0, 5), 24 * 60) } ?? 60,
            reminders: reminders,
            question: request.kind == "unclear" ? (request.question.map { cleanedAssistantText($0) } ?? "لم يتضح الطلب، يرجى مراجعة التفاصيل.") : nil
        )
    }

    /// يضيف المسودة بعد تأكيد المستخدمة، ويعيد رسالة قصيرة بما أُضيف.
    @discardableResult
    func add(_ draft: SmartRequestDraft) -> String? {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let calendar = PlannerCalendar.current
        let dayText = PlannerCalendar.text(for: draft.date, format: "EEEE d MMMM yyyy")

        if draft.kind == .appointment {
            addAppointment(
                title: title,
                start: draft.date,
                durationMinutes: draft.durationMinutes,
                notes: draft.notes,
                recurrence: .none
            )
            guard calendarMessage == nil else { return nil }
            return "أُضيف الموعد «\(title)» إلى التقويم: \(dayText)، \(PlannerCalendar.text(for: draft.date, format: "h:mm a"))."
        }

        var reminders = draft.reminders
        if draft.kind == .reminder {
            // التذكير الأساسي: في الساعة المحددة، أو في «وقت التذكيرات اليومية» يوم الموعد.
            if draft.hasTime {
                let formatter = DateFormatter()
                formatter.calendar = calendar
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = .current
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                reminders.insert(
                    TaskReminder(
                        label: "في الموعد، \(PlannerCalendar.text(for: draft.date, format: "h:mm a"))",
                        minutesBeforeDeadline: nil,
                        dateTime: formatter.string(from: draft.date),
                        fromNotes: false
                    ),
                    at: 0
                )
            } else {
                reminders.insert(
                    TaskReminder(label: "عند الموعد", minutesBeforeDeadline: 0, dateTime: nil, fromNotes: false),
                    at: 0
                )
            }
        }
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        appendTask(
            PlannerTask(
                title: title,
                deadline: draft.date,
                category: .personal,
                notes: notes,
                reminders: reminders,
                // ما فُهم من الطلب لا يُرسل للنموذج مرة أخرى.
                interpretedNotes: notes,
                priority: draft.priority
            ),
            toList: draft.listID
        )
        persist()

        var message = draft.kind == .reminder
            ? "أُضيف التذكير «\(title)» ليوم \(dayText)."
            : "أُضيفت المهمة «\(title)» وموعدها \(dayText)."
        if let appear = listAppearanceDay(forDeadline: draft.date, relativeTo: .now) {
            message += " تظهر في قائمتك من \(PlannerCalendar.text(for: appear, format: "d MMMM"))، وتراها الآن في التقويم الشهري."
        }
        return message
    }

    // MARK: - التقويم الشهري والسجل

    /// المهام الرئيسية التي يحل موعدها النهائي في هذا اليوم (المنجزة وغير المنجزة).
    func deadlines(on date: Date) -> [PlannerTask] {
        deadlineIndex[PlannerStorage.dateKey(for: date)] ?? []
    }

    func achievements(in month: Date) -> [PlannerAchievement] {
        let calendar = PlannerCalendar.current
        return storedAchievements
            .filter { calendar.isDate($0.completedAt, equalTo: month, toGranularity: .month) }
            .sorted { $0.completedAt < $1.completedAt }
    }

    /// السنوات المتاحة لتصفح السجل: من أقدم مهمة أو إنجاز حتى السنة القادمة.
    var historyYears: [Int] {
        let calendar = PlannerCalendar.current
        let currentYear = calendar.component(.year, from: .now)
        let knownDates = storedAchievements.map(\.completedAt)
            + tasks.map(\.deadline)
            + tasks.compactMap(\.createdAt)
        let earliestYear = knownDates.map { calendar.component(.year, from: $0) }.min() ?? currentYear
        return Array(min(earliestYear, currentYear)...(currentYear + 1))
    }

    // MARK: - المساعد الذكي

    /// المهام التي تحتوي تفاصيل لم تُقرأ بعد. المهمة بلا تفاصيل لا تُرسل
    /// للنموذج أبدًا وتبقى في القائمة كما هي دون تقسيم.
    var tasksNeedingInterpretation: [PlannerTask] {
        pendingTasks.filter(\.needsInterpretation)
    }

    /// ملخص اليوم والتشجيع يظهران فقط إن كانا من تخطيط اليوم نفسه.
    var todaysPlan: DailyPlan? {
        guard let dailyPlan, PlannerCalendar.current.isDateInToday(dailyPlan.generatedAt) else { return nil }
        return dailyPlan
    }

    /// يقرأ تفاصيل المهام الجديدة أو المعدّلة فقط. لا يولّد خطوات من عنده.
    func refreshPlan() async {
        let targets = tasksNeedingInterpretation
        guard !targets.isEmpty else {
            connectionMessage = "لا توجد تفاصيل جديدة تحتاج تنظيمًا."
            return
        }
        await runAssistant(for: targets, mode: .interpretNotes)
    }

    /// يطلب اقتراح خطوات لمهمة واحدة. الاقتراحات لا تُضاف إلا بالموافقة.
    func suggestSteps(for task: PlannerTask) async {
        guard let currentTask = self.task(withID: task.id), !currentTask.isDone else { return }
        await runAssistant(for: [currentTask], mode: .suggestSteps)
    }

    /// عند الفتح: تُقرأ فقط تفاصيل المهام التي لم تُقرأ بعد، حتى لا يُستهلك اشتراكك دون حاجة.
    func refreshPlanIfNeeded() async {
        guard isConnected, !tasksNeedingInterpretation.isEmpty else { return }
        await refreshPlan()
    }

    func acceptSuggestion(_ suggestionID: UUID, in taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }),
              let suggestion = tasks[index].suggestedSubtasks.first(where: { $0.id == suggestionID }) else { return }
        tasks[index].suggestedSubtasks.removeAll { $0.id == suggestionID }
        tasks[index].subtasks.append(suggestion)
        persist()
    }

    func acceptAllSuggestions(in taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].subtasks.append(contentsOf: tasks[index].suggestedSubtasks)
        tasks[index].suggestedSubtasks = []
        persist()
    }

    func dismissSuggestion(_ suggestionID: UUID, in taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].suggestedSubtasks.removeAll { $0.id == suggestionID }
        persist()
    }

    func dismissAllSuggestions(in taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[index].suggestedSubtasks = []
        persist()
    }

    private func runAssistant(for targets: [PlannerTask], mode: PlannerAIMode) async {
        guard isConnected else {
            connectionMessage = PlannerAssistantError.unavailable(settings.provider).errorDescription
            return
        }
        guard !targets.isEmpty, !isPlanning else { return }

        isPlanning = true
        connectionMessage = nil
        let succeeded = await performAssistantRun(for: targets, mode: mode)
        isPlanning = false

        // مهام أُضيفت أو عُدّلت تفاصيلها أثناء الانتظار: جولة واحدة إضافية.
        let pendingAfterRun = tasksNeedingInterpretation
        if succeeded, !pendingAfterRun.isEmpty {
            isPlanning = true
            await performAssistantRun(for: pendingAfterRun, mode: .interpretNotes)
            isPlanning = false
        }
    }

    @discardableResult
    private func performAssistantRun(for targets: [PlannerTask], mode: PlannerAIMode) async -> Bool {
        let targetIDs = Set(targets.map(\.id))
        // نص التفاصيل المُرسل لكل مهمة، لنعرف لاحقًا إن تغيّر أثناء الانتظار.
        let sentNotes = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0.trimmedNotes) })
        do {
            let provider = settings.provider
            let result = try await PlannerAssistant(provider: provider, model: settings.model(for: provider)).interpret(
                tasks: targets,
                mode: mode,
                date: .now
            )
            for interpretation in result.tasks {
                guard let taskID = UUID(uuidString: interpretation.taskID),
                      targetIDs.contains(taskID),
                      let index = tasks.firstIndex(where: { $0.id == taskID }),
                      !tasks[index].isDone else { continue }
                apply(interpretation, to: index, mode: mode, sentNotes: sentNotes[taskID] ?? "")
            }
            // مهمة أغفلها النموذج: نعدّها مقروءة حتى لا تُرسل في كل مرة.
            if mode == .interpretNotes {
                for (taskID, notes) in sentNotes {
                    guard let index = tasks.firstIndex(where: { $0.id == taskID }),
                          tasks[index].trimmedNotes == notes,
                          tasks[index].interpretedNotes != notes else { continue }
                    tasks[index].interpretedNotes = notes
                }
            }
            let summaryPlan = DailyPlan(
                date: result.date,
                overview: cleanedAssistantText(result.overview),
                // نُبقي أي خطوات قديمة لم يُعثر على مهمتها الأم كسجل، دون عرضها.
                schedule: dailyPlan?.schedule ?? [],
                encouragement: cleanedAssistantText(result.encouragement),
                generatedAt: result.generatedAt
            )
            dailyPlan = summaryPlan
            PlannerStorage.saveDailyPlan(summaryPlan)
            persist()
            connectionMessage = mode == .suggestSteps
                ? "جهّزت اقتراحات تظهر تحت المهمة بانتظار موافقتك."
                : "نُظّمت التفاصيل كما طُلب."
            return true
        } catch {
            connectionMessage = error.localizedDescription
            return false
        }
    }

    private func apply(_ interpretation: TaskInterpretation, to index: Int, mode: PlannerAIMode, sentNotes: String) {
        // التاريخ يُقبل كما ورد في التعليمات إن كانت صيغته صحيحة، دون تعديل.
        func validDate(_ key: String?) -> String? {
            guard let key, PlannerStorage.date(fromKey: key) != nil else { return nil }
            return key
        }
        func makeSubtask(_ step: AIStep) -> PlannerSubtask {
            let date = validDate(step.scheduledDate)
            return PlannerSubtask(
                title: cleanedAssistantText(step.title),
                note: cleanedAssistantText(step.note),
                estimatedMinutes: step.estimatedMinutes,
                scheduledDate: date,
                dueMinutes: date == nil ? nil : step.dueTime.flatMap(Self.minutes(fromTime:)),
                reminders: makeReminders(step.reminders)
            )
        }

        // الخطوات المستخرجة سابقًا: نحتفظ بإعداداتها اليدوية (الموعد والتنبيهات) إن عادت بالعنوان نفسه.
        var previousSteps: [String: PlannerSubtask] = [:]
        if mode == .interpretNotes {
            for step in tasks[index].subtasks where step.fromNotes && !step.isDone {
                previousSteps[normalizedTitle(step.title)] = step
            }
            // التفاصيل هي المرجع: نستبدل الخطوات المستخرجة سابقًا ولم تُنجز بعد،
            // ونُبقي المنجزة واليدوية والمقبولة من الاقتراحات.
            tasks[index].subtasks.removeAll { $0.fromNotes && !$0.isDone }
        }

        // لا نكرر خطوة موجودة (بالعنوان) سواء كانت خطوة أو اقتراحًا.
        var knownTitles = Set((tasks[index].subtasks + tasks[index].suggestedSubtasks).map { normalizedTitle($0.title) })

        if mode == .interpretNotes {
            for step in interpretation.subtasks {
                var subtask = makeSubtask(step)
                subtask.fromNotes = true
                if let previous = previousSteps[normalizedTitle(subtask.title)] {
                    if subtask.scheduledDate == nil {
                        subtask.scheduledDate = previous.scheduledDate
                        subtask.dueMinutes = previous.dueMinutes
                    }
                    subtask.reminders += previous.reminders.filter { !$0.fromNotes }
                }
                guard !subtask.title.isEmpty, knownTitles.insert(normalizedTitle(subtask.title)).inserted else { continue }
                tasks[index].subtasks.append(subtask)
            }
            let planning = TaskPlanningPreferences(
                effortMinutes: interpretation.planning.effortMinutes,
                minSessionMinutes: interpretation.planning.minSessionMinutes,
                spreadOverDays: interpretation.planning.spreadOverDays,
                earliestStart: validDate(interpretation.planning.earliestStart)
            )
            if tasks[index].planning != (planning.isEmpty ? nil : planning) {
                tasks[index].startReminderDateKey = nil
            }
            tasks[index].planning = planning.isEmpty ? nil : planning
            if let priority = interpretation.planning.priority.flatMap(TaskPriority.init(rawValue:)) {
                tasks[index].priority = priority
            }
            if let recurrence = interpretation.planning.recurrence.flatMap(TaskRecurrence.init(rawValue:)) {
                tasks[index].recurrence = recurrence
            }
            // تذكيرات التفاصيل تُستبدل، والتذكيرات التي أضافتها المستخدمة بنفسها تبقى.
            tasks[index].reminders = tasks[index].reminders.filter { !$0.fromNotes }
                + makeReminders(interpretation.reminders)
            // إن عُدّلت التفاصيل أثناء الانتظار تبقى بحاجة لقراءة جديدة.
            tasks[index].interpretedNotes = sentNotes
        }

        // عند إعادة قراءة تفاصيل مُعدّلة لا نُعيد اقتراحات سبق تجاهلها؛
        // الاقتراحات الجديدة تأتي بطلب «اقتراح خطوات».
        // الاقتراحات لا تُقبل إلا بطلب «اقتراح خطوات».
        guard mode == .suggestSteps else { return }
        for step in interpretation.suggestions {
            // الاقتراحات بلا يوم ولا مدة؛ تُضاف كما هي فقط بعد الموافقة.
            var suggestion = makeSubtask(step)
            suggestion.scheduledDate = nil
            suggestion.estimatedMinutes = nil
            suggestion.dueMinutes = nil
            suggestion.reminders = []
            guard !suggestion.title.isEmpty, knownTitles.insert(normalizedTitle(suggestion.title)).inserted else { continue }
            tasks[index].suggestedSubtasks.append(suggestion)
        }
    }

    private func makeReminders(_ items: [AIReminder]) -> [TaskReminder] {
        items.compactMap { item in
            let dateTime = item.dateTime.flatMap { self.validReminderDateTime($0) }
            guard item.minutesBeforeDeadline != nil || dateTime != nil else { return nil }
            return TaskReminder(
                label: cleanedAssistantText(item.label),
                minutesBeforeDeadline: dateTime == nil ? item.minutesBeforeDeadline : nil,
                dateTime: dateTime,
                fromNotes: true
            )
        }
    }

    /// "HH:mm" → دقائق من منتصف الليل.
    nonisolated static func minutes(fromTime text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// نص المساعد بلا شرطات طويلة (لا تُستخدم في العربية).
    private func cleanedAssistantText(_ text: String) -> String {
        text.replacingOccurrences(of: " — ", with: "، ")
            .replacingOccurrences(of: " – ", with: "، ")
            .replacingOccurrences(of: "—", with: "، ")
            .replacingOccurrences(of: "–", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedTitle(_ title: String) -> String {
        title.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// يقبل فقط الصيغة yyyy-MM-dd HH:mm للتذكير بوقت محدد.
    private func validReminderDateTime(_ text: String) -> String? {
        let formatter = DateFormatter()
        formatter.calendar = PlannerCalendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        return formatter.date(from: text) == nil ? nil : text
    }

    /// المهام التي قُسّمت قبل هذا التحديث تُعدّ مقروءة، فلا تُعالج من جديد.
    private func markExistingBreakdownsAsInterpreted() {
        var changed = false
        for index in tasks.indices where tasks[index].interpretedNotes == nil && !tasks[index].subtasks.isEmpty {
            tasks[index].interpretedNotes = tasks[index].trimmedNotes
            changed = true
        }
        if changed { PlannerStorage.saveTasks(tasks) }
    }

    // MARK: - الحفظ والتوافق

    private func persist(syncReminders: Bool = true) {
        PlannerStorage.saveTasks(tasks)
        recompute()
        if syncReminders { scheduleReminderSync() }
    }

    /// ترحيل الخطوات القديمة: كانت محفوظة في خطة واحدة مشتركة ومربوطة
    /// بمهامها بنص فقط. ننقل كل خطوة إلى داخل مهمتها الأم مع حالة تأشيرها،
    /// بعد نسخة احتياطية من الملفات القديمة.
    ///
    /// الترحيل آمن عند التكرار: لا تُضاف خطوة موجودة مسبقًا (اليوم والعنوان نفسهما).
    /// والخطوات التي لم يعد لمهمتها الأم وجود تبقى في ملف الخطة كما هي ولا تُحذف.
    private func migrateLegacyPlanIntoSubtasks() {
        guard let legacyPlan = dailyPlan, !legacyPlan.schedule.isEmpty else { return }
        PlannerStorage.backupBeforeSubtaskMigration()
        let completedSteps = PlannerStorage.loadCompletedSteps()

        var seenStepIDs = Set<String>()
        var unmatchedSteps: [PlannedTask] = []
        var migratedCount = 0
        for step in legacyPlan.schedule.sorted(by: { $0.scheduledDate < $1.scheduledDate }) {
            guard seenStepIDs.insert(step.id).inserted else { continue }
            guard let index = tasks.firstIndex(where: { $0.id.uuidString == step.taskID }) else {
                unmatchedSteps.append(step)
                continue
            }
            let alreadyMigrated = tasks[index].subtasks.contains {
                $0.scheduledDate == step.scheduledDate && $0.title == step.title
            }
            guard !alreadyMigrated else { continue }
            migratedCount += 1
            let completedAt = completedSteps[step.id]
            tasks[index].subtasks.append(
                PlannerSubtask(
                    title: step.title,
                    note: step.note,
                    estimatedMinutes: step.estimatedMinutes,
                    scheduledDate: step.scheduledDate,
                    isDone: completedAt != nil,
                    completedAt: completedAt
                )
            )
        }

        // لا نفرّغ الخطة القديمة إلا بعد التأكد من حفظ المهام بنجاح.
        if migratedCount > 0 {
            guard PlannerStorage.saveTasks(tasks) else { return }
        }
        guard unmatchedSteps.count != legacyPlan.schedule.count else { return }
        let migratedPlan = DailyPlan(
            date: legacyPlan.date,
            overview: legacyPlan.overview,
            schedule: unmatchedSteps,
            encouragement: legacyPlan.encouragement,
            generatedAt: legacyPlan.generatedAt
        )
        dailyPlan = migratedPlan
        PlannerStorage.saveDailyPlan(migratedPlan)
    }

    private func restoreStoredAchievements() {
        for task in tasks { syncAchievement(for: task) }
    }

    private func syncAchievement(for task: PlannerTask) {
        let taskID = task.id.uuidString
        let existingAchievement = storedAchievements.first { $0.taskID == taskID }
        let currentAchievement = task.isDone ? task.completedAt.map {
            PlannerAchievement(taskID: taskID, title: task.title, completedAt: $0)
        } : nil
        guard existingAchievement != currentAchievement else { return }

        storedAchievements.removeAll { $0.taskID == taskID }
        if task.isDone, let currentAchievement { storedAchievements.append(currentAchievement) }
        PlannerStorage.saveAchievements(storedAchievements)
    }

    private func removeAchievement(taskID: String) {
        let previousCount = storedAchievements.count
        storedAchievements.removeAll { $0.taskID == taskID }
        if storedAchievements.count != previousCount {
            PlannerStorage.saveAchievements(storedAchievements)
        }
    }

    private func restoreMissingCompletionDates() {
        var changed = false
        for index in tasks.indices where tasks[index].isDone && tasks[index].completedAt == nil {
            tasks[index].completedAt = tasks[index].subtasks.compactMap(\.completedAt).max() ?? .now
            changed = true
        }
        if changed { persist() }
    }
}
