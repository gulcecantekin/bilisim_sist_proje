"""Karar Destek Sistemi (KDS) — sadece yönetici.
Raporların çoğu veritabanındaki hazır view'lardan gelir (v_gunluk_ciro, v_urun_performans, v_yavas_satanlar,
v_kategori_karlilik, v_saat_yogunlugu, v_eksik_teslimatlar, v_fire_raporu ...). Böylece ekran ile
veritabanı raporu hep aynı sayıyı gösterir. İadeler ve iptal edilen fireler view'larda düşülmüştür."""
import math

from flask import Blueprint, jsonify, request

from db import get_conn, sorgu
from yardimci import NET_SATIS_DETAY, fiyat_degisikligi_kaydet, ortalama_tedarik_gun
from yetki import aktif_kullanici_id, yonetici_gerekli

bp = Blueprint("kds", __name__)


def _tarih_araligi(varsayilan_gun=30):
    """?baslangic=2026-11-01&bitis=2026-11-28  veya  ?gun=30"""
    bas, bit = request.args.get("baslangic"), request.args.get("bitis")
    if bas and bit:
        return "BETWEEN %s AND %s", [bas, bit]
    return ">= CURDATE() - INTERVAL %s DAY", [request.args.get("gun", varsayilan_gun, type=int)]


# ------------------------------------------------------------------ ana sayfa
@bp.get("/ozet")
@yonetici_gerekli
def ozet():
    """Ana sayfa kartları: bugünkü satış toplamı, kritik stok, geciken sipariş, bekleyen müşteri."""
    bugun = sorgu("SELECT * FROM v_gunluk_ciro WHERE gun = CURDATE()", tek=True) or {}
    kritik = sorgu("SELECT COUNT(*) AS n, SUM(onerilen_siparis > 0) AS siparis_bekleyen FROM v_kritik_stok", tek=True)
    geciken = sorgu("SELECT COUNT(*) AS n FROM v_geciken_siparisler", tek=True)
    bekleyen = sorgu("SELECT COUNT(*) AS n FROM v_bekleyen_talepler WHERE durum='bekliyor'", tek=True)
    fiyat = sorgu("SELECT COUNT(*) AS n FROM v_bugun_fiyati_degisenler", tek=True)
    etiket = sorgu("SELECT COUNT(DISTINCT urun_id) AS n FROM fiyat_gecmisi WHERE etiket_degisti = 0", tek=True)
    return jsonify({
        "bugun_satis_sayisi": bugun.get("satis_sayisi") or 0,
        "bugun_brut_ciro": bugun.get("brut_ciro") or 0,
        "bugun_net_ciro": bugun.get("net_ciro") or 0,
        "kritik_stok_sayisi": kritik["n"], "siparis_verilmemis_kritik": int(kritik["siparis_bekleyen"] or 0),
        "geciken_siparis_sayisi": geciken["n"], "bekleyen_musteri_sayisi": bekleyen["n"],
        "bugun_fiyati_degisen_sayisi": fiyat["n"], "etiketi_bekleyen_urun_sayisi": etiket["n"]})


@bp.get("/kasa-ozeti")
@yonetici_gerekli
def kasa_ozeti():
    """Gün sonu kasa: nakit ve kart toplamları, iadeler, net ciro. ?tarih=2026-11-27 (varsayılan bugün)"""
    tarih = request.args.get("tarih")
    satir = (sorgu("SELECT * FROM v_gunluk_ciro WHERE gun = %s", (tarih,), tek=True) if tarih
             else sorgu("SELECT * FROM v_gunluk_ciro WHERE gun = CURDATE()", tek=True))
    bos = {"satis_sayisi": 0, "brut_ciro": 0, "nakit": 0, "kart": 0, "iade_tutari": 0,
           "net_ciro": 0, "fire_kaybi": 0, "net_kar": 0}
    return jsonify({**bos, **(satir or {}), "gun": tarih or "bugün"})


@bp.get("/gunluk-ciro")
@yonetici_gerekli
def gunluk_ciro():
    """Grafik için günlük ciro serisi. ?gun=30  veya  ?baslangic=&bitis="""
    kosul, params = _tarih_araligi(30)
    return jsonify(sorgu(f"SELECT * FROM v_gunluk_ciro WHERE gun {kosul} ORDER BY gun", params))


# ------------------------------------------------------------------ ürün raporları
@bp.get("/cok-satanlar")
@yonetici_gerekli
def cok_satanlar():
    """İade düşülmüş satış adedine göre. ?gun=30&limit=10"""
    gun = request.args.get("gun", 30, type=int)
    limit = request.args.get("limit", 10, type=int)
    return jsonify(sorgu(
        "SELECT u.id, m.ad AS marka, k.ad AS kategori, u.urun_adi, u.varyant, "
        "SUM(d.net_adet) AS satilan_adet, SUM(d.net_adet*d.birim_fiyat) AS net_ciro, "
        "SUM(d.net_adet*(d.birim_fiyat-d.alis_fiyati)) AS kar "
        f"FROM {NET_SATIS_DETAY} d JOIN satislar s ON s.id=d.satis_id JOIN urunler u ON u.id=d.urun_id "
        "JOIN markalar m ON m.id=u.marka_id JOIN kategoriler k ON k.id=u.kategori_id "
        "WHERE s.tarih >= CURDATE() - INTERVAL %s DAY "
        "GROUP BY u.id HAVING satilan_adet > 0 ORDER BY satilan_adet DESC LIMIT %s", (gun, limit)))


@bp.get("/hic-satmayanlar")
@yonetici_gerekli
def hic_satmayanlar():
    """v_yavas_satanlar: 30 gündür satılmayan, stokta duran ürünler (rafta en çok para bağlı olan üstte)."""
    return jsonify(sorgu("SELECT * FROM v_yavas_satanlar"))


@bp.get("/urun-performans")
@yonetici_gerekli
def urun_performans():
    """v_urun_performans: ürün bazında satış, net ciro, net kâr (iade ve fire düşülmüş), son satış tarihi."""
    return jsonify(sorgu("SELECT * FROM v_urun_performans WHERE aktif = 1 ORDER BY net_kar DESC"))


@bp.get("/kar-analizi")
@yonetici_gerekli
def kar_analizi():
    """?grup=urun (varsayılan) -> v_urun_performans,  ?grup=kategori -> v_kategori_karlilik"""
    if request.args.get("grup") == "kategori":
        return jsonify(sorgu("SELECT * FROM v_kategori_karlilik"))
    return jsonify(sorgu(
        "SELECT urun_id, marka, kategori, urun_adi, varyant, toplam_satilan, net_ciro, fire_kaybi, net_kar, "
        "ROUND(100 * net_kar / NULLIF(net_ciro, 0), 1) AS kar_marji_yuzde "
        "FROM v_urun_performans WHERE toplam_satilan > 0 ORDER BY net_kar DESC"))


@bp.get("/fire-raporu")
@yonetici_gerekli
def fire_raporu():
    """v_fire_raporu: kayıp TL ve neden. geri_alinabilir = 1 olan satırlarda 'Geri al' butonu gösterilir
    (POST /api/stok/fire/{id}/geri-al). ?gun=90  ?iptal_dahil=1"""
    kosul, params = _tarih_araligi(90)
    iptal = "" if request.args.get("iptal_dahil") == "1" else "AND iptal_tarihi IS NULL "
    satirlar = sorgu(f"SELECT * FROM v_fire_raporu WHERE DATE(tarih) {kosul} {iptal}ORDER BY tarih DESC", params)
    ozet = {}
    for r in satirlar:
        if r["iptal_tarihi"] is None:
            ozet[r["fire_nedeni"]] = float(ozet.get(r["fire_nedeni"], 0)) + float(r["kayip_tl"] or 0)
    return jsonify({"kayitlar": satirlar, "nedene_gore_kayip_tl": ozet})


@bp.get("/karsilanamayan-talep")
@yonetici_gerekli
def karsilanamayan_talep():
    """Sorulan ama stokta olmayan ürünler: hangi ürünler daha fazla stokta tutulmalı? ?gun=90"""
    gun = request.args.get("gun", 90, type=int)
    return jsonify(sorgu(
        "SELECT u.id, m.ad AS marka, u.urun_adi, u.varyant, u.stok_miktari, "
        "COUNT(*) AS talep_sayisi, SUM(t.adet) AS istenen_adet, "
        "SUM(t.durum IN ('bekliyor','bildirildi')) AS hala_bekleyen, SUM(t.durum='tamamlandi') AS sonradan_satilan, "
        "SUM(t.durum='iptal') AS kaybedilen "
        "FROM urun_talepleri t JOIN urunler u ON u.id=t.urun_id JOIN markalar m ON m.id=u.marka_id "
        "WHERE t.talep_tarihi >= CURDATE() - INTERVAL %s DAY GROUP BY u.id ORDER BY talep_sayisi DESC", (gun,)))


@bp.get("/saat-yogunlugu")
@yonetici_gerekli
def saat_yogunlugu():
    """v_saat_yogunlugu: gün/saat bazında satış sayısı ve ciro (personel ve kasa planlaması)."""
    return jsonify(sorgu("SELECT * FROM v_saat_yogunlugu ORDER BY gun_no, saat"))


@bp.get("/eksik-teslimatlar")
@yonetici_gerekli
def eksik_teslimatlar():
    """v_eksik_teslimatlar: tedarikçinin eksik getirdiği ürünler."""
    return jsonify(sorgu("SELECT * FROM v_eksik_teslimatlar ORDER BY teslim_tarihi DESC"))


# ------------------------------------------------------------------ öneriler
@bp.get("/kritik-esik-onerisi")
@yonetici_gerekli
def kritik_esik_onerisi():
    """Önerilen eşik = günlük satış hızı (son 30 gün) × ortalama tedarik süresi (teslim alınan siparişlerden).
    Uygulamak için: PUT /api/urunler/{id}  {"kritik_stok_seviyesi": onerilen_esik}"""
    ort = ortalama_tedarik_gun()
    urunler = sorgu(
        "SELECT u.id, m.ad AS marka, u.urun_adi, u.varyant, u.stok_miktari, u.kritik_stok_seviyesi, "
        f"COALESCE((SELECT SUM(d.net_adet) FROM {NET_SATIS_DETAY} d JOIN satislar s ON s.id=d.satis_id "
        "          WHERE d.urun_id=u.id AND s.tarih >= CURDATE() - INTERVAL 30 DAY), 0) AS son30_satis "
        "FROM urunler u JOIN markalar m ON m.id=u.marka_id WHERE u.aktif=1 AND u.hedef_stok > 0")
    sonuc = []
    for u in urunler:
        hiz = float(u["son30_satis"]) / 30
        oneri = max(1, math.ceil(hiz * ort))
        if hiz > 0 and oneri != u["kritik_stok_seviyesi"]:
            sonuc.append({**u, "gunluk_satis_hizi": round(hiz, 2), "onerilen_esik": oneri,
                          "aciklama": f"Günde ~{round(hiz, 1)} satılıyor, tedarik ~{round(ort, 1)} gün sürüyor"})
    sonuc.sort(key=lambda x: abs(x["onerilen_esik"] - x["kritik_stok_seviyesi"]), reverse=True)
    return jsonify({"ortalama_tedarik_gun": round(ort, 1), "urunler": sonuc})


def _indirimli_fiyat(satis, alis, oran):
    yeni = round(float(satis) * (100 - oran) / 100, 2)
    return max(yeni, float(alis))  # alış fiyatının altına inmez


@bp.get("/indirim-onerisi")
@yonetici_gerekli
def indirim_onerisi():
    """Son 60 günde az satılan (≤ esik adet) stoktaki ürünlere %15 indirim önerisi, alış fiyatının altına inmeden.
    ?gun=60&esik=2&oran=15"""
    gun = request.args.get("gun", 60, type=int)
    esik = request.args.get("esik", 2, type=int)
    oran = request.args.get("oran", 15, type=int)
    urunler = sorgu(
        "SELECT u.id, m.ad AS marka, u.urun_adi, u.varyant, u.stok_miktari, u.alis_fiyati, u.satis_fiyati, "
        "u.stok_miktari * u.alis_fiyati AS stoktaki_sermaye, "
        f"COALESCE((SELECT SUM(d.net_adet) FROM {NET_SATIS_DETAY} d JOIN satislar s ON s.id=d.satis_id "
        "          WHERE d.urun_id=u.id AND s.tarih >= CURDATE() - INTERVAL %s DAY), 0) AS donem_satis "
        "FROM urunler u JOIN markalar m ON m.id=u.marka_id WHERE u.aktif=1 AND u.stok_miktari > 0 "
        "HAVING donem_satis <= %s ORDER BY stoktaki_sermaye DESC", (gun, esik))
    sonuc = []
    for u in urunler:
        yeni = _indirimli_fiyat(u["satis_fiyati"], u["alis_fiyati"], oran)
        if yeni < float(u["satis_fiyati"]):
            sonuc.append({**u, "onerilen_fiyat": yeni,
                          "aciklama": f"{gun} günde {u['donem_satis']} adet satıldı, %{oran} indirim önerilir"})
    return jsonify(sonuc)


@bp.post("/indirim-onerisi/<int:urun_id>/uygula")
@yonetici_gerekli
def indirim_uygula(urun_id):
    """Yönetici onaylarsa satış fiyatı güncellenir (fiyat_gecmisi'ne yazılır, etiket listesine düşer).
    Gövde (isteğe bağlı): {"oran": 15}"""
    oran = (request.get_json(silent=True) or {}).get("oran", 15)
    if not isinstance(oran, int) or not 0 < oran < 100:
        return jsonify({"hata": "oran 1-99 arası tam sayı olmalı"}), 400
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT satis_fiyati, alis_fiyati FROM urunler WHERE id=%s FOR UPDATE", (urun_id,))
            u = cur.fetchone()
            if not u:
                conn.rollback()
                return jsonify({"hata": "Ürün bulunamadı"}), 404
            yeni = _indirimli_fiyat(u["satis_fiyati"], u["alis_fiyati"], oran)
            if yeni >= float(u["satis_fiyati"]):
                conn.rollback()
                return jsonify({"hata": "Fiyat zaten alış fiyatında, daha fazla indirilemez"}), 409
            fiyat_degisikligi_kaydet(cur, urun_id, u["satis_fiyati"], yeni, aktif_kullanici_id())
            cur.execute("UPDATE urunler SET satis_fiyati=%s WHERE id=%s", (yeni, urun_id))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "İndirim uygulandı", "eski_fiyat": u["satis_fiyati"], "yeni_fiyat": yeni})
