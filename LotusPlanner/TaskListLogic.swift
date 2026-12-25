import Foundation

/// منطق قوائم المهام: دوال ثابتة النتائج بلا واجهة ولا تخزين.
enum TaskListLogic {
    static let maximumCount = 8
    static let titleLimit = 30

    /// القوائم كما يعرضها التطبيق: الأصليتان موجودتان دائمًا، ولا معرّف مكرر.
    static func normalized(_ lists: [TaskList]) -> [TaskList] {
        var seen: Set<String> = []
        var result = lists.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        for list in TaskList.originals where !seen.contains(list.id) {
            result.append(list)
        }
        return result
    }

    /// قائمة المهمة الفعلية. قائمة غير معروفة (حُذفت أو فُقد ملفها) تعيد المهمة إلى قائمتها
    /// الأصلية، فلا تختفي مهمة أبدًا.
    static func listID(of task: PlannerTask, in lists: [TaskList]) -> String {
        if let listID = task.listID, lists.contains(where: { $0.id == listID }) { return listID }
        return task.category.rawValue
    }

    /// القوائم الظاهرة: كل ما لم يُخفَ، وأي قائمة مخفية وصلتها مهمة. ولا تخلو من قائمة واحدة.
    static func visibleLists(_ lists: [TaskList], tasks: [PlannerTask], at date: Date) -> [TaskList] {
        let used = Set(tasks.filter { $0.isVisible(at: date) }.map { listID(of: $0, in: lists) })
        let visible = lists.filter { !$0.isHidden || used.contains($0.id) }
        return visible.isEmpty ? Array(lists.prefix(1)) : visible
    }

    /// يضع المهمة في قائمة. القائمتان الأصليتان تُحفظان في `category` كما كانتا دائمًا،
    /// والمضافة في `listID` مع `category` احتياطية يقرؤها إصدار أقدم.
    static func place(_ task: inout PlannerTask, in listID: String) {
        if let original = TaskCategory(rawValue: listID) {
            task.category = original
            task.listID = nil
        } else {
            task.category = .personal
            task.listID = listID
        }
    }

    static func cleanedTitle(_ title: String) -> String {
        let oneLine = title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return String(oneLine.prefix(titleLimit))
    }

    /// اسم صالح: غير فارغ ولا تحمله قائمة أخرى.
    static func isAvailable(_ title: String, in lists: [TaskList], excluding listID: String? = nil) -> Bool {
        let name = LearningLogic.normalizedName(cleanedTitle(title))
        guard !name.isEmpty else { return false }
        return !lists.contains { $0.id != listID && LearningLogic.normalizedName($0.title) == name }
    }

    static func rename(_ listID: String, to title: String, in lists: inout [TaskList]) -> Bool {
        guard isAvailable(title, in: lists, excluding: listID),
              let index = lists.firstIndex(where: { $0.id == listID }) else { return false }
        lists[index].title = cleanedTitle(title)
        return true
    }

    static func add(_ title: String, to lists: inout [TaskList], now: Date = .now) -> Bool {
        guard lists.count < maximumCount, isAvailable(title, in: lists) else { return false }
        lists.append(TaskList(id: UUID().uuidString, title: cleanedTitle(title), createdAt: now))
        return true
    }

    /// يحرّك القائمة خطوة واحدة متجاوزًا القوائم المخفية التي لا تُرى.
    static func move(_ listID: String, by offset: Int, visibleIDs: [String], in lists: inout [TaskList]) {
        guard let position = visibleIDs.firstIndex(of: listID), visibleIDs.indices.contains(position + offset),
              let source = lists.firstIndex(where: { $0.id == listID }) else { return }
        let neighborID = visibleIDs[position + offset]
        let list = lists.remove(at: source)
        guard let target = lists.firstIndex(where: { $0.id == neighborID }) else {
            lists.insert(list, at: source)
            return
        }
        lists.insert(list, at: offset > 0 ? target + 1 : target)
    }

    /// يحذف قائمة مضافة وينقل كل مهامها، المنجزة وغيرها. القائمتان الأصليتان لا تُحذفان.
    /// يعيد false دون أي تغيير إن لم تكن الوجهة صالحة.
    static func delete(
        _ listID: String,
        movingTasksTo targetID: String,
        lists: inout [TaskList],
        tasks: inout [PlannerTask]
    ) -> Bool {
        guard TaskCategory(rawValue: listID) == nil, listID != targetID,
              lists.contains(where: { $0.id == listID }),
              lists.contains(where: { $0.id == targetID }) else { return false }
        for index in tasks.indices where tasks[index].listID == listID {
            place(&tasks[index], in: targetID)
        }
        lists.removeAll { $0.id == listID }
        return true
    }
}
