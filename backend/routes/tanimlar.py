"""Kategoriler ve markalar. İkisi de aynı yapıda (id + ad) olduğu için tek kalıptan üretiliyor."""
from flask import Blueprint, jsonify, request
from pymysql.err import IntegrityError

from db import calistir, sorgu
from yetki import giris_gerekli, yonetici_gerekli


def tanim_blueprint(tablo, etiket):
    bp = Blueprint(tablo, __name__)

    @bp.get("")
    @giris_gerekli
    def listele():
        return jsonify(sorgu(f"SELECT * FROM {tablo} ORDER BY ad"))

    @bp.post("")
    @yonetici_gerekli
    def ekle():
        """Gövde: {"ad": "..."}"""
        ad = ((request.get_json(silent=True) or {}).get("ad") or "").strip()
        if not ad:
            return jsonify({"hata": "ad gerekli"}), 400
        try:
            _, yeni_id = calistir(f"INSERT INTO {tablo} (ad) VALUES (%s)", (ad,))
        except IntegrityError:
            return jsonify({"hata": f"Bu {etiket} zaten var"}), 409
        return jsonify({"mesaj": f"{etiket.capitalize()} eklendi", "id": yeni_id}), 201

    @bp.put("/<int:tid>")
    @yonetici_gerekli
    def guncelle(tid):
        ad = ((request.get_json(silent=True) or {}).get("ad") or "").strip()
        if not ad:
            return jsonify({"hata": "ad gerekli"}), 400
        try:
            calistir(f"UPDATE {tablo} SET ad=%s WHERE id=%s", (ad, tid))
        except IntegrityError:
            return jsonify({"hata": f"Bu {etiket} zaten var"}), 409
        return jsonify({"mesaj": f"{etiket.capitalize()} güncellendi"})

    @bp.delete("/<int:tid>")
    @yonetici_gerekli
    def sil(tid):
        try:
            etkilenen, _ = calistir(f"DELETE FROM {tablo} WHERE id=%s", (tid,))
        except IntegrityError:
            return jsonify({"hata": f"Bu {etiket} ürünlerde kullanılıyor, silinemez"}), 409
        if etkilenen == 0:
            return jsonify({"hata": f"{etiket.capitalize()} bulunamadı"}), 404
        return jsonify({"mesaj": f"{etiket.capitalize()} silindi"})

    return bp


kategoriler_bp = tanim_blueprint("kategoriler", "kategori")
markalar_bp = tanim_blueprint("markalar", "marka")
