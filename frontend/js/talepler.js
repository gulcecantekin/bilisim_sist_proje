// Müşteri talepleri:
//   haber verilecekler GET /api/talepler/hazir, bekleyen GET /api/talepler?durum=bekliyor,
//   haber verilenler GET /api/talepler?durum=bildirildi, durum değiştirme PUT /api/talepler/{id}/durum
//   yeni talep: müşteri GET /api/musteriler?ara=  (yoksa POST /api/musteriler) + POST /api/talepler
let talepUrun = null;

// 905321234567 -> 0532 123 45 67
function telefonYaz(t) {
    const r = String(t || "").replace(/\D/g, "");
    const y = r.startsWith("90") ? "0" + r.slice(2) : r;
    return y.length === 11 ? `${y.slice(0, 4)} ${y.slice(4, 7)} ${y.slice(7, 9)} ${y.slice(9)}` : (t || "");
}
function telefonDuzenle(t) {
    let r = String(t || "").replace(/\D/g, "");
    if (r.startsWith("0")) r = "90" + r.slice(1);
    else if (r.length === 10) r = "90" + r;
    return r;
}

async function durumDegistir(id, durum, mesaj) {
    await api(`/api/talepler/${id}/durum`, "PUT", { durum });
    if (mesaj) bildir(mesaj, "basari");
    await yukle();
}

async function yukle() {
    const [hazir, bekleyen, bildirilen] = await Promise.all([
        api("/api/talepler/hazir"), api("/api/talepler?durum=bekliyor"), api("/api/talepler?durum=bildirildi"),
    ]);
    const hazirIdler = new Set(hazir.map(t => t.id));

    document.getElementById("hazirSayi").textContent = hazir.length;
    document.getElementById("hazir").innerHTML = hazir.length ? hazir.map(t => `
        <div class="liste-oge sari">
          <span><b>${esc(t.ad_soyad)}</b> · ${esc(telefonYaz(t.telefon))}<br>
            <span class="kucuk soluk">${esc(urunAdi(t))} · ${t.adet} adet · talep: ${esc(kisaGun(t.talep_tarihi))} · şu an stokta ${t.stok_miktari}</span></span>
          <span class="satir" style="gap:8px">
                        ${t.whatsapp_link
                ? `<a class="btn kucuk" href="${esc(t.whatsapp_link)}" target="_blank" rel="noopener" data-wa="${t.id}">WhatsApp ile yaz</a>`
                : `<button type="button" class="btn kucuk cerceve" data-bildir="${t.id}">Haber verildi</button>`}
          </span>
        </div>`).join("") : `<div class="bos">Haber verilecek müşteri yok.</div>`;

    const bekleyenler = bekleyen.filter(t => !hazirIdler.has(t.id));
    document.getElementById("bekleyenSayi").textContent = bekleyenler.length;
    document.getElementById("bekleyen").innerHTML = bekleyenler.length ? bekleyenler.map(t => `
        <tr>
          <td><div class="urun-adi">${esc(t.ad_soyad)}</div><div class="urun-alt">${esc(telefonYaz(t.telefon))}</div></td>
          <td><div>${esc(urunAdi(t))}</div><div class="urun-alt">${t.adet} adet</div></td>
          <td class="urun-alt">${esc(kisaGun(t.talep_tarihi))}<br>${t.stok_miktari > 0 ? `stokta ${t.stok_miktari}` : "stokta yok"}</td>
          <td class="sag"><button type="button" class="btn kucuk ikincil" data-iptal="${t.id}">İptal</button></td>
        </tr>`).join("") : `<tr><td colspan="4" class="bos">Bekleyen talep yok.</td></tr>`;

    document.getElementById("bildirilenSayi").textContent = bildirilen.length;
    document.getElementById("bildirilen").innerHTML = bildirilen.length ? bildirilen.map(t => `
        <tr>
          <td><div class="urun-adi">${esc(t.ad_soyad)}</div><div class="urun-alt">${esc(telefonYaz(t.telefon))}</div></td>
          <td>${esc(urunAdi(t))} <span class="urun-alt">· ${t.adet} adet</span></td>
          <td class="urun-alt">${esc(tarihSaatYaz(t.bildirim_tarihi))}</td>
          <td class="sag"><span class="satir" style="gap:6px;justify-content:flex-end">
              <button type="button" class="btn kucuk" data-tamam="${t.id}">Aldı</button>
              <button type="button" class="btn kucuk ikincil" data-iptal="${t.id}">Gelmedi</button></span></td>
        </tr>`).join("") : `<tr><td colspan="4" class="bos">Haber verilip bekleyen müşteri yok.</td></tr>`;
}
// WhatsApp ile yaz'a basılınca talebi otomatik "haber verildi" yap
document.addEventListener("click", (e) => {
    const link = e.target.closest("a[data-wa]");
    if (!link) return;
    durumDegistir(link.dataset.wa, "bildirildi", "WhatsApp açıldı, haber verildi olarak işaretlendi");
});
document.addEventListener("click", (e) => {
    const b = e.target.closest("button[data-bildir],button[data-iptal],button[data-tamam]");
    if (!b) return;
    butonIsle(b, async () => {
        if (b.dataset.bildir) await durumDegistir(b.dataset.bildir, "bildirildi", "Haber verildi olarak işaretlendi");
        if (b.dataset.tamam) await durumDegistir(b.dataset.tamam, "tamamlandi", "Talep tamamlandı");
        if (b.dataset.iptal) await durumDegistir(b.dataset.iptal, "iptal", "Talep iptal edildi");
    });
});

function urunSec(u) {
    talepUrun = u;
    const kutu = document.getElementById("seciliUrun");
    kutu.innerHTML = `<b>${esc(urunAdi(u))}</b><br><span class="kucuk soluk">${esc(urunAlt(u))} · stokta ${u.stok_miktari}</span>`;
    kutu.hidden = false;
}

// Telefon yazılınca kayıtlı müşteriyi bul, adı doldur
let musteriZaman = null;
document.getElementById("telefon").addEventListener("input", (e) => {
    clearTimeout(musteriZaman);
    const tel = telefonDuzenle(e.target.value);
    const bilgi = document.getElementById("musteriBilgi");
    if (tel.length !== 12) { bilgi.textContent = "Aynı telefonla kayıtlı müşteri varsa otomatik bulunur."; return; }
    musteriZaman = setTimeout(async () => {
        try {
            const m = (await api("/api/musteriler?ara=" + tel)).find(x => x.telefon === tel);
            if (m) {
                document.getElementById("adSoyad").value = m.ad_soyad;
                bilgi.textContent = "Kayıtlı müşteri bulundu.";
            } else bilgi.textContent = "Yeni müşteri olarak kaydedilecek.";
        } catch { /* sessiz */ }
    }, 300);
});

document.getElementById("talepFormu").addEventListener("submit", (e) => {
    e.preventDefault();
    const buton = e.target.querySelector("button[type=submit]");
    butonIsle(buton, async () => {
        if (!talepUrun) throw new Error("Önce ürünü seçin");
        const tel = telefonDuzenle(document.getElementById("telefon").value);
        const ad = document.getElementById("adSoyad").value.trim();
        const adet = parseInt(document.getElementById("talepAdet").value, 10) || 1;
        if (tel.length !== 12) throw new Error("Telefon numarası geçersiz (ör. 0532 111 22 33)");
        if (!ad) throw new Error("Müşterinin adını yazın");
        let musteri = (await api("/api/musteriler?ara=" + tel)).find(x => x.telefon === tel);
        if (!musteri) {
            try {
                const c = await api("/api/musteriler", "POST", { ad_soyad: ad, telefon: tel });
                musteri = { id: c.id };
            } catch (err) {
                if (err.durum === 409 && err.veri.musteri) musteri = err.veri.musteri; else throw err;
            }
        }
        await api("/api/talepler", "POST", { musteri_id: musteri.id, urun_id: talepUrun.id, adet });
        bildir("Talep kaydedildi. Ürün gelince haber verilecekler listesine düşecek.", "basari");
        e.target.reset();
        document.getElementById("talepAdet").value = 1;
        document.getElementById("seciliUrun").hidden = true;
        talepUrun = null;
        await yukle();
    });
});

(async () => {
    await sayfaHazirla("kasa");
    urunAramaBagla(document.getElementById("arama"), urunSec);
    // Ürün ara sayfasından "Bu ürün için talep oluştur" ile gelindiyse ürün hazır seçili gelir
    const urunId = new URLSearchParams(location.search).get("urun_id");
    if (urunId) { try { urunSec(await api("/api/urunler/" + Number(urunId))); } catch (e) { bildir(e.message, "hata"); } }
    try { await yukle(); } catch (e) { bildir(e.message, "hata"); }
})();
