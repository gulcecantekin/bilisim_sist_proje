// Satış ekranı: barkod/ad ile ürün ekle, sepet, nakit/kart, POST /api/satis
const sepet = new Map();          // urun_id -> { urun, adet }
let odemeTipi = "nakit";

const govde = document.getElementById("sepetGovde");
const tamamlaBtn = document.getElementById("tamamla");

function sepeteEkle(urun) {
    const kalem = sepet.get(urun.id);
    const yeniAdet = (kalem ? kalem.adet : 0) + 1;
    if (yeniAdet > urun.stok_miktari) {
        bildir(`${urunAdi(urun)}: stokta ${urun.stok_miktari} adet var`, "hata");
        return;
    }
    sepet.set(urun.id, { urun, adet: yeniAdet });
    ciz();
}

function adetDegistir(id, adet) {
    const kalem = sepet.get(id);
    if (!kalem) return;
    if (!Number.isInteger(adet) || adet < 1) adet = 1;
    if (adet > kalem.urun.stok_miktari) {
        bildir(`Stokta ${kalem.urun.stok_miktari} adet var`, "hata");
        adet = kalem.urun.stok_miktari;
    }
    kalem.adet = adet;
    ciz();
}

function ciz() {
    const kalemler = [...sepet.values()];
    govde.innerHTML = kalemler.map(({ urun, adet }) => `
        <tr>
          <td><div class="urun-adi">${esc(urunAdi(urun))}</div><div class="urun-alt">${esc(urunAlt(urun))}</div></td>
          <td class="orta"><span class="adet-kontrol">
              <button type="button" class="ikon-btn" data-azalt="${urun.id}" aria-label="Azalt">−</button>
              <input class="sayi" type="number" min="1" value="${adet}" data-adet="${urun.id}" aria-label="${esc(urun.urun_adi)} adedi">
              <button type="button" class="ikon-btn" data-artir="${urun.id}" aria-label="Artır">+</button></span></td>
          <td class="sag">${tl(urun.satis_fiyati)}</td>
          <td class="sag fiyat">${tl(urun.satis_fiyati * adet)}</td>
          <td class="sag"><button type="button" class="ikon-btn" data-sil="${urun.id}" aria-label="Sepetten çıkar">×</button></td>
        </tr>`).join("");
    document.getElementById("sepetBos").hidden = kalemler.length > 0;
    const adetToplam = kalemler.reduce((t, k) => t + k.adet, 0);
    const tutar = kalemler.reduce((t, k) => t + k.adet * Number(k.urun.satis_fiyati), 0);
    document.getElementById("urunSayisi").textContent = adetToplam;
    document.getElementById("toplam").textContent = tl(tutar);
    tamamlaBtn.disabled = kalemler.length === 0;
}

govde.addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    if (b.dataset.sil) { sepet.delete(+b.dataset.sil); ciz(); }
    if (b.dataset.artir) { const k = sepet.get(+b.dataset.artir); adetDegistir(+b.dataset.artir, k.adet + 1); }
    if (b.dataset.azalt) { const k = sepet.get(+b.dataset.azalt); adetDegistir(+b.dataset.azalt, k.adet - 1); }
});
govde.addEventListener("change", (e) => {
    if (e.target.dataset.adet) adetDegistir(+e.target.dataset.adet, parseInt(e.target.value, 10));
});

document.getElementById("odeme").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-odeme]");
    if (!b) return;
    odemeTipi = b.dataset.odeme;
    document.querySelectorAll("#odeme button").forEach(x => x.setAttribute("aria-pressed", x === b));
});

document.getElementById("temizle").addEventListener("click", () => { sepet.clear(); ciz(); });

tamamlaBtn.addEventListener("click", () => butonIsle(tamamlaBtn, async () => {
    const cevap = await api("/api/satis", "POST", {
        sepet: [...sepet.values()].map(k => ({ urun_id: k.urun.id, adet: k.adet })),
        odeme_tipi: odemeTipi,
    });
    sepet.clear();
    ciz();
    const sonuc = document.getElementById("sonuc");
    const kritik = cevap.kritik_uyari || [];
    sonuc.innerHTML = `
        <h2>Satış #${esc(cevap.satis_id)} kaydedildi</h2>
        <div class="ozet-satir"><span class="soluk">Tutar</span><b class="fiyat">${tl(cevap.toplam)}</b></div>
        <div class="ozet-satir"><span class="soluk">Ödeme</span><b>${ODEME[odemeTipi]}</b></div>
        ${kritik.length ? `<div class="uyari-kutu" style="font-size:14px"><b>Kritik stoğa düşenler:</b><br>
            ${kritik.map(k => `${esc(urunAdi(k))}: ${esc(k.kalan_stok)} adet kaldı`).join("<br>")}</div>` : ""}`;
    sonuc.hidden = false;
    bildir(`Satış #${cevap.satis_id} tamamlandı`, "basari");
    document.getElementById("arama").focus();
}));

(async () => {
    await sayfaHazirla("kasa");
    urunAramaBagla(document.getElementById("arama"), sepeteEkle, { satisaUygun: true });
    ciz();
})();
