"""Expressive narration helper: keeps Chatterbox (Resemble AI, MIT) loaded and renders one sentence per request.

Started by the game (ChatterboxEngine.gd) with the Python of its own virtual environment in the user folder:
    python chatterbox_server.py --port 47123 --token <random> [--log file]
    python chatterbox_server.py --download     (the installer: fetch the model files, then quit)
Only listens on 127.0.0.1 and only answers requests that carry the token. Quits by itself after --idle seconds without
a request, or on POST /quit.

POST /render  {"text", "lang", "ref", "exaggeration", "cfg", "out"}  -> {"ok": true, "seconds": 3.2}
    text          one sentence (or a short group of them)
    lang          "en" uses the English model, any other code the multilingual model
    ref           a wav file of the voice to copy (made by the game with Piper)
    exaggeration  emotion intensity (0.25 calm - 1.0+ intense)
    cfg           guidance; lower = slower, more deliberate pacing
    out           where to write the result (16-bit mono wav)
GET /status -> {"ok": true, "device": "cuda", "loaded": ["en"]}
"""
import argparse
import json
import os
import sys
import threading
import time
import traceback
import wave
from http.server import BaseHTTPRequestHandler, HTTPServer

parser = argparse.ArgumentParser()
parser.add_argument("--port", type=int, default=0)
parser.add_argument("--token", default="")
parser.add_argument("--idle", type=float, default=900.0)
parser.add_argument("--log", default="", help="append everything printed to this file")
parser.add_argument("--download", action="store_true", help="only fetch the model files (installer), then quit")
args = parser.parse_args()

if args.log:
    sys.stdout = sys.stderr = open(args.log, "a", encoding="utf-8", buffering=1)

if args.download:
    from huggingface_hub import hf_hub_download, snapshot_download
    for name in ["ve.safetensors", "t3_cfg.safetensors", "s3gen.safetensors", "tokenizer.json", "conds.pt"]:
        print("Downloading the English model:", name, flush=True)
        hf_hub_download(repo_id="ResembleAI/chatterbox", filename=name)
    print("Downloading the multilingual model", flush=True)
    snapshot_download(repo_id="ResembleAI/chatterbox", repo_type="model", revision="main", allow_patterns=[
        "ve.pt", "t3_mtl23ls_v2.safetensors", "s3gen.pt", "grapheme_mtl_merged_expanded_v1.json", "conds.pt", "Cangjie5_TC.json"])
    print("Models downloaded", flush=True)
    sys.exit(0)

if not args.port or not args.token:
    parser.error("--port and --token are needed")

import torch  # noqa: E402  (after the arguments, so a wrong call fails fast)

if torch.cuda.is_available():
    DEVICE = "cuda"
elif getattr(torch.backends, "mps", None) is not None and torch.backends.mps.is_available():
    DEVICE = "mps"
else:
    DEVICE = "cpu"

_models = {}
_lock = threading.Lock()
_last_request = time.time()


def _model(kind):
    """The English ("en") or multilingual ("mtl") model; only one is kept loaded so they fit in graphics memory."""
    if kind in _models:
        return _models[kind]
    for other in list(_models):
        del _models[other]
    if DEVICE == "cuda":
        torch.cuda.empty_cache()
    if kind == "en":
        from chatterbox.tts import ChatterboxTTS
        _models[kind] = ChatterboxTTS.from_pretrained(device=DEVICE)
    else:
        from chatterbox.mtl_tts import ChatterboxMultilingualTTS
        _models[kind] = ChatterboxMultilingualTTS.from_pretrained(device=DEVICE)
    return _models[kind]


def _write_wav(path, audio, rate):
    samples = audio.detach().cpu().squeeze().clamp(-1.0, 1.0)
    data = (samples * 32767.0).to(torch.int16).numpy().tobytes()
    part = path + ".part"
    with wave.open(part, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(rate)
        out.writeframes(data)
    os.replace(part, path)
    return len(samples) / rate


def _render(job):
    lang = str(job.get("lang", "en"))
    kind = "en" if lang == "en" else "mtl"
    model = _model(kind)
    options = {
        "audio_prompt_path": job.get("ref") or None,
        "exaggeration": float(job.get("exaggeration", 0.5)),
        "cfg_weight": float(job.get("cfg", 0.5)),
    }
    if kind == "mtl":
        options["language_id"] = lang.split("-")[0]
    audio = model.generate(str(job["text"]), **options)
    out = str(job["out"])
    os.makedirs(os.path.dirname(out), exist_ok=True)
    return _write_wav(out, audio, model.sr)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def _reply(self, code, body):
        data = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _allowed(self):
        if self.headers.get("X-Token") != args.token:
            self._reply(403, {"ok": False, "error": "wrong token"})
            return False
        return True

    def do_GET(self):
        global _last_request
        if not self._allowed():
            return
        _last_request = time.time()
        if self.path == "/status":
            self._reply(200, {"ok": True, "device": DEVICE, "loaded": list(_models)})
        else:
            self._reply(404, {"ok": False, "error": "unknown"})

    def do_POST(self):
        global _last_request
        if not self._allowed():
            return
        _last_request = time.time()
        length = int(self.headers.get("Content-Length", "0"))
        try:
            job = json.loads(self.rfile.read(length).decode("utf-8")) if length else {}
        except ValueError:
            self._reply(400, {"ok": False, "error": "not json"})
            return
        if self.path == "/quit":
            self._reply(200, {"ok": True})
            threading.Thread(target=lambda: (time.sleep(0.2), os._exit(0)), daemon=True).start()
            return
        if self.path != "/render":
            self._reply(404, {"ok": False, "error": "unknown"})
            return
        try:
            with _lock:
                started = time.time()
                seconds = _render(job)
            _last_request = time.time()
            self._reply(200, {"ok": True, "seconds": seconds, "took": time.time() - started})
        except Exception as error:  # noqa: BLE001 - report anything to the game instead of dying
            traceback.print_exc()
            self._reply(500, {"ok": False, "error": str(error)})


def _idle_watch():
    while True:
        time.sleep(15)
        if not _lock.locked() and time.time() - _last_request > args.idle:
            os._exit(0)


threading.Thread(target=_idle_watch, daemon=True).start()
server = HTTPServer(("127.0.0.1", args.port), Handler)
print("READY", args.port, DEVICE, flush=True)
sys.stdout.flush()
server.serve_forever()
