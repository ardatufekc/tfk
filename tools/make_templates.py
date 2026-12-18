#!/usr/bin/env python3
"""ArdCut şablon kütüphanesini üretir: Resources/templates.json ve templates/index.json"""
import json, itertools, random, os
random.seed(7)
T = []

def slot(d, tr=None, td=0.4, ain=None, aout=None, loop=None, fx=None, curve=None):
    s = {"duration": round(d, 2)}
    if tr: s["transition"] = tr; s["transitionDuration"] = td
    if ain: s["animIn"] = ain
    if aout: s["animOut"] = aout
    if loop: s["loop"] = loop
    if fx: s["effect"] = fx
    if curve: s["speedCurve"] = curve
    return s

def text(t, s, e, preset="classic", ain="fade", aout="fade", y=0.25, x=0, size=None):
    d = {"text": t, "start": s, "end": e, "preset": preset, "animIn": ain, "animOut": aout, "y": y, "x": x}
    if size: d["size"] = size
    return d

def add(id, title, cat, slots, texts=(), aspect="9:16", filt=None, color="#3B6CF6", icon="film", desc=None, fi=1.0):
    t = {"id": id, "title": title, "category": cat, "aspect": aspect, "slots": slots, "texts": list(texts),
         "colorHex": color, "icon": icon}
    if filt: t["filter"] = filt; t["filterIntensity"] = fi
    if desc: t["description"] = desc
    T.append(t)

# --- Trend ---
add("trend-flash-cuts", "Flaş kesimler", "Trend", [slot(0.6, "flash", 0.2, fx="zoomPulse") for _ in range(8)] + [slot(1.2)],
    [text("BU ANIN", 0.1, 1.4, "title", "pop", "fade", 0)], color="#FF375F", icon="bolt.fill", desc="Hızlı kesim, flaş geçiş, vuruşlu zoom")
add("trend-glitch", "Glitch giriş", "Trend", [slot(0.8, "glitch", 0.3, fx="glitch") for _ in range(6)] + [slot(1.5)],
    [text("GLITCH", 0.2, 2, "neon", "pop", "fade", 0)], color="#BF5AF2", icon="waveform.path.ecg")
add("trend-zoom-blur", "Zoom blur", "Trend", [slot(1.0, "zoomBlur", 0.35, ain="zoomOut") for _ in range(6)] + [slot(1.6)],
    [], color="#0A84FF", icon="plus.magnifyingglass")
add("trend-velocity", "Velocity", "Trend", [slot(2.0, "crossfade", 0.25, curve="montage") for _ in range(5)],
    [text("velocity", 0.2, 2.5, "minimal", "fade", "fade", 0.32)], color="#30D158", icon="speedometer", desc="Hız eğrili montaj")
add("trend-shake", "Sarsıntı", "Trend", [slot(0.7, "shake", 0.3, loop="shake") for _ in range(7)] + [slot(1.3)],
    [text("HAZIR MISIN?", 0.1, 2, "shorts", "pop", "fade", 0)], color="#FF9F0A", icon="iphone.radiowaves.left.and.right")
add("trend-rgb", "RGB split", "Trend", [slot(0.9, "pixelate", 0.3, fx="rgbSplit") for _ in range(6)] + [slot(1.5)],
    [], filt="vivid", color="#64D2FF", icon="circle.hexagongrid")
add("trend-spin", "Dönen kesim", "Trend", [slot(1.0, "spin", 0.4) for _ in range(6)] + [slot(1.5)],
    [text("✨", 0.1, 1.5, "classic", "zoom", "fade", -0.2, size=0.12)], color="#FF6FD8", icon="arrow.clockwise")
add("trend-swirl", "Girdap", "Trend", [slot(1.1, "swirl", 0.45) for _ in range(5)] + [slot(1.5)],
    [], filt="dreamy" if False else "vivid", color="#5E5CE6", icon="tornado")
add("trend-vhs", "VHS anı", "Trend", [slot(1.4, "crossfade", 0.3, fx="vhs") for _ in range(5)],
    [text("REC ●", 0.0, 7, "type", "none", "none", -0.42, -0.32, 0.03)], filt="vintage", color="#8E8E93", icon="tv")

# --- Reels ---
hooks = ["Bunu bilmiyordun", "3 ipucu", "Sonuna kadar izle", "Günün özeti", "Bak ne yaptım", "Önce / sonra"]
for i, h in enumerate(hooks):
    n = 4 + i % 3
    sl = [slot(1.6 + (i % 2) * 0.4, ["slideLeft", "coverUp", "zoomIn", "wipe", "crossfade", "slideUp"][i], 0.3,
               ain=["zoomIn", "slideUp", None, "fade", None, "zoomOut"][i]) for _ in range(n)] + [slot(2.0)]
    add(f"reels-{i}", h, "Reels", sl,
        [text(h, 0.1, 2.4, ["shorts", "box", "title", "outline", "red", "boxWhite"][i], "pop", "fade", -0.28),
         text("Takip et ↗", sum(s["duration"] for s in sl) - 2.2, 99, "box", "slideUp", "fade", 0.32, size=0.035)],
        color=["#FF375F", "#FF9F0A", "#0A84FF", "#30D158", "#BF5AF2", "#64D2FF"][i], icon="play.rectangle.fill",
        desc="Dikkat çeken giriş yazısı ve hızlı tempo")
add("reels-countdown", "Geri sayım", "Reels", [slot(1.2, "flash", 0.2) for _ in range(5)] + [slot(2.5)],
    [text("5", 0.0, 1.0, "title", "pop", "zoom", 0, size=0.15), text("4", 1.0, 2.0, "title", "pop", "zoom", 0, size=0.15),
     text("3", 2.0, 3.0, "title", "pop", "zoom", 0, size=0.15), text("2", 3.0, 4.0, "title", "pop", "zoom", 0, size=0.15),
     text("1", 4.0, 5.0, "title", "pop", "zoom", 0, size=0.15)], color="#FF453A", icon="timer")
add("reels-before-after", "Önce / Sonra", "Reels", [slot(2.5, "wipeRight", 0.6), slot(3.0)],
    [text("ÖNCE", 0.1, 2.3, "box", "slideDown", "fade", -0.35), text("SONRA", 2.6, 5.4, "boxWhite", "slideDown", "fade", -0.35)],
    color="#32D158", icon="rectangle.split.2x1")
add("reels-pov", "POV", "Reels", [slot(2.2, "coverLeft", 0.35, loop="float") for _ in range(4)],
    [text("POV:", 0.1, 3, "minimal", "fade", "fade", -0.3, size=0.03), text("buraya yaz", 0.1, 3, "shorts", "typewriter", "fade", -0.24)],
    color="#FF6FD8", icon="eye")

# --- Vlog ---
for i, (title, flt) in enumerate([("Günlük vlog", "warm"), ("Sabah rutini", "fade"), ("Hafta sonu", "cinematic"),
                                  ("Kafe günü", "instant"), ("Gece vlog", "cool"), ("Mini vlog", "vivid")]):
    sl = [slot(2.4, ["crossfade", "slideLeft", "fadeBlack", "dissolve", "blur", "coverRight"][i], 0.5,
               loop=["kenBurns", None, "slowZoom", "float", None, "kenBurns"][i]) for _ in range(5)] + [slot(3)]
    add(f"vlog-{i}", title, "Vlog", sl,
        [text(title.lower(), 0.3, 3.2, ["hand", "elegant", "minimal", "type", "neon", "classic"][i], "fade", "fade", 0),
         text("bugün", 0.3, 3.2, "minimal", "fade", "fade", 0.08, size=0.028)],
        filt=flt, fi=0.7, color=["#FF9F0A", "#F2E8CF", "#5E5CE6", "#A2845E", "#0A84FF", "#30D158"][i], icon="video.fill")

# --- Seyahat ---
places = [("Yolculuk", "airplane"), ("Deniz kenarı", "water.waves"), ("Şehir turu", "building.2.fill"),
          ("Dağ havası", "mountain.2.fill"), ("Yaz tatili", "sun.max.fill"), ("Kış masalı", "snowflake")]
for i, (title, ic) in enumerate(places):
    sl = [slot(2.0, ["slideLeft", "ripple", "zoomIn", "curtain", "circleOpen", "dissolve"][i], 0.55,
               ain="zoomOut" if i % 2 else None, loop="kenBurns") for _ in range(6)] + [slot(3)]
    add(f"travel-{i}", title, "Seyahat", sl,
        [text(title.upper(), 0.2, 3.5, ["title", "elegant", "minimal", "outline", "shorts", "elegant"][i], "slideUp", "fade", 0),
         text("📍 konum", 0.6, 3.5, "minimal", "fade", "fade", 0.1, size=0.026)],
        filt=["cinematic", "vivid", "chrome", "cool", "warm", "cool"][i], fi=0.8,
        color=["#0A84FF", "#64D2FF", "#8E8E93", "#30D158", "#FF9F0A", "#AEE1FF"][i], icon=ic)

# --- Slayt ---
for i, (title, trn, eff) in enumerate([("Klasik slayt", "crossfade", None), ("Sayfa çevir", "pageCurl", None),
                                       ("Polaroid", "coverUp", None), ("Ken Burns", "fadeBlack", None),
                                       ("Anı albümü", "dissolve", "filmGrain"), ("Pastel slayt", "blur", "dreamy"),
                                       ("Daire slayt", "circleOpen", None), ("Perde slayt", "curtain", None)]):
    n = 8
    sl = [slot(2.5, trn, 0.7, loop="kenBurns" if i != 2 else "float", fx=eff) for _ in range(n)] + [slot(3)]
    add(f"slide-{i}", title, "Slayt", sl, [text(title, 0.3, 3.5, ["elegant", "classic", "hand", "minimal", "type", "hand", "classic", "elegant"][i], "fade", "fade", 0.3)],
        aspect="Orijinal" if i in (0, 3) else "9:16",
        filt=[None, None, "instant", None, "vintage", "fade", None, None][i], fi=0.6,
        color=["#5E5CE6", "#A2845E", "#F2E8CF", "#3A3A3C", "#8E6E53", "#FFB5C8", "#0A84FF", "#BF5AF2"][i], icon="photo.stack.fill",
        desc="Fotoğraflar için; yavaş kayma ve yumuşak geçiş")

# --- Beat ---
for i, (title, d, trn, fx) in enumerate([("Beat 120", 0.5, None, "zoomPulse"), ("Beat 100", 0.6, "flash", None),
                                         ("Beat 90", 0.67, "glitch", "glitch"), ("Hızlı beat", 0.4, None, "shake"),
                                         ("Bas vuruşu", 0.5, "zoomIn", "flash"), ("Drop", 0.45, "pixelate", "rgbSplit"),
                                         ("Ritim montaj", 0.75, "slideUp", None), ("Trap beat", 0.55, "shake", "vhs")]):
    n = 16
    sl = [slot(d, trn, 0.15, fx=fx) for _ in range(n)] + [slot(1.2)]
    add(f"beat-{i}", title, "Beat", sl, [], color=["#FF375F", "#FF9F0A", "#BF5AF2", "#FF453A", "#0A84FF", "#64D2FF", "#30D158", "#5E5CE6"][i],
        icon="metronome", desc="Müziğini ekle, Vuruşlar > Klipleri vuruşa hizala ile tam oturt")

# --- Metin ---
quotes = [("Söz videosu", "Hayat cesur olanları sever.", "elegant"), ("Motivasyon", "Bugün başla.", "title"),
          ("Not al", "Unutma: küçük adımlar", "type"), ("Duyuru", "YENİ VİDEO YAYINDA", "red"),
          ("Soru-cevap", "Bana sor ↓", "box"), ("Daktilo hikâye", "Bir zamanlar…", "type")]
for i, (title, q, pr) in enumerate(quotes):
    sl = [slot(3.0, "crossfade", 0.8, loop="slowZoom", fx="dreamy" if i == 0 else None) for _ in range(3)]
    add(f"text-{i}", title, "Metin", sl, [text(q, 0.4, 8.0, pr, "typewriter" if i in (2, 5) else "slideUp", "fade", 0)],
        filt=["fade", "drama", "mono", None, None, "vintage"][i], fi=0.8,
        color=["#F2E8CF", "#FF9F0A", "#8E8E93", "#FF453A", "#0A84FF", "#A2845E"][i], icon="textformat",
        desc="Yazı odaklı; arka plana sakin videolar koy")

# --- Özel gün ---
for i, (title, ic, col, trn, pr) in enumerate([
        ("Doğum günü", "gift.fill", "#FF6FD8", "zoomIn", "hand"),
        ("Düğün", "heart.fill", "#F2E8CF", "dissolve", "elegant"),
        ("Yıl dönümü", "heart.circle.fill", "#FF375F", "blur", "elegant"),
        ("Mezuniyet", "graduationcap.fill", "#0A84FF", "slideUp", "title"),
        ("Yeni yıl", "sparkles", "#FFD60A", "flash", "neon"),
        ("Bayram", "moon.stars.fill", "#30D158", "crossfade", "elegant"),
        ("Bebek", "figure.and.child.holdinghands", "#AEE1FF", "circleOpen", "hand"),
        ("Arkadaşlar", "person.3.fill", "#FF9F0A", "coverLeft", "shorts")]):
    sl = [slot(2.2, trn, 0.6, loop="kenBurns" if i % 2 == 0 else "float") for _ in range(7)] + [slot(3)]
    add(f"event-{i}", title, "Özel gün", sl, [text(title, 0.3, 3.4, pr, "pop", "fade", 0, size=0.07)],
        filt=["vivid", "fade", "warm", None, "vivid", "warm", "fade", "vivid"][i], fi=0.6, color=col, icon=ic)

# --- İş ---
for i, (title, ic, pr) in enumerate([("Ürün tanıtımı", "bag.fill", "minimal"), ("Yeni koleksiyon", "tag.fill", "elegant"),
                                     ("İndirim", "percent", "red"), ("Menü / restoran", "fork.knife", "type"),
                                     ("Emlak turu", "house.fill", "minimal"), ("Etkinlik duyurusu", "calendar", "title")]):
    sl = [slot(2.0, ["wipe", "coverUp", "flash", "slideLeft", "crossfade", "zoomIn"][i], 0.4,
               ain="zoomOut") for _ in range(5)] + [slot(2.8)]
    add(f"biz-{i}", title, "İş", sl,
        [text(title.upper(), 0.2, 2.6, pr, "slideUp", "fade", -0.3),
         text("Detaylar için profile git", sum(s["duration"] for s in sl) - 2.6, 99, "box", "pop", "fade", 0.3, size=0.032)],
        filt=["chrome", "fade", "vivid", "warm", "cinematic", "drama"][i], fi=0.7,
        color=["#3A3A3C", "#F2E8CF", "#FF453A", "#A2845E", "#0A84FF", "#5E5CE6"][i], icon=ic)

idx = {"version": 1, "templates": T}
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for path in [os.path.join(root, "Resources", "templates.json"), os.path.join(root, "templates", "index.json")]:
    with open(path, "w", encoding="utf-8") as f:
        json.dump(idx, f, ensure_ascii=False, indent=1)
print(len(T), "şablon")
