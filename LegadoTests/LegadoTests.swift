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

    func testTotalProgressCalculation() {
        XCTAssertEqual(Style.totalProgress(chapterIndex: 0, chapterCount: 0, offset: 0, chapterLength: 0), "0.0%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: 0, chapterCount: 10, offset: 0, chapterLength: 1000), "0.0%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: 0, chapterCount: 10, offset: 500, chapterLength: 1000), "5.0%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: 2, chapterCount: 8, offset: 250, chapterLength: 1000), "28.1%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: 9, chapterCount: 10, offset: 1000, chapterLength: 1000), "100.0%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: 99, chapterCount: 10, offset: 9999, chapterLength: 100), "100.0%")
        XCTAssertEqual(Style.totalProgress(chapterIndex: -3, chapterCount: 10, offset: -50, chapterLength: 100), "0.0%")
    }

    func testFishAudioDefaultsAndRequestSanitization() throws {
        var fish = VoiceConfig.fish
        XCTAssertEqual(fish.timeout, 60)
        XCTAssertEqual(fish.concurrency, 1)

        fish.url = "  https://api.fish.audio/v1/tts  "
        fish.model = "   "
        fish.voice = "   "
        let req = try fish.request("测试文本", speed: 1.14, key: "  Bearer   my-secret-token  ")
        XCTAssertEqual(req.url?.absoluteString, "https://api.fish.audio/v1/tts")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer my-secret-token")
        XCTAssertNil(req.value(forHTTPHeaderField: "model"))

        let bodyObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? Object)
        XCTAssertNil(bodyObj["reference_id"])
        XCTAssertEqual(bodyObj["latency"] as? String, "balanced")
        XCTAssertEqual((bodyObj["prosody"] as? Object)?["speed"] as? Double, 1.1)

        let fresh = VoiceConfig(Config(.tts))
        XCTAssertEqual(fresh.format, "JSON")

        var textAsJSON = VoiceConfig.fish
        textAsJSON.format = "文本"
        let req2 = try textAsJSON.request(#"带"引号"的文本"#, speed: 1.0, key: "tok")
        let parsed2 = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req2.httpBody)) as? Object)
        XCTAssertEqual(parsed2["text"] as? String, #"带"引号"的文本"#)
    }

    func testNetworkErrorDetailExtraction() {
        XCTAssertEqual(NetworkClient.errorDetail(from: Data(#"{"status":401,"message":"Invalid Token"}"#.utf8)), "Invalid Token")
        XCTAssertEqual(NetworkClient.errorDetail(from: Data(#"{"error":{"detail":"quota exceeded"}}"#.utf8)), "quota exceeded")
        XCTAssertEqual(NetworkClient.errorDetail(from: Data(#"{"detail":[{"loc":["body","text"],"msg":"field required"}]}"#.utf8)), "field required")
        XCTAssertEqual(NetworkClient.errorDetail(from: Data("<!DOCTYPE html><html><body>502</body></html>".utf8)), "")
    }

    func testVoiceAudioRetriesTransientFailuresOnly() async throws {
        final class MockProtocol: URLProtocol {
            static var lock = NSLock()
            static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let block = Self.lock.withLock { Self.handler }
                guard let block else { return }
                do {
                    let (response, data) = try block(request)
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockProtocol.self]
        let session = URLSession(configuration: cfg)
        let client = NetworkClient(session: session)
        let fish = VoiceConfig.fish
        let audioBytes = Data(repeating: 0xAB, count: 256)

        // 1) Retries on timeout and 503, then succeeds on 3rd attempt
        var attempts = 0
        MockProtocol.lock.withLock {
            MockProtocol.handler = { req in
                attempts += 1
                if attempts == 1 { throw URLError(.timedOut) }
                if attempts == 2 {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
                    return (resp, Data(#"{"message":"Service Unavailable"}"#.utf8))
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "audio/mpeg"])!
                return (resp, audioBytes)
            }
        }
        let received = try await fish.audio("你好", speed: 1.0, key: "secret", client: client, retryDelays: [.milliseconds(1), .milliseconds(1)])
        XCTAssertEqual(received, audioBytes)
        XCTAssertEqual(attempts, 3)

        // 2) Does NOT retry on HTTP 401 and includes API error message
        attempts = 0
        MockProtocol.lock.withLock {
            MockProtocol.handler = { req in
                attempts += 1
                let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"status":401,"message":"Invalid Token"}"#.utf8))
            }
        }
        do {
            _ = try await fish.audio("你好", speed: 1.0, key: "bad", client: client, retryDelays: [.milliseconds(1), .milliseconds(1)])
            XCTFail("Expected HTTP 401 failure")
        } catch let problem as Problem {
            XCTAssertEqual(attempts, 1)
            XCTAssertEqual(problem.statusCode, 401)
            XCTAssertTrue(problem.localizedDescription.contains("Invalid Token"))
        }
        MockProtocol.lock.withLock { MockProtocol.handler = nil }
    }

    @MainActor
    func testLegacyRSSConfigsAndSnapshotDecodeCleanly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try Store(path: dir.appendingPathComponent("legacy.sqlite").path)
        struct RawEntry: Codable { let kind: String; let raw: String }
        let rawEntries = [
            RawEntry(kind: "rssSource", raw: #"{"sourceUrl":"https://example.com/rss","sourceName":"旧订阅"}"#),
            RawEntry(kind: "httpTTS", raw: #"{"id":101,"name":"Fish","url":"https://api.fish.audio/v1/tts"}"#)
        ]
        try store.put(rawEntries, "configs")

        let lib = try Library(store: store)
        XCTAssertEqual(lib.configs.count, 1)
        XCTAssertEqual(lib.configs.first?.kind, .tts)
        XCTAssertEqual(lib.configs.first?.name, "Fish")

        let legacySnapshotJSON = #"{"shelf":[],"prefs":{},"marks":[],"articles":[{"source":"rss","title":"旧文章","url":"https://example.com/a","intro":"","date":""}],"bodies":{}}"#
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(legacySnapshotJSON.utf8))
        XCTAssertTrue(snapshot.shelf.isEmpty)
        XCTAssertTrue(snapshot.marks.isEmpty)
    }
}
