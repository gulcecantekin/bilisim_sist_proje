// Yönetici · Satışlar: liste GET /api/satis?baslangic=&bitis=, detay GET /api/satis/{id},
//   toplamlar GET /api/kds/gunluk-ciro?baslangic=&bitis= (v_gunluk_ciro: nakit, kart, iade, net ciro, net kâr)
let donem = "bugun";
let seciliId = null;
const $ = id => document.getElementById(id);

function aralik() {
    const bugun = new Date();
    if (donem === "hafta") {
        const gun = (bugun.getDay() + 6) % 7;           // pazartesi = 0
        return [isoGun(gunEkle(-gun, bugun)), isoGun(bugun)];
    }
    if (donem === "ay") return [isoGun(new Date(bugun.getFullYear(), bugun.getMonth(), 1)), isoGun(bugun)];
    return [isoGun(bugun), isoGun(bugun)];
}

const kart = (etiket, deger, not, stil = "") =>
    `<div class="ozet-kart"><span class="etiket">${esc(etiket)}</span><span class="deger" style="font-size:24px;${stil}">${esc(deger)}</span><span class="not">${esc(not)}</span></div>`;

async function yukle() {
    const [bas, bit] = aralik();
    const [satislar, gunler] = await Promise.all([
        api(`/api/satis?baslangic=${bas}&bitis=${bit}`),
        api(`/api/kds/gunluk-ciro?baslangic=${bas}&bitis=${bit}`),
    ]);
    const t = gunler.reduce((a, g) => {
        for (const k of ["satis_sayisi", "brut_ciro", "nakit", "kart", "iade_tutari", "net_ciro", "net_kar", "fire_kaybi"]) a[k] = (a[k] || 0) + Number(g[k] || 0);
        return a;
    }, {});
    $("kpi").innerHTML = [
        kart("Net ciro", tl(t.net_ciro), "İadeler düşülmüş", "color:var(--vurgu-koyu)"),
        kart("Satış sayısı", String(t.satis_sayisi || 0), donem === "bugun" ? "Bugün" : `${gunYaz(bas)} – ${gunYaz(bit)}`),
        kart("Nakit", tl(t.nakit), "Nakit satışlar"),
        kart("Kart", tl(t.kart), "Kartlı satışlar"),
        kart("İade", tl(t.iade_tutari), "Müşteriye geri ödenen", "color:var(--uyari)"),
        kart("Net kâr", tl(t.net_kar), "İade ve fire düşülmüş"),
    ].join("");

    const enCok = Math.max(1, t.nakit || 0, t.kart || 0);
    $("odemeDagilim").innerHTML = [["Nakit", t.nakit], ["Kart", t.kart]].map(([ad, tutar]) => `
        <div class="yigin" style="gap:6px">
          <div class="ozet-satir"><b>${ad}</b><span>${tl(tutar)}</span></div>
          <div class="cubuk-iz"><div style="width:${Math.round(Number(tutar || 0) / enCok * 100)}%"></div></div>
        </div>`).join("") + (donem === "bugun" ? `
        <div class="yigin" style="gap:8px;padding-top:12px;border-top:1px solid var(--kenarlik);font-size:14px">
          <b>Gün sonu kasa kontrolü</b>
          <div class="ozet-satir"><span class="soluk">Nakit satışlar</span><b>${tl(t.nakit)}</b></div>
          <div class="ozet-satir"><span class="soluk">Bugünkü iadeler (tümü)</span><b>${tl(t.iade_tutari)}</b></div>
          <span class="kucuk soluk">Kasadaki nakit = nakit satışlar − nakit olarak geri ödenen iadeler.</span>
        </div>` : "");

    $("liste").innerHTML = satislar.map(s => `
        <tr class="${s.id === seciliId ? "secili" : ""}">
          <td><button type="button" class="satir-btn" data-id="${s.id}" style="font-weight:600">#${s.id}</button></td>
          <td>${esc(donem === "bugun" ? saatYaz(s.tarih) : tarihSaatYaz(s.tarih))}</td>
          <td>${ODEME[s.odeme_tipi] || esc(s.odeme_tipi)}</td>
          <td class="sag fiyat">${tl(s.toplam_tutar)}</td>
        </tr>`).join("");
    $("listeBilgi").hidden = satislar.length > 0;
    $("listeBilgi").textContent = "Bu dönemde satış yok.";
}

async function detayGoster(id) {
    seciliId = id;
    document.querySelectorAll("#liste tr").forEach(tr => tr.classList.toggle("secili", tr.querySelector(`[data-id="${id}"]`) !== null));
    const d = $("detay");
    yukleniyor(d);
    try {
        const s = await api("/api/satis/" + id);
        const iadeVar = s.kalemler.some(k => k.iade_edilen > 0);
        d.innerHTML = `
            <div><h2>Satış #${s.id}</h2><span class="kucuk soluk">${esc(gunYaz(s.tarih))}, ${esc(saatYaz(s.tarih))} · ${ODEME[s.odeme_tipi] || esc(s.odeme_tipi)}</span></div>
            ${s.kalemler.map(k => `<div class="ozet-satir" style="padding:8px 0;border-bottom:1px solid var(--kenarlik)">
                <span><span class="urun-adi">${esc(urunAdi(k))}</span><br><span class="urun-alt">${k.satilan} × ${tl(k.birim_fiyat)}${k.iade_edilen > 0 ? ` · <span class="kirmizi">${k.iade_edilen} iade</span>` : ""}</span></span>
                <b>${tl(k.satilan * k.birim_fiyat)}</b></div>`).join("")}
            <div class="toplam-satir"><span style="font-weight:600">Toplam</span><span class="buyuk fiyat" style="font-size:24px">${tl(s.toplam_tutar)}</span></div>
            ${iadeVar ? `<p class="bilgi" style="margin:0">Bu satıştan iade yapılmış. Toplam tutar satış anındaki tutardır; iadeler raporlarda düşülür.</p>` : ""}`;
    } catch (e) { d.innerHTML = `<div class="bos">${esc(e.message)}</div>`; }
}

$("liste").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-id]");
    if (b) detayGoster(+b.dataset.id);
});

(async () => {
    await sayfaHazirla("yonetici");
    cipCiz($("filtre"), [["bugun", "Bugün"], ["hafta", "Bu hafta"], ["ay", "Bu ay"]], donem,
        d => { donem = d; seciliId = null; $("detay").innerHTML = `<div class="bos">Ürünlerini görmek için listeden bir satış seçin.</div>`; yukle().catch(e => bildir(e.message, "hata")); });
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
