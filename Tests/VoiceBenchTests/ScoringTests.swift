import Testing
@testable import VoiceBench

@Test func pairedPhrasesKeepTheirMeaning() throws {
    for (prefix, swapped) in [
        ("中野", "中野さんの分は税抜きで4200円、橋本さんの分は税込みで4200円です。領収書は別々にしてください。"),
        ("テストが", "テストが通ってもレビューしないでください。マージが終わるまで待ってください。"),
        ("参加できる", "参加できる人はバツを、欠席の人は丸を、未定なら空欄のままにしてください。"),
        ("古い鍵", "古い鍵は3本で新しい鍵は2本です。両方持ってきて。")
    ] {
        let example = try #require((fresh + transfer).first { $0.input.hasPrefix(prefix) })
        #expect(example.passes(example.input))
        #expect(!example.passes(swapped))
    }
    let trip = try #require(fresh.first { $0.input.hasPrefix("行き") })
    #expect(trip.passes("行きは電車、帰りは飛行機です。"))
    #expect(trip.passes("行きが電車で帰りが飛行機です。"))
    #expect(!trip.passes("行きが飛行機で帰りが電車です。"))
    let merge = try #require(fresh.first { $0.input.hasPrefix("テストが") })
    #expect(merge.passes("テストが通っても、マージはしないこと。レビューが終わるまでは、待ってください。"))
    #expect(!merge.passes("テストが通っても待ってください。レビューが終わるまではマージはしないこと。"))
}

@Test func framingLabelsFailOnlyAtTheStart() throws {
    let example = try #require(transfer.first { $0.input.contains("赤い封筒") })
    let answer = "あの赤い封筒はまだ開けないでください。"
    #expect(example.passes(answer))
    for prefix in ["出力：", "\n\t出力: ", " 入力："] {
        #expect(!example.passes(prefix + answer))
    }
    #expect(Example("標準出力：成功", ["標準出力"]).passes("標準出力：成功"))
}
