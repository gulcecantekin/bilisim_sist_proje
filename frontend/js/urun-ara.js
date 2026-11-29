// Ürün ara / stok: GET /api/urunler (tümü bir kez yüklenir, arama tarayıcıda yapılır).
// Detayda stok kritikse: açık sipariş (GET /api/siparisler/acik) ve bekleyen talep (GET /api/talepler?durum=bekliyor).
let urunler = [];
let filtre = "hepsi";
let seciliId = null;
let acikSiparisler = null, bekleyenTalepler = null;     // ilk ihtiyaçta yüklenir

const kritikMi = u => u.stok_miktari > 0 && u.stok_miktari <= u.kritik_stok_seviyesi;
const kucuk = s => String(s || "").toLocaleLowerCase("tr");

function stokEtiketi(u) {
    if (u.stok_miktari <= 0) return `<span class="pill kirmizi">Yok</span>`;
    if (kritikMi(u)) return `<span class="pill cizgi-kirmizi">${u.stok_miktari} adet</span>`;
    return `<span style="font-weight:600">${u.stok_miktari} adet</span>`;
}

function listeyiCiz() {
    const aranan = kucuk(document.getElementById("arama").value.trim());
    const gorunen = urunler.filter(u =>
        (filtre === "hepsi" || (filtre === "kritik" && kritikMi(u)) || (filtre === "yok" && u.stok_miktari <= 0)) &&
        (!aranan || kucuk(u.urun_adi).includes(aranan) || kucuk(u.marka_adi).includes(aranan) ||
         kucuk(u.varyant).includes(aranan) || kucuk(u.barkod).includes(aranan)));
    const gosterilen = gorunen.slice(0, 100);
    document.getElementById("liste").innerHTML = gosterilen.map(u => `
        <tr class="${u.id === seciliId ? "secili" : ""}">
          <td><button type="button" class="satir-btn" data-id="${u.id}">
              <div class="urun-adi">${esc(urunAdi(u))}</div><div class="urun-alt">${esc(urunAlt(u))}</div></button></td>
          <td class="sag fiyat" style="white-space:nowrap">${tl(u.satis_fiyati)}</td>
          <td class="sag">${stokEtiketi(u)}</td>
        </tr>`).join("");
    const bilgi = document.getElementById("listeBilgi");
    bilgi.hidden = gosterilen.length > 0 && gorunen.length <= 100;
    bilgi.textContent = !gorunen.length ? "Ürün bulunamadı." : `${gorunen.length} üründen ilk 100 tanesi gösteriliyor. Aramayı daraltın.`;
    // filtre sayaçları
    cipCiz(document.getElementById("filtre"), [
        ["hepsi", `Tümü (${urunler.length})`],
        ["kritik", `Kritik stok (${urunler.filter(kritikMi).length})`],
        ["yok", `Stokta yok (${urunler.filter(u => u.stok_miktari <= 0).length})`],
    ], filtre, d => { filtre = d; listeyiCiz(); });
}

async function detayGoster(id) {
    seciliId = id;
    listeyiCiz();
    const u = urunler.find(x => x.id === id);
    const detay = document.getElementById("detay");
    const azMi = u.stok_miktari <= u.kritik_stok_seviyesi;
    detay.innerHTML = `
        <div><span class="kucuk soluk">${esc(urunAlt(u))}</span>
            <h2 style="font-size:20px;margin-top:4px">${esc(u.urun_adi)}</h2>
            <span class="soluk">${esc(u.varyant || "")}</span></div>
        <div class="form-izgara">
            <div class="bilgi"><div class="kucuk soluk">Satış fiyatı</div><div class="fiyat" style="font-size:22px">${tl(u.satis_fiyati)}</div></div>
            <div class="bilgi"><div class="kucuk soluk">Stok</div><div style="font-size:22px;font-weight:700" class="${azMi ? "kirmizi" : ""}">${u.stok_miktari <= 0 ? "Yok" : u.stok_miktari + " adet"}</div></div>
        </div>
        ${u.kategori_adi ? `<div class="ozet-satir"><span class="soluk">Kategori</span><b>${esc(u.kategori_adi)}</b></div>` : ""}
        <div id="detayEk" class="yigin" style="gap:10px"></div>`;
    if (!azMi) return;
    const ek = document.getElementById("detayEk");
    ek.innerHTML = `<div class="bos">Sipariş bilgisi yükleniyor…</div>`;
    try {
        if (!acikSiparisler) acikSiparisler = await api("/api/siparisler/acik");
        if (!bekleyenTalepler) bekleyenTalepler = await api("/api/talepler?durum=bekliyor");
    } catch (e) { acikSiparisler = acikSiparisler || []; bekleyenTalepler = bekleyenTalepler || []; }
    const siparis = acikSiparisler.find(s => s.kalemler.some(k => k.urun_id === u.id));
    const talepSayisi = bekleyenTalepler.filter(t => t.urun_id === u.id).length;
    ek.innerHTML = `
        <div class="ozet-satir"><span class="soluk">Sipariş durumu</span>
            <b>${siparis ? `Verildi, ${esc(kisaGun(siparis.verilme_tarihi))}${siparis.gecikti ? " (gecikti)" : ""}` : "Henüz verilmedi"}</b></div>
        <div class="ozet-satir"><span class="soluk">Bekleyen müşteri talebi</span><b>${talepSayisi ? talepSayisi + " kişi" : "Yok"}</b></div>
        <div style="padding-top:14px;border-top:1px solid var(--kenarlik)" class="yigin">
            <span class="kucuk soluk">Müşteri ürün gelince haber almak istiyorsa talebini alın.</span>
            <a class="btn buyuk tam" href="/talepler.html?urun_id=${u.id}">Bu ürün için talep oluştur</a>
        </div>`;
}

document.getElementById("liste").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-id]");
    if (b) detayGoster(+b.dataset.id);
});
document.getElementById("arama").addEventListener("input", listeyiCiz);
document.getElementById("arama").addEventListener("keydown", (e) => {
    if (e.key !== "Enter") return;
    const metin = e.target.value.trim();
    const tam = urunler.find(u => u.barkod === metin);   // barkod okutulduysa doğrudan aç
    if (tam) detayGoster(tam.id);
});

(async () => {
    await sayfaHazirla("kasa");
    const bilgi = document.getElementById("listeBilgi");
    bilgi.textContent = "Ürünler yükleniyor…";
    bilgi.hidden = false;
    try {
        urunler = await api("/api/urunler");
    } catch (e) { bildir(e.message, "hata"); }
    listeyiCiz();
})();
