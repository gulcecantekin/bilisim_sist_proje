# Züccaciye Stok, Satış ve KDS – Backend (Flask)

Veritabanı: Buse'nin `proje.sql` dosyası (veritabanı adı `proje`). Stok kuralları, view'lar, trigger ve
takım bozma procedure'ları o dosyadadır; backend bunları kullanır.

## Kurulum (WAMP ile)
```bash
pip install -r requirements.txt
```
1. WAMP'ı başlatın (simge yeşil olmalı).
2. phpMyAdmin'de `proje` veritabanını seçin (yoksa `utf8mb4_turkish_ci` ile oluşturun) → **İçe Aktar** → `proje.sql`.
   Kontrol: `satislar` 600, `urunler` 153, `stok_hareketleri` 1253 satır.
3. `.env.example` → `.env` olarak kopyalayın: `DB_NAME=proje`, WAMP'ta genelde `DB_USER=root`, `DB_PASSWORD=` (boş).
4. `python app.py` → http://localhost:5000/api/saglik → `{"durum": "calisiyor"}`

Bağlantı her açıldığında `SET time_zone = '+03:00'` çalışır (kayıtlar Türkiye saatiyle).

## Kullanıcılar
| Kullanıcı adı | Şifre | Rol |
|---|---|---|
| yonetici | Yonetici123 | yonetici |
| calisan | Calisan123 | calisan |

Postman'de önce `POST /api/auth/giris` yapın; Postman oturumu hatırlar.

## Yetkiler
| İşlem | Yönetici | Çalışan |
|---|---|---|
| Satış, mal kabul, iade, fire, takım bozma / parçalama, müşteri talebi | ✓ | ✓ |
| Fiyatı değişenler listesi | ✓ | ✓ |
| Ürün ekleme/düzenleme, fiyat değiştirme | ✓ | ✗ |
| Fire geri alma | ✓ | ✗ |
| Sipariş oluşturma ve gönderme | ✓ | ✗ (açık/geciken siparişleri görebilir) |
| KDS raporları, kâr bilgisi, alış fiyatı | ✓ | ✗ (ürün listesinde alış fiyatı gelmez) |
| Kullanıcı ekleme, stok hareket geçmişi | ✓ | ✗ |

## Barkod
- Okuyucu / telefon barkodu klavye gibi yazar; okunamazsa aynı kutuya elle yazılır.
- Barkodsuz ürün eklenirken `barkod` boş bırakılır → sistem sıradaki `IC-xxxx` kodunu verir.
- Kasada ürün adıyla bulmak: `GET /api/urunler?ara=tencere` → sepete `{"urun_id": 15, "adet": 1}`.
- Satış, iade, mal kabul, fire, takım bozma ve müşteri talebinde ürün `barkod` **veya** `urun_id` ile gönderilir.

## Endpoint'ler

### Giriş
| Metot | Adres | Gövde / açıklama |
|---|---|---|
| POST | /api/auth/giris | `{"kullanici_adi","sifre"}` → rol döner |
| POST | /api/auth/cikis | |
| GET | /api/auth/ben | Giriş yapan kişi ve rolü |
| POST | /api/auth/sifre-degistir | `{"eski_sifre","yeni_sifre"}` |

### Satış ve iade
| Metot | Adres | Gövde / açıklama |
|---|---|---|
| POST | /api/satis | `{"sepet":[{"barkod","adet"}],"odeme_tipi":"nakit"\|"kart"}` → kritik eşiğe düşenler `kritik_uyari` içinde |
| GET | /api/satis?barkod=&urun_id=&baslangic=&bitis= | Satış bulma (iade için) |
| GET | /api/satis/{id} | Fiş detayı (satılan, iade edilen, iade edilebilir adet) |
| POST | /api/satis/{id}/iade | `{"barkod","saglam_adet":1,"kusurlu_adet":0}` → sağlam stoğa döner, kusurlu fire (`kusurlu_iade`) |

İade tutarı ayrıca tutulmaz, `satislar.toplam_tutar` değişmez; raporlar `v_iade_tutarlari` ile hesaplar.

### Stok
| Metot | Adres | Gövde / açıklama |
|---|---|---|
| GET | /api/siparisler/acik | Mal kabulde otomatik seçilecek verilmiş siparişler |
| POST | /api/stok/mal-kabul | `{"siparis_id":11 \| null,"kalemler":[{"barkod","adet","kirik_adet"}]}` → kırıklar fire (`nakliye_hasari`); `gelen_adet` güncellenir; bekleyen müşteriler WhatsApp linkiyle döner |
| POST | /api/stok/fire | `{"barkod","adet","fire_nedeni","aciklama"}` — neden: `rafta_kirildi`, `kusurlu_iade`, `nakliye_hasari`, `diger` |
| POST | /api/stok/fire/{hareket_id}/geri-al | Yönetici: fireyi iptal eder, stok geri eklenir |
| POST | /api/stok/takim-boz | `{"barkod"\|"urun_id","kalan_parca":4,"yeni_varyant":"4 kişilik","satis_fiyati":300,"fire_nedeni","aciklama"}` → `sp_takim_boz` |
| POST | /api/stok/takim-parcala | `{"barkod"\|"urun_id","parca1_adi","parca1_adet","parca1_fiyat","parca2_adi","parca2_adet","parca2_fiyat","fire_nedeni","aciklama"}` → `sp_takim_parcala` |
| GET | /api/stok/kritik | `v_kritik_stok` (yoldaki adet ve önerilen sipariş dahil) |
| GET | /api/stok/hareketler?urun_id=&tur= | Stok hareket geçmişi (yönetici) |

Takım bozma geri alınamaz; procedure'ün Türkçe hata mesajı `hata` alanında döner.

### Sipariş (yönetici)
| Metot | Adres | Gövde / açıklama |
|---|---|---|
| GET | /api/siparisler/oneri | `v_kritik_stok`'tan sipariş önerisi (hedef_stok − stok − yoldaki) |
| POST | /api/siparisler | `{"oneriden":true}` veya `{"kalemler":[{"barkod","adet"}],"aciklama"}` → taslak |
| PUT | /api/siparisler/{id} | Taslak kalemlerini değiştir |
| POST | /api/siparisler/{id}/ver | Taslak → verildi; sipariş metni + WhatsApp linki (`.env` TEDARIKCI_TELEFON) |
| DELETE | /api/siparisler/{id} | Taslağı sil |
| GET | /api/siparisler?durum= | Liste (`gecikti` alanıyla) |
| GET | /api/siparisler/{id} | Detay |
| GET | /api/siparisler/geciken | 5 günü geçen verilmiş siparişler |

### Müşteri talebi
| Metot | Adres | Gövde / açıklama |
|---|---|---|
| POST | /api/musteriler | `{"ad_soyad","telefon"}` — telefon `905xxxxxxxxx` biçiminde saklanır |
| GET | /api/musteriler?ara= | Müşteri arama |
| GET / PUT / DELETE | /api/musteriler/{id} | Detay (talepleriyle) / güncelle / sil (yönetici) |
| POST | /api/talepler | `{"musteri_id","barkod","adet"}` → bekliyor |
| GET | /api/talepler?durum= | Liste (WhatsApp linkiyle) |
| GET | /api/talepler/hazir | Ürünü stoğa gelmiş, haber verilecek talepler |
| PUT | /api/talepler/{id}/durum | `{"durum":"bildirildi"\|"tamamlandi"\|"iptal"}` (bildirildi → bildirim_tarihi dolar) |

### Fiyatı değişenler (raf etiketi)
| Metot | Adres | Açıklama |
|---|---|---|
| GET | /api/fiyat-degisiklikleri | Bugün fiyatı değişenler (eski → yeni), kategoriye göre sıralı |
| GET | /api/fiyat-degisiklikleri?tarih=2026-11-28 | Belirli gün |
| GET | /api/fiyat-degisiklikleri?bekleyen=1 | Tarihi fark etmeksizin etiketi henüz yenilenmemiş olanlar |
| PUT | /api/fiyat-degisiklikleri/{id}/etiket | Etiket yenilendi (tik). `{"etiket_degisti": false}` geri alır |
| GET | /api/fiyat-degisiklikleri/gecmis?urun_id=21 | Bir ürünün fiyat geçmişi |

Fiyat `PUT /api/urunler/{id}` veya indirim önerisi uygulanarak değişince `fiyat_gecmisi`'ne aynı transaction'da yazılır.

### Tanımlar (yönetici)
| Metot | Adres | Açıklama |
|---|---|---|
| GET / POST | /api/urunler | Liste (`?ara=&kategori_id=&marka_id=&hepsi=1`) / ekle |
| GET | /api/urunler/barkod/{barkod} | Barkodla ürün |
| PUT / DELETE | /api/urunler/{id} | Güncelle (fiyat dahil) / satıştan kaldır (aktif=0) |
| GET / POST | /api/kategoriler, /api/markalar | `{"ad"}` |
| PUT / DELETE | /api/kategoriler/{id}, /api/markalar/{id} | |
| GET / POST | /api/kullanicilar | `{"ad_soyad","kullanici_adi","sifre","rol"}` |
| DELETE | /api/kullanicilar/{id} | |
| PUT | /api/kullanicilar/{id}/sifre | `{"yeni_sifre"}` |

### KDS (yönetici)
| Metot | Adres | Kaynak / açıklama |
|---|---|---|
| GET | /api/kds/ozet | Ana sayfa: bugünkü satış, kritik stok, geciken sipariş, bekleyen müşteri, etiketi bekleyen ürün |
| GET | /api/kds/kasa-ozeti?tarih= | `v_gunluk_ciro`: nakit, kart, iade, net ciro, net kâr |
| GET | /api/kds/gunluk-ciro?gun=30 | `v_gunluk_ciro` serisi (grafik) |
| GET | /api/kds/cok-satanlar?gun=30 | İade düşülmüş satış adedi |
| GET | /api/kds/hic-satmayanlar | `v_yavas_satanlar` |
| GET | /api/kds/urun-performans | `v_urun_performans` |
| GET | /api/kds/kar-analizi?grup=urun\|kategori | `v_urun_performans` / `v_kategori_karlilik` |
| GET | /api/kds/fire-raporu?gun=90 | `v_fire_raporu` + nedene göre kayıp TL; `geri_alinabilir` |
| GET | /api/kds/karsilanamayan-talep | Sorulan ama stokta olmayan ürünler |
| GET | /api/kds/saat-yogunlugu | `v_saat_yogunlugu` |
| GET | /api/kds/eksik-teslimatlar | `v_eksik_teslimatlar` |
| GET | /api/kds/kritik-esik-onerisi | Günlük satış hızı × ortalama tedarik süresi |
| GET | /api/kds/indirim-onerisi?gun=60&esik=2&oran=15 | Az satılanlara %15 indirim (alış fiyatının altına inmez) |
| POST | /api/kds/indirim-onerisi/{urun_id}/uygula | Yönetici onaylar → satış fiyatı güncellenir |

## Canlıya çıkarken
- `proje.sql` DEFINER içermez, doğrudan yüklenebilir.
- `yonetici` ve `calisan` şifrelerini değiştirin (`POST /api/auth/sifre-degistir`).
