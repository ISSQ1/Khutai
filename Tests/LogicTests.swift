import Foundation

// اختبارات منطق خُطاي. تعمل على مجلد مؤقت يحدده ./test.sh ولا تلمس البيانات الحقيقية.

@main
struct LogicTests {
    nonisolated(unsafe) static var passed = 0
    nonisolated(unsafe) static var failures: [String] = []

    static func check(_ condition: Bool, _ name: String, line: Int = #line) {
        if condition {
            passed += 1
            print("  ✅ \(name)")
        } else {
            failures.append("\(name) (سطر \(line))")
            print("  ❌ \(name) (سطر \(line))")
        }
    }

    static var home: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KHUTAI_TEST_HOME"]!) }
    static var dataFolder: URL { home.appendingPathComponent("Library/Application Support/KhutayPlanner") }

    static func writeData(_ name: String, _ text: String) {
        try? FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: dataFolder.appendingPathComponent(name))
    }

    static func readData(_ name: String) -> Data? {
        try? Data(contentsOf: dataFolder.appendingPathComponent(name))
    }

    static func entry(_ text: String, day: String, at seconds: TimeInterval = 0) -> LearningEntry {
        LearningEntry(text: text, dayKey: day, createdAt: Date(timeIntervalSince1970: 1_790_000_000 + seconds))
    }

    static func day(_ key: String) -> Date { PlannerStorage.date(fromKey: key)! }

    static func main() {
        guard home.path.contains("khutai-tests") else { fatalError("مجلد الاختبار غير صحيح") }
        print("بيانات الإصدار 2.2"); oldDataFiles()
        print("الأقسام والتصنيف"); classification()
        print("بطاقة المراجعة والتراجع"); proposals()
        print("إدارة الأقسام"); topicEditing()
        print("المراجعة و«مما تعلّمت»"); review()
        print("كتابي"); book()
        print("نصوص ومساعدات"); texts()
        print("قوائم المهام"); taskLists()
        print("جدولة المهام"); scheduling()
        print("\nنجح \(passed)، وفشل \(failures.count).")
        failures.forEach { print("  ❌ \($0)") }
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: - توافق البيانات

    static let oldTasks = """
    [{"id":"11111111-1111-1111-1111-111111111111","title":"تجهيز العرض","deadline":800000000,"durationMinutes":0,"category":"work","isDone":false,"notes":"نص — كما هو","createdAt":790000000,"subtasks":[{"id":"22222222-2222-2222-2222-222222222222","title":"خطوة","note":"","isDone":true,"fromNotes":false,"reminders":[]}],"suggestedSubtasks":[],"reminders":[{"id":"33333333-3333-3333-3333-333333333333","label":"قبل الموعد بيوم","minutesBeforeDeadline":1440,"fromNotes":false}],"priority":"high","recurrence":"none"},
    {"id":"44444444-4444-4444-4444-444444444444","title":"مهمة قديمة جدًا","deadline":700000000,"category":"personal","isDone":true,"completedAt":700000100}]
    """
    static let oldLearnings = """
    [{"id":"55555555-5555-5555-5555-555555555555","text":"MCP يربط النموذج بالأدوات <b>&\\nسطر ثانٍ","dayKey":"2026-12-01","createdAt":800000000},
    {"id":"66666666-6666-6666-6666-666666666666","text":"  مسافات — وشرطة  ","dayKey":"2026-12-02","createdAt":800086400,"updatedAt":800090000}]
    """
    static let oldSettings = """
    {"provider":"claude","learningEnabled":true,"learningReminderEnabled":false,"learningReminderMinutes":1200,"hideFarTasks":false,"farTaskLeadDays":14,"workCapacityMinutes":240,"notificationSound":false}
    """

    static func oldDataFiles() {
        writeData("tasks.json", oldTasks)
        writeData("learnings.json", oldLearnings)
        writeData("settings.json", oldSettings)

        let tasks = PlannerStorage.loadTasks()
        check(tasks.count == 2, "كل المهام القديمة تُقرأ")
        check(tasks.first?.subtasks.first?.isDone == true && tasks.first?.reminders.count == 1, "خطوات المهمة وتنبيهاتها كما هي")
        let settings = PlannerStorage.loadSettings()
        check(settings.provider == .claude && settings.learningReminderMinutes == 1200 && settings.farTaskLeadDays == 14
              && settings.workCapacityMinutes == 240 && !settings.notificationSound && !settings.learningReminderEnabled,
              "الإعدادات القديمة تبقى كما هي")
        check(settings.learningAutoClassify && !settings.learningBookEnabled && settings.learningBookFolderPath == nil
              && settings.learningMonthlyReviewEnabled && !settings.learningRecallEnabled && settings.learningRecallMinutes == 600,
              "الإعدادات الجديدة بقيمها الافتراضية")
        let entries = PlannerStorage.loadLearnings()
        check(entries.count == 2, "كل الملاحظات القديمة تُقرأ")
        check(PlannerStorage.loadLearningLibrary() == LearningLibrary() && PlannerStorage.loadLearningDrafts().isEmpty, "بلا ملفات جديدة: لا أقسام ولا مسودات")

        PlannerStorage.saveTasks(tasks)
        PlannerStorage.saveLearnings(entries)
        PlannerStorage.saveSettings(settings)
        check(PlannerStorage.loadTasks() == tasks, "الحفظ ثم القراءة لا يغيّران أي مهمة")
        check(readData("tasks.json").map { !String(decoding: $0, as: UTF8.self).contains("listID") } == true, "المهام القديمة تُحفظ بلا أي حقل جديد")
        check(PlannerStorage.loadLists() == nil, "بلا ملف قوائم: القائمتان الأصليتان")
        check(PlannerStorage.loadTasks().first?.notes == "نص — كما هو", "نص المهمة مطابق حرفيًا")
        check(PlannerStorage.loadLearnings() == entries
              && entries[0].text == "MCP يربط النموذج بالأدوات <b>&\nسطر ثانٍ" && entries[1].text == "  مسافات — وشرطة  ",
              "نصوص الملاحظات مطابقة حرفيًا")
        check(PlannerStorage.loadSettings() == settings, "الإعدادات تُحفظ وتُقرأ كاملة")

        // ملف جانبي تالف: تُحفظ نسخة منه قبل أي كتابة.
        writeData("learning-topics.json", "{\"topics\": \"تالف\"}")
        check(PlannerStorage.loadLearningLibrary() == LearningLibrary(), "ملف أقسام تالف لا يوقف التطبيق")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dataFolder.path)) ?? []
        check(files.contains { $0.hasPrefix("learning-topics.unreadable-") }, "نسخة من الملف التالف محفوظة")

        // «البدء من جديد» لا يمسح «تعلّمت اليوم».
        var library = LearningLibrary()
        LearningLogic.findOrCreateTopic(named: "قسم", parentID: nil, isSuggested: false, in: &library)
        PlannerStorage.saveLearningLibrary(library)
        PlannerStorage.saveLearningDrafts([LearningDraft(kind: .article, title: "عنوان", body: "نص")])
        PlannerStorage.resetAllTaskData()
        check(PlannerStorage.loadTasks().isEmpty, "البدء من جديد يمسح المهام")
        check(PlannerStorage.loadLearnings() == entries && PlannerStorage.loadLearningLibrary() == library
              && PlannerStorage.loadLearningDrafts().count == 1, "البدء من جديد يُبقي الملاحظات والأقسام والمسودات")
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: PlannerStorage.backupsDirectoryURL.path)) ?? []
        check(backups.contains { $0.hasPrefix("before-reset") }, "نسخة احتياطية قبل المسح")
    }

    // MARK: - الأقسام

    static func classification() {
        let a = entry("وكيل يخطط", day: "2026-12-01"), b = entry("ذاكرة الوكيل", day: "2026-12-02"), c = entry("نوم", day: "2026-12-03")
        let entries = [a, b, c]
        let sent = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.text) })
        var library = LearningLibrary()
        PlannerStorage.saveLearnings(entries)
        let fileBefore = readData("learnings.json")

        let count = LearningLogic.apply([
            ClassifiedLearning(entryID: a.id, main: "Agentic AI", sub: "التخطيط"),
            ClassifiedLearning(entryID: b.id, main: "agentic  ai ", sub: "الذاكرة"),
            ClassifiedLearning(entryID: UUID(), main: "غريب", sub: nil),
            ClassifiedLearning(entryID: c.id, main: "الصحة", sub: "الصحة")
        ], sentTexts: sent, entries: entries, to: &library)
        PlannerStorage.saveLearningLibrary(library)

        check(count == 3, "معرّف غير معروف يُتجاهل")
        check(LearningLogic.mainTopics(in: library).map(\.title) == ["Agentic AI", "الصحة"], "لا يتكرر القسم باختلاف مسافة أو حالة أحرف")
        check(LearningLogic.path(of: LearningLogic.topic(of: b, in: library)!, in: library) == "Agentic AI ‹ الذاكرة", "الملاحظة في قسمها الفرعي")
        check(LearningLogic.topic(of: c, in: library)?.parentID == nil, "فرعي باسم الرئيسي نفسه لا يُنشأ")
        check(readData("learnings.json") == fileBefore, "ملف الملاحظات لم يتغير فيه حرف بعد التصنيف")

        let health = LearningLogic.topic(of: c, in: library)!
        LearningLogic.assignManually(a, to: health.id, in: &library)
        LearningLogic.apply([ClassifiedLearning(entryID: a.id, main: "آخر", sub: nil)], sentTexts: sent, entries: entries, to: &library)
        check(LearningLogic.topic(of: a, in: library)?.id == health.id, "الاختيار اليدوي لا يغيّره النموذج")
        check(!library.topics.contains { $0.title == "آخر" }, "ولا يُنشأ قسم لتصنيف متجاهَل")

        library.assignments[b.id.uuidString]?.topicID = UUID()
        check(LearningLogic.unclassified(entries, in: library) == [b], "تعيين لقسم محذوف يظهر «غير مصنّف»")
        check(LearningLogic.apply([ClassifiedLearning(entryID: b.id, main: "  ", sub: "س")], sentTexts: sent, entries: entries, to: &library) == 0, "قسم بلا اسم يُتجاهل")
    }

    static func proposals() {
        let entries = (0..<5).map { entry("ملاحظة \($0)", day: "2026-12-0\($0 + 1)") }
        let sent = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.text) })
        var library = LearningLibrary()
        let manualTopic = LearningLogic.findOrCreateTopic(named: "قسمي", parentID: nil, isSuggested: false, in: &library)!
        LearningLogic.assignManually(entries[4], to: manualTopic, in: &library)
        let original = library

        var proposal = LearningLogic.makeProposal(from: [
            ClassifiedLearning(entryID: entries[0].id, main: "ذكاء", sub: "وكلاء"),
            ClassifiedLearning(entryID: entries[1].id, main: "الذكاء", sub: "وكلاء"),
            ClassifiedLearning(entryID: entries[1].id, main: "مكرر", sub: nil),
            ClassifiedLearning(entryID: entries[2].id, main: "قسمي", sub: "فرع")
        ], sentTexts: sent, library: library)
        check(library == original, "البطاقة لا تغيّر شيئًا قبل الاعتماد")
        check(proposal.entryCount == 3 && proposal.missingCount == 2, "عدد المقترح وما لم يصل له تصنيف")
        check(proposal.sections.first { $0.title == "قسمي" }?.isExisting == true, "القسم الموجود معلّم في البطاقة")
        proposal.merge(proposal.sections[1].id, into: proposal.sections[0].id)
        check(proposal.sections.count == 2 && proposal.sections[0].subsections.first?.entryIDs.count == 2, "الدمج في البطاقة يجمع الفروع المتشابهة")
        proposal.sections[0].title = "الذكاء الاصطناعي"

        let count = LearningLogic.apply(proposal, entries: Array(entries.dropFirst()), to: &library)
        check(count == 2, "ملاحظة حُذفت أثناء المراجعة تُتجاهل")
        check(LearningLogic.topic(of: entries[1], in: library).map { LearningLogic.path(of: $0, in: library) } == "الذكاء الاصطناعي ‹ وكلاء", "الاسم المعدّل هو المعتمد")

        LearningLogic.undoOrganization(in: &library)
        check(library.topics.map(\.title) == ["قسمي"], "التراجع يمسح المقترح ويُبقي قسم المستخدمة")
        check(library.assignments == original.assignments, "والتعيين اليدوي باقٍ")
    }

    static func topicEditing() {
        let entries = (0..<4).map { entry("م\($0)", day: "2026-12-0\($0 + 1)") }
        var library = LearningLibrary()
        func topic(_ name: String, _ parent: UUID? = nil) -> UUID {
            LearningLogic.findOrCreateTopic(named: name, parentID: parent, isSuggested: true, in: &library)!
        }
        let ai = topic("AI"), memory = topic("الذاكرة", ai), work = topic("العمل"), workMemory = topic("الذاكرة", work)
        for (item, id) in zip(entries, [ai, memory, work, workMemory]) { LearningLogic.assignManually(item, to: id, in: &library) }

        check(!LearningLogic.rename(work, to: " ai ", in: &library), "إعادة التسمية ترفض اسمًا مستخدمًا")
        check(LearningLogic.rename(work, to: "الدوام", in: &library), "إعادة التسمية تعمل")
        check(!LearningLogic.move(work, under: ai, in: &library), "قسم له فروع لا يُنقل تحت غيره")
        check(library.assignments.count == 4, "التسمية والنقل لا يغيّران التعيينات")

        var merged = library
        LearningLogic.merge(work, into: ai, in: &merged)
        check(merged.topics.count == 2 && LearningLogic.unclassified(entries, in: merged).isEmpty, "الدمج يجمع الفروع المتشابهة ولا يُفقد ملاحظة")
        check(LearningLogic.entries(inTopic: ai, from: entries, library: merged).count == 4, "كل الملاحظات في القسم الناتج")

        var deleted = library
        LearningLogic.deleteTopic(memory, in: &deleted)
        check(LearningLogic.topic(of: entries[1], in: deleted)?.id == ai, "حذف الفرعي ينقل ملاحظاته إلى الرئيسي")
        LearningLogic.deleteTopic(work, in: &deleted)
        check(LearningLogic.unclassified(entries, in: deleted) == [entries[2]], "حذف الرئيسي يعيد ملاحظاته «غير مصنّف»")
        check(LearningLogic.mainTopics(in: deleted).contains { $0.id == workMemory }, "وفروعه تصير رئيسية بملاحظاتها")

        var moved = library
        LearningLogic.move(memory, under: work, in: &moved)
        check(LearningLogic.subtopics(of: work, in: moved).count == 1
              && LearningLogic.entries(inTopic: work, from: entries, library: moved).count == 3, "نقل قسم إلى مكان فيه اسمه نفسه يدمجهما")
    }

    // MARK: - المراجعة

    static func review() {
        func last(_ key: String) -> String { PlannerStorage.dateKey(for: LearningLogic.lastDayOfMonth(containing: day(key))!) }
        check(last("2026-12-10") == "2026-12-31" && last("2028-02-01") == "2028-02-29" && last("2027-02-28") == "2027-02-28", "آخر يوم في الشهر، ومنه السنة الكبيسة")

        let entries = [entry("ديسمبر", day: "2026-12-24"), entry("نوفمبر", day: "2026-11-15")]
        var library = LearningLibrary()
        func pending(_ key: String) -> String? { LearningLogic.pendingReviewMonth(on: day(key), entries: entries, library: library) }
        check(pending("2026-12-31") == "2026-12", "آخر يوم: مراجعة الشهر الحالي")
        check(pending("2027-01-07") == "2026-12", "أول أسبوع: مراجعة الشهر السابق")
        check(pending("2027-01-08") == nil && pending("2026-12-20") == nil, "بقية الأيام بلا تنبيه")
        check(pending("2027-02-03") == nil, "شهر بلا ملاحظات لا يُراجع")
        library.reviewedMonths = ["2026-12"]
        check(pending("2026-12-31") == nil && pending("2027-01-02") == nil, "لا تتكرر بعد إنهاء المراجعة")

        let recall = [
            entry("قبل أسبوع ثانية", day: "2026-12-18", at: 60), entry("قبل أسبوع", day: "2026-12-18"),
            entry("قبل شهر", day: "2026-11-25"), entry("قبل شهر آخر", day: "2026-11-20")
        ]
        check(LearningLogic.recallEntry(on: day("2026-12-25"), entries: recall)?.text == "قبل أسبوع", "ملاحظة قبل ٧ أيام أولًا")
        check(LearningLogic.recallEntry(on: day("2026-12-20"), entries: recall)?.text == "قبل شهر آخر", "وإلا فقبل ٣٠ يومًا")
        check(LearningLogic.recallEntry(on: day("2026-12-28"), entries: recall) == nil, "وإلا فلا تنبيه")
    }

    // MARK: - الكتاب

    static func book() {
        let nasty = "</p><script>alert('x')</script> & \"قوس\" A<B"
        let a = entry(nasty, day: "2026-12-01"), b = entry("سطر\nثانٍ", day: "2026-11-02"), c = entry("بلا قسم", day: "2026-12-03")
        let entries = [a, b, c]
        var library = LearningLibrary()
        let topic = LearningLogic.findOrCreateTopic(named: "R&D <x>", parentID: nil, isSuggested: false, in: &library)!
        LearningLogic.assignManually(a, to: topic, in: &library)
        LearningLogic.assignManually(b, to: topic, in: &library)
        var article = LearningDraft(kind: .article, title: "مقال <1>", body: "نص & نص")
        article.isPublished = true
        let steps = LearningDraft(kind: .apply, title: "خطة لا تظهر", body: "1. خطوة")
        let input = LearningBookInput(entries: entries, library: library, drafts: [article, steps], theme: .lotus)
        let html = LearningBook.html(for: input)

        check(!html.contains("<script>alert") && html.contains("&lt;/p&gt;&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; &quot;قوس&quot; A&lt;B"), "رموز HTML تظهر كما كُتبت")
        check(html.contains("R&amp;D &lt;x&gt;") && html.contains("مقال &lt;1&gt;"), "وكذلك أسماء الأقسام والمقالات")
        check(!html.contains("://") && html.contains("default-src 'none'"), "الكتاب لا يحمّل شيئًا من الإنترنت")
        check(html.contains("غير مصنّف") && html.contains("منشور") && !html.contains("خطة لا تظهر"), "غير المصنّف والمقالات فقط")
        check(LearningBook.html(for: input) == html, "البناء ثابت إن لم يتغير المحتوى")
        check(LearningBook.markdown(for: input).contains(nasty), "النسخة النصية تحمل النص كما هو")

        let folder = home.appendingPathComponent("كتاب")
        let fileManager = FileManager.default
        let dataFiles = PlannerStorage.learningFileURLs
        func write(_ input: LearningBookInput) -> Error? {
            do { try LearningBook.write(input, to: folder, dataFiles: dataFiles); return nil } catch { return error }
        }
        if case .folderMissing? = write(input) as? LearningBookError { check(true, "مجلد محذوف: خطأ واضح ولا يُعاد إنشاؤه") } else { check(false, "مجلد محذوف") }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        PlannerStorage.saveLearnings(entries)
        let source = readData("learnings.json")
        check(write(input) == nil, "كتابة الكتاب")
        let copy = folder.appendingPathComponent("نسخة-البيانات/learnings.json")
        check((try? Data(contentsOf: copy)) == source && readData("learnings.json") == source, "نسخة البيانات مطابقة والأصل لم يتغير")
        check(write(input) == nil, "التحديث فوق كتاب سابق")

        // ماك جديد يشير إلى المجلد نفسه: النسخة القديمة تُحفظ جانبًا.
        let fresh = [entry("جديد", day: "2027-01-01")]
        PlannerStorage.saveLearnings(fresh)
        check(write(LearningBookInput(entries: fresh, library: LearningLibrary(), drafts: [], theme: .stars)) == nil, "كتابة ببيانات مختلفة")
        let saved = ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).first { $0.contains("سابقة") }
        check(saved.flatMap { try? Data(contentsOf: folder.appendingPathComponent("\($0)/learnings.json")) } == source, "نسخة بيانات لا علاقة لها بالحالية لا تُستبدل")

        let foreign = Data("ملف شخصي".utf8)
        let markdownURL = folder.appendingPathComponent(LearningBook.markdownName)
        try? foreign.write(to: markdownURL)
        if case .foreignFile? = write(input) as? LearningBookError { check(true, "ملف بالاسم نفسه ليس لخُطاي: خطأ واضح") } else { check(false, "ملف غريب") }
        check((try? Data(contentsOf: markdownURL)) == foreign, "ولا يُستبدل")

        let first = try? LearningBook.export(LearningDraft(kind: .article, title: "أ/ب: عنوان", body: "١"), to: folder)
        let second = try? LearningBook.export(LearningDraft(kind: .article, title: "أ/ب: عنوان", body: "٢"), to: folder)
        check(first != nil && second != nil && first != second && (try? String(contentsOf: first!, encoding: .utf8))?.contains("١") == true, "التصدير لا يستبدل ملفًا سابقًا")
    }

    static func texts() {
        check(LearningLogic.steps(from: "1. تجربة\n٢) كتابة\n- إعداد\n\n• قراءة\n3 كتب للقراءة") == ["تجربة", "كتابة", "إعداد", "قراءة", "3 كتب للقراءة"], "خطوات التطبيق بلا أرقامها")
        check(LearningLogic.steps(from: LearningLogic.numberedSteps(["أ", "ب"])) == ["أ", "ب"], "ترقيم الخطوات وقراءتها")
        check(LearningLogic.cleaned("أ — ب") == "أ، ب" && LearningLogic.cleaned("a — b", language: .english) == "a, b", "بلا شرطة طويلة، وبفاصلة لغة النص")
        check(LearningLogic.excerpt(String(repeating: "س", count: 200)).count == 121, "بداية الملاحظة حتى ١٢٠ حرفًا")
        check(LearningLogic.normalizedName("الذَّكاء  الاصطناعي") == LearningLogic.normalizedName("الذكاء الاصطناعي"), "التشكيل لا يكرر القسم")
    }

    // MARK: - القوائم

    static func taskLists() {
        let now = Date()
        var lists = TaskListLogic.normalized([])
        check(lists.map(\.id) == ["work", "personal"] && lists.map(\.title) == ["الدوام", "خارج الدوام"], "القائمتان الأصليتان باسميهما")
        var work = PlannerTask(title: "أ", deadline: now, category: .work)
        let personal = PlannerTask(title: "ب", deadline: now, category: .personal)
        func ids() -> [String] { TaskListLogic.visibleLists(lists, tasks: [work, personal], at: now).map(\.id) }

        check(TaskListLogic.rename("work", to: "  العمل  الحر ", in: &lists) && lists[0].title == "العمل الحر", "إعادة تسمية قائمة أصلية")
        check(TaskListLogic.listID(of: work, in: lists) == "work", "ولا تنتقل أي مهمة")
        check(!TaskListLogic.rename("work", to: "خارج  الدوام", in: &lists) && !TaskListLogic.add(" ", to: &lists), "اسم مكرر أو فارغ يُرفض")
        check(TaskListLogic.add("الدراسة", to: &lists), "إضافة قائمة ثالثة")
        let study = lists[2].id

        TaskListLogic.place(&work, in: study)
        check(TaskListLogic.listID(of: work, in: lists) == study && work.category == .personal, "نقل مهمة إلى القائمة المضافة")
        PlannerStorage.saveTasks([work, personal])
        PlannerStorage.saveLists(lists)
        check(PlannerStorage.loadTasks() == [work, personal] && PlannerStorage.loadLists() == lists, "الحفظ والقراءة")
        let json = (try? JSONSerialization.jsonObject(with: readData("tasks.json") ?? Data())) as? [[String: Any]] ?? []
        check(json.count == 2 && json.allSatisfy { $0["category"] is String }, "كل مهمة تحمل category لإصدار أقدم")
        check(TaskListLogic.listID(of: work, in: TaskListLogic.normalized([])) == "personal", "إن فُقد ملف القوائم تبقى المهمة ظاهرة")
        PlannerStorage.resetAllTaskData()
        check(PlannerStorage.loadLists() == lists, "البدء من جديد يُبقي القوائم")

        TaskListLogic.move(study, by: -1, visibleIDs: ids(), in: &lists)
        check(lists.map(\.id) == ["work", study, "personal"], "تغيير الترتيب")
        TaskListLogic.move("work", by: -1, visibleIDs: ids(), in: &lists)
        check(lists[0].id == "work", "الأولى لا تتحرك للأعلى")
        lists[0].isHidden = true
        check(ids() == [study, "personal"], "إخفاء قائمة فارغة")
        lists[2].isHidden = true
        check(ids() == [study, "personal"], "قائمة مخفية فيها مهمة تبقى ظاهرة")

        var done = PlannerTask(title: "منجزة قديمة", deadline: now, category: .work)
        TaskListLogic.place(&done, in: study)
        done.isDone = true
        done.completedAt = now.addingTimeInterval(-900_000)
        var tasks = [work, personal, done]
        check(!TaskListLogic.delete("work", movingTasksTo: study, lists: &lists, tasks: &tasks) && lists.count == 3, "القائمة الأصلية لا تُحذف")
        check(!TaskListLogic.delete(study, movingTasksTo: "غير موجودة", lists: &lists, tasks: &tasks) && lists.count == 3, "وجهة غير صالحة: لا تغيير")
        check(TaskListLogic.delete(study, movingTasksTo: "work", lists: &lists, tasks: &tasks), "حذف القائمة المضافة")
        check(tasks.count == 3 && tasks.map(\.id) == [work.id, personal.id, done.id]
              && tasks.map { TaskListLogic.listID(of: $0, in: lists) } == ["work", "personal", "work"], "كل مهامها انتقلت ولم تُحذف أي مهمة")
        for number in 0..<10 { _ = TaskListLogic.add("قائمة \(number)", to: &lists) }
        check(lists.count == TaskListLogic.maximumCount, "الحد الأقصى للقوائم")
    }

    // MARK: - المهام

    static func scheduling() {
        let today = day("2026-12-01")
        var task = PlannerTask(title: "تقرير", deadline: day("2026-12-10"), category: .work)
        task.planning = TaskPlanningPreferences(effortMinutes: 120)
        let late = PlannerTask(title: "متأخرة", deadline: day("2026-11-20"), category: .personal)
        let info = TaskScheduler.plan(SchedulerInput(tasks: [task, late], busyMinutesByDay: [:], capacityByList: ["work": 300, "personal": 120], today: today))
        check(info[task.id]?.isAtRisk == false && info[task.id]?.startDateKey != nil, "مهمة لها وقت كافٍ يُقترح لها يوم بدء")
        check(info[late.id]?.isOverdue == true, "مهمة فات موعدها تُعلَّم متأخرة")

        // ثلاث قوائم: لكل قائمة سعتها.
        var study = PlannerTask(title: "بحث", deadline: day("2026-12-01"), category: .personal)
        study.planning = TaskPlanningPreferences(effortMinutes: 90)
        study.listID = "study"
        func risk(_ capacity: [String: Int]) -> Bool? {
            TaskScheduler.plan(SchedulerInput(tasks: [study], busyMinutesByDay: [:], capacityByList: capacity, today: today))[study.id]?.isAtRisk
        }
        check(risk(["work": 300, "personal": 60, "study": 120]) == false, "المهمة تُحسب على سعة قائمتها")
        check(risk(["work": 300, "personal": 120, "study": 60]) == true, "وتُعلَّم إن لم تكفِ سعتها وحدها")
        check(risk(["work": 300, "personal": 120]) == false, "وقائمة محذوفة تُحسب على الأصلية")
    }
}
