"""Uzer Alt Yazı Motoru — yerel konuşma→metin + kelime hizalama sunucusu.
Premiere'deki Uzer Alt Yazı paneli http://127.0.0.1:8765 adresine bağlanır.

Akış:
  1) Panel, seçili ses kanallarındaki kliplerin dosya yolu + zamanlamasını gönderir.
  2) Motor bunları sekans zaman çizelgesine göre 16 kHz mono tek bir sese karıştırır (PyAV).
  3) faster-whisper (large-v3-turbo) Türkçe metni çıkarır (tırnak/noktalama yönlendirmeli).
  4) Türkçe wav2vec2 CTC modeliyle her kelime sesin üstüne hizalanır (forced alignment) →
     kelime başı/sonu milisaniye hassasiyetinde.
  5) Aktarma cümleleri ("... dedi/diyor/demiş/diye") çift tırnağa alınır.
"""
import json, os, re, sys, threading, time, traceback, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np

PORT = 8765
SR = 16000
HOME = os.path.expanduser("~/Library/Application Support/Uzer Alt Yazi")
if sys.platform != "darwin":
    HOME = os.path.expanduser("~/.uzer-altyazi")
MODELS = os.path.join(HOME, "models")
os.makedirs(MODELS, exist_ok=True)
os.environ.setdefault("HF_HOME", os.path.join(MODELS, "hf"))
LOG = os.path.join(HOME, "motor.log")

WHISPER_REPO = "mobiuslabsgmbh/faster-whisper-large-v3-turbo"
ALIGN_REPO = "mpoyraz/wav2vec2-xls-r-300m-cv7-turkish"

def log(*a):
    line = time.strftime("%H:%M:%S ") + " ".join(str(x) for x in a)
    try: print(line, flush=True)
    except Exception: pass
    try:
        with open(LOG, "a", encoding="utf-8") as f: f.write(line + "\n")
    except Exception: pass

STATE = {"models": "yok", "progress": 0.0, "message": ""}
JOBS = {}
_W = {"whisper": None, "align": None, "proc": None}
_LOCK = threading.Lock()

# ------------------------------------------------------------------ modeller
def ensure_models():
    with _LOCK:
        if _W["whisper"] is not None and _W["align"] is not None:
            STATE["models"] = "hazir"; return
        try:
            from huggingface_hub import snapshot_download
            STATE.update(models="indiriliyor", message="Whisper modeli indiriliyor (~1.6 GB, sadece ilk sefer)", progress=0.05)
            wdir = snapshot_download(WHISPER_REPO, cache_dir=os.path.join(MODELS, "hf"))
            STATE.update(message="Türkçe hizalama modeli indiriliyor (~1.2 GB, sadece ilk sefer)", progress=0.5)
            adir = snapshot_download(ALIGN_REPO, cache_dir=os.path.join(MODELS, "hf"),
                                     allow_patterns=["*.json", "*.txt", "*.bin", "*.safetensors", "vocab*", "*.model"])
            STATE.update(message="Modeller yükleniyor", progress=0.85)
            from faster_whisper import WhisperModel
            _W["whisper"] = WhisperModel(wdir, device="cpu", compute_type="int8", cpu_threads=max(2, (os.cpu_count() or 4) - 1))
            import torch
            from transformers import Wav2Vec2ForCTC, Wav2Vec2Processor
            torch.set_num_threads(max(2, (os.cpu_count() or 4) - 1))
            _W["proc"] = Wav2Vec2Processor.from_pretrained(adir)
            _W["align"] = Wav2Vec2ForCTC.from_pretrained(adir).eval()
            STATE.update(models="hazir", message="Hazır", progress=1.0)
            log("modeller hazır")
        except Exception as e:
            STATE.update(models="hata", message="Model yüklenemedi: " + str(e))
            log("model hata", traceback.format_exc())
            raise

# ------------------------------------------------------------------ ses karıştırma
def decode(path, start=0.0, dur=None):
    import av
    out = []
    with av.open(path) as c:
        st = next((s for s in c.streams if s.type == "audio"), None)
        if st is None: return np.zeros(0, np.float32)
        rs = av.AudioResampler(format="flt", layout="mono", rate=SR)
        if start > 0.5:
            try: c.seek(int(max(0, start - 0.5) / st.time_base), stream=st)
            except Exception: pass
        t0 = None
        for fr in c.decode(st):
            ft = float(fr.pts * st.time_base) if fr.pts is not None else 0.0
            for r in rs.resample(fr):
                a = r.to_ndarray().reshape(-1)
                if t0 is None: t0 = ft
                out.append(a)
            if dur is not None and ft > start + dur + 1: break
        for r in rs.resample(None): out.append(r.to_ndarray().reshape(-1))
    if not out: return np.zeros(0, np.float32)
    a = np.concatenate(out).astype(np.float32)
    off = int(round((start - (t0 or 0.0)) * SR))
    if off > 0: a = a[off:]
    elif off < 0: a = np.concatenate([np.zeros(-off, np.float32), a])
    if dur is not None: a = a[: int(round(dur * SR))]
    return a

def mixdown(clips, total):
    """clips: [{path, inPt, start, end, gain}] — sekans zamanında yerleştirir."""
    buf = np.zeros(int(total * SR) + SR, np.float32)
    for c in clips:
        dur = c["end"] - c["start"]
        if dur <= 0: continue
        a = decode(c["path"], c.get("inPt", 0.0), dur) * float(c.get("gain", 1.0))
        s = int(round(c["start"] * SR)); e = min(len(buf), s + len(a))
        if e > s: buf[s:e] += a[: e - s]
    m = np.abs(buf).max()
    if m > 1: buf /= m
    return buf

# ------------------------------------------------------------------ metin yardımcıları
TR_LOWER = str.maketrans({"I": "ı", "İ": "i"})
def tr_lower(s): return s.translate(TR_LOWER).lower()

PROMPT = ("Merhaba, bugün size önemli bir konuyu anlatacağım. Bakın, ne dedi? "
          "\"Bunu asla kabul etmeyeceğiz\" dedi. Peki, neden? Çünkü 2030 yılına kadar her şey değişecek.")

QUOTE_VERBS = r"(dedi|diyor|demiş|demişti|diyordu|diyecek|diye|derken|dediler|diyorlar|demişler|söyledi|söylüyor|söylemiş|sordu|soruyor|haykırdı|bağırdı|yazdı|yazıyor)"

QWORDS = {"ne", "kim", "nasıl", "neden", "niye", "niçin", "şöyle", "böyle", "öyle", "bana", "sana", "ona", "bize", "size", "onlara", "bunu", "şunu", "onu", "mi", "mı", "mu", "mü"}

def _core(w): return re.sub(r"[^\wçğıöşüÇĞİÖŞÜ']", "", w).lower()

def add_quotes(words):
    """'... X dedi/diyor/diye' kalıbında alıntıyı çift tırnağa alır.
    Alıntı başı: cümle başı, iki nokta veya önceki aktarma fiili. Soru/yönelme kelimesinden sonra gelen fiil ('ne dedi', 'bana dedi') alıntı sayılmaz."""
    n = len(words); boundary = 0
    for i in range(n):
        core = _core(words[i]["w"])
        if i > 0 and re.search(r"[.!?:]\"?$", words[i - 1]["w"]): boundary = i
        if not re.fullmatch(QUOTE_VERBS, core): continue
        prevc = _core(words[i - 1]["w"]) if i > 0 else ""
        if prevc in QWORDS or i - boundary < 2:
            boundary = i + 1; continue
        span = words[boundary:i]
        txt = " ".join(x["w"] for x in span)
        if len(span) >= 2 and '"' not in txt and len(span) <= 30:
            span[0]["w"] = '"' + span[0]["w"]
            m = re.match(r"^(.*?)([,.]*)$", span[-1]["w"])
            span[-1]["w"] = m.group(1) + '"'
        boundary = i + 1
    # "... şöyle dedi: X." → iki noktadan sonrası cümle sonuna kadar tırnak
    for i in range(n - 1):
        if words[i]["w"].endswith(":") and re.fullmatch(QUOTE_VERBS, _core(words[i]["w"])):
            j = i + 1
            while j < n and not re.search(r"[.!?]$", words[j]["w"]) and j - i < 30: j += 1
            if j < n and '"' not in words[i + 1]["w"]:
                words[i + 1]["w"] = '"' + words[i + 1]["w"]
                m = re.match(r"^(.*?)([.!?]+)$", words[j]["w"])
                words[j]["w"] = (m.group(1) + m.group(2) + '"') if m else words[j]["w"] + '"'
    return words

# ------------------------------------------------------------------ hizalama
def align_segment(audio, words, seg_start, seg_end):
    """CTC forced alignment: words listesindeki her kelimeye ms hassas başlangıç/bitiş yazar."""
    import torch, torchaudio.functional as F
    proc, model = _W["proc"], _W["align"]
    vocab = proc.tokenizer.get_vocab()
    blank = vocab.get("<pad>", 0)
    sep = vocab.get("|", None)
    s = max(0, int((seg_start - 0.25) * SR)); e = min(len(audio), int((seg_end + 0.25) * SR))
    clip = audio[s:e]
    if len(clip) < SR * 0.1: return False
    toks, owners = [], []
    for wi, w in enumerate(words):
        core = [ch for ch in tr_lower(w["w"]) if ch in vocab and ch not in ("|",)]
        if not core: continue
        if toks and sep is not None: toks.append(sep); owners.append(-1)
        for ch in core: toks.append(vocab[ch]); owners.append(wi)
    if not toks: return False
    with torch.inference_mode():
        iv = proc(clip, sampling_rate=SR, return_tensors="pt").input_values
        em = torch.log_softmax(model(iv).logits, dim=-1)
    T = em.shape[1]
    if T < len(toks): return False
    ali, scores = F.forced_align(em, torch.tensor([toks], dtype=torch.int32), blank=blank)
    ali = ali[0].tolist(); sc = scores[0].exp().tolist()
    fps = T / (len(clip) / SR)
    # token indeksleri: ali içinde blank olmayan tekrarlar → token sırası
    ti = -1; prev = blank; spans = {}
    for t, a in enumerate(ali):
        if a != blank and (a != prev or prev == blank):
            ti += 1
        if a != blank and 0 <= ti < len(toks):
            o = owners[ti]
            if o >= 0:
                sp = spans.setdefault(o, [t, t, []]); sp[1] = t; sp[2].append(sc[t])
        prev = a
    off = s / SR
    ok = 0
    for wi, (a, b, ss) in spans.items():
        words[wi]["s"] = round(off + a / fps, 3)
        words[wi]["e"] = round(off + (b + 1) / fps, 3)
        words[wi]["conf"] = round(float(np.mean(ss)), 3)
        ok += 1
    return ok > 0

def refine_energy(audio, words):
    """Hizalama sonrası küçük düzeltme: kelime başını gerçek ses başlangıcına (±60 ms) oturt."""
    win = int(0.01 * SR)
    for w in words:
        a = int(w["s"] * SR)
        lo, hi = max(0, a - int(0.06 * SR)), min(len(audio), a + int(0.04 * SR))
        seg = audio[lo:hi]
        if len(seg) < win * 3: continue
        env = np.sqrt(np.convolve(seg * seg, np.ones(win) / win, "same"))
        thr = max(0.01, env.max() * 0.25)
        idx = np.argmax(env > thr)
        if env[idx] > thr: w["s"] = round((lo + idx) / SR, 3)

# ------------------------------------------------------------------ ana iş
def run_job(jid, req):
    job = JOBS[jid]
    try:
        job.update(stage="Modeller hazırlanıyor", progress=0.02)
        ensure_models()
        job.update(stage="Ses hazırlanıyor", progress=0.08)
        if req.get("wav"):
            audio = decode(req["wav"])
        else:
            audio = mixdown(req["clips"], float(req.get("duration", 0)) or max(c["end"] for c in req["clips"]))
        total = len(audio) / SR
        lang = req.get("lang") or "tr"
        if lang == "auto": lang = None
        script = (req.get("script") or "").strip()
        names = [x.strip() for x in (req.get("names") or "").split(",") if x.strip()]
        words = []
        job.update(stage="Konuşma yazıya çevriliyor", progress=0.12)
        prompt = PROMPT + (" " + ", ".join(names) + "." if names else "")
        segs, info = _W["whisper"].transcribe(
            audio, language=lang, beam_size=5, word_timestamps=True, vad_filter=True,
            vad_parameters={"min_silence_duration_ms": 300, "speech_pad_ms": 120},
            initial_prompt=prompt, condition_on_previous_text=True, temperature=0.0)
        segments = []
        for sg in segs:
            ws = [{"w": w.word.strip(), "s": round(w.start, 3), "e": round(w.end, 3), "conf": round(w.probability, 3)} for w in (sg.words or []) if w.word.strip()]
            if ws: segments.append({"s": sg.start, "e": sg.end, "words": ws})
            job.update(progress=0.12 + 0.55 * min(1, sg.end / max(total, 1)))
        if script:
            # script verilmişse: metni script'ten al, zamanlamayı whisper+hizalamadan
            sw = script.split()
            flat = [w for sg in segments for w in sg["words"]]
            segments = [{"s": flat[0]["s"] if flat else 0, "e": flat[-1]["e"] if flat else total, "words": [{"w": w, "s": 0, "e": 0, "conf": 1} for w in sw]}]
        job.update(stage="Kelimeler sese hizalanıyor", progress=0.7)
        for k, sg in enumerate(segments):
            try:
                ok = align_segment(audio, sg["words"], sg["s"], sg["e"])
                if not ok: log("hizalama atlandı", sg["s"])
            except Exception as e:
                log("hizalama hata", e)
            job.update(progress=0.7 + 0.25 * (k + 1) / max(1, len(segments)))
        words = [w for sg in segments for w in sg["words"]]
        # monotonik + çakışmasız
        for i in range(1, len(words)):
            if words[i]["s"] < words[i - 1]["s"]: words[i]["s"] = words[i - 1]["s"]
            if words[i - 1]["e"] > words[i]["s"]: words[i - 1]["e"] = words[i]["s"]
            if words[i]["e"] <= words[i]["s"]: words[i]["e"] = round(words[i]["s"] + 0.08, 3)
        refine_energy(audio, words)
        for i in range(1, len(words)):
            if words[i]["s"] < words[i - 1]["s"] + 0.02: words[i]["s"] = round(words[i - 1]["s"] + 0.02, 3)
            if words[i - 1]["e"] > words[i]["s"]: words[i - 1]["e"] = words[i]["s"]
        add_quotes(words)
        # cümle sınırları (panelde satırlara bölmek için)
        sentences = []; cur = []
        for w in words:
            cur.append(w)
            if re.search(r"[.!?]\"?$", w["w"]): sentences.append(cur); cur = []
        if cur: sentences.append(cur)
        job.update(status="bitti", stage="Bitti", progress=1.0,
                   result={"language": getattr(info, "language", lang), "duration": total, "sentences": [[dict(x) for x in s] for s in sentences]})
        log("iş bitti", jid, len(words), "kelime")
    except Exception as e:
        job.update(status="hata", stage="Hata: " + str(e), error=traceback.format_exc())
        log("iş hata", traceback.format_exc())

# ------------------------------------------------------------------ HTTP
class H(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        b = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
    def do_OPTIONS(self): self._send(200, {})
    def do_GET(self):
        if self.path == "/health":
            return self._send(200, {"ok": True, "app": "Uzer Alt Yazı Motoru", "version": "1.0.0", **STATE})
        if self.path.startswith("/job/"):
            j = JOBS.get(self.path.split("/")[-1])
            return self._send(200 if j else 404, j or {"error": "yok"})
        self._send(404, {"error": "yok"})
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        try: req = json.loads(self.rfile.read(n) or b"{}")
        except Exception: return self._send(400, {"error": "json"})
        if self.path == "/prepare":
            threading.Thread(target=lambda: _safe(ensure_models), daemon=True).start()
            return self._send(200, {"ok": True, **STATE})
        if self.path == "/transcribe":
            jid = uuid.uuid4().hex[:10]
            JOBS[jid] = {"id": jid, "status": "calisiyor", "stage": "Başlıyor", "progress": 0.0}
            threading.Thread(target=run_job, args=(jid, req), daemon=True).start()
            return self._send(200, {"id": jid})
        self._send(404, {"error": "yok"})

def _safe(f):
    try: f()
    except Exception: pass

def main():
    log("Uzer Alt Yazı Motoru başlıyor, port", PORT)
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=lambda: _safe(ensure_models), daemon=True).start()
    srv.serve_forever()

if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--test":
        ensure_models()
        JOBS["t"] = {"status": "calisiyor"}
        run_job("t", {"wav": sys.argv[2], "lang": "tr"})
        r = JOBS["t"].get("result")
        if not r: print(JOBS["t"]); sys.exit(1)
        for sn in r["sentences"]: print(" ".join(f'{w["w"]}[{w["s"]:.2f}]' for w in sn))
    else:
        main()
