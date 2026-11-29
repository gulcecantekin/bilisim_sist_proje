# Züccaciye – Frontend

Sade HTML + CSS + JavaScript. Kurulum gerekmez: Flask backend `frontend/` klasörünü kendisi sunar.
`python app.py` çalışırken tarayıcıda **http://localhost:5000** açılır.

## Dosyalar
| Dosya | Görevi |
|---|---|
| `css/stil.css` | Bütün renkler (`:root` içinde), Manrope yazı tipi, yan menü, kart, tablo, buton stilleri |
| `js/ortak.js` | `api()` istek yardımcısı, `tl()` para, tarih okuma, yan menü, barkod/ad ile ürün arama |
| `js/<sayfa>.js` | Her sayfanın kendi kodu (HTML dosyasıyla aynı ad) |

## Sayfalar ve kullandıkları adresler
| Sayfa | Kim | Backend |
|---|---|---|
| `index.html` Giriş (Kasa / Yönetici kartı) | herkes | `POST /api/auth/giris` |
| `satis.html` Satış | kasa | `GET /api/urunler?ara=`, `/api/urunler/barkod/{b}`, `POST /api/satis` |
| `stok-girisi.html` Stok girişi | kasa | `GET /api/siparisler/acik`, `POST /api/stok/mal-kabul` |
| `iade.html` İade al | kasa | `GET /api/satis?urun_id=&baslangic=&bitis=`, `GET /api/satis/{id}`, `POST /api/satis/{id}/iade` |
| `fire.html` Fire bildir | kasa | `POST /api/stok/fire`, `/api/stok/takim-boz`, `/api/stok/takim-parcala` |
| `urun-ara.html` Ürün ara / stok | kasa | `GET /api/urunler`, `/api/siparisler/acik`, `/api/talepler?durum=bekliyor` |
| `talepler.html` Müşteri talepleri | kasa | `GET /api/talepler/hazir`, `/api/talepler?durum=`, `PUT /api/talepler/{id}/durum`, `/api/musteriler`, `POST /api/talepler` |
| `fiyat-degisenler.html` Fiyatı değişenler | kasa | `GET /api/fiyat-degisiklikleri`, `PUT /api/fiyat-degisiklikleri/{id}/etiket` |
| `yonetici.html` Özet (KDS) | yönetici | `/api/kds/ozet`, `/api/siparisler/oneri`, `/api/kds/cok-satanlar`, `/api/kds/fire-raporu`, `/api/kds/hic-satmayanlar` |
| `urunler.html` Ürünler | yönetici | `GET/POST /api/urunler`, `PUT/DELETE /api/urunler/{id}`, `/api/markalar`, `/api/kategoriler` |
| `siparisler.html` Siparişler | yönetici | `/api/siparisler/oneri`, `POST /api/siparisler`, `POST /api/siparisler/{id}/ver`, `GET/DELETE /api/siparisler/{id}` |
| `stok-hareketleri.html` | yönetici | `GET /api/stok/hareketler?tur=&urun_id=` |
| `satislar.html` Satışlar | yönetici | `GET /api/satis`, `/api/kds/gunluk-ciro` |
| `raporlar.html` Raporlar | yönetici | `/api/kds/gunluk-ciro`, `cok-satanlar`, `kar-analizi`, `indirim-onerisi`, `hic-satmayanlar`, `karsilanamayan-talep` |
| `fire-raporu.html` | yönetici | `/api/kds/fire-raporu`, `POST /api/stok/fire/{id}/geri-al` |
| `kullanicilar.html` | yönetici | `GET /api/kullanicilar`, `PUT /api/kullanicilar/{id}/sifre`, `POST /api/auth/sifre-degistir` |

## Ayarlar
- Giriş ekranında Kasa kartında hazır gelen kullanıcı adı: `js/ortak.js` → `KASA_KULLANICI_ADI` (şu an `calisan`).
- Renkleri değiştirmek için sadece `css/stil.css` başındaki `:root` bölümü düzenlenir.

## Notlar
- Veritabanından gelen her metin ekrana `esc()` ile yazılır (HTML enjeksiyonuna karşı).
- Flask tarihleri "GMT" etiketiyle gönderir ama saat zaten Türkiye saatidir; `tarihOku()` saati çevirmeden okur.
- Kasa hesabı yönetici sayfalarını açmaya çalışırsa Satış ekranına yönlendirilir; asıl yetki kontrolü backend'dedir.
