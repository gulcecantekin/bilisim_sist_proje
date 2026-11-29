"""Tedarikçi siparişleri: kritik stok -> taslak -> verildi (WhatsApp/telefon) -> teslim_alindi (mal kabulde).
5 günde gelmeyen "verildi" sipariş = geciken sipariş."""
import os

from flask import Blueprint, jsonify, request

from db import calistir, get_conn, sorgu
from yardimci import SIPARIS_GECIKME_GUN, dukkan_adi, ortalama_tedarik_gun, whatsapp_link
from yetki import aktif_kullanici_id, giris_gerekli, yonetici_gerekli

bp = Blueprint("siparisler", __name__)

GECIKTI_SQL = (f"(s.durum='verildi' AND s.verilme_tarihi < NOW() - INTERVAL {SIPARIS_GECIKME_GUN} DAY)")


def kalemleri_getir(siparis_id):
    return sorgu("SELECT d.id, d.urun_id, d.adet, d.gelen_adet, u.barkod, m.ad AS marka_adi, u.urun_adi, u.varyant, "
                 "u.stok_miktari FROM siparis_detay d JOIN urunler u ON u.id=d.urun_id "
                 "JOIN markalar m ON m.id=u.marka_id WHERE d.siparis_id=%s ORDER BY m.ad, u.urun_adi",
                 (siparis_id,))


def siparis_oneri_listesi():
    """v_kritik_stok'tan: kritik stoktaki ürünler; önerilen = hedef_stok - stok - yoldaki (taslak/verilmiş siparişler).
    onerilen_siparis = 0 olanlar zaten siparişte olduğu için listelenmez."""
    urunler = sorgu("SELECT v.*, v.id AS urun_id, v.onerilen_siparis AS onerilen_adet, "
                    "COALESCE((SELECT SUM(t.adet) FROM urun_talepleri t "
                    "          WHERE t.urun_id=v.id AND t.durum='bekliyor'), 0) AS bekleyen_talep "
                    "FROM v_kritik_stok v WHERE v.onerilen_siparis > 0 ORDER BY v.stok_miktari")
    return urunler


@bp.get("")
@yonetici_gerekli
def listele():
    # ?durum=taslak|verildi|teslim_alindi
    durum = request.args.get("durum")
    sql = (f"SELECT s.*, k.ad_soyad AS olusturan, {GECIKTI_SQL} AS gecikti, "
           "(SELECT COUNT(*) FROM siparis_detay d WHERE d.siparis_id=s.id) AS kalem_sayisi "
           "FROM siparisler s LEFT JOIN kullanicilar k ON k.id=s.kullanici_id ")
    if durum:
        return jsonify(sorgu(sql + "WHERE s.durum=%s ORDER BY s.id DESC", (durum,)))
    return jsonify(sorgu(sql + "ORDER BY s.id DESC"))


@bp.get("/oneri")
@yonetici_gerekli
def oneri():
    """Sipariş taslağına girecek ürünler (kritik stokta ve henüz siparişte olmayanlar)."""
    return jsonify({"ortalama_tedarik_gun": round(ortalama_tedarik_gun(), 1), "urunler": siparis_oneri_listesi()})


@bp.get("/geciken")
@giris_gerekli
def geciken():
    sonuc = sorgu(f"SELECT s.*, DATEDIFF(NOW(), s.verilme_tarihi) AS gecen_gun FROM siparisler s "
                  f"WHERE {GECIKTI_SQL} ORDER BY s.verilme_tarihi")
    for s in sonuc:
        s["kalemler"] = kalemleri_getir(s["id"])
    return jsonify(sonuc)


@bp.get("/acik")
@giris_gerekli
def acik():
    """Mal kabul ekranında otomatik seçilecek, verilmiş ama henüz gelmemiş siparişler (en eskisi ilk)."""
    sonuc = sorgu(f"SELECT s.*, {GECIKTI_SQL} AS gecikti FROM siparisler s "
                  "WHERE s.durum='verildi' ORDER BY s.verilme_tarihi")
    for s in sonuc:
        s["kalemler"] = kalemleri_getir(s["id"])
    return jsonify(sonuc)


@bp.get("/<int:sid>")
@giris_gerekli
def getir(sid):
    s = sorgu(f"SELECT s.*, {GECIKTI_SQL} AS gecikti FROM siparisler s WHERE s.id=%s", (sid,), tek=True)
    if not s:
        return jsonify({"hata": "Sipariş bulunamadı"}), 404
    s["kalemler"] = kalemleri_getir(sid)
    return jsonify(s)


def _kalemleri_coz(cur, kalemler):
    """[{"barkod" veya "urun_id", "adet"}] -> [(urun_id, adet)]; hata varsa (None, mesaj)."""
    sonuc = {}
    for k in kalemler:
        try:
            adet = int(k.get("adet"))
        except (TypeError, ValueError):
            adet = 0
        if adet <= 0:
            return None, "Her kalemde pozitif tam sayı adet olmalı"
        if k.get("urun_id"):
            cur.execute("SELECT id FROM urunler WHERE id=%s", (k["urun_id"],))
        else:
            cur.execute("SELECT id FROM urunler WHERE barkod=%s", (k.get("barkod"),))
        u = cur.fetchone()
        if not u:
            return None, f"Ürün bulunamadı: {k.get('barkod') or k.get('urun_id')}"
        sonuc[u["id"]] = sonuc.get(u["id"], 0) + adet
    return list(sonuc.items()), None

@bp.post("")
@yonetici_gerekli
def olustur():
    """Taslak oluşturur. Gövde: {"oneriden": true}  -> kritik stoktaki ürünlerden otomatik
    veya {"kalemler": [{"barkod": "869...", "adet": 10}, ...]}   (isteğe bağlı "aciklama")"""
    veri = request.get_json(silent=True) or {}
    if veri.get("oneriden"):
        kalemler = [{"urun_id": u["urun_id"], "adet": u["onerilen_adet"]} for u in siparis_oneri_listesi()]
        if not kalemler:
            return jsonify({"hata": "Kritik stokta, siparişte olmayan ürün yok"}), 400
    else:
        kalemler = veri.get("kalemler")
        if not kalemler:
            return jsonify({"hata": "kalemler veya oneriden gerekli"}), 400

    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cozulen, hata = _kalemleri_coz(cur, kalemler)
            if hata:
                conn.rollback()
                return jsonify({"hata": hata}), 400
            cur.execute("INSERT INTO siparisler (kullanici_id, aciklama) VALUES (%s, %s)",
                        (aktif_kullanici_id(), veri.get("aciklama")))
            sid = cur.lastrowid
            for urun_id, adet in cozulen:
                cur.execute("INSERT INTO siparis_detay (siparis_id, urun_id, adet) VALUES (%s,%s,%s)",
                            (sid, urun_id, adet))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "Sipariş taslağı oluşturuldu", "id": sid, "kalem_sayisi": len(cozulen)}), 201


@bp.put("/<int:sid>")
@yonetici_gerekli
def kalemleri_guncelle(sid):
    """Sadece taslak düzenlenebilir. Gövde: {"kalemler": [{"barkod" | "urun_id", "adet"}]} (listenin tamamı)"""
    kalemler = (request.get_json(silent=True) or {}).get("kalemler")
    if not kalemler:
        return jsonify({"hata": "kalemler gerekli"}), 400
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT durum FROM siparisler WHERE id=%s FOR UPDATE", (sid,))
            s = cur.fetchone()
            if not s:
                conn.rollback()
                return jsonify({"hata": "Sipariş bulunamadı"}), 404
            if s["durum"] != "taslak":
                conn.rollback()
                return jsonify({"hata": "Sadece taslak sipariş düzenlenebilir"}), 409
            cozulen, hata = _kalemleri_coz(cur, kalemler)
            if hata:
                conn.rollback()
                return jsonify({"hata": hata}), 400
            cur.execute("DELETE FROM siparis_detay WHERE siparis_id=%s", (sid,))
            for urun_id, adet in cozulen:
                cur.execute("INSERT INTO siparis_detay (siparis_id, urun_id, adet) VALUES (%s,%s,%s)",
                            (sid, urun_id, adet))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "Sipariş güncellendi"})


@bp.post("/<int:sid>/ver")
@yonetici_gerekli
def ver(sid):
    """Taslak -> verildi. Tedarikçiye gönderilecek sipariş metni ve (telefon tanımlıysa) WhatsApp linki döner."""
    s = sorgu("SELECT durum FROM siparisler WHERE id=%s", (sid,), tek=True)
    if not s:
        return jsonify({"hata": "Sipariş bulunamadı"}), 404
    if s["durum"] != "taslak":
        return jsonify({"hata": "Sadece taslak sipariş verilebilir"}), 409
    kalemler = kalemleri_getir(sid)
    if not kalemler:
        return jsonify({"hata": "Sipariş boş"}), 400
    calistir("UPDATE siparisler SET durum='verildi', verilme_tarihi=NOW() WHERE id=%s", (sid,))
    satirlar = [f"- {k['marka_adi']} {k['urun_adi']} {k['varyant'] or ''} ({k['barkod']}): {k['adet']} adet"
                for k in kalemler]
    metin = f"Merhaba, {dukkan_adi()} sipariş #{sid}:\n" + "\n".join(satirlar)
    return jsonify({"mesaj": "Sipariş verildi olarak işaretlendi", "siparis_metni": metin,
                    "whatsapp_link": whatsapp_link(os.getenv("TEDARIKCI_TELEFON"), metin)})


@bp.delete("/<int:sid>")
@yonetici_gerekli
def sil(sid):
    s = sorgu("SELECT durum FROM siparisler WHERE id=%s", (sid,), tek=True)
    if not s:
        return jsonify({"hata": "Sipariş bulunamadı"}), 404
    if s["durum"] != "taslak":
        return jsonify({"hata": "Sadece taslak sipariş silinebilir"}), 409
    calistir("DELETE FROM siparisler WHERE id=%s", (sid,))  # detaylar ON DELETE CASCADE ile silinir
    return jsonify({"mesaj": "Taslak silindi"})
