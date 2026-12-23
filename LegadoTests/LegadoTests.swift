import XCTest
@testable import Legado

final class LegadoTests: XCTestCase {
    func testCSSXPathJSONPathAndRegexRules() throws {
        let html = """
        <div class=\"result\"><a href=\"/book/1\">第一本</a><span>作者甲</span></div>
        <div class=\"result\"><a href=\"/book/2\">第二本</a><span>作者乙</span></div>
        """
        let rule = Rule()
        XCTAssertEqual(try rule.value("class.result.-1@text", html), "第二本作者乙")
        XCTAssertEqual(try rule.value(".result@text", html), "第一本作者甲\n第二本作者乙")
        XCTAssertEqual(try rule.value(":(第一本)", html), "第一本")

        let jsonText = #"{"items":[{"title":"甲"},{"title":"乙"}]}"#
        XCTAssertEqual(try rule.list("$.items.*.title", jsonText), ["甲", "乙"])
    }

    func testJavaScriptExpansionAndUnsupportedAPIError() throws {
        let script = Script(vars: ["speakText": "中文 \"引号\"\n下一行", "speed": 1.2])
        XCTAssertEqual(try script.expand("{{speakText}}"), "中文 \"引号\"\n下一行")
        XCTAssertEqual(try script.expand("{\"text\":\"{{speakText}}\",\"speed\":{{speed}}}", .json), #"{"text":"中文 \"引号\"\n下一行","speed":1.2}"#)
        XCTAssertThrowsError(try script.eval("java.connect('https://example.com')")) { error in
            XCTAssertTrue(error.localizedDescription.contains("不支持") || error.localizedDescription.contains("错误"))
        }
    }

    func testAndroidHTTPVoiceImportAndFishRequest() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "httpTTS", withExtension: "json"))
        let batch = try ImportBatch.read(Data(contentsOf: fixture), kind: .tts)
        XCTAssertEqual(batch.entries.count, 2)
        XCTAssertTrue(batch.entries.allSatisfy { $0.kind == .tts })

        let fish = try VoiceConfig.fish.config()
        let voice = VoiceConfig(fish)
        let request = try voice.request("中文 \"引号\"", speed: 1.1, key: "secret")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertTrue(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("中文"))
        XCTAssertFalse(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("{{speakText}}"))
    }

    func testTextImportAndEPUBImport() throws {
        let text = "序言\n内容\n第一章 春天\n第一段\n第二章 夏天\n第二段"
        let parsed = try LocalBooks.txt(Data(text.utf8), name: "本地书")
        XCTAssertEqual(parsed.0.chapters.count, 3)
        XCTAssertEqual(parsed.0.chapters.first?.title, "序")
        XCTAssertTrue(parsed.1.values.contains { $0.contains("第一段") })

        let epub = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sample", withExtension: "epub"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try LocalBooks.epub(epub, root: root)
        XCTAssertEqual(result.0.book.name, "夏日")
        XCTAssertEqual(result.0.book.author, "小舟")
        XCTAssertEqual(result.0.chapters.count, 2)
        XCTAssertTrue(result.1.values.contains { $0.contains("初夏") })
    }

    func testPortableExportRemovesCredentials() throws {
        let config = Config(.tts, [
            "id": 7,
            "name": "测试",
            "url": "https://example.com?api_key=secret",
            "header": #"{"Authorization":"Bearer secret","Content-Type":"application/json"}"#
        ])
        let exported = String(decoding: try Portable.export([config]), as: UTF8.self)
        XCTAssertFalse(exported.contains("secret"))
        XCTAssertTrue(exported.contains("Content-Type"))
    }

    func testAndroidBookshelfMetadataImport() throws {
        let json = #"[{"bookUrl":"https://example.com/book/1","origin":"https://example.com","name":"安卓书","author":"作者","totalChapterNum":12,"durChapterIndex":3,"durChapterPos":28,"durChapterTime":1700000000000,"durChapterTitle":"第四章"}]"#
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Object])
        let book = try XCTUnwrap(Book.fromAndroid(values[0]))
        XCTAssertEqual(book.name, "安卓书")
        XCTAssertEqual(book.source, "https://example.com")
        XCTAssertEqual(book.count, 12)
        XCTAssertEqual(book.index, 3)
        XCTAssertEqual(book.offset, 28)
    }

    func testOldAndNewReaderPreferencesRoundTrip() throws {
        let old=try JSONDecoder().decode(Preferences.self,from:Data(#"{"size":24,"spacing":9,"paragraph":14,"bold":true,"theme":2,"turning":1}"#.utf8))
        XCTAssertEqual(old.size,24)
        XCTAssertEqual(old.marginLeft,16)
        XCTAssertEqual(old.indent,2)
        XCTAssertEqual(old.weight,1)

        var updated=old
        updated.marginLeft=30
        updated.indent=3
        updated.headerLeft=7
        updated.backgroundHex="#EFE1C2"
        let roundTrip=try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip,updated)
    }
}
