"""Uzer Alt Yazı Motoru — masaüstü başlatıcı (Mac + Windows). Sunucuyu başlatır, durum penceresi gösterir."""
import threading, sys, os, traceback, time

def _crashlog(txt):
    # .app'in yanına (ör. Downloads/Uzer Alt Yazi) ve kullanıcı klasörüne hata kaydı yaz
    paths = []
    try:
        exe = os.path.abspath(sys.executable)
        app = exe.split(".app/")[0] + ".app" if ".app/" in exe else os.path.dirname(exe)
        paths.append(os.path.join(os.path.dirname(app), "motor-hata.txt"))
    except Exception: pass
    paths.append(os.path.expanduser("~/uzer-motor-hata.txt"))
    for p in paths:
        try:
            with open(p, "a", encoding="utf-8") as f: f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + txt + "\n")
            break
        except Exception: continue

try:
    import uzer_engine as eng
except Exception:
    _crashlog("IMPORT HATASI\n" + traceback.format_exc()); raise

SERVER = {"ok": None, "msg": ""}
def run_server():
    try: eng.main()
    except OSError as e:
        SERVER["msg"] = "port 8765 açılamadı: " + str(e)
        _crashlog("SUNUCU HATASI " + str(e))
        eng.log("sunucu başlatılamadı (zaten açık olabilir):", e)

def selftest():
    import urllib.request
    while True:
        try:
            urllib.request.urlopen("http://127.0.0.1:8765/health", timeout=3).read(); SERVER["ok"] = True
        except Exception as e:
            SERVER["ok"] = False; SERVER["msg"] = SERVER["msg"] or str(e)
        time.sleep(3)

def gui():
    import tkinter as tk
    root = tk.Tk(); root.title("Uzer Alt Yazı Motoru"); root.geometry("520x200"); root.configure(bg="#0d0d10"); root.resizable(False, False)
    tk.Label(root, text="UZER ALT YAZI", fg="#ffffff", bg="#0d0d10", font=("Helvetica", 18, "bold")).pack(pady=(18, 2))
    tk.Label(root, text="Motor çalışıyor — Premiere'de Uzer Alt Yazı panelini kullanabilirsin.", fg="#9a9aa8", bg="#0d0d10", font=("Helvetica", 11)).pack()
    st = tk.Label(root, text="", fg="#6be39a", bg="#0d0d10", font=("Helvetica", 11)); st.pack(pady=12)
    tk.Label(root, text="Bu pencereyi kapatma; küçültebilirsin.", fg="#6d6d7a", bg="#0d0d10", font=("Helvetica", 10)).pack()
    tk.Label(root, text="designed by Arda Tüfekçi", fg="#6d6d7a", bg="#0d0d10", font=("Helvetica", 9)).pack(side="bottom", pady=6)
    def tick():
        s = eng.STATE
        txt = {"hazir": "✓ Hazır", "indiriliyor": "⏳ " + s.get("message", ""), "hata": "✗ " + s.get("message", "")}.get(s.get("models"), "⏳ Başlatılıyor...")
        busy = [j for j in eng.JOBS.values() if j.get("status") == "calisiyor"]
        if busy: txt = "⏳ " + busy[0].get("stage", "") + f"  %{int(busy[0].get('progress', 0) * 100)}"
        net = "  ·  bağlantı ✓ (127.0.0.1:8765)" if SERVER["ok"] else ("  ·  bağlantı ✗ " + SERVER["msg"][:60] if SERVER["ok"] is False else "")
        st.config(text=txt + net, fg="#ff6b6b" if (s.get("models") == "hata" or SERVER["ok"] is False) else "#6be39a")
        root.after(700, tick)
    tick(); root.mainloop(); os._exit(0)

if __name__ == "__main__":
    import multiprocessing
    multiprocessing.freeze_support()
    _crashlog("başladı: " + sys.executable)
    threading.Thread(target=run_server, daemon=True).start()
    threading.Thread(target=selftest, daemon=True).start()
    if "--headless" in sys.argv:
        threading.Event().wait()
    try: gui()
    except Exception as e:
        _crashlog("ARAYÜZ HATASI\n" + traceback.format_exc())
        threading.Event().wait()
