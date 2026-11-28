"""Fiyatı değişen ürünler (etiket güncelleme listesi). Çalışan rafları gezip etiketi değiştirir ve tik atar.
Alış fiyatı bu listede yoktur (çalışan da kullanır).
Gerekli kolon: fiyat_gecmisi.etiket_degisti TINYINT(1) NOT NULL DEFAULT 0"""
from flask import Blueprint, jsonify, request

from db import calistir, sorgu
from yetki import giris_gerekli

bp = Blueprint("fiyatlar", __name__)

# Her ürünün dönemdeki SON fiyat değişikliği (gün içinde iki kez değiştiyse tek satır), kategoriye göre sıralı
LISTE_SQL = ("SELECT f.id, f.tarih, f.urun_id, u.barkod, m.ad AS marka, k.ad AS kategori, u.urun_adi, u.varyant, "
             "f.eski_fiyat, f.yeni_fiyat, u.satis_fiyati AS guncel_fiyat, f.etiket_degisti "
             "FROM fiyat_gecmisi f JOIN urunler u ON u.id=f.urun_id JOIN markalar m ON m.id=u.marka_id "
             "JOIN kategoriler k ON k.id=u.kategori_id "
             "WHERE f.id IN (SELECT MAX(id) FROM fiyat_gecmisi WHERE {kosul} GROUP BY urun_id) "
             "ORDER BY f.etiket_degisti, k.ad, m.ad, u.urun_adi")


@bp.get("")
@giris_gerekli
def listele():
    """Varsayılan: BUGÜN fiyatı değişenler.  ?tarih=2026-11-27 -> o gün.
    ?bekleyen=1 -> tarihi fark etmeksizin etiketi henüz değiştirilmemiş olanlar (unutulan raf kalmasın).
    Etiketi bekleyenler üstte, sonra kategoriye göre sıralı."""
    if request.args.get("bekleyen") == "1":
        return jsonify(sorgu(LISTE_SQL.format(kosul="etiket_degisti = 0")))
    tarih = request.args.get("tarih")
    if tarih:
        return jsonify(sorgu(LISTE_SQL.format(kosul="DATE(tarih) = %s"), (tarih,)))
    return jsonify(sorgu(LISTE_SQL.format(kosul="DATE(tarih) = CURDATE()")))


@bp.put("/<int:fid>/etiket")
@giris_gerekli
def etiket(fid):
    """Frontend'deki 'Etiket yenilendi' tiki. Aynı ürünün daha önceki işaretlenmemiş kayıtları da kapanır.
    Gövde (isteğe bağlı): {"etiket_degisti": false} -> tiki geri al"""
    deger = 0 if (request.get_json(silent=True) or {}).get("etiket_degisti") is False else 1
    kayit = sorgu("SELECT urun_id FROM fiyat_gecmisi WHERE id=%s", (fid,), tek=True)
    if not kayit:
        return jsonify({"hata": "Kayıt bulunamadı"}), 404
    if deger:
        calistir("UPDATE fiyat_gecmisi SET etiket_degisti = 1 WHERE urun_id=%s AND id <= %s",
                 (kayit["urun_id"], fid))
    else:
        calistir("UPDATE fiyat_gecmisi SET etiket_degisti = 0 WHERE id=%s", (fid,))
    return jsonify({"mesaj": "Etiket yenilendi olarak işaretlendi" if deger else "İşaret geri alındı"})


@bp.get("/gecmis")
@giris_gerekli
def gecmis():
    """Bir ürünün tüm fiyat geçmişi: ?urun_id=21"""
    urun_id = request.args.get("urun_id", type=int)
    if not urun_id:
        return jsonify({"hata": "urun_id gerekli"}), 400
    return jsonify(sorgu("SELECT f.*, k.ad_soyad AS degistiren FROM fiyat_gecmisi f "
                         "LEFT JOIN kullanicilar k ON k.id=f.kullanici_id WHERE f.urun_id=%s ORDER BY f.tarih DESC",
                         (urun_id,)))
