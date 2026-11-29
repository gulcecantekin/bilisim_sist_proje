// Yönetici · Kullanıcılar: GET /api/kullanicilar, şifre sıfırla PUT /api/kullanicilar/{id}/sifre,
//   kendi şifresi POST /api/auth/sifre-degistir
let ben = null;
const $ = id => document.getElementById(id);

async function yukle() {
    const liste = await api("/api/kullanicilar");
    const kasalar = liste.filter(k => k.rol === "calisan");
    const yoneticiler = liste.filter(k => k.rol === "yonetici");

    $("kasalar").innerHTML = kasalar.length ? kasalar.map(k => `
        <form class="yigin" data-sifre="${k.id}" style="gap:10px" novalidate>
          <div class="ozet-satir"><span>Kullanıcı adı: <b>${esc(k.kullanici_adi)}</b></span><span class="soluk kucuk">${esc(k.ad_soyad)}</span></div>
          <div class="satir" style="align-items:flex-end">
            <div class="alan" style="flex:1 1 200px"><label for="sifre${k.id}">Yeni kasa şifresi</label>
              <input id="sifre${k.id}" class="girdi" type="password" autocomplete="new-password" minlength="6"></div>
            <button type="submit" class="btn">Şifreyi değiştir</button>
          </div>
        </form>`).join("") : `<div class="bos">Kasa hesabı yok. Veritabanına "calisan" rolünde bir hesap eklenmeli.</div>`;

    $("yoneticiler").innerHTML = yoneticiler.map(k => `
        <div class="liste-oge"><span><b>${esc(k.ad_soyad)}</b><br><span class="kucuk soluk">${esc(k.kullanici_adi)}${ben && k.id === ben.id ? " · siz" : ""}</span></span>
          <span class="pill koyu">Yönetici</span></div>`).join("");
}

$("kasalar").addEventListener("submit", (e) => {
    e.preventDefault();
    const form = e.target.closest("form[data-sifre]");
    const girdi = form.querySelector("input");
    butonIsle(form.querySelector("button"), async () => {
        if (girdi.value.length < 6) throw new Error("Şifre en az 6 karakter olmalı");
        await api(`/api/kullanicilar/${form.dataset.sifre}/sifre`, "PUT", { yeni_sifre: girdi.value });
        girdi.value = "";
        bildir("Kasa şifresi değiştirildi. Yeni girişlerde yeni şifre kullanılacak.", "basari", 6000);
    });
});

$("kendiSifre").addEventListener("submit", (e) => {
    e.preventDefault();
    butonIsle(e.target.querySelector("button"), async () => {
        const yeni = $("yeniSifre").value;
        if (yeni.length < 6) throw new Error("Yeni şifre en az 6 karakter olmalı");
        await api("/api/auth/sifre-degistir", "POST", { eski_sifre: $("eskiSifre").value, yeni_sifre: yeni });
        e.target.reset();
        bildir("Şifreniz değiştirildi", "basari");
    });
});

(async () => {
    ben = await sayfaHazirla("yonetici");
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
