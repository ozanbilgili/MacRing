# MacRing

Menü çubuğunda yaşayan native macOS halka menüsü (Swift 5 modu, SwiftUI + AppKit, macOS 26+). XcodeGen projesi.

## Komutlar
- Derle: `./scripts/build.sh` · Derle + ~/Applications'a kur + başlat: `./scripts/build.sh --install`
- Kısayol/çakışma teşhisi: `~/Applications/MacRing.app/Contents/MacOS/MacRing --diagnose`
- Halkayı PNG çiz (ekran kaydı izni gerekmez): `MacRing --snapshot out.png [clipboard] [light]`
- Gerçek geçmişe dokunmadan test: `MACRING_SUPPORT_DIR=/geçici/klasör MacRing --snapshot …`

## Kurallar ve dersler
- İmza sabit kalmalı (project.yml: Apple Development, team K9T9S7CL7K); ad-hoc imza her derlemede Erişilebilirlik iznini sıfırlar.
- Halka paneli `.nonactivatingPanel` olmalı; odak çalarsa gönderilen kısayol alttaki uygulamaya değil MacRing'e gider.
- Sistem kısayolu (CGS symbolic hotkey) Carbon kısayolundan önce yakalar ve RegisterEventHotKey yine noErr döner → ⌃⌥Space (giriş kaynağı, varsayılan açık) bu yüzden çalışmadı; yeni kısayol seçerken `--diagnose` ile çakışmayı kontrol et.
- macOS 15+ yalnız ⌥/⇧ içeren global kısayolları reddeder; en az ⌘ ya da ⌃ olmalı.
- Ayar şeması değişince `init(from:)` içinde `decodeIfPresent ?? varsayılan` kullan; eski config.json bozulmasın.
- URL şemasıyla soğuk başlatmada `application(_:open:)` `applicationDidFinishLaunching`'den ÖNCE gelir → URL'leri `didLaunch` bayrağıyla beklet (AppDelegate.pendingURLs).
- Panel ekran kenarında içeri kaydırılınca yönü panel merkezinden ölçmek dokunuşta dilim çalıştırır → basılı tutarken yön `anchor`dan (ilk imleç), açık halkada `center`dan ölçülür.
- Hazır metin sonrası panoyu geçmişten değil `snapshotPasteboard/restorePasteboard` ile geri koy (geçmiş kapalı/gizli içerik/biçimli metin kaybolur).
- MacRing öndeyse (ayar penceresi) hedef uygulama `FrontApp.target`; `frontmostApplication`'ı doğrudan kullanma.
- `macring://debug` ve `status` yalnız `defaults write com.ozanbilgili.macring debugURLs -bool true` ile açılır (dışarıdan URL arayüze basamasın); testten sonra `defaults delete com.ozanbilgili.macring debugURLs`.
- Ekran görüntüsü alınamıyor; ayar arayüzünü `macring://debug/flow?steps=title:X;wait:1;title:Y;dump` ile test et (sonuç `debug.txt`). Menü açan adımı ayrı URL ile gönderme: menü açıkken URL işlenmez, aynı flow içinde seç.
