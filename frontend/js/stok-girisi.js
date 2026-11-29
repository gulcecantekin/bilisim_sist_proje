// Stok girişi (mal kabul): POST /api/stok/mal-kabul
// Açık siparişler GET /api/siparisler/acik ile gelir; seçilirse kalemleri listeye eklenir.
const liste = new Map();          // urun_id -> { urun, adet, kirik }
let acikSiparisler = [];

const govde = document.getElementById("liste");
const kaydetBtn = document.getElementById("kaydet");
const siparisSec = document.getElementById("siparis");

function ekle(urun, adet = 1) {
    const k = liste.get(urun.id);
    if (k) k.adet += adet;
    else liste.set(urun.id, { urun, adet, kirik: 0 });
    ciz();
}

function ciz() {
    const kalemler = [...liste.values()];
    govde.innerHTML = kalemler.map(({ urun, adet, kirik }) => `
        <tr>
          <td><div class="urun-adi">${esc(urunAdi(urun))}</div><div class="urun-alt">${esc(urunAlt(urun))}</div></td>
          <td class="sag"><span class="${urun.stok_miktari <= (urun.kritik_stok_seviyesi ?? 2) ? "kirmizi" : ""}" style="font-weight:600">${urun.stok_miktari}</span></td>
          <td class="orta"><input class="sayi" type="number" min="0" value="${adet}" data-alan="adet" data-id="${urun.id}" aria-label="${esc(urun.urun_adi)} sağlam gelen adet"></td>
          <td class="orta"><input class="sayi" type="number" min="0" value="${kirik}" data-alan="kirik" data-id="${urun.id}" aria-label="${esc(urun.urun_adi)} kırık gelen adet"></td>
          <td class="sag" style="font-weight:700">${urun.stok_miktari + adet}</td>
          <td class="sag"><button type="button" class="ikon-btn" data-sil="${urun.id}" aria-label="Listeden çıkar">×</button></td>
        </tr>`).join("");
    document.getElementById("listeBos").hidden = kalemler.length > 0;
    document.getElementById("cesit").textContent = kalemler.length;
    document.getElementById("saglamToplam").textContent = kalemler.reduce((t, k) => t + k.adet, 0);
    document.getElementById("kirikToplam").textContent = kalemler.reduce((t, k) => t + k.kirik, 0);
    kaydetBtn.disabled = !kalemler.some(k => k.adet + k.kirik > 0);
}

govde.addEventListener("change", (e) => {
    const g = e.target;
    if (!g.dataset.alan) return;
    const k = liste.get(+g.dataset.id);
    const deger = Math.max(0, parseInt(g.value, 10) || 0);
    k[g.dataset.alan] = deger;
    ciz();
});
govde.addEventListener("click", (e) => {
    const b = e.target.closest("button[data-sil]");
    if (b) { liste.delete(+b.dataset.sil); ciz(); }
});

siparisSec.addEventListener("change", () => {
    liste.clear();
    const s = acikSiparisler.find(x => String(x.id) === siparisSec.value);
    if (s) {
        for (const k of s.kalemler) {
            const kalan = Math.max(0, k.adet - (k.gelen_adet || 0));
            liste.set(k.urun_id, {
                urun: { id: k.urun_id, urun_adi: k.urun_adi, varyant: k.varyant, marka_adi: k.marka_adi, barkod: k.barkod, stok_miktari: k.stok_miktari },
                adet: kalan || k.adet, kirik: 0,
            });
        }
    }
    ciz();
});

kaydetBtn.addEventListener("click", () => butonIsle(kaydetBtn, async () => {
    const kalemler = [...liste.values()].filter(k => k.adet + k.kirik > 0)
        .map(k => ({ urun_id: k.urun.id, adet: k.adet, kirik_adet: k.kirik }));
    const siparisId = siparisSec.value ? Number(siparisSec.value) : null;
    const cevap = await api("/api/stok/mal-kabul", "POST", { siparis_id: siparisId, kalemler });
    liste.clear();
    ciz();
    sonucGoster(cevap);
    bildir("Stok girişi kaydedildi", "basari");
    await siparisleriYukle();
}));

function sonucGoster(cevap) {
    const alan = document.getElementById("sonuc");
    const bekleyen = cevap.bekleyen_musteriler || [];
    const eksik = cevap.eksik_gelenler || [];
    let html = "";
    if (bekleyen.length) {
        html += `<div class="kart yigin" style="background:var(--zemin-acik);border:0">
            <span><b>${bekleyen.length} müşteri</b> gelen ürünleri bekliyor. Haber verilecekler listesine eklendiler.</span>
            <a href="/talepler.html" style="font-weight:600;color:var(--vurgu-koyu)">Müşteri taleplerine git →</a></div>`;
    }
    if (eksik.length) {
        html += `<div class="kart yigin"><h2>Siparişten eksik gelenler</h2>
            ${eksik.map(e => `<div class="ozet-satir"><span>${esc(urunAdi(e))}</span><b>${e.gelen_adet} / ${e.adet}</b></div>`).join("")}</div>`;
    }
    alan.innerHTML = html;
    alan.hidden = !html;
}

async function siparisleriYukle() {
    try {
        acikSiparisler = await api("/api/siparisler/acik");
    } catch (e) { acikSiparisler = []; }
    siparisSec.innerHTML = `<option value="">Siparişsiz giriş</option>` + acikSiparisler.map(s =>
        `<option value="${s.id}">Sipariş #${s.id} · ${esc(kisaGun(s.verilme_tarihi))} · ${s.kalemler.length} ürün${s.gecikti ? " · gecikti" : ""}</option>`).join("");
}

(async () => {
    await sayfaHazirla("kasa");
    document.getElementById("bugun").textContent = gunYaz(new Date());
    urunAramaBagla(document.getElementById("arama"), u => ekle(u));
    await siparisleriYukle();
    ciz();
})();
