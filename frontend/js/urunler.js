// Yönetici · Ürünler: GET /api/urunler?hepsi=1, GET /api/markalar, /api/kategoriler,
//   POST /api/urunler (yeni), PUT /api/urunler/{id} (düzenle, fiyat), DELETE /api/urunler/{id} (satıştan kaldır)
let urunler = [], markalar = [], kategoriler = [];
let filtre = "hepsi";
let secili = null;                // düzenlenen ürün; null + formAcik = yeni ürün
let yeniMod = false;

const kucuk = s => String(s || "").toLocaleLowerCase("tr");
const kritikMi = u => u.stok_miktari <= u.kritik_stok_seviyesi;
const $ = id => document.getElementById(id);

async function yukle() {
    urunler = await api("/api/urunler?hepsi=1");
    listeyiCiz();
}

function listeyiCiz() {
    const aranan = kucuk($("arama").value.trim());
    const gorunen = urunler.filter(u => {
        if (filtre === "hepsi" && !u.aktif) return false;
        if (filtre === "kritik" && !(u.aktif && kritikMi(u))) return false;
        if (filtre === "yok" && !(u.aktif && u.stok_miktari <= 0)) return false;
        if (filtre === "pasif" && u.aktif) return false;
        return !aranan || kucuk(u.urun_adi).includes(aranan) || kucuk(u.marka_adi).includes(aranan) || kucuk(u.barkod).includes(aranan) || kucuk(u.varyant).includes(aranan);
    });
    const gosterilen = gorunen.slice(0, 150);
    $("liste").innerHTML = gosterilen.map(u => {
        const marj = Number(u.satis_fiyati) > 0 ? Math.round((u.satis_fiyati - u.alis_fiyati) / u.satis_fiyati * 100) : 0;
        const stok = u.stok_miktari <= 0 ? `<span class="pill kirmizi">Yok</span>`
            : kritikMi(u) ? `<span class="pill cizgi-kirmizi">${u.stok_miktari}</span>` : u.stok_miktari;
        return `<tr class="${secili && secili.id === u.id ? "secili" : ""} ${u.aktif ? "" : "soluk-satir"}">
          <td><button type="button" class="satir-btn" data-id="${u.id}"><div class="urun-adi">${esc(urunAdi(u))}</div>
              <div class="urun-alt">${esc(urunAlt(u))}${u.aktif ? "" : " · satıştan kaldırıldı"}</div></button></td>
          <td class="sag soluk">${tl(u.alis_fiyati)}</td>
          <td class="sag fiyat">${tl(u.satis_fiyati)}</td>
          <td class="sag">%${marj}</td>
          <td class="sag">${stok}</td>
        </tr>`;
    }).join("");
    $("listeBilgi").hidden = gosterilen.length > 0 && gorunen.length <= 150;
    $("listeBilgi").textContent = !gorunen.length ? "Ürün bulunamadı." : `${gorunen.length} üründen ilk 150 tanesi gösteriliyor.`;
    const aktifler = urunler.filter(u => u.aktif);
    cipCiz($("filtre"), [
        ["hepsi", `Satışta (${aktifler.length})`],
        ["kritik", `Kritik stok (${aktifler.filter(kritikMi).length})`],
        ["yok", `Stokta yok (${aktifler.filter(u => u.stok_miktari <= 0).length})`],
        ["pasif", `Satıştan kaldırılan (${urunler.length - aktifler.length})`],
    ], filtre, d => { filtre = d; listeyiCiz(); });
}

function secenekler(liste, secim, yeniYazi) {
    return `<option value="">Seçin…</option>`
        + liste.map(x => `<option value="${x.id}" ${String(x.id) === String(secim) ? "selected" : ""}>${esc(x.ad)}</option>`).join("")
        + `<option value="yeni">+ ${yeniYazi}</option>`;
}

// "+ Yeni ..." seçilince yazı kutusunu aç, başka şey seçilince kapat
function yeniKutuGuncelle(id) {
    const yeni = $(id).value === "yeni";
    $(id + "Yeni").hidden = !yeni;
    if (yeni) $(id + "Yeni").focus(); else $(id + "Yeni").value = "";
}
$("marka").addEventListener("change", () => yeniKutuGuncelle("marka"));
$("kategori").addEventListener("change", () => yeniKutuGuncelle("kategori"));

// Seçilen id'yi döndür; "yeni" seçildiyse yazılan adı ekleyip yeni id'yi döndür
async function secimId(id, tur) {
    const deger = $(id).value;
    if (deger !== "yeni") return Number(deger);
    const ad = $(id + "Yeni").value.trim();
    const liste = tur === "markalar" ? markalar : kategoriler;
    const bulunan = liste.find(x => kucuk(x.ad) === kucuk(ad));   // zaten varsa onu kullan
    if (bulunan) return bulunan.id;
    const c = await api("/api/" + tur, "POST", { ad });
    liste.push({ id: c.id, ad });
    return c.id;
}


function formuAc(urun) {
    secili = urun;
    yeniMod = !urun;
    const u = urun || { paket_adedi: 1, kritik_stok_seviyesi: 2, hedef_stok: 6, aktif: 1 };
    $("formBaslik").textContent = yeniMod ? "Yeni ürün" : "Ürünü düzenle";
    $("formBos").hidden = true;
    $("formAlanlar").hidden = false;
    $("marka").innerHTML = secenekler(markalar, u.marka_id, "Yeni marka ekle");
    $("kategori").innerHTML = secenekler(kategoriler, u.kategori_id, "Yeni kategori ekle");
    yeniKutuGuncelle("marka");
    yeniKutuGuncelle("kategori");
    $("urunAdi").value = u.urun_adi || "";
    $("varyant").value = u.varyant || "";
    $("paket").value = u.paket_adedi ?? 1;
    $("barkod").value = (u.barkod || "").startsWith("IC-") && !yeniMod ? u.barkod : (u.barkod || "");
    $("alis").value = u.alis_fiyati ?? "";
    $("satisF").value = u.satis_fiyati ?? "";
    $("esik").value = u.kritik_stok_seviyesi ?? 2;
    $("hedef").value = u.hedef_stok ?? "";
    $("acilisAlan").hidden = !yeniMod;
    $("acilis").value = 0;
    $("aktiflikBtn").hidden = yeniMod;
    $("aktiflikBtn").textContent = u.aktif ? "Satıştan kaldır" : "Tekrar satışa al";
    $("fiyatGecmisi").innerHTML = "";
    listeyiCiz();
    if (!yeniMod) fiyatGecmisiGoster(u.id);
    $("urunAdi").focus();
}

async function fiyatGecmisiGoster(urunId) {
    try {
        const gecmis = await api("/api/fiyat-degisiklikleri/gecmis?urun_id=" + urunId);
        if (!gecmis.length || !secili || secili.id !== urunId) return;
        $("fiyatGecmisi").innerHTML = `<span style="font-size:13px;font-weight:600">Fiyat geçmişi</span>` +
            gecmis.slice(0, 4).map(f => `<div class="ozet-satir"><span class="soluk">${esc(gunYaz(f.tarih))}</span><span>${tl(f.eski_fiyat)} → <b>${tl(f.yeni_fiyat)}</b></span></div>`).join("");
    } catch { /* geçmiş olmasa da olur */ }
}

const sayi = id => { const v = $(id).value; return v === "" ? null : Number(v); };

$("form").addEventListener("submit", (e) => {
    e.preventDefault();
    const buton = e.target.querySelector("button[type=submit]");
    butonIsle(buton, async () => {
        const veri = {
            marka_id: null, kategori_id: null, urun_adi: $("urunAdi").value.trim(),
            varyant: $("varyant").value.trim() || null, paket_adedi: Math.max(1, parseInt($("paket").value, 10) || 1),
            barkod: $("barkod").value.trim(), alis_fiyati: sayi("alis"), satis_fiyati: sayi("satisF"),
            kritik_stok_seviyesi: parseInt($("esik").value, 10) || 0, hedef_stok: parseInt($("hedef").value, 10) || 0,
        };
        const bos = id => $(id).value === "" || ($(id).value === "yeni" && !$(id + "Yeni").value.trim());
        if (bos("marka") || bos("kategori") || !veri.urun_adi) throw new Error("Marka, kategori ve ürün adı zorunlu");
        if (veri.alis_fiyati == null || veri.satis_fiyati == null) throw new Error("Alış ve satış fiyatı zorunlu");
        veri.marka_id = await secimId("marka", "markalar");
        veri.kategori_id = await secimId("kategori", "kategoriler");
        if (veri.satis_fiyati < veri.alis_fiyati && !confirm("Satış fiyatı alış fiyatından düşük. Yine de kaydedilsin mi?")) return;
        if (yeniMod) {
            veri.stok_miktari = Math.max(0, parseInt($("acilis").value, 10) || 0);
            const c = await api("/api/urunler", "POST", veri);
            bildir(c.uyari ? c.uyari : "Ürün eklendi", "basari", 7000);
            await yukle();
            formuAc(urunler.find(u => u.id === c.id) || null);
        } else {
            if (!veri.barkod) delete veri.barkod;        // mevcut ürünün barkodu boşaltılmaz
            const fiyatDegisti = Number(secili.satis_fiyati) !== veri.satis_fiyati;
            await api("/api/urunler/" + secili.id, "PUT", veri);
            bildir(fiyatDegisti ? "Ürün güncellendi. Yeni fiyat kasadaki 'Fiyatı değişenler' listesine düştü." : "Ürün güncellendi", "basari", 6000);
            const id = secili.id;
            await yukle();
            formuAc(urunler.find(u => u.id === id));
        }
    });
});

$("aktiflikBtn").addEventListener("click", (e) => butonIsle(e.target, async () => {
    if (!secili) return;
    if (secili.aktif) {
        if (!confirm(`"${urunAdi(secili)}" satıştan kaldırılsın mı? Geçmiş kayıtları korunur.`)) return;
        await api("/api/urunler/" + secili.id, "DELETE");
        bildir("Ürün satıştan kaldırıldı", "basari");
    } else {
        await api("/api/urunler/" + secili.id, "PUT", { aktif: 1 });
        bildir("Ürün tekrar satışa alındı", "basari");
    }
    const id = secili.id;
    await yukle();
    formuAc(urunler.find(u => u.id === id));
}));

$("liste").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-id]");
    if (b) formuAc(urunler.find(u => u.id === +b.dataset.id));
});
$("arama").addEventListener("input", listeyiCiz);
$("yeniBtn").addEventListener("click", () => formuAc(null));

(async () => {
    await sayfaHazirla("yonetici");
    try {
        [markalar, kategoriler] = await Promise.all([api("/api/markalar"), api("/api/kategoriler")]);
        await yukle();
        if (new URLSearchParams(location.search).get("yeni")) formuAc(null);
    } catch (e) { bildir(e.message, "hata"); }
})();
