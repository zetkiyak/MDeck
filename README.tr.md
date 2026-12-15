# MDeck

Kişisel Mac yardımcısı: kapak kapalıyken uyanık kalma, fan kontrolü ve şarj sınırı. Macs Fan Control ile AlDente'nin yerini alır.

[English](README.md) · Ekran görüntüleri, hangi işlemci ve macOS sürümünde neyin çalıştığı ve kendi Mac'ine uyarlama adımları İngilizce README'de.

> [!WARNING]
> Yalnız M serisi (Apple silicon) Mac'ler içindir; Intel desteklenmez. Yalnız bir Mac'te denendi: MacBook Pro, M2 Max, macOS 26.5.1. **macOS 27'de, büyük ihtimalle 26.7'den itibaren de şarj sınırı çalışmaz:** Apple şarj anahtarlarını kapattı. M3 ve sonrasında sıcaklık ve fan kodu değişiklik isteyebilir. Ayrıntı: [Compatibility](README.md#compatibility).

Kapak kapalıyken Mac'in uyumasını açıp kapatan küçük bir uygulama. Arkada `pmset -a disablesleep 1` ve `0` komutlarını çalıştırır. Kapak kapanınca ekranı da söndürür; Mac ve açık oturumlar çalışmaya devam eder.

## Kurulum

```bash
./build.sh
```

Uygulamayı ve widget'ı derler, `~/Applications/MDeck.app` olarak kurar, masaüstüne kısayol koyar ve açar. Yalnız derlemek için `./build.sh --yalniz-derle`. Derleme `build.noindex/` klasörüne yapılır; adındaki `.noindex` Spotlight'ın bu kopyayı ikinci bir widget olarak kaydetmesini önler.

## Kullanım

- Masaüstündeki MDeck simgesi pencereyi açar. Menü çubuğundaki M simgesi küçük paneli açar: kapak, fan ve pil. Yalnız o an işe yarayan düğmeler görünür; kurulum ve diğer ayarlar penceredeki "Ayarlar"dadır.
- Yayı parlak: kapak kapalıyken Mac uyumaz. Yayı soluk: normal davranış.
- **Ekranı söndür** (varsayılan açık): kapak kapanınca bir saniye içinde `pmset displaysleepnow` çalışır, ekran söner. Şifre gerekmez. Kapak kapalıyken ekranı bir şey uyandırırsa (şarj takılması gibi) üç saniye sonra yeniden söndürülür. Harici ekran bağlıysa dokunulmaz. Ekran sönünce macOS kilitlenir; kapağı açınca Touch ID ya da şifre ister.
- **Pildeyken de uyanık kal** (varsayılan açık): kapatılırsa uyanık kalma pile geçince durur, prize takınca sürer. Şifresiz kurulum gerekir. "Sınıra Boşalt" sırasında kablo takılı olduğu için durmaz.
- Paneldeki "i" simgeleri kısa açıklamaları açar.
- **Mac açılınca başlat** (varsayılan açık): `SMAppService.mainApp` ile giriş öğesi olur. Oturum açılışında pencere açılmaz, yalnız menü çubuğunda durur. Sistem Ayarları > Genel > Giriş Öğeleri'nde de görünür.
- Her ayar değişikliğinde macOS şifre sorar. Pencereden "Şifresiz Kur" seçilirse `/etc/sudoers.d/uyanik` dosyası kurulur. Bu dosya yalnız `pmset -a disablesleep 0` ve `1` komutlarına şifresiz izin verir. "Kaldır" düğmesi dosyayı siler.
- **Pil azalınca uyut** (varsayılan kapalı, önerilen %25): pil bu değere inince Uyanık kal kapanır, kapak kapalıysa Mac uyur. Şifresiz kurulum gerekir.
- Panelden çıkarken ayar açıksa kapatılıp kapatılmayacağı sorulur.

## Dil ve ad

- 13 dil: İngilizce, Türkçe, Almanca, Arapça, Çince (Basitleştirilmiş), Fransızca, Hintçe, İspanyolca, İtalyanca, Japonca, Korece, Portekizce (Brezilya), Rusça. Mac'in diline göre açılır, desteklenmiyorsa İngilizce; penceredeki "Dil" ile seçilebilir.
- Kodda İngilizce metin anahtardır: `t("Charging to {0}", Pct(75))`. Çeviriler `Localization/*.json` içinde. `Scripts/make_strings.py` derlemede eksik ya da yer tutucusu bozuk çeviri bulursa durur.
- Uygulamanın eski adı Uyanık. Ayarlar ve izinler korunsun diye iç kimlikler (`games.redzet.uyanik`, `uyanik://`, `/etc/sudoers.d/uyanik`) aynı kaldı.

## Fan ve şarj

İkisi de SMC'ye yazar ve kök yetkisi ister. Pencereden "Kur…" seçilince `/Library/PrivilegedHelperTools/games.redzet.uyanik.yardimci` bir kez şifreyle kurulur; sonra şifre sorulmaz. Yardımcı Mac açılınca başlar, MDeck kapalıyken de çalışır ve yalnız kurulumu yapan kullanıcının isteklerini kabul eder.

- **Fan**: Otomatik (macOS), Elle (seçilen hız, iki fan birden), Tam güç. Elle ayarda en sıcak çekirdek 95°C'yi bulursa fan tam güce çıkar, 85°C'nin altında elle ayara döner. Sıcaklık okunamazsa, yardımcı durursa ya da Mac uyursa fan otomatiğe döner; uyanınca seçilen ayar yeniden uygulanır.
- **Şarj sınırı** (ilk kurulumda açık, %80; AlDente'de sınır varsa o devralınır): anahtarla açılıp kapanır. Kapalıyken pil %100'e dolar, seçili yüzde saklanır ve açınca geri gelir. Aralık %20 ile %99. %50'nin altında uyarı çıkar; önerilen aralık %50–%80, tavsiye %60 (pil bunun üstünde beklerken daha hızlı yaşlanır). Sınırda şarj durur, Mac adaptörden çalışır. Pil sınırın iki puan altına inince yeniden dolar. Sınıra dolarken Mac kendiliğinden uyumaz; yine de uyursa şarj durur, uyanınca sürer.
- **Sınıra Boşalt**: adaptör takılıyken pil sınıra inene kadar pilden çalışır.
- **Bir Kez Doldur**: sınırı bir kereliğine yok sayıp %100'e doldurur. Adaptör çıkarılınca iptal olur.
- Mac tamamen kapalıyken (kapat) sınır çalışmaz: Apple Silicon kapalıyken takılıysa %100'e dolar. Fişte bırakacaksan kapatmak yerine uyut.
- macOS'un kendi sınırı (Sistem Ayarları > Pil) %100'de kalsın; daha düşükse o geçerli olur.

Kullanılan SMC anahtarları: `F0Md`/`F0Tg` (fan modu ve hedefi), `CHTE` (şarjı durdur), `CHIE` (adaptörü kes). Apple bunları belgelemiyor; M2 Max ve macOS 26.5'e göre yazıldı. Bir macOS güncellemesinden sonra çalışmazsa hata pencerede görünür.

`Helper/` ya da `Core/` içinde yardımcının davranışı değişirse `HelperInfo.version` artırılmalı; uygulama "Yeniden Kur" ister.

Eski uygulamaları kaldırmak için `./Scripts/eski_uygulamalari_kaldir.sh`.

## Widget

Masaüstüne sağ tıkla, "Widget'ları Düzenle…" seç, MDeck'i ara.

- Küçük boy: kapak kapalıyken uyanık mı, ekran söner mi, pil yüzdesi. Tıklayınca pencere açılır.
- Orta boy: sağda iki anahtar, "Uyanık kal" ve "Ekranı söndür". Tıklayınca ayar değişir.

Widget kum havuzunda çalışır. Durumu IORegistry'den (`SleepDisabled`), pili IOPS'tan, ekranı söndürme ayarını uygulamanın tercihlerinden okur (salt okuma istisnası, `Widget/UyanikWidget.entitlements`). Anahtarlar `uyanik://kapak?ac=1&anahtar=…` bağlantısını açar. Anahtar uygulamanın ürettiği rastgele bir değerdir; anahtarı tutmayan bağlantı yalnız pencereyi açar, böylece bir web sayfası ayarı değiştiremez.

## Deneme

```bash
~/Applications/MDeck.app/Contents/MacOS/MDeck --selftest /tmp/uyanik-deneme
```

Hiçbir ayara dokunmadan durumu okur, bağlantı güvenliğini dener, panelin, pencerenin ve widget'ın açık ve koyu görünümünü PNG olarak kaydeder. Kurulu kopyadan çalıştır: derleme klasöründeki kopya LaunchServices'e ikinci bir uygulama olarak kaydolabilir.

Kapak olaylarının günlüğü:

```bash
/usr/bin/log show --last 10m --predicate 'subsystem == "games.redzet.uyanik"'
```

## Kaldırma

1. Pencereden hem yardımcıyı hem şifresiz kurulumu "Kaldır".
2. Ayar açıksa kapat. "Mac açılınca başlat" anahtarını kapat.
3. Masaüstündeki widget'ı kaldır.
4. `~/Applications/MDeck.app` ve masaüstündeki `MDeck` kısayolunu sil.
