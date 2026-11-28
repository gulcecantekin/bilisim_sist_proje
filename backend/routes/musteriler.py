"""Müşteriler (ürün talebi bırakan müşteriler için)."""
from flask import Blueprint, jsonify, request
from pymysql.err import IntegrityError

from db import calistir, sorgu
from yardimci import telefon_duzenle
from yetki import giris_gerekli, yonetici_gerekli

bp = Blueprint("musteriler", __name__)


@bp.get("")
@giris_gerekli
def listele():
    # ?ara=ayşe  veya  ?ara=0532
    ara = request.args.get("ara")
    if ara:
        like = f"%{ara}%"
        return jsonify(sorgu("SELECT * FROM musteriler WHERE ad_soyad LIKE %s OR telefon LIKE %s "
                             "ORDER BY ad_soyad", (like, like)))
    return jsonify(sorgu("SELECT * FROM musteriler ORDER BY kayit_tarihi DESC"))


@bp.get("/<int:mid>")
@giris_gerekli
def getir(mid):
    m = sorgu("SELECT * FROM musteriler WHERE id=%s", (mid,), tek=True)
    if not m:
        return jsonify({"hata": "Müşteri bulunamadı"}), 404
    m["talepler"] = sorgu(
        "SELECT t.*, u.urun_adi, u.varyant FROM urun_talepleri t JOIN urunler u ON u.id=t.urun_id "
        "WHERE t.musteri_id=%s ORDER BY t.talep_tarihi DESC", (mid,))
    return jsonify(m)


@bp.post("")
@giris_gerekli
def ekle():
    """Gövde: {"ad_soyad": "Ayşe Yılmaz", "telefon": "0532 111 22 33"}
    Telefon WhatsApp için 905xxxxxxxxx biçimine çevrilip saklanır."""
    veri = request.get_json(silent=True) or {}
    if not veri.get("ad_soyad") or not veri.get("telefon"):
        return jsonify({"hata": "ad_soyad ve telefon gerekli"}), 400
    veri["telefon"] = telefon_duzenle(veri["telefon"])
    if len(veri["telefon"]) != 12:
        return jsonify({"hata": "Telefon numarası geçersiz (ör. 0532 111 22 33)"}), 400
    try:
        _, yeni_id = calistir("INSERT INTO musteriler (ad_soyad, telefon) VALUES (%s,%s)",
                              (veri["ad_soyad"], veri["telefon"]))
    except IntegrityError:
        mevcut = sorgu("SELECT id, ad_soyad FROM musteriler WHERE telefon=%s", (veri["telefon"],), tek=True)
        return jsonify({"hata": "Bu telefonla kayıtlı müşteri zaten var", "musteri": mevcut}), 409
    return jsonify({"mesaj": "Müşteri eklendi", "id": yeni_id}), 201


@bp.put("/<int:mid>")
@giris_gerekli
def guncelle(mid):
    veri = request.get_json(silent=True) or {}
    if veri.get("telefon"):
        veri["telefon"] = telefon_duzenle(veri["telefon"])
    alanlar = [a for a in ("ad_soyad", "telefon") if veri.get(a)]
    if not alanlar:
        return jsonify({"hata": "Güncellenecek alan yok"}), 400
    try:
        etkilenen, _ = calistir(f"UPDATE musteriler SET {', '.join(a + '=%s' for a in alanlar)} WHERE id=%s",
                                [veri[a] for a in alanlar] + [mid])
    except IntegrityError:
        return jsonify({"hata": "Bu telefon başka bir müşteride kayıtlı"}), 409
    if etkilenen == 0 and not sorgu("SELECT id FROM musteriler WHERE id=%s", (mid,), tek=True):
        return jsonify({"hata": "Müşteri bulunamadı"}), 404
    return jsonify({"mesaj": "Müşteri güncellendi"})


@bp.delete("/<int:mid>")
@yonetici_gerekli
def sil(mid):
    """Müşteri kaydının silinmesini isterse (talepleri yoksa)."""
    try:
        etkilenen, _ = calistir("DELETE FROM musteriler WHERE id=%s", (mid,))
    except IntegrityError:
        return jsonify({"hata": "Müşterinin talepleri var; önce talepleri silin/iptal edin"}), 409
    if etkilenen == 0:
        return jsonify({"hata": "Müşteri bulunamadı"}), 404
    return jsonify({"mesaj": "Müşteri silindi"})
