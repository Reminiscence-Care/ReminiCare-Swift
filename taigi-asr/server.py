"""Taiwan Tongues ASR over HTTP for ReminiCare. POST <secret>/transcribe with a WAV body -> {"text": "..."}."""
import os, glob, site, io, json, threading, time, wave, secrets, pathlib
for d in glob.glob(os.path.join(site.getsitepackages()[-1], "nvidia", "*", "bin")):
    os.add_dll_directory(d); os.environ["PATH"] = d + os.pathsep + os.environ["PATH"]
import numpy as np
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from faster_whisper import WhisperModel

HERE = pathlib.Path(__file__).parent
secret_file = HERE / "secret.txt"
if not secret_file.exists(): secret_file.write_text(secrets.token_urlsafe(24))
SECRET = "/" + secret_file.read_text().strip()
MAX_BYTES = 12 * 1024 * 1024  # ~6 minutes of 16 kHz mono 16-bit
model = WhisperModel(str(HERE / "model"), device="cuda", compute_type="float16")
lock = threading.Lock()

def decode(data: bytes) -> np.ndarray:
    with wave.open(io.BytesIO(data)) as w:
        rate, ch, width = w.getframerate(), w.getnchannels(), w.getsampwidth()
        if width != 2: raise ValueError("need 16-bit PCM")
        x = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768
    if ch > 1: x = x.reshape(-1, ch).mean(1)
    if rate != 16000:
        n = int(len(x) * 16000 / rate)
        x = np.interp(np.linspace(0, len(x) - 1, n), np.arange(len(x)), x)
    return x.astype(np.float32)

class Handler(BaseHTTPRequestHandler):
    def reply(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code); self.send_header("content-type", "application/json; charset=utf-8")
        self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        self.reply(200, {"ok": True}) if self.path == SECRET + "/health" else self.reply(404, {"error": "notFound"})
    def do_POST(self):
        if self.path != SECRET + "/transcribe": return self.reply(404, {"error": "notFound"})
        size = int(self.headers.get("content-length") or 0)
        if size <= 0 or size > MAX_BYTES: return self.reply(413, {"error": "badSize"})
        try: audio = decode(self.rfile.read(size))
        except Exception: return self.reply(400, {"error": "badAudio"})
        t = time.time()
        with lock:
            segs, _ = model.transcribe(audio, language="zh", beam_size=5, vad_filter=False)
            text = "".join(s.text for s in segs).strip()
        print(f"{time.strftime('%H:%M:%S')} ok {len(audio)/16000:.1f}s audio in {time.time()-t:.1f}s", flush=True)
        self.reply(200, {"text": text})
    def log_message(self, *a): pass  # never log the secret path

print("listening on 127.0.0.1:8765", flush=True)
ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
