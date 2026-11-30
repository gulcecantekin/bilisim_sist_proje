// Fire bildir: "Ürün kırıldı" -> POST /api/stok/fire
//              "Takım bozuldu" -> POST /api/stok/takim-boz (küçük takım) veya /api/stok/takim-parcala (tek tek)
let tur = "urun";                 // urun | takim
let sekil = "tekli";              // küçük takım seçeneği kaldırıldı, hep tek tek
let urun = null;
const urunFormu = document.getElementById("urunFormu");
const takimFormu = document.getElementById("takimFormu");
const OTURUM_ANAHTARI = "fireBildirimleri";

function turSec(yeni) {
    tur = yeni;
    document.querySelectorAll("#tur button").forEach(b => b.setAttribute("aria-pressed", b.dataset.tur === tur));
    urunFormu.hidden = tur !== "urun";
    takimFormu.hidden = tur !== "takim";
    document.getElementById("aramaEtiket").textContent = tur === "urun" ? "Ürün (barkod veya ad)" : "Bozulan takım (barkod veya ad)";
    if (urun) urunGoster();
    butonlariAyarla();
}

function urunSecildi(u) {
    urun = u;
    urunGoster();
    butonlariAyarla();
}

function urunGoster() {
    const kutu = document.getElementById("seciliUrun");
    const paket = Number(urun.paket_adedi || 1);
    kutu.innerHTML = `<div class="satir arala">
        <span><b>${esc(urunAdi(urun))}</b><br><span class="kucuk soluk">${esc(urunAlt(urun))}</span></span>
        <span style="white-space:nowrap">Stokta: <b>${urun.stok_miktari}</b>${tur === "takim" ? `<br><span class="kucuk soluk">Takımda ${paket} parça</span>` : ""}</span></div>`;
    kutu.hidden = false;
    if (tur === "takim") {
        if (paket <= 1) bildir("Bu ürün tek parça görünüyor. Takım bozma için paket adedi 1'den büyük olmalı.", "hata", 6000);
        kalanHesapla();
    }
}

function kalanHesapla() {
    if (!urun) return;
    const paket = Number(urun.paket_adedi || 1);
    const kirik = Math.max(1, parseInt(document.getElementById("kirik").value, 10) || 1);
    const kalan = Math.max(0, paket - kirik);
    document.getElementById("kalanParca").value = kalan;
    if (!document.getElementById("yeniVaryant").value) document.getElementById("yeniVaryant").placeholder = `ör. ${kalan}'li`;
    if (!document.getElementById("p1Adet").value) document.getElementById("p1Adet").value = kalan || "";
}

function butonlariAyarla() {
    urunFormu.querySelector("button[type=submit]").disabled = !urun;
    takimFormu.querySelector("button[type=submit]").disabled = !urun;
}

document.getElementById("tur").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-tur]");
    if (b) turSec(b.dataset.tur);
});
document.getElementById("kalanSekli").addEventListener("click", (e) => {
    const b = e.target.closest("button[data-sekil]");
    if (!b) return;
    sekil = b.dataset.sekil;
    document.querySelectorAll("#kalanSekli button").forEach(x => x.setAttribute("aria-pressed", x === b));
    document.getElementById("kucukAlanlar").hidden = sekil !== "kucuk";
    document.getElementById("tekliAlanlar").hidden = sekil !== "tekli";
});
document.getElementById("kirik").addEventListener("input", kalanHesapla);

const sayiVeyaBos = id => { const v = document.getElementById(id).value; return v === "" ? null : Number(v); };
const tamSayi = id => parseInt(document.getElementById(id).value, 10) || 0;

urunFormu.addEventListener("submit", (e) => {
    e.preventDefault();
    const buton = urunFormu.querySelector("button[type=submit]");
    butonIsle(buton, async () => {
        const adet = tamSayi("adet");
        if (adet < 1) throw new Error("Adet en az 1 olmalı");
        if (adet > urun.stok_miktari) throw new Error(`Stokta sadece ${urun.stok_miktari} adet var`);
        const neden = document.getElementById("neden").value;
        await api("/api/stok/fire", "POST", {
            urun_id: urun.id, adet, fire_nedeni: neden, aciklama: document.getElementById("aciklama").value.trim() || null,
        });
        kaydaEkle(`${urunAdi(urun)} · ${adet} adet`, FIRE_NEDENLERI[neden]);
        bildir(`${adet} adet fire kaydedildi, stoktan düşüldü`, "basari");
        sifirla();
    });
});

takimFormu.addEventListener("submit", (e) => {
    e.preventDefault();
    const buton = takimFormu.querySelector("button[type=submit]");
    butonIsle(buton, async () => {
        const neden = document.getElementById("takimNeden").value;
        const aciklama = document.getElementById("takimAciklama").value.trim() || null;
        let cevap, ozet;
        if (sekil === "kucuk") {
            const kalan = tamSayi("kalanParca");
            cevap = await api("/api/stok/takim-boz", "POST", {
                urun_id: urun.id, kalan_parca: kalan,
                yeni_varyant: document.getElementById("yeniVaryant").value.trim() || null,
                satis_fiyati: sayiVeyaBos("kucukFiyat"), fire_nedeni: neden, aciklama,
            });
            ozet = kalan > 0 ? `Kalan ${kalan} parça küçük takım olarak stoğa eklendi` +
                (cevap.kalan_takim_satis_fiyati ? ` (${tl(cevap.kalan_takim_satis_fiyati)})` : "") : "Takımın tamamı fire sayıldı";
        } else {
            const p1Adet = tamSayi("p1Adet"), p2Adet = tamSayi("p2Adet");
            if (p1Adet < 1) throw new Error("En az bir parça adedi girin");
            if (!document.getElementById("p1Adi").value.trim()) throw new Error("Parça adını yazın");
            cevap = await api("/api/stok/takim-parcala", "POST", {
                urun_id: urun.id,
                parca1_adi: document.getElementById("p1Adi").value.trim(), parca1_adet: p1Adet, parca1_fiyat: sayiVeyaBos("p1Fiyat"),
                parca2_adi: document.getElementById("p2Adi").value.trim() || null, parca2_adet: p2Adet, parca2_fiyat: sayiVeyaBos("p2Fiyat"),
                fire_nedeni: neden, aciklama,
            });
            ozet = `${p1Adet + p2Adet} parça tekli olarak stoğa eklendi`;
        }
        kaydaEkle(`${urunAdi(urun)} (takım bozuldu)`, ozet);
        bildir("Takım bozma kaydedildi. " + ozet, "basari", 7000);
        sifirla();
    });
});

function sifirla() {
    urun = null;
    document.getElementById("seciliUrun").hidden = true;
    urunFormu.reset();
    takimFormu.reset();
    document.getElementById("adet").value = 1;
    document.getElementById("kirik").value = 1;
    butonlariAyarla();
}

// Bu oturumda yapılan bildirimler (sayfa yenilense de kaybolmasın diye sessionStorage)
function kayitlar() { try { return JSON.parse(sessionStorage.getItem(OTURUM_ANAHTARI)) || []; } catch { return []; } }
function kaydaEkle(baslik, detay) {
    const liste = [{ baslik, detay, saat: saatYaz(new Date()) }, ...kayitlar()].slice(0, 20);
    try { sessionStorage.setItem(OTURUM_ANAHTARI, JSON.stringify(liste)); } catch { /* yer yoksa önemsiz */ }
    kayitlariCiz();
}
function kayitlariCiz() {
    const liste = kayitlar();
    document.getElementById("sonBildirimler").innerHTML = liste.length
        ? liste.map(k => `<div class="liste-oge"><span><b>${esc(k.baslik)}</b><br><span class="kucuk soluk">${esc(k.detay)}</span></span><span class="kucuk soluk">${esc(k.saat)} · stoktan düşüldü</span></div>`).join("")
        : `<div class="bos">Henüz bildirim yok.</div>`;
}

(async () => {
    await sayfaHazirla("kasa");
    urunAramaBagla(document.getElementById("arama"), urunSecildi);
    turSec("urun");
    kayitlariCiz();
})();
