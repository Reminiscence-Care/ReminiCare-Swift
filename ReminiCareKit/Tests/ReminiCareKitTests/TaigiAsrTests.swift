import Foundation
import Testing
@testable import ReminiCareKit

@Suite struct TaigiAsrTests {
    func file() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "taigi_\(UUID().uuidString).wav")
        try WavAudio(pcm: Data(count: WavAudio.bytesPerSecond / 2)).encode().write(to: url)
        return url
    }

    @Test func postsWavToTranscribeAndReturnsText() async throws {
        let seen = LockedValue<URLRequest?>(nil)
        var recognizer = TaigiAsrRecognizer(url: { " https://x.trycloudflare.com/secret/ " })
        recognizer.http = FakeHTTP { request in
            seen.withValue { $0 = request }
            return (200, #"{"text": " 我想吃佛跳牆 "}"#)
        }
        let text = try await recognizer.transcribe(try file(), progress: nil)
        #expect(text == "我想吃佛跳牆")
        let request = try #require(seen.current)
        #expect(request.url?.absoluteString == "https://x.trycloudflare.com/secret/transcribe")
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody?.starts(with: Data("RIFF".utf8)) == true)
    }

    @Test func rejectsPlainHTTPAndMapsWrongPath() async throws {
        let plain = TaigiAsrRecognizer(url: { "http://192.168.0.2:8765/secret" })
        await #expect(throws: SttError.self) { try await plain.transcribe(try file(), progress: nil) }

        var wrong = TaigiAsrRecognizer(url: { "https://x.trycloudflare.com/old" })
        wrong.http = FakeHTTP { _ in (404, #"{"error":"notFound"}"#) }
        do {
            _ = try await wrong.transcribe(try file(), progress: nil)
            Issue.record("expected an error")
        } catch let error as SttError {
            #expect(error.kind == .authentication)
        }
    }

    @Test func urlSwitchesRecognitionAndSkipsTranslation() {
        let config = ConfigStore(values: [
            ConfigKey.taigiAsrURL: "https://x.trycloudflare.com/secret",
            ConfigKey.speechProvider: "ncku",
            ConfigKey.appleSpeech: "true",
        ])
        #expect(config.usesTaigiAsr)
        #expect(!config.translatesTranscriptToMandarin)
        #expect(ServiceFactory(config: config).baseRecognizer() is TaigiAsrRecognizer)
        #expect(ConfigStore.secretKeys.contains(ConfigKey.taigiAsrURL))
        #expect(!ConfigStore(values: [:]).usesTaigiAsr)
    }
}
