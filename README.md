# sh.tiforgot

iOS 17 ve üzeri için Türkçe hatırlatma uygulaması. Ana uygulama, kilit ekranı araç takımları, Canlı Etkinlik ve toplantı paylaşım uzantısı aynı yerel uygulama grubunu kullanır.

## Mac olmadan kendi iPhone’una kurulum

1. Kaynakları özel bir Git deposuna koy ve depoyu Codemagic’e bağla. `codemagic.yaml` depo kökünde olmalı. Önce **iPhone derleme kontrolü** iş akışını çalıştır. Bu adım Apple imzası istemez.
2. Apple Developer hesabında bir ana Bundle ID seç. Ana kimliği, sonuna `.widgets` ve `.share` eklenen iki uzantı kimliğini ve `group.<ana kimlik>` App Group kaydını oluştur. Üç kimlikte de aynı grubu etkinleştir. App Store Connect’te ana kimlikle bir iOS uygulama kaydı aç.
3. Codemagic takım ayarlarında **App Store Connect** entegrasyonunu `shtiforgot` adıyla bağla. İmzalama bölümüne özel anahtarıyla birlikte bir Apple Distribution sertifikası yükle veya Codemagic üzerinden oluştur. Referans adı `shtiforgot_distribution` olmalı. Aynı sertifikaya ve doğru uygulama grubuna bağlı üç App Store dağıtım profilini yükle. Ana uygulama, araç takımı ve paylaşım uzantısı için sırasıyla `shtiforgot_app`, `shtiforgot_widgets`, `shtiforgot_share` referanslarını kullan. Anahtarları yalnızca hizmetin güvenli kimlik bilgisi alanına gir.
4. Codemagic’te `shtiforgot_config` ortam grubuna `APP_BASE_ID` değişkenini ekle. Değeri ana Bundle ID’dir. **Kişisel TestFlight** iş akışını başlat. Başarılı olursa imzalı sürümü doğrudan App Store Connect’e yükler.
5. Apple sürümü işledikten sonra **TestFlight → Internal Testing** altında yalnız kendi hesabının olduğu gruba sürümü ekle. Uygulama özel şifreleme kullanmadığını `Info.plist` içinde bildirdiği için dışa aktarım uygunluğu sorusu çıkmaz. iPhone’da TestFlight uygulamasından daveti aç ve **Yükle**’ye dokun. Test sürümü 90 gün kullanılabilir.

[Codemagic imzalama ayarları](https://docs.codemagic.io/yaml-code-signing/signing-ios/) · [Apple dahili TestFlight kurulumu](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)

## Mac ile iPhone’a kurulum

1. Klasörü bir Mac’e kopyala ve Xcode 16 veya üzerinde `sh.tiforgot.xcodeproj` dosyasını aç.
2. Fiziksel telefonda çalıştırmak için proje düzeyindeki **Build Settings → APP_BASE_ID** değerini benzersiz bir kimlikle değiştir. Örneğin `com.adin.shtiforgot`. Üç hedef için **Signing & Capabilities** bölümünde aynı geliştirme takımını seç. Takımın App Groups özelliğini desteklemesi gerekir.
3. **App Groups** altında üç hedefe de aynı grubu tanımla. Örnekte grubun adı `group.com.adin.shtiforgot`. Projedeki `SHARED_GROUP` bu adı `APP_BASE_ID` değerinden üretir.
4. **sh.tiforgot** şemasını ve iPhone’u seçip **Run** düğmesine bas. İlk tarihli veya önemli görevi ekleyince uygulamada görünen **Bildirim ayarları** düğmesinden bildirimlere izin ver.

## Takvim ve paylaşım günleri

**Doğrudan giriş** sekmesinden görev, toplantı veya yıllık özel gün ekleyebilirsin. **Takvim** sekmesinde bir güne dokununca o günün kayıtları ve özel günleri açılır. Ay adına dokunarak tarihe gidebilirsin. Kırmızı nokta tam veya yarım gün resmî tatili gösterir.

Bayramların ilk günü, 10 Kasım, Öğretmenler Günü, Anneler Günü gibi paylaşım günlerinin çanı başlangıçta açıktır. Görünen çana dokunmak aynı adlı günün gelecek uyarılarını da değiştirir. Aynı güne denk gelen uyarılar önceki gün Türkiye saatiyle **09.00** için tek bildirimde birleştirilir. Uygulama açıldığında bekleyen yerel bildirim sırası yenilenir. Bildirim izni uygulama içinden açılabilir.

**Yıllık günler** bölümünde doğum günlerini ve yıl dönümlerini ekleyebilir, düzenleyebilir veya silebilirsin. 29 Şubat kayıtları artık olmayan yıllarda 28 Şubat’ta gösterilir.

Takvim Türkiye saat dilimini, Miladi takvimi ve pazartesi başlayan haftayı kullanır. Resmî tatiller ve dinî günler için Diyanet’in 2022–2032 yıllık listelerindeki tarihler uygulamaya dahil edilmiştir. Bayram arifeleri ve 28 Ekim saat 13.00’ten itibaren yarım gündür. Anma günleri ve okul haftaları için MEB’in EK-8 çizelgesi esas alınmıştır. Yerel kurtuluş günleri ve her yıl ayrıca ilan edilen programlar toplu kataloğun dışında kalır; kişisel bir yıllık gün ekleyebilirsin. Numaralı okul haftaları için ay içindeki ilgili pazartesi esas alınır.

[Diyanet yıllık listeleri](https://vakithesaplama.diyanet.gov.tr/icerik.php?icerik=153) · [MEB belirli gün ve haftalar çizelgesi](https://meb.gov.tr/belirli-gun-ve-haftalar-cizelgesi/duyuru/11814)

## Günlük kullanım

- Ana ekrandaki hızlı görev alanına bir ad yazıp **15 dk sonra**, **1 saat sonra** veya **Bu akşam 20.00** seç. Saat 20.00 geçince akşam seçeneği yarına geçer.
- **Görev ekle** ile listeyi, başlangıcı ve isteğe bağlı bitişi seç. Önemli görevlerde tekrar aralığı seçilebilir. Telefonun bildirim ayarları ve Odak modu uyarıların gösterimini etkiler.
- Kilit ekranına basılı tutup **Özelleştir → Kilit Ekranı → Araç Takımları** bölümünden **Yakın zamanda** ve **Uzun vadede** araç takımlarını ekle. Gösterim zamanlamasını iOS yönetir.
- Etkin bir yakın görevde **Canlı kartı göster** düğmesine dokun. Karttan **Yapıldı** dediğinde görev tamamlanır ve sonraki uyarıları iptal edilir.
- WhatsApp tarihe veya mesaja ait **Paylaş** seçeneği sunuyorsa paylaşım menüsünde **sh.tiforgot**’u seç. Yalnızca tarih paylaşılmışsa bağlantıyı sonradan ekleyebilirsin. **Paylaş** görünmüyorsa davet metnini kopyala ve uygulamada **Toplantı daveti → Yapıştır** seçeneğini kullan.
- Birden çok saat veya bağlantı varsa formdan uygun olanı seç. Yalnızca gün bulunursa toplantının saatini onayla. Açılan formda toplantının adını yaz ve istersen bir fotoğraf seç. Toplantıyı listeden açabilir, bağlantısıyla katılabilir veya bilgilerini değiştirebilirsin.
- Yeni toplantı varsayılan olarak toplantıdan 30 dakika önce listede görünür, ilk uyarı 10 dakika önce gelir. İkisini ayrı ayrı değiştirebilirsin. Gelecekteki bir toplantının ön uyarı zamanı kayıt anında geçmişse ilk uyarı toplantı saatine alınır.
- Normal bildirimi genişleterek **10 dk sonra**, **Yapıldı** veya bağlantılı toplantılarda **Katıl** seçeneklerini kullan. Ertelediğinde on dakika boyunca önceki tekrarlar susturulur. Görev bu sırada biterse yeni uyarı gelmez. Bildirimin gövdesine dokunmak görev formunu açar.
- **Yapıldı** bekleyen uyarıları iptal eder. Ana ekrandan 15 saniye içinde **Geri al** dersen görev ve fotoğraf geri gelir. Bu süre dolduğunda uygulamanın fotoğraf kopyası temizlenir. Süre dolarken uygulama kapalıysa kopya uygulama yeniden çalıştığında temizlenir. Fotoğraflar arşivindeki orijinal dosya sana aittir.
- İleride başlayacak veya belirli bir zamanda bitecek tekrarlı görevlerin uyarıları sıraya alınır. Ana uygulama ve paylaşım uzantısı önce her görevin ilk uyarısına, ardından tekrarlara yer ayırır. Sıraya sığmayan görevler adlarıyla gösterilir. Uygulamayı açmak sırayı yeniler. Başlamış ve bitişi olmayan önemli görevler iOS’un tekrarlı bildirimini kullanır.

## Cihazda kontrol

1. İçinde tarih, saat ve bağlantı olan bir mesajı paylaş. Formdaki saati kontrol et, bir ad ve fotoğraf ekleyip kaydet.
2. Toplantıyı 15 dakika sonrasına al. Listede 30 dakika önce görünmeyi, uyarı için 10 dakika öncesini seç. Uygulamayı kapat ve telefonu kilitle. Yaklaşık 5 dakika sonra ön uyarıyı, bildirimi genişletince **Katıl** eyleminin doğru bağlantıyı açtığını kontrol et.
3. Beş dakikada bir hatırlatılan bir işte **10 dk sonra** seç. Beşinci dakikada tekrar gelmemeli, onuncu dakikada uyarı gelmeli.
4. Yakın toplantıda Canlı Etkinliği aç. Kartta doğru saat görünmeli. **Yapıldı** deyip 15 saniye içinde uygulamada geri al. Fotoğrafın korunduğunu kontrol et. Tekrar tamamlayıp süreyi geçir. Uygulamayı açınca fotoğraf kopyası temizlenmiş olmalı.
5. Bir araç takımı kayıtları okuyamazsa yükleme hatasını göstermeli. Beş dakika sonrası için iOS’tan yeni zaman çizelgesi ister.

## Planlama kontrolleri

Mac’te proje klasöründe aşağıdaki komutlar uygulamanın kullandığı planlama ve davet ayrıştırma koduna kontrolleri uygular.

```sh
xcrun swiftc Shared/Planning.swift Shared/TurkeyCalendar.swift Checks/main.swift -o /tmp/shtiforgot-checks
/tmp/shtiforgot-checks
```
