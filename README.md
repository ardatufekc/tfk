# TFK

iPhone için mobil video kurgu uygulaması (Swift, SwiftUI, AVFoundation, Core Image).

## Özellikler

- Çoklu klip (video + fotoğraf), bölme, kırpma tutamaçları, sıralama, kopyalama, kare dondurma
- Hız 0.1x–10x, klipler arası geçişler (çapraz, siyah/beyaz, kaydırma, zoom, silme)
- Katmanlar (PiP video/fotoğraf), karışım modları, opaklık, yeşil ekran
- Keyframe: konum, ölçek, döndürme, opaklık, ses seviyesi
- Metin: sistem fontları + kendi .ttf/.otf fontunu yükleme, kontur, gölge, kutu, hizalama, aralık, şablonlar, giriş/çıkış animasyonları
- Altyazı: otomatik (Türkçe/İngilizce/Almanca/Arapça), manuel, liste düzenleme, tümüne stil uygulama
- Ses: müzik, videodan ses alma, klipten sesi ayırma, m4a olarak kaydetme, seslendirme, fade, sessize alma
- Renk: 15 filtre + yoğunluk, 10 ayar (parlaklık, kontrast, doygunluk, pozlama, sıcaklık, ton, açık tonlar, gölgeler, vinyet, keskinlik)
- Format: Orijinal, 9:16, 16:9, 1:1, 4:5, 4:3, 2.35:1, renkli ya da bulanık arka plan
- Çıktı: 720p / 1080p / 2K / 4K / orijinal, 24–60 fps, H.264 / HEVC, galeriye kayıt
- Geri al / ileri al, otomatik proje kaydı

## Derleme

Her `main` push'unda GitHub Actions imzasız `TFK.ipa` üretir ve **Releases → latest** altına koyar.
IPA'yı kendi Apple ID'nle (Sideloadly, AltStore vb.) imzalayıp yükleyebilirsin.
