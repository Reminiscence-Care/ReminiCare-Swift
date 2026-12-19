# 自架台語辨識（Taiwan Tongues ASR CE）

App 設定「台語辨識網址」填了值，辨識就改送到這裡（`TaigiAsrRecognizer`）。國語、台語都收，台語直接輸出華語。

## 架設（Windows，NVIDIA GPU）

1. 在 `server.py` 旁建 venv：`py -3.12 -m venv venv`，再 `venv\Scripts\pip install faster-whisper "nvidia-cublas-cu12" "nvidia-cudnn-cu12>=9,<10" huggingface_hub`。
2. 下載模型（約 3 GB）到 `model/`：`huggingface_hub.snapshot_download('adi-gov-tw/Taiwan-Tongues-ASR-CE-v1.0', local_dir='model')`。
3. 啟動：`venv\Scripts\python -u server.py`，聽 `127.0.0.1:8765`。第一次執行會產生 `secret.txt`（隨機路徑密碼，不要提交）。
4. 對外：`cloudflared tunnel --url http://127.0.0.1:8765`，得到 `https://<隨機>.trycloudflare.com`。
5. App 填 `https://<隨機>.trycloudflare.com/<secret.txt 的內容>`。

- 端點：`GET <密碼>/health`、`POST <密碼>/transcribe`（body 是 WAV，回 `{"text": …}`），其他路徑一律 404。
- 快速通道的網址在 cloudflared 重啟後會變，要重新填到 App。電腦睡眠或關機就無法辨識。
- 2026-12-19 實測：RTX 5070 Ti，真人錄音 5–24 秒，經通道來回約 3 秒；名詞（年貨、米糕、佛跳牆）穩定，台語問句、否定句常被翻成意思偏掉的華語。
