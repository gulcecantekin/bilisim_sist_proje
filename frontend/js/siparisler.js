// Yönetici · Siparişler:
//   öneri GET /api/siparisler/oneri, oluştur POST /api/siparisler, ver POST /api/siparisler/{id}/ver,
//   liste GET /api/siparisler, detay GET /api/siparisler/{id}, taslak sil DELETE /api/siparisler/{id}
let oneriler = [];
const kapali = new Set();                       // seçimi kaldırılan urun_id'ler
const adetler = new Map();                      // urun_id -> girilen adet
let filtre = "hepsi";
const $ = id => document.getElementById(id);

async function oneriYukle() {
    const veri = await api("/api/siparisler/oneri");
    oneriler = veri.urunler;
    $("tedarikBilgi").textContent = `Önerilen adet: hedef stok − mevcut − yoldaki · ortalama tedarik süresi ${veri.ortalama_tedarik_gun} gün`;
    kapali.clear();
    adetler.clear();
    oneriCiz();
}

function oneriCiz() {
    $("uyari").hidden = oneriler.length === 0;
    $("uyari").innerHTML = `<b>${oneriler.length} ürün</b> kritik stokta ve henüz sipariş verilmedi.`;
    $("oneri").innerHTML = oneriler.length ? oneriler.map(u => {
        const acik = !kapali.has(u.urun_id);
        return `<tr class="${acik ? "" : "soluk-satir"}">
          <td><input type="checkbox" data-sec="${u.urun_id}" ${acik ? "checked" : ""} aria-label="${esc(u.urun_adi)} siparişe eklensin" style="width:20px;height:20px;accent-color:var(--vurgu-koyu)"></td>
          <td><div class="urun-adi">${esc(urunAdi(u))}</div><div class="urun-alt">${esc([u.marka, u.barkod].filter(Boolean).join(" · "))}</div></td>
          <td class="sag"><span class="pill ${u.stok_miktari <= 0 ? "kirmizi" : "cizgi-kirmizi"}">${u.stok_miktari <= 0 ? "Yok" : u.stok_miktari}</span></td>
          <td class="sag">${u.hedef_stok}</td>
          <td class="sag">${u.yoldaki_adet || "—"}</td>
          <td class="orta"><input class="sayi" type="number" min="1" value="${adetler.get(u.urun_id) ?? u.onerilen_adet}" data-adet="${u.urun_id}" aria-label="${esc(u.urun_adi)} sipariş adedi" ${acik ? "" : "disabled"}></td>
          <td class="urun-alt">${Number(u.bekleyen_talep) > 0 ? u.bekleyen_talep + " adet" : "—"}</td>
        </tr>`;
    }).join("") : `<tr><td colspan="7" class="bos">Kritik stokta, siparişte olmayan ürün yok.</td></tr>`;
    const secilen = oneriler.filter(u => !kapali.has(u.urun_id)).length;
    $("seciliSayi").textContent = `${secilen} ürün`;
    $("taslakBtn").disabled = $("verBtn").disabled = secilen === 0;
}

$("oneri").addEventListener("change", (e) => {
    const g = e.target;
    if (g.dataset.sec) { const id = +g.dataset.sec; if (g.checked) kapali.delete(id); else kapali.add(id); oneriCiz(); }
    if (g.dataset.adet) adetler.set(+g.dataset.adet, Math.max(1, parseInt(g.value, 10) || 1));
});

function secilenKalemler() {
    return oneriler.filter(u => !kapali.has(u.urun_id))
        .map(u => ({ urun_id: u.urun_id, adet: adetler.get(u.urun_id) ?? u.onerilen_adet }));
}

async function siparisOlustur() {
    const c = await api("/api/siparisler", "POST", { kalemler: secilenKalemler() });
    return c.id;
}

$("taslakBtn").addEventListener("click", (e) => butonIsle(e.target, async () => {
    const id = await siparisOlustur();
    bildir(`Sipariş #${id} taslak olarak kaydedildi`, "basari");
    await Promise.all([oneriYukle(), listeYukle()]);
}));

$("verBtn").addEventListener("click", (e) => butonIsle(e.target, async () => {
    const id = await siparisOlustur();
    await siparisiVer(id);
    await Promise.all([oneriYukle(), listeYukle()]);
}));

async function siparisiVer(id) {
    const c = await api(`/api/siparisler/${id}/ver`, "POST");
    $("metin").value = c.siparis_metni;
    $("whatsappBtn").hidden = !c.whatsapp_link;
    if (c.whatsapp_link) $("whatsappBtn").href = c.whatsapp_link;
    $("metinKart").hidden = false;
    $("metinKart").scrollIntoView({ behavior: "smooth", block: "nearest" });
    bildir(`Sipariş #${id} verildi olarak işaretlendi`, "basari");
}

$("kopyalaBtn").addEventListener("click", async () => {
    try { await navigator.clipboard.writeText($("metin").value); bildir("Metin kopyalandı", "basari"); }
    catch { $("metin").select(); bildir("Metni seçtim, Ctrl+C ile kopyalayabilirsiniz"); }
});

function durumEtiketi(s) {
    if (s.durum === "taslak") return `<span class="pill cizgi">Taslak</span>`;
    if (s.durum === "teslim_alindi") return `<span class="pill cizgi" style="color:var(--metin-ikincil)">Teslim alındı · ${esc(kisaGun(s.teslim_tarihi))}</span>`;
    const gun = Math.max(0, Math.floor((Date.now() - tarihOku(s.verilme_tarihi)) / 86400000));
    return s.gecikti ? `<span class="pill kirmizi">Bekleniyor · ${gun} gün (gecikti)</span>` : `<span class="pill sari">Bekleniyor · ${gun} gün</span>`;
}

async function listeYukle() {
    const durum = filtre === "hepsi" ? "" : "?durum=" + filtre;
    const liste = await api("/api/siparisler" + durum);
    $("siparisler").innerHTML = liste.length ? liste.map(s => `
        <div class="liste-oge" data-kart="${s.id}">
          <span><b>Sipariş #${s.id}</b> · ${esc(gunYaz(s.verilme_tarihi || s.olusturma_tarihi))}<br>
            <span class="kucuk soluk">${s.kalem_sayisi} ürün${s.aciklama ? " · " + esc(s.aciklama) : ""}</span></span>
          <span class="satir" style="gap:8px">${durumEtiketi(s)}
            <button type="button" class="btn kucuk ikincil" data-detay="${s.id}">Ürünler</button>
            ${s.durum === "taslak" ? `<button type="button" class="btn kucuk" data-ver="${s.id}">Gönder</button>
               <button type="button" class="btn kucuk ikincil" data-sil="${s.id}">Sil</button>` : ""}</span>
          <div data-detayalani="${s.id}" style="flex-basis:100%" hidden></div>
        </div>`).join("") : `<div class="bos">Bu durumda sipariş yok.</div>`;
}

$("siparisler").addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    if (b.dataset.detay) return detayAcKapa(b.dataset.detay);
    butonIsle(b, async () => {
        if (b.dataset.ver) { await siparisiVer(b.dataset.ver); await Promise.all([oneriYukle(), listeYukle()]); }
        if (b.dataset.sil) {
            if (!confirm(`Taslak sipariş #${b.dataset.sil} silinsin mi?`)) return;
            await api("/api/siparisler/" + b.dataset.sil, "DELETE");
            bildir("Taslak silindi", "basari");
            await Promise.all([oneriYukle(), listeYukle()]);
        }
    });
});

async function detayAcKapa(id) {
    const alan = document.querySelector(`[data-detayalani="${id}"]`);
    if (!alan.hidden) { alan.hidden = true; return; }
    alan.hidden = false;
    yukleniyor(alan);
    try {
        const s = await api("/api/siparisler/" + id);
        alan.innerHTML = `<table class="tablo" style="margin-top:8px"><thead><tr><th>Ürün</th><th class="sag">Sipariş</th><th class="sag">Gelen</th><th class="sag">Şu anki stok</th></tr></thead><tbody>
            ${s.kalemler.map(k => `<tr><td>${esc(urunAdi(k))} <span class="urun-alt">· ${esc(k.marka_adi)}</span></td><td class="sag">${k.adet}</td>
              <td class="sag ${s.durum === "teslim_alindi" && k.gelen_adet < k.adet ? "kirmizi" : ""}">${s.durum === "teslim_alindi" ? k.gelen_adet : "—"}</td><td class="sag">${k.stok_miktari}</td></tr>`).join("")}
            </tbody></table>`;
    } catch (err) { alan.innerHTML = `<div class="bos">${esc(err.message)}</div>`; }
}

(async () => {
    await sayfaHazirla("yonetici");
    cipCiz($("filtre"), [["hepsi", "Tümü"], ["taslak", "Taslak"], ["verildi", "Bekleniyor"], ["teslim_alindi", "Teslim alındı"]],
        filtre, d => { filtre = d; listeYukle().catch(e => bildir(e.message, "hata")); });
    const s = await Promise.allSettled([oneriYukle(), listeYukle()]);
    s.filter(x => x.status === "rejected").forEach(x => bildir(x.reason.message, "hata"));
})();
