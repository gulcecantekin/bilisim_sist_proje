"""Satış ve iade. Stokla ilgili her şey TEK TRANSACTION içinde: biri başarısız olursa hiçbiri kaydedilmez."""
from flask import Blueprint, jsonify, request, session

from db import get_conn, sorgu
from yardimci import IADE_ALT_SORGU, NET_SATIS_DETAY, kalem_adi, stok_degistir, urun_kosulu
from yetki import aktif_kullanici_id, giris_gerekli

bp = Blueprint("satis", __name__)


@bp.post("")
@giris_gerekli
def satis_yap():
    """Gövde: {"sepet": [{"barkod": "869...", "adet": 2}, {"urun_id": 15, "adet": 1}], "odeme_tipi": "nakit"|"kart"}
    Her kalemde barkod (okutulan veya elle yazılan) ya da urun_id (listeden adıyla seçilen) olabilir.
    Stoktan fazla satılamaz. İndirim yok. Kritik eşiğe düşen ürünler cevapta bildirilir."""
    veri = request.get_json(silent=True) or {}
    sepet, odeme = veri.get("sepet"), veri.get("odeme_tipi", "nakit")
    if odeme not in ("nakit", "kart"):
        return jsonify({"hata": "odeme_tipi 'nakit' veya 'kart' olmalı"}), 400
    if not sepet or not all(isinstance(k.get("adet"), int) and k["adet"] > 0 and urun_kosulu(k)[0]
                            for k in sepet):
        return jsonify({"hata": "Sepet boş veya hatalı (her kalemde barkod veya urun_id ve pozitif adet olmalı)"}), 400

    kullanici = aktif_kullanici_id()
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            urunler, adetler = {}, {}  # aynı ürün iki kez (biri barkodla, biri elle) eklenmişse birleştir
            for k in sepet:
                kosul, deger = urun_kosulu(k)
                cur.execute("SELECT u.id, u.urun_adi, u.varyant, u.satis_fiyati, u.alis_fiyati, u.stok_miktari, "
                            f"u.kritik_stok_seviyesi, u.aktif FROM urunler u WHERE {kosul} FOR UPDATE", (deger,))
                urun = cur.fetchone()
                if not urun or not urun["aktif"]:
                    conn.rollback()
                    return jsonify({"hata": f"Satılabilir ürün bulunamadı: {kalem_adi(k)}"}), 404
                urunler[urun["id"]] = urun
                adetler[urun["id"]] = adetler.get(urun["id"], 0) + k["adet"]

            toplam = 0
            for uid, adet in adetler.items():
                urun = urunler[uid]
                if urun["stok_miktari"] < adet:
                    conn.rollback()
                    return jsonify({"hata": f"Yetersiz stok: {urun['urun_adi']} (mevcut {urun['stok_miktari']})"}), 409
                toplam += urun["satis_fiyati"] * adet

            cur.execute("INSERT INTO satislar (kullanici_id, toplam_tutar, odeme_tipi) VALUES (%s,%s,%s)",
                        (kullanici, toplam, odeme))
            satis_id = cur.lastrowid
            kritik_olanlar = []
            for uid, adet in adetler.items():
                urun = urunler[uid]
                cur.execute("INSERT INTO satis_detay (satis_id, urun_id, adet, birim_fiyat, alis_fiyati) "
                            "VALUES (%s,%s,%s,%s,%s)", (satis_id, uid, adet, urun["satis_fiyati"], urun["alis_fiyati"]))
                stok_degistir(cur, uid, -adet, "satis", f"Satış #{satis_id}", kullanici, satis_id)
                kalan = urun["stok_miktari"] - adet
                if kalan <= urun["kritik_stok_seviyesi"]:
                    kritik_olanlar.append({"urun_adi": urun["urun_adi"], "varyant": urun["varyant"],
                                           "kalan_stok": kalan})
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    cevap = {"mesaj": "Satış tamamlandı", "satis_id": satis_id, "toplam": toplam}
    if kritik_olanlar:
        cevap["kritik_uyari"] = kritik_olanlar
    return jsonify(cevap), 201


@bp.post("/<int:satis_id>/iade")
@giris_gerekli
def iade(satis_id):
    """Gövde: {"barkod": "869...", "saglam_adet": 1, "kusurlu_adet": 0}   (barkod yerine "urun_id" de olabilir)
    Satılandan fazla iade edilemez. Sağlam ürün stoğa döner; kusurlu ürün ayrıca fire (kusurlu_iade) olarak düşülür.
    İade stok_hareketleri'ne tur='iade' + satis_id ile yazılır. İade tutarı ayrıca tutulmaz,
    satislar.toplam_tutar değişmez; raporlar v_iade_tutarlari ile satış anındaki fiyattan hesaplar."""
    veri = request.get_json(silent=True) or {}
    saglam, kusurlu = veri.get("saglam_adet", 0), veri.get("kusurlu_adet", 0)
    kosul, deger = urun_kosulu(veri)
    if (not kosul or not isinstance(saglam, int) or not isinstance(kusurlu, int)
            or saglam < 0 or kusurlu < 0 or saglam + kusurlu == 0):
        return jsonify({"hata": "barkod/urun_id ve saglam_adet/kusurlu_adet (toplamı > 0) gerekli"}), 400
    toplam_adet = saglam + kusurlu
    kullanici = aktif_kullanici_id()

    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT id FROM satislar WHERE id=%s FOR UPDATE", (satis_id,))
            if not cur.fetchone():
                conn.rollback()
                return jsonify({"hata": "Satış bulunamadı"}), 404
            cur.execute("SELECT d.urun_id, d.adet, d.birim_fiyat, " + IADE_ALT_SORGU.format(d="d") +
                        f" AS iade_edilen FROM satis_detay d JOIN urunler u ON u.id=d.urun_id "
                        f"WHERE d.satis_id=%s AND {kosul}", (satis_id, deger))
            satir = cur.fetchone()
            if not satir:
                conn.rollback()
                return jsonify({"hata": "Bu ürün bu satışta yok"}), 404
            kalan = int(satir["adet"]) - int(satir["iade_edilen"])
            if kalan < toplam_adet:
                conn.rollback()
                return jsonify({"hata": f"En fazla {kalan} adet iade edilebilir"}), 409

            cur.execute("SELECT id FROM urunler WHERE id=%s FOR UPDATE", (satir["urun_id"],))
            stok_degistir(cur, satir["urun_id"], toplam_adet, "iade", "Müşteri iadesi", kullanici,
                          satis_id=satis_id)
            if kusurlu:
                stok_degistir(cur, satir["urun_id"], -kusurlu, "fire", "Kusurlu iade - satılamaz", kullanici,
                              satis_id=satis_id, fire_nedeni="kusurlu_iade")
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "İade alındı", "iade_tutari": satir["birim_fiyat"] * toplam_adet,
                    "stoga_donen": saglam, "fire": kusurlu}), 201


@bp.get("")
@giris_gerekli
def satislari_listele():
    """İade için satışı bulmak: ?barkod=869...  veya ?urun_id=15  ?baslangic=2026-11-01&bitis=2026-11-30
    Çalışan sadece kendi satışlarını, yönetici hepsini görür."""
    sql = ("SELECT DISTINCT s.*, k.ad_soyad AS satan FROM satislar s "
           "JOIN kullanicilar k ON k.id = s.kullanici_id ")
    kosullar = ["DATE(s.tarih) BETWEEN %s AND %s"]
    params = [request.args.get("baslangic", "1970-01-01"), request.args.get("bitis", "2999-12-31")]
    kosul, deger = urun_kosulu(request.args)
    if kosul:
        sql += "JOIN satis_detay d ON d.satis_id = s.id JOIN urunler u ON u.id = d.urun_id "
        kosullar.append(kosul)
        params.append(deger)
    if session.get("rol") != "yonetici":
        kosullar.append("s.kullanici_id = %s")
        params.append(aktif_kullanici_id())
    return jsonify(sorgu(sql + "WHERE " + " AND ".join(kosullar) + " ORDER BY s.tarih DESC LIMIT 200", params))


@bp.get("/<int:satis_id>")
@giris_gerekli
def satis_detay(satis_id):
    satis = sorgu("SELECT s.*, k.ad_soyad AS satan FROM satislar s "
                  "JOIN kullanicilar k ON k.id = s.kullanici_id WHERE s.id=%s", (satis_id,), tek=True)
    if not satis:
        return jsonify({"hata": "Satış bulunamadı"}), 404
    satis["kalemler"] = sorgu(
        "SELECT d.urun_id, u.barkod, m.ad AS marka_adi, u.urun_adi, u.varyant, d.birim_fiyat, "
        "d.adet AS satilan, CAST(d.adet AS SIGNED) - d.net_adet AS iade_edilen, d.net_adet AS iade_edilebilir "
        f"FROM {NET_SATIS_DETAY} d JOIN urunler u ON u.id = d.urun_id JOIN markalar m ON m.id = u.marka_id "
        "WHERE d.satis_id=%s ORDER BY d.id", (satis_id,))
    return jsonify(satis)
