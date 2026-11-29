// Yönetici · Fire raporu: GET /api/kds/fire-raporu?gun=&iptal_dahil=1, geri al POST /api/stok/fire/{id}/geri-al
let gun = 30;
const $ = id => document.getElementById(id);
const NEDEN_RENK = { rafta_kirildi: "cizgi", kusurlu_iade: "sari", nakliye_hasari: "sari", takim_bozma: "sari", diger: "cizgi" };

async function yukle() {
    const veri = await api(`/api/kds/fire-raporu?gun=${gun}&iptal_dahil=1`);
    const aktif = veri.kayitlar.filter(k => !k.iptal_tarihi);
    const kayip = aktif.reduce((t, k) => t + Number(k.kayip_tl || 0), 0);
    const adet = aktif.reduce((t, k) => t + Number(k.miktar || 0), 0);
    const takim = aktif.filter(k => k.fire_nedeni === "takim_bozma").length;
    $("kpi").innerHTML = `
        <div class="ozet-kart"><span class="etiket">Fire adedi</span><span class="deger" style="font-size:24px">${adet} adet</span><span class="not">${aktif.length} kayıt</span></div>
        <div class="ozet-kart"><span class="etiket">Fire maliyeti</span><span class="deger kirmizi" style="font-size:24px">${tl(kayip)}</span><span class="not">Alış fiyatıyla</span></div>
        <div class="ozet-kart"><span class="etiket">Takım bozma</span><span class="deger" style="font-size:24px">${takim}</span><span class="not">Sadece kırık parçalar fire sayıldı</span></div>`;

    const nedenler = Object.entries(veri.nedene_gore_kayip_tl).sort((a, b) => b[1] - a[1]);
    const enCok = Math.max(1, ...nedenler.map(n => n[1]));
    $("nedenler").innerHTML = nedenler.length ? nedenler.map(([n, tutar]) => `
        <div class="yigin" style="gap:5px">
          <div class="ozet-satir"><span>${esc(FIRE_NEDENLERI[n] || n)}</span><b>${tl(tutar)}</b></div>
          <div class="cubuk-iz"><div style="width:${Math.round(tutar / enCok * 100)}%"></div></div>
        </div>`).join("") : `<div class="bos">Bu dönemde fire yok.</div>`;

    $("liste").innerHTML = veri.kayitlar.map(k => {
        const iptal = !!k.iptal_tarihi;
        return `<tr class="${iptal ? "soluk-satir" : ""}">
          <td class="urun-alt" style="white-space:nowrap">${esc(tarihSaatYaz(k.tarih))}</td>
          <td><div class="urun-adi">${esc(urunAdi(k))} · ${k.miktar} adet</div><div class="urun-alt">${esc(iptal ? "Geri alındı, stoğa eklendi" : (k.aciklama || ""))}</div></td>
          <td><span class="pill ${NEDEN_RENK[k.fire_nedeni] || "cizgi"}">${esc(FIRE_NEDENLERI[k.fire_nedeni] || k.fire_nedeni)}</span></td>
          <td class="sag" style="font-weight:600">${iptal ? "—" : tl(k.kayip_tl)}</td>
          <td class="sag">${!iptal && Number(k.geri_alinabilir) ? `<button type="button" class="btn kucuk ikincil" data-geri="${k.id}">Geri al</button>` : ""}</td>
        </tr>`;
    }).join("");
    $("listeBilgi").hidden = veri.kayitlar.length > 0;
    $("listeBilgi").textContent = "Bu dönemde fire kaydı yok.";
}

$("liste").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-geri]");
    if (!b) return;
    butonIsle(b, async () => {
        if (!confirm("Bu fire geri alınsın mı? Adet stoğa geri eklenir.")) return;
        const c = await api(`/api/stok/fire/${b.dataset.geri}/geri-al`, "POST");
        bildir(`Fire geri alındı, ${c.stoga_eklenen} adet stoğa eklendi`, "basari");
        await yukle();
    });
});

(async () => {
    await sayfaHazirla("yonetici");
    cipCiz($("filtre"), [["7", "Son 7 gün"], ["30", "Son 30 gün"], ["90", "Son 90 gün"]], String(gun),
        d => { gun = +d; yukle().catch(e => bildir(e.message, "hata")); });
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
