import AppKit
import SwiftUI

/// «اسأل ملاحظاتي»: يجيب من الملاحظات ويعرض ما استند إليه منها.
struct LearningAskBox: View {
    @EnvironmentObject private var store: PlannerStore
    @State private var question = ""
    @State private var answer: LearningAnswer?
    @State private var isSaved = false

    private var accent: Color { store.theme.accent }
    private var canAsk: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.learnings.isEmpty
            && store.learningActivity == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RTLTextField(placeholder: "اسأل ملاحظاتي… مثال: ماذا تعلّمت عن MCP؟", text: $question) { ask() }
                Button("اسأل") { ask() }
                    .buttonStyle(.bordered)
                    .disabled(!canAsk)
            }
            if let answer {
                ScrollView {
                    answerCard(answer)
                }
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ask() {
        guard canAsk else { return }
        let text = question
        Task {
            if let result = await store.askLearnings(text) {
                answer = result
                isSaved = false
            }
        }
    }

    private func answerCard(_ answer: LearningAnswer) -> some View {
        let sources = answer.usedEntryIDs.compactMap { id in store.learnings.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(answer.question)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer(minLength: 0)
                Button {
                    self.answer = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("إغلاق الجواب")
            }
            if answer.foundInNotes {
                section("من ملاحظاتك", text: answer.answer)
                if sources.isEmpty {
                    Text("لم يحدد النموذج الملاحظات التي استند إليها، فيُستحسن التحقق من الجواب.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(sources) { entry in
                            Text("\(LearningEntryRow.dayTitle(for: entry.dayKey, withYear: true)): \(entry.text)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text("لم أجد هذا في ملاحظاتك.")
                    .font(.callout)
            }
            if let addition = answer.addition {
                section("إضافة من النموذج", text: addition)
            }
            if answer.foundInNotes {
                Button(isSaved ? "حُفظ في مسوداتي" : "احفظ كمسودة") {
                    save(answer)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(isSaved)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(store.theme.soft.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save(_ answer: LearningAnswer) {
        var body = answer.answer
        if let addition = answer.addition { body += "\n\nإضافة من النموذج:\n\(addition)" }
        store.addLearningDraft(LearningDraft(
            kind: .answer, title: answer.question, body: body, sourceEntryIDs: answer.usedEntryIDs
        ))
        isSaved = true
    }
}

/// «مسوداتي»: كل ما كتبه النموذج من الملاحظات، منفصلًا عنها.
struct LearningDraftsView: View {
    @EnvironmentObject private var store: PlannerStore
    @Binding var openDraftID: UUID?

    private var accent: Color { store.theme.accent }

    var body: some View {
        if let draft = store.learningDrafts.first(where: { $0.id == openDraftID }) {
            LearningDraftEditor(draft: draft) { openDraftID = nil }
                .id(draft.id)
        } else {
            list
        }
    }

    private var list: some View {
        ScrollView {
            if store.learningDrafts.isEmpty {
                Text("لا مسودات بعد. من «بالأقسام» يمكن طلب «تعمّق» أو «مسودة مقال» أو «كيف أطبّقه» على أي قسم.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(store.learningDrafts.sorted { $0.createdAt > $1.createdAt }) { draft in
                        Button {
                            openDraftID = draft.id
                        } label: {
                            row(draft)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func row(_ draft: LearningDraft) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: draft.kind.icon)
                .foregroundStyle(accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                Text("\(draft.kind.title) · \(draft.isPublished ? "منشور" : "مسودة") · \(PlannerCalendar.text(for: draft.createdAt, format: "d MMMM yyyy"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if draft.alternativeBody != nil {
                    Text("صياغة جديدة بانتظار الاختيار")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.left")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(store.theme.soft.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

/// فتح مسودة وتعديلها. التعديلات تُحفظ تلقائيًا بعد توقف الكتابة.
private struct LearningDraftEditor: View {
    @EnvironmentObject private var store: PlannerStore
    let draft: LearningDraft
    let onClose: () -> Void

    @State private var title: String
    @State private var text: String
    @State private var showsAlternative = false
    @State private var saveTask: Task<Void, Never>?
    @State private var isDeletionPresented = false
    @State private var isRewritePresented = false
    @State private var isTaskSheetPresented = false
    @State private var isCopied = false

    private var accent: Color { store.theme.accent }
    private var isEnglish: Bool { draft.language == LearningPostLanguage.english.rawValue }

    init(draft: LearningDraft, onClose: @escaping () -> Void) {
        self.draft = draft
        self.onClose = onClose
        _title = State(initialValue: draft.title)
        _text = State(initialValue: draft.body)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    onClose()
                } label: {
                    Label("مسوداتي", systemImage: "chevron.right")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("\(draft.kind.title) · \(draft.isPublished ? "منشور" : "مسودة")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
            }
            Label("نص من النموذج، يُراجع قبل النشر", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            if draft.alternativeBody != nil { alternativeBar }
            if showsAlternative, let alternative = draft.alternativeBody {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(draft.alternativeTitle ?? draft.title)
                            .font(.headline)
                        Text(alternative)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .background(store.theme.soft.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
                .environment(\.layoutDirection, isEnglish ? .leftToRight : .rightToLeft)
            } else {
                RTLTextField(placeholder: "العنوان", text: $title)
                bodyEditor
                    .frame(maxHeight: .infinity)
                    .padding(8)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            }
            sources
            actions
        }
        .onChange(of: title) { _, _ in scheduleSave() }
        .onChange(of: text) { _, _ in scheduleSave() }
        .onDisappear { saveNow() }
        .alert("حذف المسودة؟", isPresented: $isDeletionPresented) {
            Button("حذف", role: .destructive) {
                saveTask?.cancel()
                store.deleteLearningDraft(draft.id)
                onClose()
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("تُحذف مسودة «\(draft.title)» نهائيًا. ملاحظاتك لا تتأثر.")
        }
        .sheet(isPresented: $isRewritePresented) {
            LearningPostOptionsSheet(title: "أعد الصياغة", options: rewriteOptions) { options in
                saveNow()
                Task {
                    await store.rewriteLearningDraft(draft.id, options: options)
                    showsAlternative = store.learningDrafts.first { $0.id == draft.id }?.alternativeBody != nil
                }
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $isTaskSheetPresented) {
            LearningTaskSheet(title: title, steps: LearningLogic.steps(from: text))
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private var bodyEditor: some View {
        if isEnglish {
            TextEditor(text: $text)
                .font(.body)
                .environment(\.layoutDirection, .leftToRight)
        } else {
            RTLTextEditor(text: $text)
                .font(.body)
        }
    }

    /// النسخة الحالية تبقى حتى يُعتمد غيرها.
    private var alternativeBar: some View {
        HStack(spacing: 8) {
            Picker("النسخة", selection: $showsAlternative) {
                Text("النسخة الحالية").tag(false)
                Text("الصياغة الجديدة").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Button("اعتمد الجديدة") {
                if let newBody = draft.alternativeBody {
                    title = draft.alternativeTitle ?? title
                    text = newBody
                }
                clearAlternative()
            }
            Button("احتفظ بالحالية") { clearAlternative() }
        }
        .font(.caption)
    }

    @ViewBuilder
    private var sources: some View {
        let ids = Set(draft.sourceEntryIDs)
        let entries = LearningLogic.sorted(store.learnings.filter { ids.contains($0.id) })
        if !entries.isEmpty {
            DisclosureGroup {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(entries) { entry in
                            Text("\(LearningEntryRow.dayTitle(for: entry.dayKey, withYear: true)): \(entry.text)")
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            } label: {
                Text("من \(LearningBook.countText(entries.count))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(isCopied ? "نُسخ" : "نسخ") { copy() }
            Button("تصدير") {
                saveNow()
                guard let current = store.learningDrafts.first(where: { $0.id == draft.id }),
                      let url = store.exportLearningDraft(current) else { return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .help("يحفظها ملفًا نصيًا في مجلد الكتاب")
            if draft.kind == .article {
                Button("أعد الصياغة…") { isRewritePresented = true }
                    .disabled(store.learningActivity != nil)
                Toggle("منشور", isOn: Binding(
                    get: { draft.isPublished },
                    set: { value in store.updateLearningDraft(draft.id) { $0.isPublished = value } }
                ))
                .toggleStyle(.checkbox)
            }
            if draft.kind == .apply {
                Button("أضف كمهمة…") { isTaskSheetPresented = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(LearningLogic.steps(from: text).isEmpty)
            }
            Spacer()
            Button("حذف", role: .destructive) { isDeletionPresented = true }
        }
        .font(.callout)
    }

    private var rewriteOptions: LearningPostOptions {
        var options = store.learningPostOptions
        options.language = LearningPostLanguage(rawValue: draft.language) ?? .arabic
        return options
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(title)\n\n\(text)", forType: .string)
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }

    private func clearAlternative() {
        showsAlternative = false
        saveTask?.cancel()
        store.updateLearningDraft(draft.id) { stored in
            stored.title = title
            stored.body = text
            stored.alternativeTitle = nil
            stored.alternativeBody = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        store.updateLearningDraft(draft.id) { stored in
            stored.title = title
            stored.body = text
        }
    }
}

/// اختيارات المنشور قبل كتابته أو إعادة صوغه. آخر اختيار يُعرض في المرة التالية.
struct LearningPostOptionsSheet: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    @State private var options: LearningPostOptions
    let onConfirm: (LearningPostOptions) -> Void

    /// «أعد الصياغة» لا تغيّر لغة النص.
    private var isRewrite: Bool { title == "أعد الصياغة" }

    init(title: String, options: LearningPostOptions, onConfirm: @escaping (LearningPostOptions) -> Void) {
        self.title = title
        _options = State(initialValue: options)
        self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title3.weight(.semibold))
            Picker("الطول", selection: $options.length) {
                ForEach(LearningPostLength.allCases) { length in
                    Text("\(length.title) (نحو \(length.words) كلمة)").tag(length)
                }
            }
            Picker("الأسلوب", selection: $options.style) {
                ForEach(LearningPostStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            if !isRewrite {
                Picker("اللغة", selection: $options.language) {
                    ForEach(LearningPostLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
            }
            Text(options.voice.isEmpty
                 ? "لمحاكاة أسلوبك في الكتابة: الإعدادات ← «أسلوبي في الكتابة»."
                 : "سيُحاكى أسلوبك المحفوظ في الإعدادات.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("إلغاء") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(isRewrite ? "أعد الصياغة" : "اكتب المسودة") {
                    store.rememberPostOptions(options)
                    onConfirm(options)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 400)
        .tint(store.theme.accent)
    }
}

/// تأكيد إضافة خطة «كيف أطبّقه» مهمةً. لا يُضاف شيء قبل الضغط على «إضافة».
private struct LearningTaskSheet: View {
    private struct Step: Identifiable {
        let id = UUID()
        let text: String
        var isIncluded = true
    }

    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var steps: [Step]
    @State private var deadline = PlannerCalendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var listID = TaskCategory.personal.rawValue

    init(title: String, steps: [String]) {
        _title = State(initialValue: title)
        _steps = State(initialValue: steps.map { Step(text: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("إضافة كمهمة")
                .font(.title3.weight(.semibold))
            RTLTextField(placeholder: "عنوان المهمة", text: $title)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($steps) { step in
                        Toggle(isOn: step.isIncluded) {
                            Text(step.wrappedValue.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            HStack(spacing: 14) {
                DatePicker("الموعد النهائي", selection: $deadline, displayedComponents: .date)
                    .fixedSize()
                TaskListPicker(selection: $listID)
                    .labelsHidden()
            }
            Text("الخطوات تُضاف بلا تواريخ.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("إلغاء") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("إضافة \(store.theme.symbol)") {
                    store.addTask(
                        fromSteps: steps.filter(\.isIncluded).map(\.text),
                        title: title,
                        deadline: deadline,
                        listID: listID
                    )
                    store.learningMessage = "أُضيفت المهمة «\(title)»."
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .tint(store.theme.accent)
        .environment(\.calendar, PlannerCalendar.current)
        .environment(\.locale, PlannerCalendar.locale)
    }
}
