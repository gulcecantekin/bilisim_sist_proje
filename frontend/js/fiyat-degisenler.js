// Fiyatı değişenler (raf etiketi listesi):
//   GET /api/fiyat-degisiklikleri (bugün) | ?tarih=YYYY-MM-DD (dün) | ?bekleyen=1 (etiketi bekleyenler)
//   Kutucuk: PUT /api/fiyat-degisiklikleri/{id}/etiket  {"etiket_degisti": true|false}
let filtre = "bugun";
let kayitlar = [];

async function yukle() {
    const adres = filtre === "bekleyen" ? "/api/fiyat-degisiklikleri?bekleyen=1"
        : filtre === "dun" ? "/api/fiyat-degisiklikleri?tarih=" + isoGun(gunEkle(-1))
        : "/api/fiyat-degisiklikleri";
    kayitlar = await api(adres);
    ciz();
}

function ciz() {
    const tamam = kayitlar.filter(k => k.etiket_degisti).length;
    document.getElementById("sayac").textContent = `${tamam} / ${kayitlar.length} ürün`;
    document.getElementById("cubuk").style.width = kayitlar.length ? (tamam / kayitlar.length * 100) + "%" : "0";
    document.getElementById("liste").innerHTML = kayitlar.map(k => {
        const fark = Number(k.yeni_fiyat) - Number(k.eski_fiyat);
        return `<tr class="${k.etiket_degisti ? "secili" : ""}">
          <td><div class="urun-adi">${esc(urunAdi(k))}</div><div class="urun-alt">${esc([k.marka, k.kategori, k.barkod].filter(Boolean).join(" · "))}</div></td>
          <td class="sag soluk" style="text-decoration:line-through">${tl(k.eski_fiyat)}</td>
          <td class="sag fiyat" style="font-size:17px">${tl(k.yeni_fiyat)}</td>
          <td class="sag" style="font-weight:600;white-space:nowrap">${fark > 0 ? "+" : "−"}${tl(Math.abs(fark))}</td>
          <td class="kucuk soluk">${esc(tarihSaatYaz(k.tarih))}</td>
          <td class="orta"><input type="checkbox" data-id="${k.id}" ${k.etiket_degisti ? "checked" : ""}
              aria-label="${esc(k.urun_adi)} etiketi yenilendi" style="width:24px;height:24px;accent-color:var(--vurgu-koyu);cursor:pointer"></td>
        </tr>`;
    }).join("");
    const bilgi = document.getElementById("listeBilgi");
    bilgi.hidden = kayitlar.length > 0;
    bilgi.textContent = filtre === "bekleyen" ? "Etiketi yenilenmeyi bekleyen ürün yok." : "Bu gün fiyatı değişen ürün yok.";
}

document.getElementById("liste").addEventListener("change", async (e) => {
    const kutu = e.target;
    if (!kutu.dataset.id) return;
    kutu.disabled = true;
    try {
        await api(`/api/fiyat-degisiklikleri/${kutu.dataset.id}/etiket`, "PUT", { etiket_degisti: kutu.checked });
        const k = kayitlar.find(x => String(x.id) === kutu.dataset.id);
        k.etiket_degisti = kutu.checked ? 1 : 0;
        ciz();
    } catch (err) {
        kutu.checked = !kutu.checked;
        kutu.disabled = false;
        bildir(err.message, "hata");
    }
});

(async () => {
    const ben = await api("/api/auth/ben");
    menuCiz(ben.rol === "yonetici" ? "yonetici" : "kasa", ben);
    cipCiz(document.getElementById("filtre"), [["bugun", "Bugün"], ["dun", "Dün"], ["bekleyen", "Etiketi bekleyenler"]],
        filtre, d => { filtre = d; yukle().catch(e => bildir(e.message, "hata")); });
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
