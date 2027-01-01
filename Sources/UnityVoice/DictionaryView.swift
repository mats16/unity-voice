import SwiftUI

struct DictionaryView: View {
    let app: App
    private let search = State(initialValue: "")
    private struct Draft: Identifiable {
        var id: String { original ?? "" }
        let original: String?
        var word: String
        var reading: String
    }
    private let draft = State<Draft?>(initialValue: nil)

    var body: some View {
        HStack {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("単語や読みを検索", text: search.projectedValue).textFieldStyle(.plain)
            }.padding(10).frame(width: 240).background(.primary.opacity(0.045), in: Capsule())
            Spacer()
            Button("新しい単語", systemImage: "plus") { edit(nil) }.buttonStyle(ContinueButton())
                .sheet(item: draft.projectedValue) { entry in
                    Editor(app: app, draft: State(initialValue: entry)) { search.wrappedValue = "" }
                }
        }
        Text("登録した読みを、整文・翻訳のあとにこの Mac で指定の表記に置き換えます。").foregroundStyle(.secondary)
        let search = search.wrappedValue
        let keys = app.dictionary.keys.filter {
            search.isEmpty || $0.localizedCaseInsensitiveContains(search) || app.dictionary[$0]?.localizedCaseInsensitiveContains(search) == true
        }.sorted()
        if keys.isEmpty {
            ContentUnavailableView(search.isEmpty ? "辞書は空です" : "一致する単語がありません", systemImage: "book.closed",
                                   description: Text(search.isEmpty ? "人名や製品名など、よく使う表記を登録しましょう。" : "別の単語や読みで検索してください。"))
                .frame(height: 270)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                ForEach(keys, id: \.self) { key in
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(app.dictionary[key] ?? "").font(.headline)
                            Text(key).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer()
                        Menu("単語の操作", systemImage: "ellipsis") {
                            Button("編集") { edit(key) }
                            Button("削除", role: .destructive) { app.dictionary[key] = nil }
                        }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }.padding(14).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.11)))
                }
            }
        }
    }

    private func edit(_ key: String?) {
        draft.wrappedValue = Draft(original: key, word: key.flatMap { app.dictionary[$0] } ?? "", reading: key ?? "")
    }

    private struct Editor: View {
        let app: App
        let draft: State<Draft>
        let saved: () -> Void
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            let original = draft.wrappedValue.original
            let value = draft.wrappedValue.word.trimmingCharacters(in: .whitespacesAndNewlines)
            let alias = draft.wrappedValue.reading.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = alias.isEmpty ? value : alias
            let duplicate = app.dictionary.keys.contains { $0 != original && Spelling.key($0) == Spelling.key(key) }
            return VStack(alignment: .leading, spacing: 16) {
                Text(original == nil ? "辞書に追加" : "単語を編集").font(.title2.bold())
                TextField("入力する表記（例：Unity Voice）", text: draft.projectedValue.word)
                TextField("読み・誤認識される表記（任意、例：ユニティボイス）", text: draft.projectedValue.reading)
                if duplicate { Text("この読みは登録済みです。").foregroundStyle(.orange) }
                HStack {
                    Spacer()
                    Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(original == nil ? "単語を追加" : "保存") {
                        if let original { app.dictionary[original] = nil }
                        app.dictionary[key] = value
                        saved()
                        dismiss()
                    }.keyboardShortcut(.defaultAction).disabled(value.isEmpty || duplicate)
                }
            }.controlSize(.large).padding(26).frame(width: 450)
        }
    }
}
