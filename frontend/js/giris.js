// Giriş sayfası: iki kart (Kasa / Yönetici), ikisi de POST /api/auth/giris kullanır.
// Rol, formdan değil backend'in cevabından okunur; kart sadece hangi panele gidileceğini seçer.

const panelAdresi = rol => (rol === "yonetici" ? "/yonetici.html" : "/satis.html");

document.getElementById("dukkanAdi").textContent = DUKKAN_ADI;
document.getElementById("kasaKadi").value = KASA_KULLANICI_ADI;

// Zaten giriş yapılmışsa doğrudan kendi paneline git
fetch("/api/auth/ben", { credentials: "same-origin" })
    .then(c => (c.ok ? c.json() : null))
    .then(ben => { if (ben) location.href = panelAdresi(ben.rol); })
    .catch(() => {});

for (const form of document.querySelectorAll("form[data-rol]")) {
    form.addEventListener("submit", async (e) => {
        e.preventDefault();
        const hataKutusu = form.querySelector(".hata-metni");
        const buton = form.querySelector("button[type=submit]");
        hataKutusu.hidden = true;
        buton.disabled = true;
        try {
            const cevap = await api("/api/auth/giris", "POST", {
                kullanici_adi: form.kullanici_adi.value.trim(),
                sifre: form.sifre.value,
                beni_hatirla: form.beni_hatirla ? form.beni_hatirla.checked : false,
            });
            const rol = cevap.kullanici.rol;
            if (rol !== form.dataset.rol) {
                await api("/api/auth/cikis", "POST");
                const dogru = rol === "yonetici" ? "Yönetici" : "Kasa";
                throw new Error(`Bu hesap ${dogru} hesabı. Lütfen ${dogru} kartından giriş yapın.`);
            }
            location.href = panelAdresi(rol);
        } catch (hata) {
            hataKutusu.textContent = hata.message;
            hataKutusu.hidden = false;
            buton.disabled = false;
        }
    });
}
// Şifreyi göster / gizle
document.querySelectorAll(".sifre-goster").forEach(function (buton) {
    buton.addEventListener("click", function () {
        const girdi = buton.parentElement.querySelector("input");
        const gizli = girdi.type === "password";
        girdi.type = gizli ? "text" : "password";
        buton.textContent = gizli ? "Gizle" : "Göster";
        buton.setAttribute("aria-label", gizli ? "Şifreyi gizle" : "Şifreyi göster");
    });
});