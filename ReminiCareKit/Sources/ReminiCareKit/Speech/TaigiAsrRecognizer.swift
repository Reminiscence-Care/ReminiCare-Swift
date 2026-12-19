import Foundation

/// Self-hosted Taiwan Tongues ASR (`asr-eval/server.py`): POST the WAV to
/// `<url>/transcribe`, get `{"text": …}` back. Taiwanese comes back already in
/// Mandarin. The URL carries the server's secret path, so it is kept in the Keychain.
public struct TaigiAsrRecognizer: SpeechRecognizer {
    public let url: @Sendable () -> String
    public var http: HTTPSending = URLSession.shared
    public var timeout: Duration = .seconds(60)

    public init(url: @escaping @Sendable () -> String) { self.url = url }

    static func endpoint(_ raw: String, path: String) -> URL? {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + path), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    public func transcribe(_ file: URL, progress: SttProgress?) async throws -> String {
        progress?(0, 1)
        let audio: WavAudio
        do { audio = try WavAudio.parse(Data(contentsOf: file)) } catch {
            AppLog.shared.record(.stt, .requestFailed, detail: "invalidAudio")
            throw SttError(.invalidAudio, "錄音或辨識回應格式不正確。")
        }
        guard let endpoint = Self.endpoint(url(), path: "/transcribe") else {
            AppLog.shared.record(.stt, .requestFailed, detail: "configuration")
            throw SttError(.authentication, "台語辨識網址必須是 HTTPS，請到設定頁確認。")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        request.httpBody = audio.encode()
        request.timeoutInterval = timeout.seconds
        let prepared = request
        let http = http
        let watch = Stopwatch()
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await withTimeout(timeout) { try await http.send(prepared) }
        } catch is TimeoutError {
            AppLog.shared.record(.stt, .requestFailed, durationMs: watch.milliseconds, bytes: audio.pcm.count, detail: "timeout")
            throw SttError(.timeout, "台語辨識逾時，請重試。")
        } catch where isCancellation(error) {
            throw SttError(.cancelled, "已取消辨識。")
        } catch {
            AppLog.shared.record(.stt, .requestFailed, durationMs: watch.milliseconds, bytes: audio.pcm.count, detail: "network")
            throw SttError(.network, "無法連上台語辨識服務，請確認架設的電腦開著。")
        }
        guard response.statusCode == 200 else {
            AppLog.shared.record(.stt, .requestFailed, durationMs: watch.milliseconds, statusCode: response.statusCode, detail: "taigiAsr")
            switch response.statusCode {
            case 404: throw SttError(.authentication, "台語辨識網址不正確，請到設定頁確認。")
            case 400, 413: throw SttError(.invalidAudio, "台語辨識服務不接受這段錄音。")
            default: throw SttError(.server, "台語辨識服務發生錯誤，請重試。")
            }
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? String else {
            AppLog.shared.record(.stt, .requestFailed, statusCode: response.statusCode, detail: "invalidResponse")
            throw SttError(.invalidResponse, "台語辨識回應格式不正確。")
        }
        AppLog.shared.record(
            .stt, .requestCompleted, durationMs: watch.milliseconds, bytes: audio.pcm.count,
            statusCode: response.statusCode, detail: "taigiAsr"
        )
        progress?(1, 1)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
