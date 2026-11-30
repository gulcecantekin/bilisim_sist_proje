// Yönetici ana sayfası (KDS özeti):
//   GET /api/kds/ozet, /api/siparisler/oneri, /api/kds/cok-satanlar, /api/kds/fire-raporu?gun=7, /api/kds/hic-satmayanlar
function kpiKart(etiket, deger, not, kirmizi = false, renk = "") {
    return `<div class="ozet-kart"><span class="etiket">${esc(etiket)}</span>
        <span class="deger ${kirmizi ? "kirmizi" : ""}" style="${renk}">${esc(deger)}</span><span class="not">${esc(not)}</span></div>`;
}

async function ozet() {
    const o = await api("/api/kds/ozet");
    document.getElementById("kpi").innerHTML = [
        kpiKart("Bugünkü net ciro", tl(o.bugun_net_ciro), `Brüt: ${tl(o.bugun_brut_ciro)}`, false, "color:var(--vurgu-koyu)"),
        kpiKart("Bugünkü satış", String(o.bugun_satis_sayisi), "fiş"),
        kpiKart("Kritik stokta", `${o.kritik_stok_sayisi} ürün`, `${o.siparis_verilmemis_kritik} tanesi için sipariş verilmedi`, o.kritik_stok_sayisi > 0),
        kpiKart("Geciken sipariş", String(o.geciken_siparis_sayisi), "5 günü geçen", o.geciken_siparis_sayisi > 0),
        kpiKart("Bekleyen müşteri", String(o.bekleyen_musteri_sayisi), "ürün talebi"),
        kpiKart("Etiketi bekleyen", `${o.etiketi_bekleyen_urun_sayisi} ürün`, `Bugün ${o.bugun_fiyati_degisen_sayisi} fiyat değişti`),
    ].join("");
}

async function oneri() {
    const { urunler } = await api("/api/siparisler/oneri");
    document.getElementById("oneri").innerHTML = urunler.length ? urunler.slice(0, 8).map(u => `
        <tr>
          <td><div class="urun-adi">${esc(urunAdi(u))}</div><div class="urun-alt">${esc([u.marka, u.barkod].filter(Boolean).join(" · "))}</div></td>
          <td class="sag"><span class="pill ${u.stok_miktari <= 0 ? "kirmizi" : "cizgi-kirmizi"}">${u.stok_miktari <= 0 ? "Yok" : u.stok_miktari}</span></td>
          <td class="sag">${u.kritik_stok_seviyesi}</td>
          <td class="sag">${u.yoldaki_adet || "—"}</td>
          <td class="sag" style="font-weight:700">${u.onerilen_adet} adet</td>
          <td class="urun-alt">${Number(u.bekleyen_talep) > 0 ? u.bekleyen_talep + " adet" : "—"}</td>
        </tr>`).join("") : `<tr><td colspan="6" class="bos">Sipariş verilmesi gereken ürün yok.</td></tr>`;
}

async function cokSatanlar() {
    const liste = await api("/api/kds/cok-satanlar?gun=30&limit=5");
    const enCok = Math.max(1, ...liste.map(x => Number(x.satilan_adet)));
    document.getElementById("cokSatan").innerHTML = liste.length ? liste.map(x => `
        <div class="yigin" style="gap:5px">
          <div class="ozet-satir"><span>${esc(urunAdi(x))}</span><b>${x.satilan_adet} adet</b></div>
          <div class="cubuk-iz"><div style="width:${Math.round(Number(x.satilan_adet) / enCok * 100)}%"></div></div>
        </div>`).join("") : `<div class="bos">Son 30 günde satış yok.</div>`;
}

async function fireVeYavas() {
    const [fire, yavas] = await Promise.all([api("/api/kds/fire-raporu?gun=7"), api("/api/kds/hic-satmayanlar")]);
    const kayit = fire.kayitlar.slice(0, 4);
    document.getElementById("sonFire").innerHTML = kayit.length ? kayit.map(f => `
        <div class="liste-oge"><span><b>${esc(urunAdi(f))}</b><br><span class="kucuk soluk">${f.miktar} adet · ${esc(tarihSaatYaz(f.tarih))} · ${esc(FIRE_NEDENLERI[f.fire_nedeni] || f.fire_nedeni)}</span></span>
        <span class="kirmizi" style="font-weight:600">${tl(f.kayip_tl)}</span></div>`).join("")
        : `<div class="bos">Son 7 günde fire yok.</div>`;
    const sermaye = yavas.reduce((t, x) => t + Number(x.stoktaki_sermaye || 0), 0);
    document.getElementById("yavas").innerHTML = yavas.length
        ? `${yavas.length} ürün 30 gündür satılmadı; rafta toplam <b>${tl(sermaye)}</b> değerinde stok bekliyor. Fiyat indirimi ya da raf yeri değişikliği düşünülebilir. <a href="/raporlar.html">Listeyi gör</a>`
        : "30 gündür satılmayan ürün yok.";
}
// Takım bozmadan gelen, fiyatı onay bekleyen parçalar
async function fiyatOnay() {
    const liste = await api("/api/urunler/fiyat-onay");
    document.getElementById("fiyatOnayKart").hidden = !liste.length;
    document.getElementById("fiyatOnaySayi").textContent = liste.length;
    document.getElementById("fiyatOnay").innerHTML = liste.map(u => `
        <div class="liste-oge">
          <span style="min-width:0"><b>${esc(urunAdi(u))}</b><br>
            <span class="kucuk soluk">${esc(urunAlt(u))} · ${u.stok_miktari} adet stokta · alış ${tl(u.alis_fiyati)} · önerilen ${tl(u.satis_fiyati)}</span></span>
          <span class="satir" style="gap:8px">
            <input class="girdi" type="number" min="0" step="0.01" value="${Number(u.satis_fiyati)}" data-onay-fiyat="${u.id}" aria-label="Satış fiyatı" style="width:120px;height:36px">
            <button type="button" class="btn kucuk" data-onay="${u.id}" data-alis="${Number(u.alis_fiyati)}">Onayla</button>
          </span>
        </div>`).join("");
}

document.getElementById("fiyatOnay").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-onay]");
    if (!b) return;
    butonIsle(b, async () => {
        const id = b.dataset.onay;
        const fiyat = Number(document.querySelector(`input[data-onay-fiyat="${id}"]`).value);
        if (!fiyat || fiyat <= 0) throw new Error("Geçerli bir fiyat yazın");
        if (fiyat < Number(b.dataset.alis) && !confirm("Bu fiyat alış fiyatının altında. Yine de onaylansın mı?")) return;
        await api(`/api/urunler/${id}/fiyat-onay`, "PUT", { satis_fiyati: fiyat });
        bildir("Fiyat onaylandı", "basari");
        await fiyatOnay();
    });
});
(async () => {
    await sayfaHazirla("yonetici");
    document.getElementById("bugun").textContent = gunYaz(new Date());
        const islemler = [fiyatOnay, ozet, oneri, cokSatanlar, fireVeYavas];
    const sonuc = await Promise.allSettled(islemler.map(f => f()));
    sonuc.filter(s => s.status === "rejected").forEach(s => bildir(s.reason.message, "hata"));
})();
