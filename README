# PC Sıcaklık İzleyici

İşlemci (CPU), ekran kartı (GPU), SSD ve HDD sıcaklığını güzel bir pencerede gösterir.

- **60 °C** olunca sesli + bildirimli uyarı verir (ayarlanabilir)
- **72 °C**'yi arka arkaya 3 okumada (yaklaşık 9 sn) geçerse bilgisayarı 30 saniye içinde kapatır. Çıkan pencereden **iptal edebilirsin** (ayarlanabilir, kapatılabilir)
- Pencereyi kapatınca tepsiye iner, arka planda izlemeye devam eder
- Sıcaklıklar `sicaklik-log.csv` dosyasına kaydedilir
- İnternete hiçbir şey göndermez

## Kurulum

1. ZIP'i bir klasöre çıkar (ZIP içinden çalıştırma).
2. **CPU ve ekran kartı sıcaklığı için** `LHM-Kur.bat` dosyasını bir kez çalıştır. (Ücretsiz LibreHardwareMonitor programını kurar.) Programı aç, **Options** menüsünden *Run On Windows Startup* seçeneğini işaretle.
   - NVIDIA ekran kartında bu olmadan da GPU okunur. Diskler de program olmadan okunur.
3. `Baslat.bat` dosyasına çift tıkla, yönetici iznini onayla.
4. İstersen `Otomatik-Baslat-Ekle.bat` ile Windows açılınca kendiliğinden başlamasını sağla. Kaldırmak için `Otomatik-Baslat-Kaldir.bat`.

## Ayarlar

Pencerenin altında uyarı ve kritik sıcaklığı değiştirebilir, otomatik kapatmayı açıp kapatabilirsin. Ayarlar `ayarlar.json` dosyasına kaydedilir.

## Sorun giderme

- **CPU/GPU görünmüyor:** LibreHardwareMonitor açık mı? `LHM-Kur.bat` ile kur ve aç.
- **Disk görünmüyor:** Bazı USB diskler sıcaklık bildirmez.
- **Hata kaydı:** `hata.log` dosyasına bak.

## Uyarı

Otomatik kapatma, kaydedilmemiş işleri kaybettirebilir. Kendi sorumluluğunda kullan. Bu araç donanım koruması değildir, bilgisayarın kendi güvenlik sistemlerinin yerini tutmaz.

## Lisans

MIT
