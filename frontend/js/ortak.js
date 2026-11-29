// Tüm sayfaların kullandığı ortak fonksiyonlar.
// Her sayfada sayfaya özel script'ten ÖNCE eklenir:  <script src="/js/ortak.js"></script>

// Giriş ekranındaki Kasa kartında hazır yazılı gelen kullanıcı adı.
// Veritabanındaki ortak kasa hesabının kullanıcı adı neyse onu yazın.
const KASA_KULLANICI_ADI = "calisan";
const DUKKAN_ADI = "Bezci Market";

// ------------------------------------------------------------------ backend'e istek
// Örnek: const urunler = await api("/api/urunler?ara=tava");
//        await api("/api/satis", "POST", { sepet: [...], odeme_tipi: "nakit" });
async function api(adres, metot = "GET", govde = null) {
    const ayar = { method: metot, headers: {}, credentials: "same-origin" };
    if (govde !== null) {
        ayar.headers["Content-Type"] = "application/json";
        ayar.body = JSON.stringify(govde);
    }
    const cevap = await fetch(adres, ayar);
    const veri = await cevap.json().catch(() => ({}));
    const girisSayfasi = location.pathname === "/" || location.pathname.endsWith("index.html");
    if (cevap.status === 401 && !girisSayfasi) {
        location.href = "/index.html";            // oturum yoksa giriş sayfasına
        return new Promise(() => {});             // yönlendirme sürerken sayfa kodu devam etmesin
    }
    if (!cevap.ok) {
        const hata = new Error(veri.hata || "Bir hata oluştu");
        hata.durum = cevap.status;
        hata.veri = veri;
        throw hata;
    }
    return veri;
}

// ------------------------------------------------------------------ biçimlendirme
// Veritabanından gelen metni HTML'e koymadan önce mutlaka esc() ile kaçırın.
function esc(deger) {
    return String(deger ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

// 1234.5 -> "₺1.234,50"
function tl(sayi) {
    return Number(sayi || 0).toLocaleString("tr-TR", { style: "currency", currency: "TRY" });
}

// Flask tarihleri "Sat, 28 Nov 2026 14:32:00 GMT" biçiminde gönderir. Saat veritabanında zaten
// Türkiye saatidir; "GMT" yazısına rağmen saat dilimi çevrilmeden okunur (yoksa 3 saat kayar).
const AYLAR_EN = { Jan: 0, Feb: 1, Mar: 2, Apr: 3, May: 4, Jun: 5, Jul: 6, Aug: 7, Sep: 8, Oct: 9, Nov: 10, Dec: 11 };
const AYLAR_TR = ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"];
function tarihOku(deger) {
    if (!deger) return null;
    if (deger instanceof Date) return deger;
    const s = String(deger);
    let m = s.match(/(\d{1,2}) (\w{3}) (\d{4})(?: (\d{2}):(\d{2})(?::(\d{2}))?)?/);
    if (m && m[2] in AYLAR_EN) return new Date(+m[3], AYLAR_EN[m[2]], +m[1], +(m[4] || 0), +(m[5] || 0), +(m[6] || 0));
    m = s.match(/(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?/);
    if (m) return new Date(+m[1], +m[2] - 1, +m[3], +(m[4] || 0), +(m[5] || 0), +(m[6] || 0));
    return null;
}
const ikiHane = n => String(n).padStart(2, "0");
function saatYaz(d) { d = tarihOku(d); return d ? `${ikiHane(d.getHours())}:${ikiHane(d.getMinutes())}` : ""; }
function gunYaz(d) { d = tarihOku(d); return d ? `${d.getDate()} ${AYLAR_TR[d.getMonth()]} ${d.getFullYear()}` : ""; }
function kisaGun(d) { d = tarihOku(d); return d ? `${d.getDate()} ${AYLAR_TR[d.getMonth()].slice(0, 3)}` : ""; }
function tarihSaatYaz(d) {
    d = tarihOku(d);
    if (!d) return "";
    const bugun = new Date(), dun = new Date(); dun.setDate(dun.getDate() - 1);
    const ayni = (a, b) => a.toDateString() === b.toDateString();
    if (ayni(d, bugun)) return "Bugün " + saatYaz(d);
    if (ayni(d, dun)) return "Dün " + saatYaz(d);
    return `${d.getDate()} ${AYLAR_TR[d.getMonth()]} ${saatYaz(d)}`;
}
// Date -> "2026-11-28" (adres parametreleri için, yerel saate göre)
function isoGun(d = new Date()) { return `${d.getFullYear()}-${ikiHane(d.getMonth() + 1)}-${ikiHane(d.getDate())}`; }
function gunEkle(gun, d = new Date()) { const y = new Date(d); y.setDate(y.getDate() + gun); return y; }

// Ürünün ekranda görünen adı: "Su bardağı 6'lı · Klasik"
function urunAdi(u) { return u.urun_adi + (u.varyant ? " · " + u.varyant : ""); }
function urunAlt(u) { return [u.marka_adi || u.marka, u.barkod].filter(Boolean).join(" · "); }

const FIRE_NEDENLERI = {
    rafta_kirildi: "Rafta kırıldı", kusurlu_iade: "Kusurlu iade", nakliye_hasari: "Nakliye hasarı",
    takim_bozma: "Takım bozma", diger: "Diğer",
};
const HAREKET_TURLERI = { giris: "Stok girişi", satis: "Satış", iade: "İade", fire: "Fire", takim_bozma: "Takım bozma" };
const ODEME = { nakit: "Nakit", kart: "Kart" };

// ------------------------------------------------------------------ bildirim (sağ altta)
// tur: "basari" | "hata" | "bilgi"
function bildir(metin, tur = "bilgi", sure = 4500) {
    let alan = document.getElementById("bildirim");
    if (!alan) {
        alan = document.createElement("div");
        alan.id = "bildirim";
        alan.className = "bildirim-alani";
        alan.setAttribute("role", "status");
        document.body.appendChild(alan);
    }
    const kutu = document.createElement("div");
    kutu.className = "bildirim " + tur;
    kutu.textContent = metin;
    alan.appendChild(kutu);
    setTimeout(() => kutu.remove(), sure);
}

// ------------------------------------------------------------------ giriş kontrolü + yan menü
const MENULER = {
    kasa: {
        ad: "Kasa paneli",
        linkler: [
            ["Satış", "/satis.html"], ["Stok girişi", "/stok-girisi.html"], ["İade al", "/iade.html"],
            ["Fire bildir", "/fire.html"], ["Ürün ara / stok", "/urun-ara.html"],
            ["Müşteri talepleri", "/talepler.html"], ["Fiyatı değişenler", "/fiyat-degisenler.html"],
        ],
    },
    yonetici: {
        ad: "Yönetici paneli",
        linkler: [
            ["Özet (KDS)", "/yonetici.html"], ["Ürünler", "/urunler.html"], ["Fiyatı değişenler", "/fiyat-degisenler.html"],
            ["Siparişler", "/siparisler.html"], ["Stok hareketleri", "/stok-hareketleri.html"], ["Satışlar", "/satislar.html"],
            ["Raporlar", "/raporlar.html"], ["Fire raporu", "/fire-raporu.html"], ["Kullanıcılar", "/kullanicilar.html"],
        ],
    },
};

// Her sayfanın başında:  const ben = await sayfaHazirla("kasa")  veya  sayfaHazirla("yonetici")
async function sayfaHazirla(panel) {
    const ben = await api("/api/auth/ben");      // giriş yoksa api() giriş sayfasına yönlendirir
    if (panel === "yonetici" && ben.rol !== "yonetici") {
        location.href = "/satis.html";            // kasa hesabı yönetici sayfasını açamaz
        return new Promise(() => {});
    }
    menuCiz(panel, ben);
    return ben;
}

function menuCiz(panel, ben) {
    const menu = MENULER[panel];
    const nav = document.getElementById("menu");
    const yol = location.pathname;
    const linkler = menu.linkler.map(([yazi, adres]) =>
        `<a class="menu-link${yol.endsWith(adres) ? " aktif" : ""}" href="${adres}"${yol.endsWith(adres) ? ' aria-current="page"' : ""}>${esc(yazi)}</a>`).join("");
    const kim = panel === "kasa" ? "Kasa · ortak hesap" : `${esc(ben.ad_soyad)} · Yönetici`;
    const ek = (panel === "kasa" && ben.rol === "yonetici")
        ? `<a href="/yonetici.html" style="font-size:13px;color:#B8C3CA">Yönetici paneline dön</a>` : "";
    nav.setAttribute("aria-label", menu.ad);
    nav.innerHTML = `
        <div class="dukkan">${esc(DUKKAN_ADI)}</div>
        <div class="panel-adi">${esc(menu.ad)}</div>
        ${linkler}
        <div class="alt">
            <span class="kim">${kim}</span>
            ${ek}
            <button type="button" id="cikisButonu">${panel === "kasa" ? "Kasayı kapat" : "Çıkış yap"}</button>
        </div>`;
    document.getElementById("cikisButonu").addEventListener("click", cikisYap);
}

async function cikisYap() {
    try { await api("/api/auth/cikis", "POST"); } catch (e) { /* zaten çıkılmış olabilir */ }
    location.href = "/index.html";
}

// ------------------------------------------------------------------ ürün arama (barkod veya ad)
// Barkod okuyucu / telefon barkodu klavye gibi yazar. Yazılan sadece rakamsa (veya IC-0001 gibi
// dükkan içi kodsa) önce barkodla aranır; bulunamazsa ad/marka araması yapılır.
function barkodMu(metin) { return /^\d{6,}$/.test(metin) || /^IC-\d+$/i.test(metin); }

async function urunAra(metin) {
    metin = metin.trim();
    if (!metin) return [];
    if (barkodMu(metin)) {
        try { return [await api("/api/urunler/barkod/" + encodeURIComponent(metin.toUpperCase().startsWith("IC-") ? metin.toUpperCase() : metin))]; }
        catch (e) { if (e.durum !== 404) throw e; }
    }
    return api("/api/urunler?ara=" + encodeURIComponent(metin));
}

// Arama kutusuna öneri listesi bağlar.
//   girdi: <input>, secilince: fonksiyon(urun)
//   Enter: barkodla tam eşleşme varsa doğrudan seçer, yoksa listedeki ilk ürünü seçer.
function urunAramaBagla(girdi, secilince, { satisaUygun = false } = {}) {
    const kap = document.createElement("div");
    kap.className = "oneriler";
    kap.hidden = true;
    kap.setAttribute("role", "listbox");
    girdi.parentElement.style.position = "relative";
    girdi.parentElement.appendChild(kap);
    girdi.setAttribute("autocomplete", "off");
    let son = [], zamanlayici = null, istekNo = 0;

    const kapat = () => { kap.hidden = true; };
    const sec = (u) => {
        kapat();
        girdi.value = "";
        secilince(u);
        girdi.focus();
    };
    const ciz = () => {
        if (!son.length) {
            kap.innerHTML = `<div class="bos">Ürün bulunamadı</div>`;
            kap.hidden = false;
            return;
        }
        kap.innerHTML = son.slice(0, 12).map((u, i) => `
            <button type="button" role="option" data-i="${i}">
              <span><span class="urun-adi">${esc(urunAdi(u))}</span><br><span class="urun-alt">${esc(urunAlt(u))}</span></span>
              <span class="sag"><span class="fiyat">${tl(u.satis_fiyati)}</span><br><span class="urun-alt ${u.stok_miktari <= (u.kritik_stok_seviyesi ?? 2) ? "kirmizi" : ""}">Stok: ${u.stok_miktari}</span></span>
            </button>`).join("");
        kap.hidden = false;
    };
    const ara = async (metin) => {
        const no = ++istekNo;
        try {
            let liste = await urunAra(metin);
            if (satisaUygun) liste = liste.filter(u => u.aktif !== 0);
            if (no !== istekNo) return;        // daha yeni bir arama başladıysa eskisini gösterme
            son = liste;
            ciz();
        } catch (e) { bildir(e.message, "hata"); }
    };

    girdi.addEventListener("input", () => {
        clearTimeout(zamanlayici);
        const metin = girdi.value.trim();
        if (metin.length < 2) { kapat(); return; }
        if (barkodMu(metin)) return;           // barkod okutuluyor: Enter'ı bekle
        zamanlayici = setTimeout(() => ara(metin), 250);
    });
    girdi.addEventListener("keydown", async (e) => {
        if (e.key === "Escape") return kapat();
        if (e.key === "ArrowDown" && !kap.hidden) { e.preventDefault(); kap.querySelector("button")?.focus(); return; }
        if (e.key !== "Enter") return;
        e.preventDefault();
        const metin = girdi.value.trim();
        if (!metin) return;
        clearTimeout(zamanlayici);
        try {
            const liste = await urunAra(metin);
            if (barkodMu(metin) && liste.length === 1) return sec(liste[0]);
            son = liste;
            if (liste.length === 1) return sec(liste[0]);
            ciz();
        } catch (err) { bildir(err.message, "hata"); }
    });
    kap.addEventListener("click", (e) => {
        const b = e.target.closest("button[data-i]");
        if (b) sec(son[+b.dataset.i]);
    });
    kap.addEventListener("keydown", (e) => {
        const b = e.target.closest("button");
        if (!b) return;
        if (e.key === "ArrowDown") { e.preventDefault(); (b.nextElementSibling || b).focus(); }
        if (e.key === "ArrowUp") { e.preventDefault(); (b.previousElementSibling || girdi).focus(); }
        if (e.key === "Escape") { kapat(); girdi.focus(); }
    });
    document.addEventListener("click", (e) => { if (!girdi.parentElement.contains(e.target)) kapat(); });
}

// ------------------------------------------------------------------ küçük yardımcılar
// Filtre çipleri: cipCiz(kap, [["bugun","Bugün"],...], "bugun", deger => ...)
function cipCiz(kap, secenekler, secili, degisince) {
    kap.innerHTML = secenekler.map(([d, y]) =>
        `<button type="button" class="cip" data-d="${esc(d)}" aria-pressed="${d === secili}">${esc(y)}</button>`).join("");
    kap.onclick = (e) => {
        const b = e.target.closest("button[data-d]");
        if (!b) return;
        kap.querySelectorAll("button").forEach(x => x.setAttribute("aria-pressed", x === b));
        degisince(b.dataset.d);
    };
}

function yukleniyor(el, metin = "Yükleniyor…") { el.innerHTML = `<div class="bos">${esc(metin)}</div>`; }

// Bir butona basılınca işlem bitene kadar butonu kilitler, hatayı bildirir.
async function butonIsle(buton, islem) {
    if (buton.disabled) return;
    buton.disabled = true;
    try { return await islem(); }
    catch (e) { bildir(e.message, "hata", 6000); }
    finally { buton.disabled = false; }
}
