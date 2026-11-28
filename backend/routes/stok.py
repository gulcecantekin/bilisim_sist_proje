"""Stok modülü: mal kabul, fire (+ geri alma), takım bozma (procedure), kritik stok, hareketler.
Kural: stoğu değiştiren her işlemde urunler.stok_miktari ve stok_hareketleri aynı transaction'da güncellenir."""
from flask import Blueprint, jsonify, request
from pymysql import MySQLError

from db import get_conn, sorgu
from yardimci import FIRE_NEDENLERI, dukkan_adi, kalem_adi, stok_degistir, urun_kosulu, whatsapp_link
from yetki import aktif_kullanici_id, giris_gerekli, yonetici_gerekli

bp = Blueprint("stok", __name__)


# ------------------------------------------------------------------ mal kabul
@bp.post("/mal-kabul")
@giris_gerekli
def mal_kabul():
    """Gövde:
    {"siparis_id": 11,             <- açık sipariş (GET /api/siparisler/acik). Siparişsiz için null
     "kalemler": [{"barkod": "869...", "adet": 10, "kirik_adet": 1}, {"urun_id": 15, "adet": 3}],
     "aciklama": "..."}
    adet = sağlam gelen; kirik_adet = kırık gelen (fire, neden: nakliye_hasari)."""
    veri = request.get_json(silent=True) or {}
    kalemler, siparis_id = veri.get("kalemler"), veri.get("siparis_id")
    if not kalemler:
        return jsonify({"hata": "kalemler boş olamaz"}), 400
    for k in kalemler:
        adet, kirik = k.get("adet", 0), k.get("kirik_adet", 0)
        if (not urun_kosulu(k)[0] or not isinstance(adet, int) or not isinstance(kirik, int)
                or adet < 0 or kirik < 0 or adet + kirik == 0):
            return jsonify({"hata": "Her kalemde barkod veya urun_id ve adet/kirik_adet (toplamı > 0) olmalı"}), 400

    aciklama = veri.get("aciklama") or (f"Sipariş #{siparis_id} mal kabul" if siparis_id else "Siparişsiz mal kabul")
    kullanici = aktif_kullanici_id()
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            if siparis_id:
                cur.execute("SELECT durum FROM siparisler WHERE id=%s FOR UPDATE", (siparis_id,))
                s = cur.fetchone()
                if not s:
                    conn.rollback()
                    return jsonify({"hata": "Sipariş bulunamadı"}), 404
                if s["durum"] != "verildi":
                    conn.rollback()
                    return jsonify({"hata": f"Bu sipariş '{s['durum']}' durumunda, teslim alınamaz"}), 409

            gelen_urunler = {}
            for k in kalemler:
                kosul, deger = urun_kosulu(k)
                cur.execute(f"SELECT u.id FROM urunler u WHERE {kosul} FOR UPDATE", (deger,))
                urun = cur.fetchone()
                if not urun:
                    conn.rollback()
                    return jsonify({"hata": f"Ürün bulunamadı: {kalem_adi(k)}"}), 404
                adet, kirik = k.get("adet", 0), k.get("kirik_adet", 0)
                # Hepsi stoğa girer, kırıklar hemen fire olarak düşülür -> net stok = sağlam adet
                stok_degistir(cur, urun["id"], adet + kirik, "giris", aciklama, kullanici, siparis_id=siparis_id)
                if kirik:
                    stok_degistir(cur, urun["id"], -kirik, "fire", "Kırık geldi", kullanici,
                                  siparis_id=siparis_id, fire_nedeni="nakliye_hasari")
                gelen_urunler[urun["id"]] = gelen_urunler.get(urun["id"], 0) + adet
                if siparis_id and adet:
                    cur.execute("UPDATE siparis_detay SET gelen_adet = gelen_adet + %s "
                                "WHERE siparis_id=%s AND urun_id=%s", (adet, siparis_id, urun["id"]))

            eksik_gelenler = []
            if siparis_id:
                cur.execute("UPDATE siparisler SET durum='teslim_alindi', teslim_tarihi=NOW() WHERE id=%s",
                            (siparis_id,))
                cur.execute("SELECT d.adet, d.gelen_adet, u.urun_adi, u.varyant FROM siparis_detay d "
                            "JOIN urunler u ON u.id=d.urun_id WHERE d.siparis_id=%s AND d.gelen_adet < d.adet",
                            (siparis_id,))
                eksik_gelenler = cur.fetchall()
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

    # Gelen ürünleri bekleyen müşteriler -> ekranda listelenir, WhatsApp linkiyle
    bekleyenler = []
    saglam = [uid for uid, n in gelen_urunler.items() if n > 0]
    if saglam:
        yer = ", ".join(["%s"] * len(saglam))
        bekleyenler = sorgu(
            "SELECT t.id AS talep_id, t.adet, m.ad_soyad, m.telefon, u.urun_adi, u.varyant "
            "FROM urun_talepleri t JOIN musteriler m ON m.id=t.musteri_id JOIN urunler u ON u.id=t.urun_id "
            f"WHERE t.durum='bekliyor' AND t.urun_id IN ({yer}) ORDER BY t.talep_tarihi", saglam)
        for b in bekleyenler:
            b["whatsapp_link"] = whatsapp_link(
                b["telefon"], f"Merhaba {b['ad_soyad']}, {dukkan_adi()} olarak talep ettiğiniz "
                              f"{b['urun_adi']} {b['varyant'] or ''} ürünü gelmiştir.")
    cevap = {"mesaj": "Mal kabul tamamlandı", "bekleyen_musteriler": bekleyenler, "eksik_gelenler": eksik_gelenler}
    if bekleyenler:
        cevap["uyari"] = f"Gelen ürünleri bekleyen {len(bekleyenler)} müşteri var, haber verin!"
    return jsonify(cevap), 201


# ------------------------------------------------------------------ fire
@bp.post("/fire")
@giris_gerekli
def fire():
    """Gövde: {"barkod": "869...", "adet": 1, "fire_nedeni": "rafta_kirildi", "aciklama": "..."}  (veya "urun_id")
    fire_nedeni: rafta_kirildi | kusurlu_iade | nakliye_hasari | diger (boşsa diger)"""
    veri = request.get_json(silent=True) or {}
    adet, neden = veri.get("adet"), veri.get("fire_nedeni") or "diger"
    kosul, deger = urun_kosulu(veri)
    if not kosul or not isinstance(adet, int) or adet <= 0:
        return jsonify({"hata": "barkod veya urun_id ve pozitif tam sayı adet gerekli"}), 400
    if neden not in FIRE_NEDENLERI:
        return jsonify({"hata": f"fire_nedeni şunlardan biri olmalı: {', '.join(FIRE_NEDENLERI)}"}), 400
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute(f"SELECT u.id, u.stok_miktari FROM urunler u WHERE {kosul} FOR UPDATE", (deger,))
            urun = cur.fetchone()
            if not urun:
                conn.rollback()
                return jsonify({"hata": f"Ürün bulunamadı: {kalem_adi(veri)}"}), 404
            if urun["stok_miktari"] < adet:
                conn.rollback()
                return jsonify({"hata": f"Stokta sadece {urun['stok_miktari']} adet var"}), 409
            stok_degistir(cur, urun["id"], -adet, "fire", veri.get("aciklama") or "Fire", aktif_kullanici_id(),
                          fire_nedeni=neden)
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": f"{adet} adet fire kaydedildi"}), 201


@bp.post("/fire/<int:hareket_id>/geri-al")
@yonetici_gerekli
def fire_geri_al(hareket_id):
    """Yanlış girilen fireyi iptal eder, stok geri eklenir. Takım bozma firesi geri alınamaz.
    Hangi satırların geri alınabileceği: GET /api/kds/fire-raporu -> geri_alinabilir = 1"""
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT urun_id, miktar FROM stok_hareketleri WHERE id=%s AND tur='fire' "
                        "AND fire_nedeni <> 'takim_bozma' AND iptal_tarihi IS NULL FOR UPDATE", (hareket_id,))
            h = cur.fetchone()
            if not h:
                conn.rollback()
                return jsonify({"hata": "Geri alınabilir bir fire kaydı bulunamadı"}), 404
            cur.execute("UPDATE stok_hareketleri SET iptal_tarihi = NOW() WHERE id=%s", (hareket_id,))
            cur.execute("UPDATE urunler SET stok_miktari = stok_miktari + %s WHERE id=%s", (h["miktar"], h["urun_id"]))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "Fire geri alındı", "stoga_eklenen": h["miktar"]})


# ------------------------------------------------------------------ takım bozma (procedure'lar)
def _procedure_cagir(sql, params, ek=None):
    """Procedure stok, fire ve yeni ürün işlerini kendisi yapar; Flask stoğa dokunmaz.
    SIGNAL ile gelen Türkçe hata mesajı kullanıcıya gösterilir."""
    conn = get_conn()
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            sonuc = cur.fetchone()
            while cur.nextset():  # procedure'ün kalan sonuç kümelerini temizle
                pass
        return jsonify({"mesaj": "Takım bozma tamamlandı", "sonuc": sonuc, **(ek or {})}), 201
    except MySQLError as e:
        if e.args and e.args[0] == 1644:  # SIGNAL SQLSTATE '45000'
            return jsonify({"hata": e.args[1]}), 400
        raise
    finally:
        conn.close()


def _parca_fiyati(takim_id, parca_sayisi):
    """Satış fiyatı girilmezse: takım satış fiyatı / paket adedi × parça sayısı (5 TL'ye yuvarlanır).
    Maliyeti procedure kendisi hesaplar (takım alış fiyatı / paket adedi)."""
    u = sorgu("SELECT satis_fiyati, paket_adedi FROM urunler WHERE id=%s", (takim_id,), tek=True)
    if not u or not u["paket_adedi"]:
        return 0
    ham = float(u["satis_fiyati"]) / int(u["paket_adedi"]) * parca_sayisi
    return max(5, int(round(ham / 5.0)) * 5)


def _takim_id(veri):
    kosul, deger = urun_kosulu(veri)
    if not kosul:
        return None
    u = sorgu(f"SELECT u.id FROM urunler u WHERE {kosul}", (deger,), tek=True)
    return u["id"] if u else None


@bp.post("/takim-boz")
@giris_gerekli
def takim_boz():
    """Kalan parçalar daha küçük takım olarak satılacaksa. Geri alınamaz.
    Gövde: {"barkod" | "urun_id", "kalan_parca": 4, "yeni_varyant": "4 kişilik", "satis_fiyati": 300,
            "fire_nedeni": "rafta_kirildi", "aciklama": "2 tabak kırık"}
    satis_fiyati boşsa takımın fiyatından orantılı hesaplanır; maliyeti procedure hesaplar."""
    veri = request.get_json(silent=True) or {}
    tid = _takim_id(veri)
    if not tid:
        return jsonify({"hata": "Takım (barkod veya urun_id) bulunamadı"}), 404
    kalan = veri.get("kalan_parca")
    if not isinstance(kalan, int) or kalan < 0:
        return jsonify({"hata": "kalan_parca 0 veya pozitif tam sayı olmalı"}), 400
    neden = veri.get("fire_nedeni") or "diger"
    fiyat = veri.get("satis_fiyati")
    if kalan > 0 and fiyat in (None, ""):
        fiyat = _parca_fiyati(tid, kalan)  # boşsa takımın satış fiyatından orantılı
    if neden not in FIRE_NEDENLERI:
        return jsonify({"hata": f"fire_nedeni şunlardan biri olmalı: {', '.join(FIRE_NEDENLERI)}"}), 400
    return _procedure_cagir("CALL sp_takim_boz(%s, %s, %s, %s, %s, %s, %s)",
                            (tid, aktif_kullanici_id(), kalan, veri.get("yeni_varyant"),
                             fiyat or 0, neden, veri.get("aciklama")),
                            {"kalan_takim_satis_fiyati": fiyat} if kalan > 0 else None)


@bp.post("/takim-parcala")
@giris_gerekli
def takim_parcala():
    """Kalan parçalar tekli satılacaksa (en fazla 2 çeşit). Geri alınamaz.
    Gövde: {"barkod" | "urun_id", "parca1_adi": "Çay bardağı", "parca1_adet": 4, "parca1_fiyat": 40,
            "parca2_adi": "Çay tabağı", "parca2_adet": 2, "parca2_fiyat": 30,
            "fire_nedeni": "rafta_kirildi", "aciklama": "..."}
    Parça fiyatı boşsa takım satış fiyatı / paket adedi alınır."""
    veri = request.get_json(silent=True) or {}
    tid = _takim_id(veri)
    if not tid:
        return jsonify({"hata": "Takım (barkod veya urun_id) bulunamadı"}), 404
    p = []
    for i in (1, 2):
        adet = veri.get(f"parca{i}_adet") or 0
        if not isinstance(adet, int) or adet < 0:
            return jsonify({"hata": f"parca{i}_adet 0 veya pozitif tam sayı olmalı"}), 400
        if adet and not veri.get(f"parca{i}_adi"):
            return jsonify({"hata": f"parca{i}_adi gerekli"}), 400
        fiyat = veri.get(f"parca{i}_fiyat")
        if adet and fiyat in (None, ""):
            fiyat = _parca_fiyati(tid, 1)  # boşsa takımın satış fiyatının parça başına düşen kısmı
        p += [veri.get(f"parca{i}_adi"), adet, fiyat]
    neden = veri.get("fire_nedeni") or "diger"
    if neden not in FIRE_NEDENLERI:
        return jsonify({"hata": f"fire_nedeni şunlardan biri olmalı: {', '.join(FIRE_NEDENLERI)}"}), 400
    return _procedure_cagir("CALL sp_takim_parcala(%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)",
                            (tid, aktif_kullanici_id(), *p, neden, veri.get("aciklama")),
                            {"parca1_fiyat": p[2], "parca2_fiyat": p[5]})


# ------------------------------------------------------------------ listeler
@bp.get("/kritik")
@giris_gerekli
def kritik_stok():
    """v_kritik_stok: yoldaki_adet (siparişte olan) ve onerilen_siparis dahil. onerilen_siparis = 0 -> zaten siparişte"""
    return jsonify(sorgu("SELECT * FROM v_kritik_stok ORDER BY stok_miktari"))


@bp.get("/hareketler")
@yonetici_gerekli
def hareketler():
    # İsteğe bağlı: ?urun_id=3  ?tur=fire
    kosullar, params = [], []
    if request.args.get("urun_id", type=int):
        kosullar.append("h.urun_id=%s")
        params.append(request.args.get("urun_id", type=int))
    if request.args.get("tur"):
        kosullar.append("h.tur=%s")
        params.append(request.args["tur"])
    where = ("WHERE " + " AND ".join(kosullar) + " ") if kosullar else ""
    return jsonify(sorgu(
        "SELECT h.*, u.urun_adi, m.ad AS marka_adi, k.ad_soyad AS yapan FROM stok_hareketleri h "
        "JOIN urunler u ON u.id = h.urun_id JOIN markalar m ON m.id = u.marka_id "
        "LEFT JOIN kullanicilar k ON k.id = h.kullanici_id " + where +
        "ORDER BY h.tarih DESC, h.id DESC LIMIT 300", params))
