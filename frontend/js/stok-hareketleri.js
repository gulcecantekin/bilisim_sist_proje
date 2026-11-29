// Yönetici · Stok hareketleri: GET /api/stok/hareketler?urun_id=&tur=
let tur = "";
let urun = null;
const $ = id => document.getElementById(id);
// Stoğa giren hareketler +, çıkanlar −  (takım bozmada takımın kendisi 1 adet düşer)
const GIREN = new Set(["giris", "iade"]);
const RENK = { giris: "sari", iade: "sari", satis: "cizgi", fire: "kirmizi", takim_bozma: "cizgi" };

async function yukle() {
    const p = new URLSearchParams();
    if (tur) p.set("tur", tur);
    if (urun) p.set("urun_id", urun.id);
    yukleniyor($("liste"));
    const liste = await api("/api/stok/hareketler" + (p.toString() ? "?" + p : ""));
    $("liste").innerHTML = liste.map(h => {
        const giren = GIREN.has(h.tur);
        const iptal = !!h.iptal_tarihi;
        return `<tr class="${iptal ? "soluk-satir" : ""}">
          <td class="urun-alt" style="white-space:nowrap">${esc(tarihSaatYaz(h.tarih))}</td>
          <td><div class="urun-adi">${esc(h.urun_adi)}</div><div class="urun-alt">${esc(h.marka_adi || "")}</div></td>
          <td><span class="pill ${RENK[h.tur] || "cizgi"}">${esc(HAREKET_TURLERI[h.tur] || h.tur)}</span>
              ${h.fire_nedeni && h.tur === "fire" ? `<div class="urun-alt">${esc(FIRE_NEDENLERI[h.fire_nedeni] || h.fire_nedeni)}</div>` : ""}</td>
          <td class="sag" style="font-weight:700;${giren ? "color:var(--vurgu-koyu)" : ""}">${giren ? "+" : "−"}${h.miktar}</td>
          <td class="urun-alt">${esc(h.aciklama || "")}${iptal ? " · <b>geri alındı</b>" : ""}</td>
        </tr>`;
    }).join("");
    $("listeBilgi").hidden = liste.length > 0;
    $("listeBilgi").textContent = "Bu filtrede hareket yok.";
}

function urunSec(u) {
    urun = u;
    $("arama").placeholder = `Seçili: ${urunAdi(u)}`;
    $("urunTemizle").hidden = false;
    yukle().catch(e => bildir(e.message, "hata"));
}
$("urunTemizle").addEventListener("click", () => {
    urun = null;
    $("arama").placeholder = "Tek bir ürünün hareketleri için ürün arayın…";
    $("urunTemizle").hidden = true;
    yukle().catch(e => bildir(e.message, "hata"));
});

(async () => {
    await sayfaHazirla("yonetici");
    urunAramaBagla($("arama"), urunSec);
    cipCiz($("filtre"), [["", "Tümü"], ["giris", "Stok girişi"], ["satis", "Satış"], ["iade", "İade"], ["fire", "Fire"], ["takim_bozma", "Takım bozma"]],
        tur, d => { tur = d; yukle().catch(e => bildir(e.message, "hata")); });
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
