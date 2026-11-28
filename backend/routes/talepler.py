"""Müşteri talepleri: bekliyor -> (ürün gelince WhatsApp) bildirildi -> tamamlandi / iptal"""
from flask import Blueprint, jsonify, request

from db import calistir, sorgu
from yardimci import dukkan_adi, urun_kosulu, whatsapp_link
from yetki import aktif_kullanici_id, giris_gerekli

bp = Blueprint("talepler", __name__)

DURUMLAR = ("bekliyor", "bildirildi", "tamamlandi", "iptal")
TALEP_SQL = ("SELECT t.*, m.ad_soyad, m.telefon, u.urun_adi, u.varyant, u.barkod, u.stok_miktari "
             "FROM urun_talepleri t JOIN musteriler m ON m.id=t.musteri_id JOIN urunler u ON u.id=t.urun_id ")


def _link_ekle(satirlar):
    for t in satirlar:
        t["whatsapp_link"] = whatsapp_link(
            t["telefon"], f"Merhaba {t['ad_soyad']}, {dukkan_adi()} olarak talep ettiğiniz "
                          f"{t['urun_adi']} {t['varyant'] or ''} ürünü gelmiştir.")
    return satirlar


@bp.get("")
@giris_gerekli
def listele():
    # ?durum=bekliyor
    durum = request.args.get("durum")
    if durum:
        return jsonify(_link_ekle(sorgu(TALEP_SQL + "WHERE t.durum=%s ORDER BY t.talep_tarihi", (durum,))))
    return jsonify(_link_ekle(sorgu(TALEP_SQL + "ORDER BY t.talep_tarihi DESC")))


@bp.get("/hazir")
@giris_gerekli
def haber_verilecekler():
    """Bekleyen talep var VE ürün artık stokta -> WhatsApp ile haber ver."""
    return jsonify(_link_ekle(sorgu(
        TALEP_SQL + "WHERE t.durum='bekliyor' AND u.stok_miktari >= t.adet ORDER BY t.talep_tarihi")))


@bp.post("")
@giris_gerekli
def ekle():
    """Gövde: {"musteri_id": 1, "barkod": "869...", "adet": 1}   (barkod yerine "urun_id" de olabilir)"""
    veri = request.get_json(silent=True) or {}
    adet = veri.get("adet", 1)
    kosul, deger = urun_kosulu(veri)
    if not veri.get("musteri_id") or not kosul or not isinstance(adet, int) or adet <= 0:
        return jsonify({"hata": "musteri_id, barkod/urun_id ve pozitif adet gerekli"}), 400
    urun = sorgu(f"SELECT u.id FROM urunler u WHERE {kosul}", (deger,), tek=True)
    if not urun:
        return jsonify({"hata": "Ürün bulunamadı"}), 404
    if not sorgu("SELECT id FROM musteriler WHERE id=%s", (veri["musteri_id"],), tek=True):
        return jsonify({"hata": "Müşteri bulunamadı"}), 404
    _, yeni_id = calistir("INSERT INTO urun_talepleri (musteri_id, urun_id, kullanici_id, adet) VALUES (%s,%s,%s,%s)",
                          (veri["musteri_id"], urun["id"], aktif_kullanici_id(), adet))
    return jsonify({"mesaj": "Talep kaydedildi", "id": yeni_id}), 201


@bp.put("/<int:tid>/durum")
@giris_gerekli
def durum_degistir(tid):
    """Gövde: {"durum": "bildirildi"}  -> bildirim_tarihi otomatik yazılır"""
    durum = (request.get_json(silent=True) or {}).get("durum")
    if durum not in DURUMLAR:
        return jsonify({"hata": f"durum şunlardan biri olmalı: {', '.join(DURUMLAR)}"}), 400
    if durum == "bildirildi":
        etkilenen, _ = calistir("UPDATE urun_talepleri SET durum=%s, bildirim_tarihi=NOW() WHERE id=%s", (durum, tid))
    else:
        etkilenen, _ = calistir("UPDATE urun_talepleri SET durum=%s WHERE id=%s", (durum, tid))
    if etkilenen == 0 and not sorgu("SELECT id FROM urun_talepleri WHERE id=%s", (tid,), tek=True):
        return jsonify({"hata": "Talep bulunamadı"}), 404
    return jsonify({"mesaj": f"Talep durumu: {durum}"})
