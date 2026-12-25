import SwiftUI

/// اختيار قائمة المهمة: مبدّل حتى ثلاث قوائم، وقائمة منسدلة إن زادت.
struct TaskListPicker: View {
    @EnvironmentObject private var store: PlannerStore
    @Binding var selection: String

    var body: some View {
        let lists = store.visibleLists
        let picker = Picker("القائمة", selection: Binding(
            get: { store.validListID(selection) },
            set: { selection = $0 }
        )) {
            ForEach(lists) { list in
                Text(list.title).tag(list.id)
            }
        }
        if lists.count <= 3 {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
    }
}

/// زر نقل المهمة على بطاقتها: ينقلها مباشرة بين قائمتين، ويعرض القوائم إن زادت.
struct TaskMoveButton: View {
    @EnvironmentObject private var store: PlannerStore
    let task: PlannerTask

    var body: some View {
        let current = store.listID(for: task)
        let others = store.visibleLists.filter { $0.id != current }
        if others.count == 1, let target = others.first {
            Button {
                store.moveTask(task.id, toList: target.id)
            } label: {
                Image(systemName: icon(for: target))
            }
            .buttonStyle(.plain)
            .help("نقل إلى «\(target.title)»")
        } else if !others.isEmpty {
            Menu {
                ForEach(others) { target in
                    Button(target.title) { store.moveTask(task.id, toList: target.id) }
                }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("نقل إلى قائمة أخرى")
        }
    }

    /// الأيقونتان المعتادتان للقائمتين الأصليتين باسميهما، وسهمان لغيرهما.
    private func icon(for target: TaskList) -> String {
        guard store.visibleLists.allSatisfy(\.hasOriginalTitle) else { return "arrow.left.arrow.right" }
        return target.id == TaskCategory.work.rawValue ? "briefcase" : "house"
    }
}

/// قسم «القوائم» في الإعدادات: الاسم والسعة والترتيب والإضافة والحذف.
struct TaskListsSettingsSection: View {
    @EnvironmentObject private var store: PlannerStore
    @State private var editorPurpose: TaskListEditorSheet.Purpose?
    @State private var listPendingDeletion: TaskList?

    var body: some View {
        let visible = store.visibleLists
        let visibleIDs = visible.map(\.id)
        let hidden = store.lists.filter { !visibleIDs.contains($0.id) }

        Section {
            ForEach(visible) { list in
                HStack(spacing: 10) {
                    Stepper(
                        "\(list.title): حتى \(TaskPlanningPreferences.durationText(store.capacity(of: list))) يوميًا",
                        value: capacityBinding(for: list),
                        in: capacityRange(for: list),
                        step: 30
                    )
                    Menu {
                        actions(for: list, visibleIDs: visibleIDs)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("تعديل القائمة")
                }
            }
            ForEach(hidden) { list in
                HStack {
                    Text("\(list.title) (مخفية)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("إظهار") { store.setListHidden(false, listID: list.id) }
                }
            }
            Button {
                editorPurpose = .newList
            } label: {
                Label("إضافة قائمة", systemImage: "plus")
            }
            .disabled(store.lists.count >= TaskListLogic.maximumCount)
        } header: {
            Text("القوائم")
        } footer: {
            Text("السعة تُستخدم لاقتراح يوم البدء لكل مهمة والتنبيه حين يزدحم اليوم. تغيير الاسم أو الترتيب لا ينقل أي مهمة. الحد الأقصى \(TaskListLogic.maximumCount) قوائم.")
                .font(.caption)
        }
        .sheet(item: $editorPurpose) { purpose in
            TaskListEditorSheet(purpose: purpose)
                .environmentObject(store)
        }
        .sheet(item: $listPendingDeletion) { list in
            TaskListDeletionSheet(list: list)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private func actions(for list: TaskList, visibleIDs: [String]) -> some View {
        Button("إعادة تسمية…") { editorPurpose = .rename(list) }
        Button("نقل للأعلى") { store.moveList(list.id, by: -1) }
            .disabled(visibleIDs.first == list.id)
        Button("نقل للأسفل") { store.moveList(list.id, by: 1) }
            .disabled(visibleIDs.last == list.id)
        Divider()
        if list.isOriginal {
            // القائمة الأصلية تُخفى وهي فارغة ولا تُحذف، ليبقى ملف المهام مقروءًا في أي إصدار.
            Button("إخفاء") { store.setListHidden(true, listID: list.id) }
                .disabled(!store.canHideList(list.id))
        } else {
            Button("حذف القائمة…", role: .destructive) { listPendingDeletion = list }
        }
    }

    private func capacityBinding(for list: TaskList) -> Binding<Int> {
        Binding(
            get: { store.capacity(of: list) },
            set: { store.setCapacity($0, for: list.id) }
        )
    }

    private func capacityRange(for list: TaskList) -> ClosedRange<Int> {
        switch TaskCategory(rawValue: list.id) {
        case .work: 30...720
        case .personal: 0...480
        case nil: 0...720
        }
    }
}

/// إضافة قائمة أو إعادة تسميتها.
struct TaskListEditorSheet: View {
    enum Purpose: Identifiable {
        case newList
        case rename(TaskList)

        var id: String {
            switch self {
            case .newList: "new"
            case .rename(let list): list.id
            }
        }
    }

    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    let purpose: Purpose
    @State private var title: String
    @State private var problem: String?

    init(purpose: Purpose) {
        self.purpose = purpose
        if case .rename(let list) = purpose {
            _title = State(initialValue: list.title)
        } else {
            _title = State(initialValue: "")
        }
    }

    private var heading: String {
        if case .rename = purpose { return "إعادة تسمية القائمة" }
        return "قائمة جديدة"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(heading)
                .font(.title3.weight(.semibold))
            RTLTextField(placeholder: "اسم القائمة، مثل: الدراسة", text: $title) { save() }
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
        .frame(width: 360)
        .tint(store.theme.accent)
    }

    private func save() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let saved: Bool
        switch purpose {
        case .newList: saved = store.addList(title)
        case .rename(let list): saved = store.renameList(list.id, to: title)
        }
        if saved {
            dismiss()
        } else {
            problem = "توجد قائمة بهذا الاسم."
        }
    }
}

/// حذف قائمة مضافة: مهامها تنتقل إلى قائمة تُختار هنا، ولا تُحذف أي مهمة.
struct TaskListDeletionSheet: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    let list: TaskList
    @State private var targetID = ""

    var body: some View {
        let count = store.taskCount(inList: list.id)
        let targets = store.lists.filter { $0.id != list.id }
        let selected = targets.contains { $0.id == targetID } ? targetID : (targets.first?.id ?? "")

        VStack(alignment: .leading, spacing: 16) {
            Text("حذف قائمة «\(list.title)»؟")
                .font(.title3.weight(.semibold))
            if count > 0 {
                Text("في هذه القائمة مهام (العدد مع المنجزة: \(count)). تنتقل كلها إلى القائمة المختارة، ولا تُحذف أي مهمة.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("نقل المهام إلى", selection: Binding(
                    get: { selected },
                    set: { targetID = $0 }
                )) {
                    ForEach(targets) { target in
                        Text(target.title).tag(target.id)
                    }
                }
            } else {
                Text("القائمة فارغة، ولا تتأثر أي مهمة.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("إلغاء") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(count > 0 ? "نقل المهام وحذف القائمة" : "حذف القائمة", role: .destructive) {
                    store.deleteList(list.id, movingTasksTo: selected)
                    dismiss()
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .tint(store.theme.accent)
    }
}
