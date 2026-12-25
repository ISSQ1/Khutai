import Foundation

/// كل ما يحتاجه بناء «كتابي». قيم بسيطة، فيُبنى الكتاب خارج الخيط الرئيسي.
struct LearningBookInput: Equatable, Sendable {
    var entries: [LearningEntry]
    var library: LearningLibrary
    var drafts: [LearningDraft]
    var theme: PlannerTheme

    /// آخر تغيير في المحتوى نفسه، فلا يتغير ملف الكتاب إن لم يتغير ما فيه.
    var lastChange: Date? {
        let entryDates = entries.map { $0.updatedAt ?? $0.createdAt }
        let draftDates = drafts.map { $0.updatedAt ?? $0.createdAt }
        return (entryDates + draftDates).max()
    }
}

enum LearningBookError: LocalizedError {
    case folderMissing
    case foreignFile(String)
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .folderMissing:
            "تعذر تحديث «كتابي»: مجلد الكتاب غير موجود. يمكن اختياره من جديد من الإعدادات."
        case .foreignFile(let name):
            "لم يُحدَّث «كتابي»: في المجلد ملف باسم «\(name)» لم يكتبه خُطاي، فتُرك كما هو. يمكن اختيار مجلد آخر من الإعدادات."
        case .writeFailed:
            "تعذر حفظ «كتابي» في المجلد المختار. يرجى التحقق من إذن الوصول إليه أو اختيار مجلد آخر من الإعدادات."
        }
    }
}

/// «كتابي»: صفحة ويب مكتفية بذاتها ونسخة نصية، يبنيهما خُطاي من قالب ثابت بلا نموذج ولا إنترنت.
enum LearningBook {
    static let htmlName = "كتابي.html"
    static let markdownName = "ملاحظاتي.md"
    static let dataFolderName = "نسخة-البيانات"
    /// علامة داخل ملفات خُطاي، فلا يُستبدل ملف يشاركها الاسم ولم يكتبه التطبيق.
    static let marker = "khutai-book"

    // MARK: - الفصول

    struct Chapter {
        let id: String
        let title: String
        let entries: [LearningEntry]
        let sections: [Chapter]

        var count: Int { entries.count + sections.reduce(0) { $0 + $1.count } }
    }

    static func chapters(for input: LearningBookInput) -> [Chapter] {
        let grouped = LearningLogic.entriesByTopic(input.entries, in: input.library)
        var chapters = LearningLogic.mainTopics(in: input.library).map { main in
            Chapter(
                id: "t-\(main.id.uuidString)",
                title: main.title,
                entries: grouped[main.id] ?? [],
                sections: LearningLogic.subtopics(of: main.id, in: input.library)
                    .map { sub in
                        Chapter(id: "t-\(sub.id.uuidString)", title: sub.title, entries: grouped[sub.id] ?? [], sections: [])
                    }
                    .filter { $0.count > 0 }
            )
        }
        .filter { $0.count > 0 }
        if let loose = grouped[nil], !loose.isEmpty {
            chapters.append(Chapter(id: "t-none", title: "غير مصنّف", entries: loose, sections: []))
        }
        return chapters
    }

    private static func dayText(_ dayKey: String) -> String {
        guard let date = PlannerStorage.date(fromKey: dayKey) else { return dayKey }
        return PlannerCalendar.text(for: date, format: "d MMMM yyyy")
    }

    private static func monthText(_ monthKey: String) -> String {
        guard let date = PlannerStorage.date(fromKey: "\(monthKey)-01") else { return monthKey }
        return PlannerCalendar.text(for: date, format: "MMMM yyyy")
    }

    static func articles(in input: LearningBookInput) -> [LearningDraft] {
        input.drafts.filter { $0.kind == .article }.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - النسخة النصية

    static func markdown(for input: LearningBookInput) -> String {
        func lines(for entries: [LearningEntry]) -> String {
            entries.map { entry in
                let text = entry.text.replacingOccurrences(of: "\n", with: "\n  ")
                return "- **\(dayText(entry.dayKey)):** \(text)"
            }
            .joined(separator: "\n")
        }
        var parts = ["<!-- \(marker) -->\n# ملاحظاتي"]
        for chapter in chapters(for: input) {
            parts.append("## \(chapter.title)")
            if !chapter.entries.isEmpty { parts.append(lines(for: chapter.entries)) }
            for section in chapter.sections {
                parts.append("### \(section.title)")
                parts.append(lines(for: section.entries))
            }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    // MARK: - صفحة الويب

    /// تهريب كامل، فأي رمز في ملاحظة يظهر كما كُتب ولا يصير جزءًا من الصفحة.
    static func escaped(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for character in text.unicodeScalars {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default: result.unicodeScalars.append(character)
            }
        }
        return result
    }

    static func countText(_ count: Int) -> String {
        switch count {
        case 1: "ملاحظة واحدة"
        case 2: "ملاحظتان"
        case 3...10: "\(count) ملاحظات"
        default: "\(count) ملاحظة"
        }
    }

    private static func topicCountText(_ count: Int) -> String {
        switch count {
        case 1: "قسم واحد"
        case 2: "قسمان"
        case 3...10: "\(count) أقسام"
        default: "\(count) قسمًا"
        }
    }

    private static func noteHTML(_ entry: LearningEntry) -> String {
        """
        <article class="note"><p class="date">\(escaped(dayText(entry.dayKey)))</p>\
        <p class="text" dir="auto">\(escaped(entry.text))</p>\
        <button class="copy js" type="button" data-copy="note">نسخ</button></article>
        """
    }

    private static func chapterHTML(_ chapter: Chapter, level: Int) -> String {
        let notes = chapter.entries.map(noteHTML).joined(separator: "\n")
        let sections = chapter.sections.map { chapterHTML($0, level: level + 1) }.joined(separator: "\n")
        return """
        <details class="chapter level-\(level)" id="\(chapter.id)" open>
        <summary><h\(level) dir="auto">\(escaped(chapter.title))</h\(level)><span class="count">\(countText(chapter.count))</span></summary>
        <button class="copy-all js" type="button" data-copy="chapter">نسخ القسم</button>
        \(notes)
        \(sections)
        </details>
        """
    }

    private static func contentsHTML(_ chapters: [Chapter], hasArticles: Bool) -> String {
        var items = chapters.map { chapter -> String in
            let children = chapter.sections.map {
                "<li><a href=\"#\($0.id)\"><span dir=\"auto\">\(escaped($0.title))</span> <b>\($0.count)</b></a></li>"
            }.joined()
            return "<li><a href=\"#\(chapter.id)\"><span dir=\"auto\">\(escaped(chapter.title))</span> <b>\(chapter.count)</b></a>"
                + (children.isEmpty ? "" : "<ul>\(children)</ul>") + "</li>"
        }
        if hasArticles { items.append("<li><a href=\"#articles\"><span>مقالاتي</span></a></li>") }
        return "<ul>\(items.joined())</ul>"
    }

    private static func articleHTML(_ draft: LearningDraft) -> String {
        """
        <details class="article-item">
        <summary><h3 dir="auto">\(escaped(draft.title))</h3><span class="count">\(draft.isPublished ? "منشور" : "مسودة")</span></summary>
        <article class="note"><p class="date">\(escaped(dayText(PlannerStorage.dateKey(for: draft.createdAt)))) · صاغه النموذج من ملاحظاتي</p>\
        <p class="text" dir="auto">\(escaped(draft.body))</p>\
        <button class="copy js" type="button" data-copy="note">نسخ</button></article>
        </details>
        """
    }

    static func html(for input: LearningBookInput) -> String {
        let chapters = chapters(for: input)
        let articles = articles(in: input)
        let topicCount = chapters.filter { $0.id != "t-none" }.count
        let updated = input.lastChange.map { PlannerCalendar.text(for: $0, format: "d MMMM yyyy") }

        var stats = [countText(input.entries.count)]
        if topicCount > 0 { stats.append(topicCountText(topicCount)) }
        if let updated { stats.append("آخر تحديث \(updated)") }

        let byTopic = chapters.map { chapterHTML($0, level: 2) }.joined(separator: "\n")
        let months = Dictionary(grouping: LearningLogic.sorted(input.entries)) {
            LearningLogic.monthKey(ofDayKey: $0.dayKey)
        }
        let byDate = months.keys.sorted(by: >).map { key in
            chapterHTML(Chapter(id: "m-\(key)", title: monthText(key), entries: months[key] ?? [], sections: []), level: 2)
        }
        .joined(separator: "\n")
        let articlesSection = articles.isEmpty ? "" : """
        <section id="articles"><h2 class="part">مقالاتي</h2>
        \(articles.map(articleHTML).joined(separator: "\n"))
        </section>
        """
        let empty = input.entries.isEmpty ? "<p class=\"empty\">الكتاب يبدأ من أول ملاحظة في «تعلّمت اليوم».</p>" : ""

        return """
        <!doctype html>
        <html lang="ar" dir="rtl">
        <head>
        <meta charset="utf-8">
        <meta name="generator" content="\(marker)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
        <title>كتابي</title>
        <style>
        :root { \(palette(for: input.theme)) }
        \(styles)
        </style>
        </head>
        <body>
        <header class="cover">
        <p class="symbol">\(input.theme.symbol)</p>
        <h1>كتابي</h1>
        <p class="motto">مما تعلّمت يومًا بعد يوم</p>
        <p class="stats">\(escaped(stats.joined(separator: " · ")))</p>
        </header>
        <input type="radio" name="view" id="view-topics" checked><input type="radio" name="view" id="view-dates">
        <div class="bar">
        <div class="views"><label for="view-topics">بالأقسام</label><label for="view-dates">بالتاريخ</label></div>
        <input class="search js" type="search" placeholder="بحث في الكتاب" aria-label="بحث في الكتاب">
        <div class="folds js"><button type="button" data-fold="open">فتح الكل</button><button type="button" data-fold="close">طي الكل</button></div>
        </div>
        <p class="no-results" hidden>لا نتائج مطابقة.</p>
        <div class="layout">
        <nav class="contents" aria-label="الفهرس"><h2>الفهرس</h2>\(contentsHTML(chapters, hasArticles: !articles.isEmpty))</nav>
        <main>
        \(empty)
        <div class="view topics">
        \(byTopic)
        </div>
        <div class="view dates">
        \(byDate)
        </div>
        \(articlesSection)
        </main>
        </div>
        <script>
        \(script)
        </script>
        </body>
        </html>

        """
    }

    private static func palette(for theme: PlannerTheme) -> String {
        switch theme {
        case .lotus: "--accent: #6b1c3d; --soft: #f7e6eb; --line: #ecd3db; --paper: #fffafb;"
        case .stars: "--accent: #213d73; --soft: #e3edfa; --line: #cfddf0; --paper: #fafcff;"
        }
    }

    /// كل المحتوى مقروء بلا سكربت: الطي بعناصر details، والتبديل بين العرضين بـ CSS وحده.
    private static let styles = """
    * { box-sizing: border-box; }
    html { scroll-behavior: smooth; scroll-padding-top: 84px; -webkit-text-size-adjust: 100%; }
    body { margin: 0; background: var(--paper); color: #2b2327; font: 17px/1.85 -apple-system, "SF Arabic", "Geeza Pro", "Segoe UI", Tahoma, sans-serif; }
    .js, #view-topics, #view-dates { display: none; }
    .has-js .js { display: revert; }
    .has-js .folds.js { display: flex; }
    .cover { background: var(--soft); text-align: center; padding: 56px 20px 44px; border-bottom: 1px solid var(--line); }
    .cover p { margin: 0; }
    .symbol { font-size: 44px; line-height: 1.3; }
    h1 { color: var(--accent); font-size: 42px; line-height: 1.4; margin: 6px 0; }
    .motto { font-size: 18px; }
    .cover .stats { color: #6d5f65; font-size: 14px; margin-top: 14px; }
    .bar { position: sticky; top: 0; z-index: 2; display: flex; flex-wrap: wrap; gap: 10px; align-items: center; padding: 12px 20px; background: var(--paper); border-bottom: 1px solid var(--line); }
    .views { display: flex; background: var(--soft); border-radius: 999px; padding: 3px; }
    .views label { padding: 4px 16px; border-radius: 999px; cursor: pointer; font-size: 15px; }
    #view-topics:checked ~ .bar label[for="view-topics"], #view-dates:checked ~ .bar label[for="view-dates"] { background: var(--accent); color: #fff; }
    #view-topics:checked ~ .layout .dates, #view-dates:checked ~ .layout .topics, #view-dates:checked ~ .layout .contents { display: none; }
    .search { flex: 1 1 200px; min-width: 0; font: inherit; font-size: 16px; padding: 6px 14px; border: 1px solid var(--line); border-radius: 999px; background: #fff; color: inherit; }
    .folds { gap: 8px; }
    button { font: inherit; font-size: 13px; color: var(--accent); background: none; border: 1px solid var(--line); border-radius: 999px; padding: 2px 12px; cursor: pointer; }
    button:hover { background: var(--soft); }
    :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
    .layout { max-width: 1080px; margin: 0 auto; padding: 28px 20px 80px; display: grid; gap: 36px; }
    .contents { font-size: 15px; }
    .contents h2 { font-size: 17px; color: var(--accent); margin: 0 0 8px; }
    .contents ul { list-style: none; margin: 0; padding: 0; }
    .contents ul ul { padding-inline-start: 16px; border-inline-start: 1px solid var(--line); }
    .contents a { display: flex; justify-content: space-between; gap: 10px; padding: 3px 8px; border-radius: 8px; color: inherit; text-decoration: none; }
    .contents a:hover { background: var(--soft); }
    .contents b { font-weight: 400; color: #8a7a81; font-size: 13px; }
    main { min-width: 0; }
    summary { display: flex; align-items: baseline; gap: 12px; cursor: pointer; list-style: none; }
    summary::-webkit-details-marker { display: none; }
    summary::before { content: "›"; color: var(--accent); font-size: 20px; line-height: 1; }
    details[open] > summary::before { transform: rotate(-90deg); }
    summary h2, summary h3 { margin: 0; color: var(--accent); line-height: 1.5; overflow-wrap: anywhere; }
    summary h2 { font-size: 26px; }
    summary h3 { font-size: 20px; }
    .count { color: #8a7a81; font-size: 13px; white-space: nowrap; }
    .level-2 { padding-bottom: 28px; margin-bottom: 28px; border-bottom: 1px solid var(--line); }
    .level-3 { margin: 22px 0 0; padding-inline-start: 18px; border-inline-start: 2px solid var(--soft); }
    .copy-all { margin-top: 8px; }
    .note { padding: 14px 0; border-bottom: 1px dashed var(--line); }
    .note:last-of-type { border-bottom: 0; }
    .note p { margin: 0; }
    .date { color: #8a7a81; font-size: 13px; }
    .text { white-space: pre-wrap; overflow-wrap: anywhere; }
    .note .copy { margin-top: 6px; }
    .part { color: var(--accent); font-size: 26px; margin: 0 0 12px; }
    .article-item { margin-bottom: 14px; }
    .empty, .no-results { text-align: center; color: #6d5f65; padding: 30px 20px; }
    [hidden] { display: none !important; }
    @media (min-width: 900px) {
      .layout { grid-template-columns: 240px minmax(0, 1fr); }
      #view-dates:checked ~ .layout { grid-template-columns: minmax(0, 1fr); max-width: 800px; }
      .contents { position: sticky; top: 84px; align-self: start; max-height: calc(100vh - 110px); overflow: auto; }
    }
    @media print { .bar, .contents, button { display: none !important; } .layout { display: block; padding: 0; } body { background: #fff; } .note { break-inside: avoid; } }
    """

    private static let script = #"""
    (function () {
      var root = document.documentElement;
      root.classList.add('has-js');
      function plain(text) {
        return text.toLowerCase()
          .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
          .replace(/[\u0623\u0625\u0622\u0671]/g, '\u0627')
          .replace(/\u0629/g, '\u0647').replace(/\u0649/g, '\u064A');
      }
      var notes = Array.prototype.slice.call(document.querySelectorAll('.note'));
      notes.forEach(function (note) {
        var title = note.closest('.article-item');
        note.key = plain((title ? title.querySelector('h3').textContent + ' ' : '') + note.querySelector('.text').textContent);
      });
      var groups = Array.prototype.slice.call(document.querySelectorAll('main details'));
      var search = document.querySelector('.search');
      var noResults = document.querySelector('.no-results');
      function filter() {
        var query = plain(search.value.trim());
        notes.forEach(function (note) { note.hidden = query !== '' && note.key.indexOf(query) === -1; });
        groups.forEach(function (group) {
          group.hidden = query !== '' && !group.querySelector('.note:not([hidden])');
          if (query !== '' && !group.hidden) { group.open = true; }
        });
        var articles = document.getElementById('articles');
        if (articles) { articles.hidden = query !== '' && !articles.querySelector('.note:not([hidden])'); }
        noResults.hidden = query === '' || !!document.querySelector('.note:not([hidden])');
      }
      search.addEventListener('input', filter);
      function copy(text, button) {
        function done() {
          var old = button.dataset.label || button.textContent;
          button.dataset.label = old;
          button.textContent = 'نُسخ';
          setTimeout(function () { button.textContent = old; }, 1400);
        }
        function fallback() {
          var area = document.createElement('textarea');
          area.value = text;
          area.style.position = 'fixed';
          area.style.opacity = '0';
          document.body.appendChild(area);
          area.select();
          var ok = false;
          try { ok = document.execCommand('copy'); } catch (error) { ok = false; }
          area.remove();
          if (ok) { done(); }
        }
        if (navigator.clipboard && window.isSecureContext) {
          navigator.clipboard.writeText(text).then(done, fallback);
        } else { fallback(); }
      }
      document.addEventListener('click', function (event) {
        var button = event.target.closest('button');
        if (!button) { return; }
        if (button.dataset.fold) {
          groups.forEach(function (group) { group.open = button.dataset.fold === 'open'; });
        } else if (button.dataset.copy === 'note') {
          copy(button.closest('.note').querySelector('.text').textContent, button);
        } else if (button.dataset.copy === 'chapter') {
          var chapter = button.closest('details');
          var texts = Array.prototype.map.call(chapter.querySelectorAll('.text'), function (item) { return item.textContent; });
          copy(chapter.querySelector('h2, h3').textContent + '\n\n' + texts.join('\n\n'), button);
        }
      });
      document.querySelectorAll('.contents a').forEach(function (link) {
        link.addEventListener('click', function () {
          var target = document.getElementById(link.getAttribute('href').slice(1));
          while (target) { if (target.tagName === 'DETAILS') { target.open = true; } target = target.parentElement; }
        });
      });
    })();
    """#

    // MARK: - الكتابة إلى المجلد

    /// يكتب ملفات الكتاب الثلاثة في المجلد المختار، ولا يقرأ منه بيانات ولا يحذف منه شيئًا.
    static func write(_ input: LearningBookInput, to folder: URL, dataFiles: [URL], now: Date = .now) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LearningBookError.folderMissing
        }
        // نتحقق من الملفين أولًا، فلا يُكتب شيء إن كان أحدهما ليس لخُطاي.
        let htmlURL = folder.appendingPathComponent(htmlName)
        let markdownURL = folder.appendingPathComponent(markdownName)
        for url in [htmlURL, markdownURL] {
            guard try isOurs(url) else { throw LearningBookError.foreignFile(url.lastPathComponent) }
        }
        do {
            try writeIfChanged(Data(html(for: input).utf8), to: htmlURL)
            try writeIfChanged(Data(markdown(for: input).utf8), to: markdownURL)
            try copyData(dataFiles, entries: input.entries, to: folder, now: now)
        } catch {
            throw LearningBookError.writeFailed
        }
    }

    /// يصدّر مسودة إلى ملف نصي جديد في مجلد «مسودات» داخل مجلد الكتاب.
    static func export(_ draft: LearningDraft, to folder: URL) throws -> URL {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else { throw LearningBookError.folderMissing }
        let draftsFolder = folder.appendingPathComponent("مسودات", isDirectory: true)
        let forbidden = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.newlines).union(.controlCharacters)
        let safeTitle = draft.title.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let baseName = safeTitle.isEmpty ? "مسودة" : String(safeTitle.prefix(60))
        do {
            try fileManager.createDirectory(at: draftsFolder, withIntermediateDirectories: true)
            var url = draftsFolder.appendingPathComponent("\(baseName).md")
            var number = 2
            while fileManager.fileExists(atPath: url.path) {
                url = draftsFolder.appendingPathComponent("\(baseName) \(number).md")
                number += 1
            }
            try Data("# \(draft.title)\n\n\(draft.body)\n".utf8).write(to: url, options: .atomic)
            return url
        } catch {
            throw LearningBookError.writeFailed
        }
    }

    private static func isOurs(_ url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let data = try? Data(contentsOf: url) else { throw LearningBookError.writeFailed }
        return data.isEmpty || String(decoding: data.prefix(1_000), as: UTF8.self).contains(marker)
    }

    private static func writeIfChanged(_ data: Data, to url: URL) throws {
        if let current = try? Data(contentsOf: url), current == data { return }
        try data.write(to: url, options: .atomic)
    }

    /// نسخة من ملفات البيانات للاسترجاع. إن كانت في المجلد نسخة لا تشترك مع الملاحظات الحالية
    /// في شيء (ماك جديد مثلًا) تُحفظ جانبًا باسم آخر بدل استبدالها.
    private static func copyData(_ files: [URL], entries: [LearningEntry], to folder: URL, now: Date) throws {
        let fileManager = FileManager.default
        let destination = folder.appendingPathComponent(dataFolderName, isDirectory: true)
        let oldEntriesURL = destination.appendingPathComponent("learnings.json")
        if fileManager.fileExists(atPath: oldEntriesURL.path) {
            let oldEntries = (try? JSONDecoder().decode([LearningEntry].self, from: Data(contentsOf: oldEntriesURL)))
            let currentIDs = Set(entries.map(\.id))
            let isUnrelated = oldEntries.map { old in
                !old.isEmpty && !old.contains { currentIDs.contains($0.id) }
            } ?? true
            if isUnrelated {
                let stamp = "\(PlannerStorage.dateKey(for: now))-\(Int(now.timeIntervalSince1970))"
                try fileManager.moveItem(
                    at: destination,
                    to: folder.appendingPathComponent("\(dataFolderName)-سابقة-\(stamp)", isDirectory: true)
                )
            }
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in files where fileManager.fileExists(atPath: file.path) {
            try writeIfChanged(Data(contentsOf: file), to: destination.appendingPathComponent(file.lastPathComponent))
        }
    }
}
