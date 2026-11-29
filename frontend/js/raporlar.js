// Yönetici · Raporlar (KDS):
//   GET /api/kds/gunluk-ciro?gun=, /api/kds/cok-satanlar?gun=, /api/kds/kar-analizi?grup=kategori,
//   /api/kds/indirim-onerisi (+ POST .../{urun_id}/uygula), /api/kds/hic-satmayanlar, /api/kds/karsilanamayan-talep
let gun = 30;
const $ = id => document.getElementById(id);

async function ciro() {
    const liste = await api("/api/kds/gunluk-ciro?gun=" + gun);
    const enCok = Math.max(1, ...liste.map(g => Number(g.net_ciro || 0)));
    const toplam = liste.reduce((t, g) => t + Number(g.net_ciro || 0), 0);
    $("ciroToplam").textContent = `Toplam ${tl(toplam)} · günlük ortalama ${tl(liste.length ? toplam / liste.length : 0)}`;
    $("grafik").innerHTML = liste.map(g => `
        <div class="gun" title="${esc(gunYaz(g.gun))}: ${esc(tl(g.net_ciro))} · ${g.satis_sayisi} satış">
          <div style="height:${Math.max(2, Math.round(Number(g.net_ciro || 0) / enCok * 100))}%"></div>
        </div>`).join("") || `<div class="bos" style="width:100%">Bu dönemde satış yok.</div>`;
    $("eksenBas").textContent = liste.length ? gunYaz(liste[0].gun) : "";
    $("eksenBit").textContent = liste.length ? gunYaz(liste[liste.length - 1].gun) : "";
}

async function cokSatanlar() {
    const liste = await api(`/api/kds/cok-satanlar?gun=${gun}&limit=8`);
    $("cokSatan").innerHTML = liste.length ? liste.map(x => `
        <tr><td><div class="urun-adi">${esc(urunAdi(x))}</div><div class="urun-alt">${esc(x.marka)}</div></td>
            <td class="sag" style="font-weight:600">${x.satilan_adet}</td>
            <td class="sag">${tl(x.net_ciro)}</td>
            <td class="sag fiyat">${tl(x.kar)}</td></tr>`).join("")
        : `<tr><td colspan="4" class="bos">Bu dönemde satış yok.</td></tr>`;
}

async function kategori() {
    const liste = (await api("/api/kds/kar-analizi?grup=kategori")).filter(k => Number(k.net_ciro) > 0)
        .sort((a, b) => Number(b.net_kar) - Number(a.net_kar)).slice(0, 8);
    const enCok = Math.max(1, ...liste.map(k => Number(k.kar_marji_yuzde || 0)));
    $("kategori").innerHTML = liste.length ? liste.map(k => `
        <div class="yigin" style="gap:5px">
          <div class="ozet-satir"><span>${esc(k.kategori)} <span class="urun-alt">· kâr ${tl(k.net_kar)}</span></span><b>%${Number(k.kar_marji_yuzde || 0).toLocaleString("tr-TR")}</b></div>
          <div class="cubuk-iz"><div style="width:${Math.round(Number(k.kar_marji_yuzde || 0) / enCok * 100)}%"></div></div>
        </div>`).join("") : `<div class="bos">Veri yok.</div>`;
}

async function indirim() {
    const liste = await api("/api/kds/indirim-onerisi");
    $("indirim").innerHTML = liste.length ? liste.slice(0, 6).map(u => `
        <div class="liste-oge">
          <span style="min-width:0"><b>${esc(urunAdi(u))}</b><br>
            <span class="kucuk soluk">${u.stok_miktari} adet stokta · ${esc(u.aciklama)}</span><br>
            <span class="kucuk"><span style="text-decoration:line-through" class="soluk">${tl(u.satis_fiyati)}</span> → <b class="fiyat">${tl(u.onerilen_fiyat)}</b></span></span>
          <button type="button" class="btn kucuk" data-uygula="${u.id}">İndirimi uygula</button>
        </div>`).join("") : `<div class="bos">Şu an indirim önerilen ürün yok.</div>`;
}

$("indirim").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-uygula]");
    if (!b) return;
    butonIsle(b, async () => {
        if (!confirm("İndirim uygulansın mı? Ürünün satış fiyatı hemen değişir.")) return;
        const c = await api(`/api/kds/indirim-onerisi/${b.dataset.uygula}/uygula`, "POST", { oran: 15 });
        bildir(`İndirim uygulandı: ${tl(c.eski_fiyat)} → ${tl(c.yeni_fiyat)}. Raf etiketi listesine eklendi.`, "basari", 7000);
        await indirim();
    });
});

async function yavas() {
    const liste = await api("/api/kds/hic-satmayanlar");
    $("yavas").innerHTML = liste.length ? liste.slice(0, 6).map(u => `
        <div class="liste-oge">
          <span><b>${esc(urunAdi(u))}</b><br><span class="kucuk soluk">${u.stok_miktari} adet stokta · ${tl(u.stoktaki_sermaye)} değerinde ·
            ${u.son_satis_tarihi ? `son satış ${u.son_satistan_beri_gun} gün önce` : "hiç satılmadı"}</span></span>
          <a class="btn kucuk ikincil" href="/urunler.html">Fiyatı gözden geçir</a>
        </div>`).join("") : `<div class="bos">30 gündür satılmayan ürün yok.</div>`;
}

async function talep() {
    const liste = await api("/api/kds/karsilanamayan-talep");
    $("talep").innerHTML = liste.length ? liste.slice(0, 6).map(t => `
        <div class="ozet-satir" style="padding:10px 0;border-bottom:1px solid var(--kenarlik)">
          <span>${esc(urunAdi(t))}<br><span class="urun-alt">${t.hala_bekleyen} bekliyor · ${t.kaybedilen} kaybedildi · stok ${t.stok_miktari}</span></span>
          <b>${t.talep_sayisi} talep</b></div>`).join("") : `<div class="bos">Son 90 günde talep yok.</div>`;
}

async function hepsiniYukle() {
    const s = await Promise.allSettled([ciro(), cokSatanlar(), kategori(), indirim(), yavas(), talep()]);
    s.filter(x => x.status === "rejected").forEach(x => bildir(x.reason.message, "hata"));
}

(async () => {
    await sayfaHazirla("yonetici");
    cipCiz($("filtre"), [["30", "Son 30 gün"], ["60", "Son 60 gün"], ["90", "Son 90 gün"]], String(gun),
        d => { gun = +d; Promise.allSettled([ciro(), cokSatanlar()]); });
    await hepsiniYukle();
})();
