# MacRing

macOS için halka menüsü: imlecin etrafında açılan bir halkadan kısayolları, uygulamaları ve yerel pano geçmişini tek hareketle kullan.

- **Basılı tut → yöne kaydır → bırak.** Kısa dokunursan halka açık kalır: tıkla, 1–9 ile seç, Esc ile kapat, Tab ile panoya geç.
- **Dilim türleri:** kısayol gönder, uygulama aç/gizle, uygulama menüsünden komut, dosya/klasör/URL aç, Apple Kestirmesi, script, hazır metin, alt halka.
- **Uygulamaya özel halkalar:** belirli bir uygulama öndeyken ona özel halka açılır.
- **Pano geçmişi:** yalnız bu Mac'te tutulur; şifre yöneticilerinin gizli işaretlediği kopyalar kaydedilmez.
- Menü çubuğunda yaşar, Dock'ta görünmez. Varsayılan kısayollar: halka ⌃⇧Space, pano ⌃⌥V.

## Derleme

Gereken: macOS 26+, Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
./scripts/build.sh            # derle
./scripts/build.sh --install  # derle, ~/Applications'a kur ve başlat
```

`project.yml` içindeki imza ayarlarını (`DEVELOPMENT_TEAM`, `CODE_SIGN_IDENTITY`) kendi Apple geliştirici hesabına göre değiştir. Sabit bir imza, Erişilebilirlik izninin her derlemede sıfırlanmamasını sağlar.

İlk açılışta **Erişilebilirlik** izni istenir; kısayol gönderme, otomatik yapıştırma ve menü komutları bu izinle çalışır.

## Diğer araçlardan açma

`macring://ring` · `macring://clipboard` · `macring://settings`
