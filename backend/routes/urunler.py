"""Ürün modülü. Çalışan alış fiyatını göremez; ekleme/düzenleme/fiyat değiştirme yöneticide."""
from flask import Blueprint, jsonify, request, session
from pymysql.err import IntegrityError

from db import calistir, get_conn, sorgu
from yardimci import fiyat_degisikligi_kaydet, ic_barkod_uret, stok_degistir
from yetki import aktif_kullanici_id, giris_gerekli, yonetici_gerekli

bp = Blueprint("urunler", __name__)

ALANLAR = ["barkod", "marka_id", "kategori_id", "urun_adi", "varyant", "paket_adedi", "alis_fiyati",
           "satis_fiyati", "kritik_stok_seviyesi", "hedef_stok", "aktif"]
ZORUNLU = ["marka_id", "kategori_id", "urun_adi", "alis_fiyati", "satis_fiyati"]  # barkod yoksa sistem üretir

CALISAN_KOLONLARI = ("u.id, u.barkod, u.marka_id, u.kategori_id, u.urun_adi, u.varyant, u.paket_adedi, "
                     "u.satis_fiyati, u.stok_miktari, u.kritik_stok_seviyesi, u.hedef_stok, u.aktif")


def urun_sql():
    """Rolüne göre kolon seçen ortak sorgu: yönetici alış fiyatını da görür."""
    kolonlar = "u.*" if session.get("rol") == "yonetici" else CALISAN_KOLONLARI
    return (f"SELECT {kolonlar}, m.ad AS marka_adi, k.ad AS kategori_adi FROM urunler u "
            "JOIN markalar m ON m.id = u.marka_id LEFT JOIN kategoriler k ON k.id = u.kategori_id ")


def butunluk_hatasi(e):
    kod = e.args[0] if e.args else None
    if kod == 1062:
        return jsonify({"hata": "Bu barkod zaten kayıtlı"}), 409
    if kod == 1452:
        return jsonify({"hata": "Geçersiz marka_id veya kategori_id"}), 400
    return jsonify({"hata": "Veri bütünlüğü hatası", "detay": str(e)}), 400


@bp.get("")
@giris_gerekli
def listele():
    # Filtreler: ?ara=tava  ?kategori_id=2  ?marka_id=1  ?hepsi=1 (satıştan kaldırılanlar dahil)
    kosullar, params = [], []
    if request.args.get("hepsi") != "1":
        kosullar.append("u.aktif = 1")
    if request.args.get("ara"):
        like = f"%{request.args['ara']}%"
        kosullar.append("(u.urun_adi LIKE %s OR m.ad LIKE %s OR u.barkod LIKE %s)")
        params += [like, like, like]
    for alan in ("kategori_id", "marka_id"):
        if request.args.get(alan, type=int):
            kosullar.append(f"u.{alan} = %s")
            params.append(request.args.get(alan, type=int))
    where = ("WHERE " + " AND ".join(kosullar)) if kosullar else ""
    return jsonify(sorgu(urun_sql() + where + " ORDER BY m.ad, u.urun_adi", params))


@bp.get("/<int:urun_id>")
@giris_gerekli
def getir(urun_id):
    urun = sorgu(urun_sql() + "WHERE u.id = %s", (urun_id,), tek=True)
    if not urun:
        return jsonify({"hata": "Ürün bulunamadı"}), 404
    return jsonify(urun)


@bp.get("/barkod/<barkod>")
@giris_gerekli
def barkodla_getir(barkod):
    urun = sorgu(urun_sql() + "WHERE u.barkod = %s", (barkod,), tek=True)
    if not urun:
        return jsonify({"hata": "Bu barkoda ait ürün yok"}), 404
    if not urun["aktif"]:
        return jsonify({"hata": "Bu ürün satıştan kaldırılmış"}), 404
    return jsonify(urun)


@bp.post("")
@yonetici_gerekli
def ekle():
    """Barkodu olmayan ürün için "barkod" boş bırakılır -> sistem IC-0031 gibi bir iç kod verir.
    Gövde örneği: {"barkod":"8690000000001", "marka_id":43, "kategori_id":12, "urun_adi":"Çelik Tencere",
    "varyant":"24 cm", "paket_adedi":1, "alis_fiyati":450, "satis_fiyati":650, "stok_miktari":10,
    "kritik_stok_seviyesi":2, "hedef_stok":8}"""
    veri = request.get_json(silent=True) or {}
    eksik = [a for a in ZORUNLU if veri.get(a) in (None, "")]
    if eksik:
        return jsonify({"hata": "Eksik alan", "alanlar": eksik}), 400
    acilis = veri.get("stok_miktari", 0)
    if not isinstance(acilis, int) or acilis < 0:
        return jsonify({"hata": "stok_miktari 0 veya pozitif tam sayı olmalı"}), 400

    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            ic_barkod = not str(veri.get("barkod") or "").strip()
            veri["barkod"] = ic_barkod_uret(cur) if ic_barkod else str(veri["barkod"]).strip()
            alanlar = [a for a in ALANLAR if a in veri]
            cur.execute(f"INSERT INTO urunler ({', '.join(alanlar)}) VALUES ({', '.join(['%s'] * len(alanlar))})",
                        [veri[a] for a in alanlar])
            yeni_id = cur.lastrowid
            if acilis > 0:  # açılış stoğu da hareket olarak kayda geçer
                stok_degistir(cur, yeni_id, acilis, "giris", "Açılış stoğu", aktif_kullanici_id())
        conn.commit()
    except IntegrityError as e:
        conn.rollback()
        return butunluk_hatasi(e)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    cevap = {"mesaj": "Ürün eklendi", "id": yeni_id, "barkod": veri["barkod"]}
    if ic_barkod:
        cevap["uyari"] = f"Ürünün barkodu yoktu, dükkan içi kod verildi: {veri['barkod']}"
    return jsonify(cevap), 201

@bp.get("/fiyat-onay")
@yonetici_gerekli
def fiyat_onay_bekleyenler():
    """Takım parçalamadan gelen, fiyatı yönetici onayı bekleyen ürünler. satis_fiyati = sistemin önerisi."""
    return jsonify(sorgu(
        "SELECT u.id, u.urun_adi, u.varyant, u.barkod, u.stok_miktari, u.alis_fiyati, u.satis_fiyati, "
        "m.ad AS marka_adi FROM urunler u JOIN markalar m ON m.id = u.marka_id "
        "WHERE u.fiyat_onay_bekliyor = 1 ORDER BY u.id DESC"))


@bp.put("/<int:urun_id>/fiyat-onay")
@yonetici_gerekli
def fiyat_onayla(urun_id):
    """Gövde: {"satis_fiyati": 45}. Fiyat öneriden farklıysa fiyat geçmişine ve etiket listesine düşer."""
    fiyat = (request.get_json(silent=True) or {}).get("satis_fiyati")
    if not isinstance(fiyat, (int, float)) or fiyat <= 0:
        return jsonify({"hata": "Geçerli bir satış fiyatı girin"}), 400
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT satis_fiyati FROM urunler WHERE id=%s FOR UPDATE", (urun_id,))
            u = cur.fetchone()
            if not u:
                conn.rollback()
                return jsonify({"hata": "Ürün bulunamadı"}), 404
            if float(u["satis_fiyati"]) != float(fiyat):
                fiyat_degisikligi_kaydet(cur, urun_id, u["satis_fiyati"], fiyat, aktif_kullanici_id())
            cur.execute("UPDATE urunler SET satis_fiyati=%s, fiyat_onay_bekliyor=0 WHERE id=%s",
                        (fiyat, urun_id))
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "Fiyat onaylandı"})
@bp.put("/<int:urun_id>")
@yonetici_gerekli
def guncelle(urun_id):
    """Fiyat değiştirme de buradan. Satış fiyatı değişirse "fiyatı değişenler" listesine düşer.
    stok_miktari buradan değişmez (sadece stok hareketleriyle)."""
    veri = request.get_json(silent=True) or {}
    alanlar = [a for a in ALANLAR if a in veri]
    if not alanlar:
        return jsonify({"hata": "Güncellenecek alan yok"}), 400
    conn = get_conn()
    try:
        conn.begin()
        with conn.cursor() as cur:
            cur.execute("SELECT satis_fiyati FROM urunler WHERE id=%s FOR UPDATE", (urun_id,))
            eski = cur.fetchone()
            if not eski:
                conn.rollback()
                return jsonify({"hata": "Ürün bulunamadı"}), 404
            cur.execute(f"UPDATE urunler SET {', '.join(a + ' = %s' for a in alanlar)} WHERE id = %s",
                        [veri[a] for a in alanlar] + [urun_id])
            if "satis_fiyati" in veri:
                fiyat_degisikligi_kaydet(cur, urun_id, eski["satis_fiyati"], veri["satis_fiyati"],
                                         aktif_kullanici_id())
        conn.commit()
    except IntegrityError as e:
        conn.rollback()
        return butunluk_hatasi(e)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
    return jsonify({"mesaj": "Ürün güncellendi"})


@bp.delete("/<int:urun_id>")
@yonetici_gerekli
def satistan_kaldir(urun_id):
    """Ürün silinmez (geçmiş satışlar bozulmasın) -> aktif = 0. Geri almak için PUT {"aktif": 1}"""
    etkilenen, _ = calistir("UPDATE urunler SET aktif = 0 WHERE id = %s", (urun_id,))
    if etkilenen == 0 and not sorgu("SELECT id FROM urunler WHERE id=%s", (urun_id,), tek=True):
        return jsonify({"hata": "Ürün bulunamadı"}), 404
    return jsonify({"mesaj": "Ürün satıştan kaldırıldı"})
