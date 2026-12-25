import SwiftUI

/// العرض «بالأقسام»: سؤال الملاحظات في الأعلى، ثم شجرة من مستويين بملاحظاتها.
struct LearningTopicsView: View {
    @EnvironmentObject private var store: PlannerStore
    /// ملاحظة طلب تنبيه «مما تعلّمت» فتحها.
    @Binding var focusedEntryID: UUID?
    let onRequest: (LearningDraftRequest) -> Void

    @State private var expandedTopicIDs: Set<UUID> = []
    @State private var isUnclassifiedExpanded = false
    @State private var editorPurpose: LearningTopicEditorSheet.Purpose?
    @State private var topicPendingDeletion: LearningTopic?
    /// دمج ينتظر التأكيد، لأنه لا يُتراجع عنه.
    @State private var pendingMerge: PendingMerge?
    @State private var isUndoPresented = false
    @State private var highlightedEntryID: UUID?

    private struct PendingMerge {
        let source: LearningTopic
        let target: LearningTopic
    }

    private static let unclassifiedID = "unclassified"

    private var accent: Color { store.theme.accent }
    private var soft: Color { store.theme.soft }
    private var library: LearningLibrary { store.learningLibrary }

    var body: some View {
        let grouped = LearningLogic.entriesByTopic(store.learnings, in: library)
        let unclassified = grouped[nil] ?? []

        VStack(alignment: .leading, spacing: 12) {
            LearningAskBox()
            toolbar
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if library.topics.isEmpty && unclassified.isEmpty {
                            Text("الأقسام تظهر هنا بعد أول ملاحظة.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 30)
                        }
                        ForEach(LearningLogic.mainTopics(in: library)) { topic in
                            mainTopicCard(topic, grouped: grouped)
                        }
                        if !unclassified.isEmpty {
                            unclassifiedCard(unclassified)
                                .id(Self.unclassifiedID)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onAppear { focusEntry(with: proxy) }
                .onChange(of: focusedEntryID) { _, _ in focusEntry(with: proxy) }
            }
        }
        .sheet(item: $editorPurpose) { purpose in
            LearningTopicEditorSheet(purpose: purpose)
                .environmentObject(store)
        }
        .alert(
            "حذف القسم؟",
            isPresented: Binding(
                get: { topicPendingDeletion != nil },
                set: { if !$0 { topicPendingDeletion = nil } }
            ),
            presenting: topicPendingDeletion
        ) { topic in
            Button("حذف القسم", role: .destructive) {
                store.updateLearningLibrary { LearningLogic.deleteTopic(topic.id, in: &$0) }
            }
            Button("إلغاء", role: .cancel) {}
        } message: { topic in
            Text(topic.parentID == nil
                 ? "يُحذف اسم القسم «\(topic.title)» فقط. ملاحظاته تبقى وتعود «غير مصنّف»، وأقسامه الفرعية تصير رئيسية."
                 : "يُحذف اسم القسم «\(topic.title)» فقط. ملاحظاته تبقى وتنتقل إلى القسم الرئيسي.")
        }
        .alert(
            "دمج القسمين؟",
            isPresented: Binding(
                get: { pendingMerge != nil },
                set: { if !$0 { pendingMerge = nil } }
            ),
            presenting: pendingMerge
        ) { merge in
            Button("دمج", role: .destructive) {
                store.updateLearningLibrary { LearningLogic.merge(merge.source.id, into: merge.target.id, in: &$0) }
            }
            Button("إلغاء", role: .cancel) {}
        } message: { merge in
            Text("تنتقل ملاحظات «\(merge.source.title)» كلها إلى «\(LearningLogic.path(of: merge.target, in: library))»، ويختفي اسم «\(merge.source.title)». الملاحظات لا تُحذف، لكن لا يمكن التراجع عن الدمج.")
        }
        .alert("التراجع عن التنظيم؟", isPresented: $isUndoPresented) {
            Button("تراجع", role: .destructive) { store.undoLearningOrganization() }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("تُمسح الأقسام التي اقترحها النموذج وتعود ملاحظاتها «غير مصنّف». نصوص الملاحظات لا تُمس، وما اخترته يدويًا يبقى.")
        }
    }

    // MARK: - شريط التنظيم

    private var toolbar: some View {
        let waiting = store.learningsNeedingTopic.count
        return HStack(spacing: 10) {
            if waiting > 0 {
                Button {
                    Task { await store.organizeLearnings() }
                } label: {
                    Label("نظّم ملاحظاتي (\(waiting))", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.learningActivity != nil)
                .help("يقترح أقسامًا للملاحظات غير المصنّفة، ولا يُحفظ شيء قبل موافقتك")
            } else if !store.learnings.isEmpty {
                Label("كل الملاحظات في أقسامها", systemImage: "checkmark.seal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("قسم جديد…") { editorPurpose = .newTopic(for: nil) }
                Button("تراجع عن التنظيم…") { isUndoPresented = true }
                    .disabled(!store.canUndoOrganization)
            } label: {
                Label("إدارة الأقسام", systemImage: "folder")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .font(.callout)
    }

    // MARK: - الشجرة

    private func mainTopicCard(_ topic: LearningTopic, grouped: [UUID?: [LearningEntry]]) -> some View {
        let subtopics = LearningLogic.subtopics(of: topic.id, in: library)
        let own = grouped[topic.id] ?? []
        let total = own.count + subtopics.reduce(0) { $0 + (grouped[$1.id]?.count ?? 0) }
        let isExpanded = expandedTopicIDs.contains(topic.id)

        return VStack(alignment: .leading, spacing: 10) {
            topicHeader(topic, count: total, isExpanded: isExpanded, isMain: true)
            if isExpanded {
                entryRows(own)
                ForEach(subtopics) { sub in
                    let entries = grouped[sub.id] ?? []
                    let isSubExpanded = expandedTopicIDs.contains(sub.id)
                    VStack(alignment: .leading, spacing: 8) {
                        topicHeader(sub, count: entries.count, isExpanded: isSubExpanded, isMain: false)
                        if isSubExpanded { entryRows(entries) }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                }
                if total == 0 {
                    Text("لا ملاحظات في هذا القسم.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func entryRows(_ entries: [LearningEntry]) -> some View {
        ForEach(entries) { entry in
            LearningEntryRow(
                entry: entry,
                showsDate: true,
                isHighlighted: highlightedEntryID == entry.id,
                onRequest: onRequest
            )
            .id(entry.id)
        }
    }

    private func topicHeader(_ topic: LearningTopic, count: Int, isExpanded: Bool, isMain: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                toggle(topic)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.left")
                        .font(.caption)
                        .frame(width: 12)
                    Text(topic.title)
                        .font(isMain ? .headline : .subheadline.weight(.medium))
                        .multilineTextAlignment(.leading)
                    if topic.isNew {
                        Text("جديد")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(accent, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                topicActions(topic, count: count, isMain: isMain)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(accent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("أفعال القسم")
        }
        .contextMenu { topicActions(topic, count: count, isMain: isMain) }
    }

    @ViewBuilder
    private func topicActions(_ topic: LearningTopic, count: Int, isMain: Bool) -> some View {
        let mains = LearningLogic.mainTopics(in: library)
        let hasSubtopics = !LearningLogic.subtopics(of: topic.id, in: library).isEmpty
        let isUnavailable = count == 0 || store.learningActivity != nil
        Button("تعمّق") { request(.deepDive, for: topic) }
            .disabled(isUnavailable)
        Button("مسودة مقال…") { request(.article, for: topic) }
            .disabled(isUnavailable)
        Button("كيف أطبّقه") { request(.apply, for: topic) }
            .disabled(isUnavailable)
        Divider()
        Button("إعادة تسمية…") { editorPurpose = .rename(topic) }
        // القسم الذي له فروع لا يُنقل تحت غيره، فالعمق مستويان فقط.
        let destinations = mains.filter { $0.id != topic.id && $0.id != topic.parentID }
        if !hasSubtopics && !destinations.isEmpty {
            Menu("نقل تحت") {
                ForEach(destinations) { target in
                    Button(target.title) {
                        move(topic, under: target.id)
                    }
                }
            }
        }
        if !isMain {
            Button("اجعله قسمًا رئيسيًا") {
                move(topic, under: nil)
            }
        }
        let mergeTargets = library.topics.filter { $0.id != topic.id && $0.parentID != topic.id }
        if !mergeTargets.isEmpty {
            Menu("دمج مع") {
                ForEach(mergeTargets) { target in
                    Button(LearningLogic.path(of: target, in: library)) {
                        pendingMerge = PendingMerge(source: topic, target: target)
                    }
                }
            }
        }
        Divider()
        Button("حذف القسم…", role: .destructive) { topicPendingDeletion = topic }
    }

    private func unclassifiedCard(_ entries: [LearningEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isUnclassifiedExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isUnclassifiedExpanded ? "chevron.down" : "chevron.left")
                        .font(.caption)
                        .frame(width: 12)
                    Text("غير مصنّف")
                        .font(.headline)
                    Spacer(minLength: 0)
                    Text("\(entries.count)")
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isUnclassifiedExpanded { entryRows(entries) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - الأفعال

    private func toggle(_ topic: LearningTopic) {
        if expandedTopicIDs.contains(topic.id) {
            expandedTopicIDs.remove(topic.id)
        } else {
            expandedTopicIDs.insert(topic.id)
        }
        // علامة «جديد» تختفي بعد فتح القسم.
        if topic.isNew {
            store.updateLearningLibrary { library in
                if let index = library.topics.firstIndex(where: { $0.id == topic.id }) {
                    library.topics[index].isNew = false
                }
            }
        }
    }

    private func move(_ topic: LearningTopic, under parentID: UUID?) {
        store.updateLearningLibrary { library in
            _ = LearningLogic.move(topic.id, under: parentID, in: &library)
        }
    }

    private func request(_ kind: LearningDraftKind, for topic: LearningTopic) {
        onRequest(LearningDraftRequest(
            kind: kind,
            topicID: topic.id,
            topicTitle: LearningLogic.path(of: topic, in: library),
            entries: LearningLogic.entries(inTopic: topic.id, from: store.learnings, library: library)
        ))
    }

    /// يفتح قسم الملاحظة المطلوبة ويمرر إليها.
    private func focusEntry(with proxy: ScrollViewProxy) {
        guard let entryID = focusedEntryID else { return }
        focusedEntryID = nil
        guard let entry = store.learnings.first(where: { $0.id == entryID }) else { return }
        let mainTopicID: UUID?
        if let topic = LearningLogic.topic(of: entry, in: library) {
            mainTopicID = topic.parentID ?? topic.id
            expandedTopicIDs.insert(topic.id)
            if let parentID = topic.parentID { expandedTopicIDs.insert(parentID) }
        } else {
            mainTopicID = nil
            isUnclassifiedExpanded = true
        }
        highlightedEntryID = entryID
        Task {
            // نمرّر إلى القسم أولًا حتى تُرسم صفوفه، ثم إلى الملاحظة نفسها.
            try? await Task.sleep(for: .milliseconds(200))
            if let mainTopicID {
                proxy.scrollTo(mainTopicID, anchor: .top)
            } else {
                proxy.scrollTo(Self.unclassifiedID, anchor: .top)
            }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation { proxy.scrollTo(entryID, anchor: .center) }
        }
    }
}

/// إنشاء قسم أو إعادة تسميته.
struct LearningTopicEditorSheet: View {
    enum Purpose: Identifiable {
        /// قسم جديد، ومعه ملاحظة تنتقل إليه إن وُجدت.
        case newTopic(for: LearningEntry?)
        case rename(LearningTopic)

        var id: String {
            switch self {
            case .newTopic(let entry): "new-\(entry?.id.uuidString ?? "")"
            case .rename(let topic): "rename-\(topic.id.uuidString)"
            }
        }
    }

    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    let purpose: Purpose
    @State private var title: String
    @State private var parentID: UUID?
    @State private var problem: String?

    init(purpose: Purpose) {
        self.purpose = purpose
        if case .rename(let topic) = purpose {
            _title = State(initialValue: topic.title)
        } else {
            _title = State(initialValue: "")
        }
    }

    private var isNewTopic: Bool {
        if case .newTopic = purpose { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNewTopic ? "قسم جديد" : "إعادة تسمية القسم")
                .font(.title3.weight(.semibold))
            RTLTextField(placeholder: "اسم القسم", text: $title) { save() }
            if isNewTopic {
                Picker("مكانه", selection: $parentID) {
                    Text("قسم رئيسي").tag(UUID?.none)
                    ForEach(LearningLogic.mainTopics(in: store.learningLibrary)) { topic in
                        Text("تحت «\(topic.title)»").tag(UUID?.some(topic.id))
                    }
                }
            }
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("إلغاء") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("حفظ") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
        .tint(store.theme.accent)
    }

    private func save() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        switch purpose {
        case .rename(let topic):
            let renamed = store.updateLearningLibrary { LearningLogic.rename(topic.id, to: title, in: &$0) }
            guard renamed else {
                problem = "يوجد قسم بهذا الاسم. يمكن دمج القسمين من قائمة القسم."
                return
            }
        case .newTopic(let entry):
            store.updateLearningLibrary { library in
                guard let topicID = LearningLogic.findOrCreateTopic(
                    named: title, parentID: parentID, isSuggested: false, in: &library
                ) else { return }
                if let entry { LearningLogic.assignManually(entry, to: topicID, in: &library) }
            }
        }
        dismiss()
    }
}

/// بطاقة مراجعة التنظيم المقترح: تسمية ودمج، ولا يُحفظ شيء قبل «اعتماد».
struct LearningProposalSheet: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: LearningProposal

    init(proposal: LearningProposal) {
        _proposal = State(initialValue: proposal)
    }

    private var accent: Color { store.theme.accent }

    private var hasEmptyTitle: Bool {
        proposal.sections.contains { section in
            LearningLogic.normalizedName(section.title).isEmpty
                || section.subsections.contains { LearningLogic.normalizedName($0.title).isEmpty }
        }
    }

    var body: some View {
        let texts = Dictionary(store.learnings.map { ($0.id, $0.text) }) { first, _ in first }

        VStack(alignment: .leading, spacing: 14) {
            Text("الأقسام المقترحة")
                .font(.title2.weight(.semibold))
                .foregroundStyle(accent)
            Text("\(LearningBook.countText(proposal.entryCount)) في \(proposal.sections.count) من الأقسام الرئيسية. يمكن تغيير الأسماء أو دمج الأقسام قبل الاعتماد. نصوص الملاحظات لا تتغير.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if proposal.missingCount > 0 {
                Text("\(LearningBook.countText(proposal.missingCount)) لم يصل لها تصنيف، وتبقى «غير مصنّف».")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(proposal.sections) { section in
                        sectionCard(section, texts: texts)
                    }
                }
                .padding(.vertical, 4)
            }
            HStack {
                Button("إلغاء") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("اعتماد الأقسام \(store.theme.symbol)") {
                    store.approveLearningProposal(proposal)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(hasEmptyTitle)
            }
        }
        .padding(24)
        .frame(width: 560, height: 640)
        .tint(accent)
    }

    /// ربط بالمعرّف لا بالترتيب، فلا يتأثر الحقل المفتوح حين يختفي قسم بعد دمجه.
    private func sectionTitle(_ sectionID: UUID) -> Binding<String> {
        Binding(
            get: { proposal.sections.first { $0.id == sectionID }?.title ?? "" },
            set: { newTitle in
                guard let index = proposal.sections.firstIndex(where: { $0.id == sectionID }) else { return }
                proposal.sections[index].title = newTitle
            }
        )
    }

    private func subsectionTitle(_ subsectionID: UUID) -> Binding<String> {
        Binding(
            get: { proposal.sections.flatMap(\.subsections).first { $0.id == subsectionID }?.title ?? "" },
            set: { newTitle in
                for index in proposal.sections.indices {
                    if let match = proposal.sections[index].subsections.firstIndex(where: { $0.id == subsectionID }) {
                        proposal.sections[index].subsections[match].title = newTitle
                    }
                }
            }
        )
    }

    private func sectionCard(_ value: LearningProposalSection, texts: [UUID: String]) -> some View {
        let others = proposal.sections.filter { $0.id != value.id }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if value.isExisting {
                    Text(value.title)
                        .font(.headline)
                        .foregroundStyle(accent)
                    Text("قسم موجود")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    RTLTextField(placeholder: "اسم القسم", text: sectionTitle(value.id))
                }
                Spacer(minLength: 0)
                Text("\(value.entryCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !value.isExisting && !others.isEmpty {
                    Menu("دمج مع") {
                        ForEach(others) { other in
                            Button(other.title) { proposal.merge(value.id, into: other.id) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.caption)
                }
            }
            notesPreview(value.entryIDs, texts: texts)
            ForEach(value.subsections) { subsection in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.left")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if subsection.isExisting {
                            Text(subsection.title)
                                .font(.subheadline.weight(.medium))
                        } else {
                            RTLTextField(placeholder: "اسم القسم الفرعي", text: subsectionTitle(subsection.id))
                        }
                        Text("\(subsection.entryIDs.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    notesPreview(subsection.entryIDs, texts: texts)
                }
                .padding(.leading, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(store.theme.soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func notesPreview(_ entryIDs: [UUID], texts: [UUID: String]) -> some View {
        if !entryIDs.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entryIDs, id: \.self) { entryID in
                        Text("• \(LearningLogic.excerpt(texts[entryID] ?? ""))")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Text("عرض الملاحظات")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
