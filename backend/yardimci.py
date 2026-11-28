"""Birden fazla modülün kullandığı ortak fonksiyonlar ve sabitler."""
import os
import re
from urllib.parse import quote

from db import sorgu

SIPARIS_GECIKME_GUN = 5        # verilen sipariş bu kadar günde gelmezse "geciken" sayılır (v_geciken_siparisler ile aynı)
VARSAYILAN_TEDARIK_GUN = 5     # henüz teslim alınmış sipariş yoksa kullanılan tedarik süresi
FIRE_NEDENLERI = ("rafta_kirildi", "kusurlu_iade", "nakliye_hasari", "diger")  # 'takim_bozma' sadece procedure'dan


def stok_degistir(cur, urun_id, degisim, tur, aciklama, kullanici_id,
                  satis_id=None, siparis_id=None, fire_nedeni=None):
    """Stoğu değiştirir VE hareketi kaydeder. Mutlaka açık bir transaction içinde çağrılmalı.
    degisim: stoğa giren pozitif, çıkan negatif. Hareket tablosuna miktar pozitif yazılır.
    birim_maliyet gönderilmez: veritabanındaki trigger ürünün alış fiyatıyla doldurur."""
    cur.execute("UPDATE urunler SET stok_miktari = stok_miktari + %s WHERE id=%s", (degisim, urun_id))
    cur.execute("INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, fire_nedeni, aciklama, "
                "satis_id, siparis_id) VALUES (%s, %s, %s, %s, %s, %s, %s, %s)",
                (urun_id, kullanici_id, tur, abs(degisim), fire_nedeni, aciklama, satis_id, siparis_id))


def urun_kosulu(kalem):
    """Kalemde barkod (okutulan / elle yazılan) veya urun_id (listeden adıyla seçilen) olabilir.
    -> ("u.barkod=%s", deger) / ("u.id=%s", deger) / (None, None)"""
    if kalem.get("urun_id"):
        return "u.id=%s", kalem["urun_id"]
    if kalem.get("barkod"):
        return "u.barkod=%s", str(kalem["barkod"]).strip()
    return None, None


def kalem_adi(kalem):
    return kalem.get("barkod") or f"ürün #{kalem.get('urun_id')}"


def ic_barkod_uret(cur):
    """Barkodu olmayan ürünler için dükkan içi kod: IC-0001, IC-0002 ... (mevcut en büyük numaranın bir fazlası)."""
    cur.execute("SELECT MAX(CAST(SUBSTRING(barkod, 4) AS UNSIGNED)) AS son FROM urunler WHERE barkod LIKE 'IC-%%'")
    r = cur.fetchone()
    return f"IC-{int((r['son'] or 0) if r else 0) + 1:04d}"


# Bir satış satırından iade edilen adet (iptal edilmiş hareketler sayılmaz)
IADE_ALT_SORGU = ("COALESCE((SELECT SUM(h.miktar) FROM stok_hareketleri h WHERE h.tur='iade' "
                  "AND h.iptal_tarihi IS NULL AND h.satis_id={d}.satis_id AND h.urun_id={d}.urun_id), 0)")

# satis_detay + iade düşülmüş net adet. İadeler satis_detay'a yazılmaz, stok_hareketleri'nde tutulur.
NET_SATIS_DETAY = ("(SELECT sd.*, CAST(sd.adet AS SIGNED) - " + IADE_ALT_SORGU.format(d="sd") +
                   " AS net_adet FROM satis_detay sd)")


def fiyat_degisikligi_kaydet(cur, urun_id, eski, yeni, kullanici_id):
    """Satış fiyatı değiştiyse fiyat_gecmisi'ne yazar. Transaction içinde çağrılmalı."""
    if float(eski) != float(yeni):
        cur.execute("INSERT INTO fiyat_gecmisi (urun_id, kullanici_id, eski_fiyat, yeni_fiyat) "
                    "VALUES (%s, %s, %s, %s)", (urun_id, kullanici_id, eski, yeni))


def ortalama_tedarik_gun():
    """Teslim alınmış siparişlerden ortalama tedarik süresi (gün)."""
    r = sorgu("SELECT AVG(DATEDIFF(teslim_tarihi, verilme_tarihi)) AS ort FROM siparisler "
              "WHERE durum='teslim_alindi' AND verilme_tarihi IS NOT NULL", tek=True)
    return max(1.0, float(r["ort"])) if r and r["ort"] is not None else float(VARSAYILAN_TEDARIK_GUN)


def telefon_duzenle(telefon):
    """05321234567 / 5321234567 / +90 532 123 45 67 / 905321234567 -> 905321234567"""
    rakam = re.sub(r"\D", "", str(telefon or ""))
    if rakam.startswith("0"):
        rakam = "90" + rakam[1:]
    elif len(rakam) == 10:
        rakam = "90" + rakam
    return rakam


def whatsapp_link(telefon, mesaj):
    """WhatsApp'ı hazır mesajla açan link."""
    if not telefon:
        return None
    return f"https://wa.me/{telefon_duzenle(telefon)}?text={quote(mesaj)}"


def dukkan_adi():
    return os.getenv("DUKKAN_ADI", "Züccaciye")
