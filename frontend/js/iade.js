// İade: ürün + fişteki tarih ile satışı bul (GET /api/satis?urun_id=&baslangic=&bitis=),
// satışı seç (GET /api/satis/{id}), seçilen kalemleri iade et (POST /api/satis/{id}/iade).
let arananUrun = null;
let satis = null;                 // seçili satışın detayı
let durum = "saglam";             // saglam | kusurlu
const secim = new Map();          // urun_id -> iade adedi

const tarihGirdi = document.getElementById("tarih");
const iadeBtn = document.getElementById("iadeYap");

async function urunSecildi(urun) {
    arananUrun = urun;
    const kutu = document.getElementById("seciliUrun");
    kutu.innerHTML = `Aranan ürün: <b>${esc(urunAdi(urun))}</b> <span class="soluk">${esc(urunAlt(urun))}</span>`;
    kutu.hidden = false;
    await satislariGetir();
}

async function satislariGetir() {
    if (!arananUrun) return;
    const gun = tarihGirdi.value;
    const bas = gun || isoGun(gunEkle(-30));
    const bit = gun || isoGun();
    const alan = document.getElementById("satisAlani");
    const kap = document.getElementById("satislar");
    alan.hidden = false;
    yukleniyor(kap);
    document.getElementById("detayAlani").hidden = true;
    try {
        const liste = await api(`/api/satis?urun_id=${arananUrun.id}&baslangic=${bas}&bitis=${bit}`);
        document.getElementById("satisBaslik").textContent = (gun ? `${gunYaz(gun)} tarihinde` : "Son 30 günde")
            + ` bu ürünün satıldığı satışlar (${liste.length})`;
        if (!liste.length) {
            kap.innerHTML = `<div class="bos">Bu ürün için satış bulunamadı. Tarihi kontrol edin.</div>`;
            return;
        }
        kap.innerHTML = liste.map(s => `
            <button type="button" class="kart-secim" data-id="${s.id}" aria-pressed="false">
              <span class="satir arala" style="gap:6px"><span style="font-size:20px;font-weight:700">${esc(gun ? saatYaz(s.tarih) : tarihSaatYaz(s.tarih))}</span><span class="kucuk soluk">Satış #${s.id}</span></span>
              <span class="kucuk soluk">Toplam ${tl(s.toplam_tutar)} · ${ODEME[s.odeme_tipi] || esc(s.odeme_tipi)}</span>
            </button>`).join("");
        if (liste.length === 1) satisSec(liste[0].id);
    } catch (e) { kap.innerHTML = `<div class="bos">${esc(e.message)}</div>`; }
}

document.getElementById("satislar").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-id]");
    if (b) satisSec(+b.dataset.id);
});

async function satisSec(id) {
    document.querySelectorAll("#satislar button").forEach(b => b.setAttribute("aria-pressed", b.dataset.id === String(id)));
    satis = await api("/api/satis/" + id);
    secim.clear();
    const aranan = satis.kalemler.find(k => arananUrun && k.urun_id === arananUrun.id);
    if (aranan && aranan.iade_edilebilir > 0) secim.set(aranan.urun_id, 1);
    document.getElementById("detayBaslik").textContent = `Satış #${satis.id} ürünleri`;
    document.getElementById("detayAlt").textContent = `${gunYaz(satis.tarih)}, ${saatYaz(satis.tarih)} · ${ODEME[satis.odeme_tipi] || satis.odeme_tipi}`;
    document.getElementById("odemeNotu").textContent = satis.odeme_tipi === "kart"
        ? "Satış kartla yapıldığı için iade POS cihazından karta yapılır."
        : "Satış nakit yapıldığı için para nakit olarak iade edilir.";
    document.getElementById("detayAlani").hidden = false;
    kalemleriCiz();
}

function kalemleriCiz() {
    document.getElementById("kalemler").innerHTML = satis.kalemler.map(k => {
        const secili = secim.has(k.urun_id);
        const kalan = Number(k.iade_edilebilir);
        return `<tr class="${secili ? "secili" : ""}">
          <td><input type="checkbox" data-sec="${k.urun_id}" ${secili ? "checked" : ""} ${kalan <= 0 ? "disabled" : ""}
               aria-label="${esc(k.urun_adi)} iade edilsin" style="width:20px;height:20px;accent-color:var(--vurgu-koyu)"></td>
          <td><div class="urun-adi">${esc(urunAdi(k))}</div><div class="urun-alt">${tl(k.birim_fiyat)} / adet</div></td>
          <td class="sag">${k.satilan}</td>
          <td class="sag">${k.iade_edilen > 0 ? k.iade_edilen : "—"}</td>
          <td class="orta"><input class="sayi" type="number" min="1" max="${kalan}" value="${secim.get(k.urun_id) || 1}"
               data-adet="${k.urun_id}" ${secili ? "" : "disabled"} aria-label="${esc(k.urun_adi)} iade adedi"></td>
          <td class="sag" style="font-weight:700">${secili ? tl(k.birim_fiyat * secim.get(k.urun_id)) : "—"}</td>
        </tr>`;
    }).join("");
    let adet = 0, tutar = 0;
    for (const k of satis.kalemler) {
        if (secim.has(k.urun_id)) { adet += secim.get(k.urun_id); tutar += secim.get(k.urun_id) * Number(k.birim_fiyat); }
    }
    document.getElementById("iadeAdet").textContent = adet;
    document.getElementById("iadeTutar").textContent = tl(tutar);
    iadeBtn.disabled = adet === 0;
}

document.getElementById("kalemler").addEventListener("change", (e) => {
    const g = e.target;
    if (g.dataset.sec) {
        const id = +g.dataset.sec;
        if (g.checked) secim.set(id, 1); else secim.delete(id);
    }
    if (g.dataset.adet) {
        const id = +g.dataset.adet;
        const k = satis.kalemler.find(x => x.urun_id === id);
        secim.set(id, Math.min(Number(k.iade_edilebilir), Math.max(1, parseInt(g.value, 10) || 1)));
    }
    kalemleriCiz();
});

document.getElementById("durum").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-durum]");
    if (!b) return;
    durum = b.dataset.durum;
    document.querySelectorAll("#durum button").forEach(x => x.setAttribute("aria-pressed", x === b));
});

iadeBtn.addEventListener("click", () => butonIsle(iadeBtn, async () => {
    let toplam = 0;
    for (const [urunId, adet] of secim) {
        const cevap = await api(`/api/satis/${satis.id}/iade`, "POST", {
            urun_id: urunId,
            saglam_adet: durum === "saglam" ? adet : 0,
            kusurlu_adet: durum === "kusurlu" ? adet : 0,
        });
        toplam += Number(cevap.iade_tutari || 0);
    }
    bildir(`İade alındı: müşteriye ${tl(toplam)} ödenecek` + (durum === "kusurlu" ? " (ürünler fire olarak kaydedildi)" : ""), "basari", 7000);
    await satisSec(satis.id);
}));

tarihGirdi.addEventListener("change", satislariGetir);

(async () => {
    await sayfaHazirla("kasa");
    tarihGirdi.value = isoGun();
    tarihGirdi.max = isoGun();
    urunAramaBagla(document.getElementById("arama"), urunSecildi);
})();
