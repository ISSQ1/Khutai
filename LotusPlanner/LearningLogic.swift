import Foundation

/// ما أعاده النموذج لملاحظة واحدة: معرّفها واسم قسمها فقط، بلا أي نص منها.
struct ClassifiedLearning: Equatable {
    let entryID: UUID
    let main: String
    let sub: String?
}

/// قسم فرعي مقترح في بطاقة مراجعة التنظيم.
struct LearningProposalSubsection: Identifiable, Equatable {
    let id: UUID
    var title: String
    /// القسم موجود مسبقًا، فلا تُعدَّل تسميته من البطاقة.
    let isExisting: Bool
    var entryIDs: [UUID]
}

/// قسم رئيسي مقترح في بطاقة مراجعة التنظيم.
struct LearningProposalSection: Identifiable, Equatable {
    let id: UUID
    var title: String
    let isExisting: Bool
    /// ملاحظات القسم الرئيسي مباشرة (بلا قسم فرعي).
    var entryIDs: [UUID]
    var subsections: [LearningProposalSubsection]

    var entryCount: Int {
        entryIDs.count + subsections.reduce(0) { $0 + $1.entryIDs.count }
    }
}

/// تنظيم مقترح ينتظر موافقة المستخدمة. لا يُحفظ منه شيء قبلها.
struct LearningProposal: Identifiable, Equatable {
    let id: UUID
    var sections: [LearningProposalSection]
    /// نص كل ملاحظة كما أُرسل للنموذج.
    let sentTexts: [UUID: String]
    /// ملاحظات لم يصل لها تصنيف (تبقى «غير مصنّف»).
    let missingCount: Int

    var entryCount: Int { sections.reduce(0) { $0 + $1.entryCount } }

    /// يدمج قسمًا مقترحًا في آخر داخل البطاقة، ويجمع الفرعية المتشابهة.
    mutating func merge(_ sourceID: UUID, into targetID: UUID) {
        guard sourceID != targetID,
              let sourceIndex = sections.firstIndex(where: { $0.id == sourceID }),
              sections.contains(where: { $0.id == targetID }) else { return }
        let source = sections.remove(at: sourceIndex)
        guard let targetIndex = sections.firstIndex(where: { $0.id == targetID }) else { return }
        sections[targetIndex].entryIDs += source.entryIDs
        for subsection in source.subsections {
            let name = LearningLogic.normalizedName(subsection.title)
            if let match = sections[targetIndex].subsections.firstIndex(where: {
                LearningLogic.normalizedName($0.title) == name
            }) {
                sections[targetIndex].subsections[match].entryIDs += subsection.entryIDs
            } else {
                sections[targetIndex].subsections.append(subsection)
            }
        }
    }
}

/// منطق أقسام «تعلّمت اليوم» ومراجعتها. دوال ثابتة النتائج بلا واجهة ولا تخزين.
/// لا دالة هنا تستقبل الملاحظات قابلةً للتعديل، فلا طريق لتغيير نصوصها.
enum LearningLogic {
    // MARK: - الأسماء والنصوص

    /// اسم القسم للمقارنة: بلا فرق في المسافات وحالة الأحرف والتشكيل.
    static func normalizedName(_ name: String) -> String {
        var plain = String.UnicodeScalarView()
        for scalar in name.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark && scalar != "ـ" {
            plain.append(scalar)
        }
        return String(plain)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// ينظف نص النموذج: بلا شرطات طويلة، وبالفاصلة المناسبة للغة النص.
    static func cleaned(_ text: String, language: LearningPostLanguage = .arabic) -> String {
        let comma = language == .arabic ? "، " : ", "
        return text
            .replacingOccurrences(of: " — ", with: comma)
            .replacingOccurrences(of: " – ", with: comma)
            .replacingOccurrences(of: "—", with: comma)
            .replacingOccurrences(of: "–", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// اسم قسم صالح للعرض: سطر واحد قصير.
    static func cleanedTopicTitle(_ title: String) -> String {
        let oneLine = cleaned(title)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(oneLine.prefix(60))
    }

    // MARK: - قراءة الأقسام

    static func mainTopics(in library: LearningLibrary) -> [LearningTopic] {
        let ids = Set(library.topics.map(\.id))
        // قسم فرعي فُقد قسمه الأب يُعرض رئيسيًا بدل أن يختفي.
        return library.topics.filter { topic in
            guard let parentID = topic.parentID else { return true }
            return !ids.contains(parentID)
        }
    }

    static func subtopics(of topicID: UUID, in library: LearningLibrary) -> [LearningTopic] {
        library.topics.filter { $0.parentID == topicID }
    }

    static func topic(of entry: LearningEntry, in library: LearningLibrary) -> LearningTopic? {
        guard let assignment = library.assignments[entry.id.uuidString] else { return nil }
        return library.topics.first { $0.id == assignment.topicID }
    }

    /// مسار القسم للعرض، مثل «Agentic AI ‹ الذاكرة».
    static func path(of topic: LearningTopic, in library: LearningLibrary) -> String {
        guard let parentID = topic.parentID,
              let parent = library.topics.first(where: { $0.id == parentID }) else { return topic.title }
        return "\(parent.title) ‹ \(topic.title)"
    }

    /// الأحدث يومًا أولًا، وداخل اليوم بترتيب الكتابة (كما في عرض الشهر).
    static func sorted(_ entries: [LearningEntry]) -> [LearningEntry] {
        entries.sorted { $0.dayKey == $1.dayKey ? $0.createdAt < $1.createdAt : $0.dayKey > $1.dayKey }
    }

    /// الملاحظات مجمّعة بمعرّف قسمها؛ والمفتاح nil لغير المصنّفة.
    static func entriesByTopic(_ entries: [LearningEntry], in library: LearningLibrary) -> [UUID?: [LearningEntry]] {
        let ids = Set(library.topics.map(\.id))
        return Dictionary(grouping: sorted(entries)) { entry -> UUID? in
            guard let topicID = library.assignments[entry.id.uuidString]?.topicID, ids.contains(topicID) else { return nil }
            return topicID
        }
    }

    static func unclassified(_ entries: [LearningEntry], in library: LearningLibrary) -> [LearningEntry] {
        entriesByTopic(entries, in: library)[nil] ?? []
    }

    /// ملاحظات القسم؛ والرئيسي يشمل أقسامه الفرعية.
    static func entries(inTopic topicID: UUID, from entries: [LearningEntry], library: LearningLibrary) -> [LearningEntry] {
        let ids = Set([topicID] + subtopics(of: topicID, in: library).map(\.id))
        return sorted(entries.filter { entry in
            guard let assigned = library.assignments[entry.id.uuidString]?.topicID else { return false }
            return ids.contains(assigned)
        })
    }

    // MARK: - التصنيف

    private static func findTopic(named name: String, parentID: UUID?, in library: LearningLibrary) -> LearningTopic? {
        let wanted = normalizedName(name)
        let siblings = parentID.map { subtopics(of: $0, in: library) } ?? mainTopics(in: library)
        return siblings.first { normalizedName($0.title) == wanted }
    }

    /// يعيد القسم المطابق بالاسم، أو ينشئه. nil إن كان الاسم فارغًا.
    @discardableResult
    static func findOrCreateTopic(
        named name: String,
        parentID: UUID?,
        isSuggested: Bool,
        isNew: Bool = false,
        now: Date = .now,
        in library: inout LearningLibrary
    ) -> UUID? {
        let title = cleanedTopicTitle(name)
        guard !title.isEmpty else { return nil }
        if let existing = findTopic(named: title, parentID: parentID, in: library) { return existing.id }
        let topic = LearningTopic(title: title, parentID: parentID, createdAt: now, isSuggested: isSuggested, isNew: isNew)
        library.topics.append(topic)
        return topic.id
    }

    private static func resolveTopic(
        main: String,
        sub: String?,
        isNew: Bool,
        now: Date,
        in library: inout LearningLibrary
    ) -> UUID? {
        guard let mainID = findOrCreateTopic(
            named: main, parentID: nil, isSuggested: true, isNew: isNew, now: now, in: &library
        ) else { return nil }
        // فرعي بلا اسم أو باسم القسم الرئيسي نفسه: الملاحظة في الرئيسي مباشرة.
        guard let sub, !normalizedName(sub).isEmpty, normalizedName(sub) != normalizedName(main) else { return mainID }
        return findOrCreateTopic(
            named: sub, parentID: mainID, isSuggested: true, isNew: isNew, now: now, in: &library
        ) ?? mainID
    }

    /// يطبق تصنيف ملاحظات جديدة. يتجاهل المعرّفات غير المعروفة، وكل ما اختارته المستخدمة بنفسها.
    @discardableResult
    static func apply(
        _ items: [ClassifiedLearning],
        sentTexts: [UUID: String],
        entries: [LearningEntry],
        to library: inout LearningLibrary,
        now: Date = .now
    ) -> Int {
        let known = Set(entries.map(\.id))
        var count = 0
        for item in items {
            guard known.contains(item.entryID), let sentText = sentTexts[item.entryID],
                  library.assignments[item.entryID.uuidString]?.isManual != true,
                  let topicID = resolveTopic(main: item.main, sub: item.sub, isNew: true, now: now, in: &library)
            else { continue }
            library.assignments[item.entryID.uuidString] = LearningAssignment(
                topicID: topicID, isManual: false, classifiedText: sentText
            )
            count += 1
        }
        return count
    }

    /// يجمع ردود النموذج في بطاقة مراجعة، دون لمس المكتبة.
    static func makeProposal(
        from items: [ClassifiedLearning],
        sentTexts: [UUID: String],
        library: LearningLibrary
    ) -> LearningProposal {
        var sections: [LearningProposalSection] = []
        var seen: Set<UUID> = []
        for item in items {
            let mainTitle = cleanedTopicTitle(item.main)
            guard sentTexts[item.entryID] != nil, !mainTitle.isEmpty, seen.insert(item.entryID).inserted else { continue }
            let mainName = normalizedName(mainTitle)
            let existingMain = findTopic(named: mainTitle, parentID: nil, in: library)
            let sectionIndex: Int
            if let index = sections.firstIndex(where: { normalizedName($0.title) == mainName }) {
                sectionIndex = index
            } else {
                sections.append(LearningProposalSection(
                    id: UUID(),
                    title: existingMain?.title ?? mainTitle,
                    isExisting: existingMain != nil,
                    entryIDs: [],
                    subsections: []
                ))
                sectionIndex = sections.count - 1
            }

            let subTitle = cleanedTopicTitle(item.sub ?? "")
            let subName = normalizedName(subTitle)
            guard !subName.isEmpty, subName != mainName else {
                sections[sectionIndex].entryIDs.append(item.entryID)
                continue
            }
            if let index = sections[sectionIndex].subsections.firstIndex(where: { normalizedName($0.title) == subName }) {
                sections[sectionIndex].subsections[index].entryIDs.append(item.entryID)
            } else {
                let existingSub = existingMain.flatMap { findTopic(named: subTitle, parentID: $0.id, in: library) }
                sections[sectionIndex].subsections.append(LearningProposalSubsection(
                    id: UUID(),
                    title: existingSub?.title ?? subTitle,
                    isExisting: existingSub != nil,
                    entryIDs: [item.entryID]
                ))
            }
        }
        return LearningProposal(
            id: UUID(),
            sections: sections,
            sentTexts: sentTexts,
            missingCount: sentTexts.count - seen.count
        )
    }

    /// يحفظ التنظيم بعد الموافقة عليه. يعيد عدد الملاحظات التي نُظمت.
    @discardableResult
    static func apply(
        _ proposal: LearningProposal,
        entries: [LearningEntry],
        to library: inout LearningLibrary,
        now: Date = .now
    ) -> Int {
        let known = Set(entries.map(\.id))
        var count = 0
        func assign(_ entryIDs: [UUID], to main: String, _ sub: String?) {
            for entryID in entryIDs {
                guard known.contains(entryID), let sentText = proposal.sentTexts[entryID],
                      library.assignments[entryID.uuidString]?.isManual != true,
                      let topicID = resolveTopic(main: main, sub: sub, isNew: false, now: now, in: &library)
                else { continue }
                library.assignments[entryID.uuidString] = LearningAssignment(
                    topicID: topicID, isManual: false, classifiedText: sentText
                )
                count += 1
            }
        }
        for section in proposal.sections {
            assign(section.entryIDs, to: section.title, nil)
            for subsection in section.subsections {
                assign(subsection.entryIDs, to: section.title, subsection.title)
            }
        }
        return count
    }

    /// «تراجع عن التنظيم»: يمسح ما اقترحه النموذج وحده. الملاحظات تعود «غير مصنّف»،
    /// ويبقى كل قسم أو تعيين وضعته المستخدمة بنفسها.
    static func undoOrganization(in library: inout LearningLibrary) {
        library.assignments = library.assignments.filter { $0.value.isManual }
        let used = Set(library.assignments.values.map(\.topicID))
        let keptDirectly = Set(library.topics.filter { !$0.isSuggested || used.contains($0.id) }.map(\.id))
        let keptParents = Set(library.topics.filter { keptDirectly.contains($0.id) }.compactMap(\.parentID))
        library.topics.removeAll { !keptDirectly.contains($0.id) && !keptParents.contains($0.id) }
    }

    // MARK: - إدارة الأقسام

    /// اختيار المستخدمة لقسم ملاحظة. يبقى بعد أي تنظيم لاحق.
    static func assignManually(_ entry: LearningEntry, to topicID: UUID, in library: inout LearningLibrary) {
        guard library.topics.contains(where: { $0.id == topicID }) else { return }
        library.assignments[entry.id.uuidString] = LearningAssignment(
            topicID: topicID, isManual: true, classifiedText: entry.text
        )
    }

    /// يعيد false إن كان الاسم فارغًا أو مستخدمًا لقسم مجاور (يمكن الدمج بدلًا من ذلك).
    @discardableResult
    static func rename(_ topicID: UUID, to newTitle: String, in library: inout LearningLibrary) -> Bool {
        let title = cleanedTopicTitle(newTitle)
        guard !title.isEmpty, let index = library.topics.firstIndex(where: { $0.id == topicID }) else { return false }
        if let clash = findTopic(named: title, parentID: library.topics[index].parentID, in: library), clash.id != topicID {
            return false
        }
        library.topics[index].title = title
        library.topics[index].isSuggested = false
        library.topics[index].isNew = false
        return true
    }

    /// ينقل قسمًا تحت قسم رئيسي، أو يجعله رئيسيًا (parentID == nil).
    /// القسم الذي له فروع لا يُنقل تحت غيره، لأن العمق مستويان فقط.
    @discardableResult
    static func move(_ topicID: UUID, under parentID: UUID?, in library: inout LearningLibrary) -> Bool {
        guard topicID != parentID, let topic = library.topics.first(where: { $0.id == topicID }) else { return false }
        if let parentID {
            guard subtopics(of: topicID, in: library).isEmpty,
                  mainTopics(in: library).contains(where: { $0.id == parentID }) else { return false }
        }
        // قسم بالاسم نفسه في المكان الجديد: يُدمجان بدل التكرار.
        if let clash = findTopic(named: topic.title, parentID: parentID, in: library), clash.id != topicID {
            merge(topicID, into: clash.id, in: &library)
            return true
        }
        guard let index = library.topics.firstIndex(where: { $0.id == topicID }) else { return false }
        library.topics[index].parentID = parentID
        library.topics[index].isSuggested = false
        return true
    }

    /// يدمج قسمًا في آخر: ملاحظاته وفروعه تنتقل، ثم يختفي اسمه.
    static func merge(_ sourceID: UUID, into targetID: UUID, in library: inout LearningLibrary) {
        guard sourceID != targetID,
              library.topics.contains(where: { $0.id == sourceID }),
              let target = library.topics.first(where: { $0.id == targetID }) else { return }
        let targetIsMain = mainTopics(in: library).contains { $0.id == targetID }
        for child in subtopics(of: sourceID, in: library) where child.id != targetID {
            if targetIsMain {
                if let match = findTopic(named: child.title, parentID: targetID, in: library) {
                    reassign(from: child.id, to: match.id, in: &library)
                    library.topics.removeAll { $0.id == child.id }
                } else if let index = library.topics.firstIndex(where: { $0.id == child.id }) {
                    library.topics[index].parentID = targetID
                }
            } else {
                reassign(from: child.id, to: targetID, in: &library)
                library.topics.removeAll { $0.id == child.id }
            }
        }
        reassign(from: sourceID, to: targetID, in: &library)
        // دمج قسم رئيسي في فرع من فروعه: يصير الفرع رئيسيًا بدل أن يفقد أباه.
        if target.parentID == sourceID, let index = library.topics.firstIndex(where: { $0.id == targetID }) {
            library.topics[index].parentID = nil
        }
        library.topics.removeAll { $0.id == sourceID }
    }

    /// حذف قسم لا يحذف أي ملاحظة: ملاحظات الفرعي تنتقل إلى قسمه الرئيسي،
    /// وملاحظات الرئيسي تعود «غير مصنّف»، وفروعه تصير أقسامًا رئيسية.
    static func deleteTopic(_ topicID: UUID, in library: inout LearningLibrary) {
        guard let topic = library.topics.first(where: { $0.id == topicID }) else { return }
        if let parentID = topic.parentID, library.topics.contains(where: { $0.id == parentID }) {
            reassign(from: topicID, to: parentID, in: &library)
        } else {
            library.assignments = library.assignments.filter { $0.value.topicID != topicID }
            for child in subtopics(of: topicID, in: library) {
                move(child.id, under: nil, in: &library)
            }
        }
        library.topics.removeAll { $0.id == topicID }
    }

    private static func reassign(from sourceID: UUID, to targetID: UUID, in library: inout LearningLibrary) {
        for (key, assignment) in library.assignments where assignment.topicID == sourceID {
            library.assignments[key]?.topicID = targetID
        }
    }

    // MARK: - المراجعة والتذكير

    /// الشهر بصيغة yyyy-MM من مفتاح يوم yyyy-MM-dd.
    static func monthKey(ofDayKey dayKey: String) -> String {
        String(dayKey.prefix(7))
    }

    static func monthKey(for date: Date) -> String {
        monthKey(ofDayKey: PlannerStorage.dateKey(for: date))
    }

    static func entries(inMonth monthKey: String, from entries: [LearningEntry]) -> [LearningEntry] {
        sorted(entries.filter { self.monthKey(ofDayKey: $0.dayKey) == monthKey })
    }

    /// بداية آخر يوم في شهر هذا التاريخ.
    static func lastDayOfMonth(containing date: Date, calendar: Calendar = PlannerCalendar.current) -> Date? {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        return calendar.date(byAdding: .day, value: -1, to: interval.end)
    }

    /// شهر تنتظر مراجعته اليوم: الشهر الحالي في آخر يوم منه، أو الشهر السابق في أول أسبوع بعده.
    static func pendingReviewMonth(
        on date: Date,
        entries: [LearningEntry],
        library: LearningLibrary,
        calendar: Calendar = PlannerCalendar.current
    ) -> String? {
        let candidate: String
        if let lastDay = lastDayOfMonth(containing: date, calendar: calendar), calendar.isDate(date, inSameDayAs: lastDay) {
            candidate = monthKey(for: date)
        } else if calendar.component(.day, from: date) <= 7,
                  let previous = calendar.date(byAdding: .month, value: -1, to: date) {
            candidate = monthKey(for: previous)
        } else {
            return nil
        }
        guard !library.reviewedMonths.contains(candidate),
              entries.contains(where: { monthKey(ofDayKey: $0.dayKey) == candidate }) else { return nil }
        return candidate
    }

    /// ملاحظة «مما تعلّمت» ليوم معيّن: كُتبت قبل ٧ أيام، وإلا فقبل ٣٠ يومًا، وإلا فلا شيء.
    static func recallEntry(
        on day: Date,
        entries: [LearningEntry],
        calendar: Calendar = PlannerCalendar.current
    ) -> LearningEntry? {
        for distance in [7, 30] {
            guard let past = calendar.date(byAdding: .day, value: -distance, to: day) else { continue }
            let key = PlannerStorage.dateKey(for: past)
            if let entry = entries.filter({ $0.dayKey == key }).min(by: { $0.createdAt < $1.createdAt }) {
                return entry
            }
        }
        return nil
    }

    /// بداية النص حتى الحد المعطى، مع ثلاث نقاط إن قُصّ.
    static func excerpt(_ text: String, limit: Int = 120) -> String {
        let oneLine = text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: - خطوات التطبيق

    static func numberedSteps(_ steps: [String]) -> String {
        steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    /// خطوات خطة «كيف أطبّقه» من نصها، بلا الأرقام في أول السطر. تُقرأ من النص لأنه قابل للتعديل.
    static func steps(from body: String) -> [String] {
        body.components(separatedBy: .newlines)
            .map { line in
                line.replacingOccurrences(
                    of: #"^\s*(\p{Nd}+\s*[.)،:-]|[-•*])\s+"#,
                    with: "",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
    }

    // MARK: - ملاحظات السؤال

    /// حتى هذا العدد تُرسل كل الملاحظات مع السؤال، وفوقه تُختار الأقسام المناسبة أولًا.
    static let questionEntryLimit = 300
}
