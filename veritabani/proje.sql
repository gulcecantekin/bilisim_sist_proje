-- phpMyAdmin SQL Dump
-- version 5.2.1
-- https://www.phpmyadmin.net/
--
-- Anamakine: 127.0.0.1:3306
-- Üretim Zamanı: 28 Kas 2026, 14:54:40
-- Sunucu sürümü: 9.1.0
-- PHP Sürümü: 8.3.14

SET SQL_MODE = "NO_AUTO_VALUE_ON_ZERO";
START TRANSACTION;
SET time_zone = "+00:00";


/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;

--
-- Veritabanı: `proje`
--

DELIMITER $$
--
-- Yordamlar
--
DROP PROCEDURE IF EXISTS `sp_parca_stoga_ekle`$$
CREATE PROCEDURE `sp_parca_stoga_ekle` (IN `p_takim_id` INT UNSIGNED, IN `p_kullanici_id` INT UNSIGNED, IN `p_marka` INT UNSIGNED, IN `p_kategori` INT UNSIGNED, IN `p_ad` VARCHAR(150), IN `p_adet` INT UNSIGNED, IN `p_fiyat` DECIMAL(10,2), IN `p_maliyet` DECIMAL(10,2))   BEGIN
  DECLARE v_id  INT UNSIGNED DEFAULT NULL;
  DECLARE v_kat INT UNSIGNED DEFAULT NULL;

  -- Parçanın adına göre kategori seç
  IF p_ad LIKE '%tabak%' OR p_ad LIKE '%tabağ%' THEN
    SELECT id INTO v_kat FROM kategoriler WHERE ad = 'Tabak' LIMIT 1;
  ELSEIF p_ad LIKE '%bardak%' OR p_ad LIKE '%bardağ%' THEN
    SELECT id INTO v_kat FROM kategoriler WHERE ad = 'Bardak' LIMIT 1;
  ELSEIF p_ad LIKE '%fincan%' THEN
    SELECT id INTO v_kat FROM kategoriler WHERE ad = 'Fincan' LIMIT 1;
  END IF;
  SET v_kat = IFNULL(v_kat, p_kategori);   -- bulunamazsa takımın kategorisi

  SELECT id INTO v_id
  FROM urunler
  WHERE urun_adi = p_ad AND marka_id = p_marka AND paket_adedi = 1
  LIMIT 1;

  IF v_id IS NULL THEN
    INSERT INTO urunler (barkod, marka_id, kategori_id, urun_adi, varyant, paket_adedi,
                         alis_fiyati, satis_fiyati, stok_miktari,
                         kritik_stok_seviyesi, hedef_stok, aktif, fiyat_onay_bekliyor)
    VALUES (CONCAT('TP-', p_takim_id, '-', UPPER(LEFT(MD5(p_ad), 6))),
            p_marka, v_kat, p_ad, 'tekli', 1,
            p_maliyet, p_fiyat, 0,
            0, 0, 1, 1);
    SET v_id = LAST_INSERT_ID();
  END IF;

  INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, aciklama)
  VALUES (v_id, p_kullanici_id, 'giris', p_adet, p_maliyet,
          CONCAT('Takım parçalamadan (ürün #', p_takim_id, ')'));

  UPDATE urunler SET stok_miktari = stok_miktari + p_adet WHERE id = v_id;
END$$

DROP PROCEDURE IF EXISTS `sp_takim_boz`$$
CREATE PROCEDURE `sp_takim_boz` (IN `p_takim_id` INT UNSIGNED, IN `p_kullanici_id` INT UNSIGNED, IN `p_kalan_parca` INT UNSIGNED, IN `p_yeni_varyant` VARCHAR(100), IN `p_satis_fiyati` DECIMAL(10,2), IN `p_fire_nedeni` VARCHAR(20), IN `p_aciklama` VARCHAR(200))   BEGIN
  DECLARE v_ad        VARCHAR(150);
  DECLARE v_marka     INT UNSIGNED;
  DECLARE v_kategori  INT UNSIGNED;
  DECLARE v_paket     INT UNSIGNED;
  DECLARE v_alis      DECIMAL(10,2);
  DECLARE v_stok      INT;
  DECLARE v_parca_mal DECIMAL(10,2);
  DECLARE v_fire_adet INT UNSIGNED;
  DECLARE v_yeni_id   INT UNSIGNED;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  SELECT urun_adi, marka_id, kategori_id, paket_adedi, alis_fiyati, stok_miktari
    INTO v_ad, v_marka, v_kategori, v_paket, v_alis, v_stok
  FROM urunler WHERE id = p_takim_id FOR UPDATE;

  IF v_ad IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ürün bulunamadı';
  END IF;
  IF v_paket < 2 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bu ürün takım değil (paket_adedi < 2)';
  END IF;
  IF v_stok < 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stokta bozulacak takım yok';
  END IF;
  IF p_kalan_parca >= v_paket THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Kalan parça sayısı paket adedinden az olmalı';
  END IF;

  SET v_parca_mal = ROUND(v_alis / v_paket, 2);
  SET v_fire_adet = v_paket - p_kalan_parca;

  -- a) Takım stoktan çıkar
  INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, aciklama)
  VALUES (p_takim_id, p_kullanici_id, 'takim_bozma', 1, v_alis,
          CONCAT('Takım bozuldu. ', IFNULL(p_aciklama, '')));

  UPDATE urunler SET stok_miktari = stok_miktari - 1 WHERE id = p_takim_id;

  -- b) Kırık/artık parçaların kaybı (miktar = PARÇA sayısı; stoktan ayrıca düşülmez)
  --    fire_nedeni her zaman 'takim_bozma'; asıl neden açıklamaya yazılır
  INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, fire_nedeni, aciklama)
  VALUES (p_takim_id, p_kullanici_id, 'fire', v_fire_adet, v_parca_mal,
          'takim_bozma',   -- parça firesi: stok hesabına girmez, sadece kayıp
          CONCAT('Takımdan ', v_fire_adet, ' parça fire (', IFNULL(p_fire_nedeni, 'diger'), '). ', IFNULL(p_aciklama, '')));

  -- c) Sağlam parçalar: varsa mevcut "eksik" ürüne ekle, yoksa yeni ürün aç
  IF p_kalan_parca > 0 THEN
    SELECT id INTO v_yeni_id
    FROM urunler
    WHERE urun_adi = CONCAT(v_ad, ' (eksik)')
      AND marka_id = v_marka
      AND paket_adedi = p_kalan_parca
      AND (varyant <=> p_yeni_varyant)
    LIMIT 1;

    IF v_yeni_id IS NULL THEN
      INSERT INTO urunler (barkod, marka_id, kategori_id, urun_adi, varyant, paket_adedi,
                           alis_fiyati, satis_fiyati, stok_miktari,
                           kritik_stok_seviyesi, hedef_stok, aktif)
      VALUES (CONCAT('TB-', p_takim_id, '-', p_kalan_parca, '-', UNIX_TIMESTAMP()),
              v_marka, v_kategori, CONCAT(v_ad, ' (eksik)'), p_yeni_varyant, p_kalan_parca,
              v_parca_mal * p_kalan_parca, p_satis_fiyati, 0,
              0, 0, 1);   -- kritik/hedef 0: tekrar sipariş edilmez
      SET v_yeni_id = LAST_INSERT_ID();
    END IF;

    INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, aciklama)
    VALUES (v_yeni_id, p_kullanici_id, 'giris', 1, v_parca_mal * p_kalan_parca,
            CONCAT('Takım bozmadan (ürün #', p_takim_id, ')'));

    UPDATE urunler SET stok_miktari = stok_miktari + 1 WHERE id = v_yeni_id;
  END IF;

  COMMIT;

  SELECT v_yeni_id AS yeni_urun_id, v_fire_adet AS fire_parca,
         v_parca_mal * v_fire_adet AS fire_kaybi_tl;
END$$

DROP PROCEDURE IF EXISTS `sp_takim_parcala`$$
CREATE PROCEDURE `sp_takim_parcala` (IN `p_takim_id` INT UNSIGNED, IN `p_kullanici_id` INT UNSIGNED, IN `p_parca1_adi` VARCHAR(150), IN `p_parca1_adet` INT UNSIGNED, IN `p_parca1_fiyat` DECIMAL(10,2), IN `p_parca2_adi` VARCHAR(150), IN `p_parca2_adet` INT UNSIGNED, IN `p_parca2_fiyat` DECIMAL(10,2), IN `p_fire_nedeni` VARCHAR(20), IN `p_aciklama` VARCHAR(200))   BEGIN
  DECLARE v_ad        VARCHAR(150);
  DECLARE v_marka     INT UNSIGNED;
  DECLARE v_kategori  INT UNSIGNED;
  DECLARE v_paket     INT UNSIGNED;
  DECLARE v_alis      DECIMAL(10,2);
  DECLARE v_stok      INT;
  DECLARE v_parca_mal DECIMAL(10,2);
  DECLARE v_kalan     INT UNSIGNED;
  DECLARE v_fire_adet INT UNSIGNED;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  SET p_parca1_adet = IFNULL(p_parca1_adet, 0);
  SET p_parca2_adet = IFNULL(p_parca2_adet, 0);

  START TRANSACTION;

  SELECT urun_adi, marka_id, kategori_id, paket_adedi, alis_fiyati, stok_miktari
    INTO v_ad, v_marka, v_kategori, v_paket, v_alis, v_stok
  FROM urunler WHERE id = p_takim_id FOR UPDATE;

  IF v_ad IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ürün bulunamadı';
  END IF;
  IF v_paket < 2 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bu ürün takım değil (paket_adedi < 2)';
  END IF;
  IF v_stok < 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stokta parçalanacak takım yok';
  END IF;

  SET v_kalan = p_parca1_adet + p_parca2_adet;
  IF v_kalan >= v_paket THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sağlam parça sayısı paket adedinden az olmalı';
  END IF;

  SET v_parca_mal = ROUND(v_alis / v_paket, 2);
  SET v_fire_adet = v_paket - v_kalan;

  -- a) Takım stoktan çıkar
  INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, aciklama)
  VALUES (p_takim_id, p_kullanici_id, 'takim_bozma', 1, v_alis,
          CONCAT('Takım parçalandı. ', IFNULL(p_aciklama, '')));

  UPDATE urunler SET stok_miktari = stok_miktari - 1 WHERE id = p_takim_id;

  -- b) Kırık parçaların kaybı (miktar = PARÇA sayısı; stoktan ayrıca düşülmez)
  --    fire_nedeni her zaman 'takim_bozma'; asıl neden açıklamaya yazılır
  INSERT INTO stok_hareketleri (urun_id, kullanici_id, tur, miktar, birim_maliyet, fire_nedeni, aciklama)
  VALUES (p_takim_id, p_kullanici_id, 'fire', v_fire_adet, v_parca_mal,
          'takim_bozma',   -- parça firesi: stok hesabına girmez, sadece kayıp
          CONCAT('Takımdan ', v_fire_adet, ' parça fire (', IFNULL(p_fire_nedeni, 'diger'), '). ', IFNULL(p_aciklama, '')));

  -- c) Sağlam parçalar tekli ürün olarak stoğa
  IF p_parca1_adet > 0 THEN
    CALL sp_parca_stoga_ekle(p_takim_id, p_kullanici_id, v_marka, v_kategori,
                             p_parca1_adi, p_parca1_adet, p_parca1_fiyat, v_parca_mal);
  END IF;
  IF p_parca2_adet > 0 THEN
    CALL sp_parca_stoga_ekle(p_takim_id, p_kullanici_id, v_marka, v_kategori,
                             p_parca2_adi, p_parca2_adet, p_parca2_fiyat, v_parca_mal);
  END IF;

  COMMIT;

  SELECT v_fire_adet AS fire_parca,
         v_parca_mal * v_fire_adet AS fire_kaybi_tl,
         v_kalan AS stoga_alinan_parca;
END$$

DELIMITER ;

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `fiyat_gecmisi`
--

DROP TABLE IF EXISTS `fiyat_gecmisi`;
CREATE TABLE IF NOT EXISTS `fiyat_gecmisi` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `urun_id` int UNSIGNED NOT NULL,
  `kullanici_id` int UNSIGNED NOT NULL,
  `eski_fiyat` decimal(10,2) NOT NULL,
  `yeni_fiyat` decimal(10,2) NOT NULL,
  `tarih` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `etiket_degisti` tinyint(1) NOT NULL DEFAULT '0',
  PRIMARY KEY (`id`),
  KEY `ix_fg_tarih` (`tarih`),
  KEY `fk_fg_urun` (`urun_id`),
  KEY `fk_fg_kullanici` (`kullanici_id`),
  KEY `ix_fg_etiket` (`etiket_degisti`)
) ENGINE=InnoDB AUTO_INCREMENT=11 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `fiyat_gecmisi`
--

INSERT INTO `fiyat_gecmisi` (`id`, `urun_id`, `kullanici_id`, `eski_fiyat`, `yeni_fiyat`, `tarih`, `etiket_degisti`) VALUES
(1, 17, 1, 90.00, 100.00, '2026-10-15 09:00:00', 1),
(2, 63, 1, 275.00, 300.00, '2026-10-20 09:00:00', 1),
(3, 26, 1, 150.00, 170.00, '2026-10-27 09:00:00', 1),
(4, 83, 1, 90.00, 100.00, '2026-11-02 09:00:00', 1),
(5, 85, 1, 125.00, 135.00, '2026-11-16 09:00:00', 1),
(6, 47, 1, 375.00, 400.00, '2026-11-20 09:00:00', 1),
(7, 21, 1, 75.00, 85.00, '2026-11-28 09:15:00', 0),
(8, 54, 1, 60.00, 70.00, '2026-11-28 09:16:00', 0),
(9, 92, 1, 135.00, 150.00, '2026-11-28 09:17:00', 0),
(10, 70, 1, 550.00, 600.00, '2026-11-28 09:18:00', 0);

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `kategoriler`
--

DROP TABLE IF EXISTS `kategoriler`;
CREATE TABLE IF NOT EXISTS `kategoriler` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `ad` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_kategori_ad` (`ad`)
) ENGINE=InnoDB AUTO_INCREMENT=15 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `kategoriler`
--

INSERT INTO `kategoriler` (`id`, `ad`) VALUES
(1, 'Bardak'),
(8, 'Çatal-Bıçak-Kaşık'),
(6, 'Çay ve Kahve'),
(4, 'Fırın Gereçleri'),
(14, 'Fincan'),
(9, 'Mutfak Gereçleri'),
(3, 'Saklama'),
(11, 'Servis'),
(5, 'Sürahi'),
(2, 'Tabak'),
(13, 'Tava'),
(10, 'Tekstil'),
(7, 'Temizlik / Plastik'),
(12, 'Tencere');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `kullanicilar`
--

DROP TABLE IF EXISTS `kullanicilar`;
CREATE TABLE IF NOT EXISTS `kullanicilar` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `ad_soyad` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `kullanici_adi` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `sifre_hash` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `rol` enum('yonetici','calisan') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL DEFAULT 'calisan',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_kullanici_adi` (`kullanici_adi`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `kullanicilar`
--

INSERT INTO `kullanicilar` (`id`, `ad_soyad`, `kullanici_adi`, `sifre_hash`, `rol`) VALUES
(1, 'Dükkan Sahibi', 'yonetici', 'scrypt:32768:8:1$gbNBbUXQ5KKK4a3d$a1b10c94be96ff79825428dfe9d756b78a34744920f2c9aa518340a6e28734cfbf1b14b36a71922230b52bdb5b1fa097688031f39c4b7b0095a6ddb91762cc96', 'yonetici'),
(2, 'Çalışan', 'calisan', 'scrypt:32768:8:1$lQ5V8gWwyUWtd364$795eb88ec767b9200334f257f782ce9f2227d61a21d9d6509c52cbf28e416965b2c6d1f553666d102e2ccecb1c43636cd7eea97ac1e52937415c8b3e22b7ca48', 'calisan');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `markalar`
--

DROP TABLE IF EXISTS `markalar`;
CREATE TABLE IF NOT EXISTS `markalar` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `ad` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_marka_ad` (`ad`)
) ENGINE=InnoDB AUTO_INCREMENT=62 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `markalar`
--

INSERT INTO `markalar` (`id`, `ad`) VALUES
(1, 'Acar'),
(2, 'AES'),
(3, 'Akpınar'),
(4, 'Alara'),
(5, 'Alper'),
(6, 'Altınbaşak'),
(7, 'Arvey'),
(8, 'Balsa'),
(9, 'Baveno'),
(10, 'Beylini'),
(11, 'Calvina'),
(12, 'Cambu'),
(13, 'Cok'),
(14, 'Cooker'),
(15, 'Cozzoni'),
(16, 'Decobella'),
(17, 'Doğaner'),
(18, 'Ege Home'),
(19, 'Elmass Collection'),
(20, 'Emrullah'),
(21, 'Esonez'),
(22, 'Ferro'),
(23, 'Flora'),
(24, 'Gondol'),
(25, 'Gönül'),
(26, 'Güral'),
(27, 'Helen'),
(28, 'Her'),
(29, 'Herevin'),
(30, 'Hobby Life'),
(31, 'Ivory'),
(32, 'İpek'),
(33, 'Kahramanlar'),
(34, 'Koroplast'),
(35, 'Larissa'),
(36, 'Lav'),
(37, 'Leydi'),
(38, 'LWS'),
(39, 'Markasız'),
(40, 'Mien'),
(41, 'Morlay'),
(42, 'Oms'),
(59, 'Özdoğan'),
(60, 'Özsan'),
(43, 'Paşabahçe'),
(44, 'Perotti'),
(45, 'Plastart'),
(46, 'Rakle'),
(47, 'Royal'),
(48, 'RSS Lav'),
(49, 'Sigma'),
(50, 'Silicolife'),
(51, 'Sinbo'),
(52, 'Slv'),
(53, 'Sude'),
(54, 'Taşhan'),
(55, 'Tria'),
(56, 'Tuffex'),
(61, 'Üçsan Plastik'),
(57, 'Wenken'),
(58, 'Yıldız');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `musteriler`
--

DROP TABLE IF EXISTS `musteriler`;
CREATE TABLE IF NOT EXISTS `musteriler` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `ad_soyad` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `telefon` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `kayit_tarihi` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_musteri_telefon` (`telefon`)
) ENGINE=InnoDB AUTO_INCREMENT=16 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `musteriler`
--

INSERT INTO `musteriler` (`id`, `ad_soyad`, `telefon`, `kayit_tarihi`) VALUES
(1, 'Ayşe Yılmaz', '905321112233', '2026-09-02 14:10:00'),
(2, 'Mehmet Kaya', '905332223344', '2026-09-02 16:45:00'),
(3, 'Fatma Demir', '905443334455', '2026-09-03 11:20:00'),
(4, 'Ali Çelik', '905054445566', '2026-09-03 17:05:00'),
(5, 'Zeynep Şahin', '905365556677', '2026-09-04 10:30:00'),
(6, 'Hasan Yıldız', '905376667788', '2026-09-04 15:50:00'),
(7, 'Elif Aydın', '905387778899', '2026-09-05 12:15:00'),
(8, 'Mustafa Öztürk', '905398889900', '2026-09-05 18:40:00'),
(9, 'Emine Arslan', '905301234567', '2026-09-06 13:00:00'),
(10, 'Hüseyin Doğan', '905312345678', '2026-09-07 09:45:00'),
(11, 'Hatice Kılıç', '905423456789', '2026-09-07 16:20:00'),
(12, 'İbrahim Aslan', '905434567890', '2026-09-08 11:35:00'),
(13, 'Merve Koç', '905465678901', '2026-09-08 17:55:00'),
(14, 'Ömer Kurt', '905476789012', '2026-09-09 10:10:00'),
(15, 'Gül Özdemir', '905487890123', '2026-09-09 14:25:00');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `satislar`
--

DROP TABLE IF EXISTS `satislar`;
CREATE TABLE IF NOT EXISTS `satislar` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `kullanici_id` int UNSIGNED NOT NULL,
  `tarih` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `toplam_tutar` decimal(10,2) NOT NULL DEFAULT '0.00',
  `odeme_tipi` enum('nakit','kart') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_satis_tarih` (`tarih`),
  KEY `fk_satis_kullanici` (`kullanici_id`)
) ENGINE=InnoDB AUTO_INCREMENT=601 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `satislar`
--

INSERT INTO `satislar` (`id`, `kullanici_id`, `tarih`, `toplam_tutar`, `odeme_tipi`) VALUES
(1, 2, '2026-09-01 11:07:00', 110.00, 'kart'),
(2, 1, '2026-09-01 11:27:00', 620.00, 'kart'),
(3, 1, '2026-09-01 12:50:00', 100.00, 'kart'),
(4, 2, '2026-09-01 14:45:00', 690.00, 'kart'),
(5, 2, '2026-09-01 15:38:00', 1000.00, 'kart'),
(6, 1, '2026-09-01 17:29:00', 300.00, 'nakit'),
(7, 2, '2026-09-01 18:19:00', 345.00, 'kart'),
(8, 2, '2026-09-01 19:02:00', 825.00, 'kart'),
(9, 2, '2026-09-02 11:52:00', 70.00, 'nakit'),
(10, 1, '2026-09-02 14:48:00', 835.00, 'nakit'),
(11, 1, '2026-09-02 16:49:00', 800.00, 'kart'),
(12, 1, '2026-09-02 17:47:00', 100.00, 'kart'),
(13, 2, '2026-09-03 10:24:00', 100.00, 'nakit'),
(14, 2, '2026-09-03 11:57:00', 90.00, 'nakit'),
(15, 2, '2026-09-03 13:34:00', 440.00, 'kart'),
(16, 1, '2026-09-03 14:25:00', 135.00, 'nakit'),
(17, 2, '2026-09-03 15:49:00', 110.00, 'kart'),
(18, 2, '2026-09-03 17:46:00', 70.00, 'nakit'),
(19, 2, '2026-09-03 18:49:00', 70.00, 'kart'),
(20, 1, '2026-09-04 10:50:00', 100.00, 'kart'),
(21, 2, '2026-09-04 12:47:00', 200.00, 'kart'),
(22, 1, '2026-09-04 14:25:00', 595.00, 'nakit'),
(23, 1, '2026-09-04 15:59:00', 150.00, 'nakit'),
(24, 2, '2026-09-04 18:01:00', 650.00, 'nakit'),
(25, 1, '2026-09-04 18:26:00', 870.00, 'kart'),
(26, 2, '2026-09-05 10:28:00', 970.00, 'nakit'),
(27, 2, '2026-09-05 11:32:00', 1075.00, 'nakit'),
(28, 2, '2026-09-05 12:58:00', 40.00, 'kart'),
(29, 2, '2026-09-05 13:49:00', 110.00, 'nakit'),
(30, 1, '2026-09-05 14:54:00', 150.00, 'nakit'),
(31, 2, '2026-09-05 15:41:00', 250.00, 'nakit'),
(32, 2, '2026-09-05 16:00:00', 100.00, 'kart'),
(33, 2, '2026-09-05 17:03:00', 100.00, 'kart'),
(34, 2, '2026-09-05 18:44:00', 795.00, 'nakit'),
(35, 2, '2026-09-05 19:50:00', 720.00, 'kart'),
(36, 1, '2026-09-06 10:14:00', 275.00, 'nakit'),
(37, 2, '2026-09-06 11:13:00', 660.00, 'kart'),
(38, 2, '2026-09-06 11:52:00', 100.00, 'nakit'),
(39, 1, '2026-09-06 13:26:00', 390.00, 'nakit'),
(40, 1, '2026-09-06 14:07:00', 1000.00, 'kart'),
(41, 2, '2026-09-06 15:05:00', 955.00, 'nakit'),
(42, 1, '2026-09-06 15:45:00', 875.00, 'kart'),
(43, 1, '2026-09-06 16:49:00', 175.00, 'kart'),
(44, 2, '2026-09-06 17:45:00', 405.00, 'kart'),
(45, 2, '2026-09-06 18:52:00', 400.00, 'kart'),
(46, 2, '2026-09-06 19:50:00', 40.00, 'nakit'),
(47, 1, '2026-09-07 10:29:00', 480.00, 'kart'),
(48, 1, '2026-09-07 11:56:00', 295.00, 'kart'),
(49, 2, '2026-09-07 12:51:00', 355.00, 'kart'),
(50, 1, '2026-09-07 15:26:00', 950.00, 'kart'),
(51, 2, '2026-09-07 16:29:00', 2970.00, 'nakit'),
(52, 2, '2026-09-07 17:10:00', 435.00, 'nakit'),
(53, 2, '2026-09-07 19:36:00', 125.00, 'kart'),
(54, 2, '2026-09-08 11:44:00', 175.00, 'kart'),
(55, 2, '2026-09-08 13:57:00', 275.00, 'kart'),
(56, 2, '2026-09-08 17:25:00', 150.00, 'kart'),
(57, 2, '2026-09-08 19:36:00', 525.00, 'kart'),
(58, 1, '2026-09-09 11:33:00', 200.00, 'nakit'),
(59, 2, '2026-09-09 11:56:00', 110.00, 'nakit'),
(60, 1, '2026-09-09 14:09:00', 550.00, 'kart'),
(61, 1, '2026-09-09 15:31:00', 500.00, 'nakit'),
(62, 1, '2026-09-09 18:12:00', 650.00, 'kart'),
(63, 2, '2026-09-09 18:31:00', 480.00, 'kart'),
(64, 1, '2026-09-10 11:09:00', 275.00, 'kart'),
(65, 2, '2026-09-10 12:14:00', 285.00, 'kart'),
(66, 2, '2026-09-10 13:09:00', 400.00, 'kart'),
(67, 2, '2026-09-10 14:13:00', 150.00, 'nakit'),
(68, 2, '2026-09-10 15:57:00', 660.00, 'kart'),
(69, 2, '2026-09-10 16:20:00', 550.00, 'kart'),
(70, 2, '2026-09-10 17:48:00', 525.00, 'kart'),
(71, 1, '2026-09-10 18:48:00', 480.00, 'kart'),
(72, 1, '2026-09-11 12:06:00', 515.00, 'nakit'),
(73, 2, '2026-09-11 13:30:00', 135.00, 'nakit'),
(74, 1, '2026-09-11 17:23:00', 135.00, 'kart'),
(75, 2, '2026-09-11 18:08:00', 60.00, 'nakit'),
(76, 2, '2026-09-12 10:11:00', 120.00, 'kart'),
(77, 1, '2026-09-12 11:52:00', 480.00, 'kart'),
(78, 2, '2026-09-12 13:31:00', 75.00, 'kart'),
(79, 1, '2026-09-12 15:37:00', 350.00, 'nakit'),
(80, 2, '2026-09-12 16:40:00', 530.00, 'nakit'),
(81, 1, '2026-09-12 17:18:00', 110.00, 'kart'),
(82, 1, '2026-09-12 18:57:00', 450.00, 'nakit'),
(83, 2, '2026-09-13 10:13:00', 180.00, 'kart'),
(84, 1, '2026-09-13 12:33:00', 1000.00, 'kart'),
(85, 2, '2026-09-13 13:16:00', 170.00, 'kart'),
(86, 2, '2026-09-13 15:07:00', 500.00, 'kart'),
(87, 2, '2026-09-13 16:57:00', 200.00, 'kart'),
(88, 1, '2026-09-13 17:22:00', 400.00, 'kart'),
(89, 1, '2026-09-13 19:01:00', 860.00, 'nakit'),
(90, 1, '2026-09-14 12:01:00', 420.00, 'nakit'),
(91, 2, '2026-09-14 14:35:00', 400.00, 'kart'),
(92, 1, '2026-09-14 16:44:00', 320.00, 'kart'),
(93, 2, '2026-09-14 19:43:00', 130.00, 'kart'),
(94, 1, '2026-09-15 10:28:00', 1410.00, 'nakit'),
(95, 2, '2026-09-15 11:29:00', 690.00, 'kart'),
(96, 1, '2026-09-15 13:59:00', 920.00, 'kart'),
(97, 2, '2026-09-15 15:37:00', 180.00, 'nakit'),
(98, 2, '2026-09-15 15:58:00', 55.00, 'kart'),
(99, 2, '2026-09-15 18:03:00', 375.00, 'kart'),
(100, 2, '2026-09-15 19:31:00', 60.00, 'kart'),
(101, 1, '2026-09-16 11:03:00', 100.00, 'kart'),
(102, 2, '2026-09-16 12:55:00', 745.00, 'nakit'),
(103, 2, '2026-09-16 14:00:00', 400.00, 'nakit'),
(104, 2, '2026-09-16 15:19:00', 220.00, 'kart'),
(105, 1, '2026-09-16 16:51:00', 200.00, 'kart'),
(106, 2, '2026-09-16 18:30:00', 55.00, 'nakit'),
(107, 2, '2026-09-17 10:36:00', 520.00, 'kart'),
(108, 2, '2026-09-17 13:18:00', 200.00, 'nakit'),
(109, 2, '2026-09-17 14:10:00', 340.00, 'kart'),
(110, 2, '2026-09-17 16:39:00', 460.00, 'kart'),
(111, 1, '2026-09-17 18:06:00', 780.00, 'kart'),
(112, 1, '2026-09-17 19:17:00', 150.00, 'kart'),
(113, 2, '2026-09-18 10:35:00', 180.00, 'kart'),
(114, 1, '2026-09-18 12:18:00', 405.00, 'kart'),
(115, 2, '2026-09-18 12:58:00', 200.00, 'nakit'),
(116, 1, '2026-09-18 14:00:00', 150.00, 'kart'),
(117, 2, '2026-09-18 15:50:00', 540.00, 'kart'),
(118, 2, '2026-09-18 17:27:00', 565.00, 'kart'),
(119, 2, '2026-09-18 17:40:00', 135.00, 'nakit'),
(120, 2, '2026-09-18 18:55:00', 1100.00, 'kart'),
(121, 2, '2026-09-19 10:04:00', 110.00, 'nakit'),
(122, 1, '2026-09-19 11:37:00', 750.00, 'nakit'),
(123, 2, '2026-09-19 11:59:00', 2800.00, 'kart'),
(124, 2, '2026-09-19 13:41:00', 190.00, 'kart'),
(125, 2, '2026-09-19 14:20:00', 150.00, 'kart'),
(126, 2, '2026-09-19 15:20:00', 500.00, 'nakit'),
(127, 2, '2026-09-19 15:49:00', 150.00, 'kart'),
(128, 1, '2026-09-19 16:16:00', 1000.00, 'kart'),
(129, 2, '2026-09-19 16:34:00', 150.00, 'kart'),
(130, 2, '2026-09-19 17:38:00', 560.00, 'nakit'),
(131, 2, '2026-09-19 18:46:00', 150.00, 'kart'),
(132, 2, '2026-09-20 10:59:00', 150.00, 'kart'),
(133, 1, '2026-09-20 11:17:00', 350.00, 'kart'),
(134, 2, '2026-09-20 13:02:00', 550.00, 'nakit'),
(135, 2, '2026-09-20 13:35:00', 200.00, 'nakit'),
(136, 1, '2026-09-20 15:28:00', 250.00, 'kart'),
(137, 2, '2026-09-20 15:37:00', 300.00, 'nakit'),
(138, 2, '2026-09-20 16:57:00', 375.00, 'kart'),
(139, 2, '2026-09-20 18:06:00', 460.00, 'kart'),
(140, 1, '2026-09-20 19:41:00', 610.00, 'nakit'),
(141, 2, '2026-09-21 10:56:00', 275.00, 'kart'),
(142, 2, '2026-09-21 11:22:00', 480.00, 'kart'),
(143, 2, '2026-09-21 12:42:00', 175.00, 'kart'),
(144, 2, '2026-09-21 14:11:00', 190.00, 'nakit'),
(145, 1, '2026-09-21 16:03:00', 210.00, 'nakit'),
(146, 2, '2026-09-21 16:40:00', 560.00, 'kart'),
(147, 2, '2026-09-21 18:26:00', 1070.00, 'kart'),
(148, 2, '2026-09-21 19:05:00', 460.00, 'kart'),
(149, 2, '2026-09-22 10:46:00', 825.00, 'kart'),
(150, 2, '2026-09-22 11:42:00', 90.00, 'kart'),
(151, 1, '2026-09-22 13:37:00', 700.00, 'kart'),
(152, 2, '2026-09-22 14:53:00', 1030.00, 'kart'),
(153, 1, '2026-09-22 15:03:00', 75.00, 'kart'),
(154, 2, '2026-09-22 16:21:00', 200.00, 'nakit'),
(155, 2, '2026-09-22 18:24:00', 70.00, 'kart'),
(156, 2, '2026-09-22 19:14:00', 190.00, 'kart'),
(157, 2, '2026-09-23 10:45:00', 290.00, 'kart'),
(158, 2, '2026-09-23 11:48:00', 275.00, 'nakit'),
(159, 2, '2026-09-23 13:23:00', 520.00, 'nakit'),
(160, 2, '2026-09-23 16:18:00', 340.00, 'nakit'),
(161, 2, '2026-09-23 17:46:00', 480.00, 'kart'),
(162, 2, '2026-09-23 18:33:00', 490.00, 'nakit'),
(163, 2, '2026-09-24 10:53:00', 325.00, 'kart'),
(164, 2, '2026-09-24 13:14:00', 680.00, 'kart'),
(165, 2, '2026-09-24 15:05:00', 1150.00, 'kart'),
(166, 2, '2026-09-24 18:22:00', 40.00, 'nakit'),
(167, 1, '2026-09-25 10:01:00', 530.00, 'nakit'),
(168, 2, '2026-09-25 13:47:00', 335.00, 'kart'),
(169, 2, '2026-09-25 14:59:00', 470.00, 'nakit'),
(170, 2, '2026-09-25 16:59:00', 90.00, 'kart'),
(171, 2, '2026-09-25 18:43:00', 460.00, 'kart'),
(172, 1, '2026-09-26 10:04:00', 260.00, 'nakit'),
(173, 1, '2026-09-26 12:09:00', 400.00, 'kart'),
(174, 2, '2026-09-26 13:55:00', 540.00, 'nakit'),
(175, 2, '2026-09-26 15:18:00', 500.00, 'kart'),
(176, 1, '2026-09-26 15:41:00', 150.00, 'kart'),
(177, 1, '2026-09-26 17:04:00', 340.00, 'kart'),
(178, 2, '2026-09-26 17:26:00', 935.00, 'nakit'),
(179, 2, '2026-09-26 18:51:00', 270.00, 'nakit'),
(180, 1, '2026-09-27 10:07:00', 525.00, 'kart'),
(181, 2, '2026-09-27 12:00:00', 150.00, 'kart'),
(182, 1, '2026-09-27 12:44:00', 180.00, 'kart'),
(183, 2, '2026-09-27 13:33:00', 250.00, 'nakit'),
(184, 2, '2026-09-27 15:07:00', 570.00, 'nakit'),
(185, 2, '2026-09-27 15:43:00', 500.00, 'kart'),
(186, 2, '2026-09-27 15:49:00', 850.00, 'kart'),
(187, 1, '2026-09-27 17:42:00', 130.00, 'kart'),
(188, 2, '2026-09-27 18:46:00', 200.00, 'kart'),
(189, 1, '2026-09-27 19:52:00', 920.00, 'kart'),
(190, 2, '2026-09-28 11:19:00', 150.00, 'nakit'),
(191, 2, '2026-09-28 13:31:00', 990.00, 'kart'),
(192, 2, '2026-09-28 15:09:00', 475.00, 'kart'),
(193, 1, '2026-09-28 19:12:00', 410.00, 'kart'),
(194, 2, '2026-09-29 11:27:00', 545.00, 'nakit'),
(195, 2, '2026-09-29 12:45:00', 130.00, 'nakit'),
(196, 2, '2026-09-29 15:41:00', 300.00, 'kart'),
(197, 2, '2026-09-29 17:31:00', 100.00, 'kart'),
(198, 2, '2026-09-29 18:27:00', 1185.00, 'kart'),
(199, 2, '2026-09-30 11:19:00', 330.00, 'kart'),
(200, 1, '2026-09-30 12:40:00', 780.00, 'nakit'),
(201, 2, '2026-09-30 13:45:00', 120.00, 'kart'),
(202, 2, '2026-09-30 15:20:00', 660.00, 'nakit'),
(203, 2, '2026-09-30 16:39:00', 510.00, 'kart'),
(204, 2, '2026-09-30 17:14:00', 620.00, 'nakit'),
(205, 2, '2026-09-30 19:33:00', 220.00, 'kart'),
(206, 2, '2026-10-01 10:50:00', 240.00, 'kart'),
(207, 2, '2026-10-01 11:45:00', 100.00, 'nakit'),
(208, 2, '2026-10-01 13:16:00', 90.00, 'nakit'),
(209, 2, '2026-10-01 14:38:00', 100.00, 'nakit'),
(210, 2, '2026-10-01 16:07:00', 580.00, 'kart'),
(211, 1, '2026-10-01 16:52:00', 175.00, 'kart'),
(212, 1, '2026-10-01 18:20:00', 850.00, 'nakit'),
(213, 2, '2026-10-01 19:21:00', 885.00, 'kart'),
(214, 2, '2026-10-02 10:05:00', 390.00, 'kart'),
(215, 2, '2026-10-02 12:49:00', 880.00, 'kart'),
(216, 2, '2026-10-02 14:16:00', 260.00, 'nakit'),
(217, 2, '2026-10-02 16:11:00', 125.00, 'kart'),
(218, 2, '2026-10-02 18:49:00', 40.00, 'kart'),
(219, 2, '2026-10-03 10:55:00', 260.00, 'kart'),
(220, 2, '2026-10-03 12:25:00', 140.00, 'nakit'),
(221, 2, '2026-10-03 13:16:00', 2200.00, 'kart'),
(222, 2, '2026-10-03 14:12:00', 70.00, 'kart'),
(223, 1, '2026-10-03 16:12:00', 300.00, 'nakit'),
(224, 2, '2026-10-03 16:42:00', 350.00, 'kart'),
(225, 1, '2026-10-03 17:38:00', 550.00, 'kart'),
(226, 2, '2026-10-03 19:06:00', 400.00, 'nakit'),
(227, 2, '2026-10-04 11:01:00', 150.00, 'nakit'),
(228, 1, '2026-10-04 11:08:00', 260.00, 'nakit'),
(229, 2, '2026-10-04 12:21:00', 915.00, 'kart'),
(230, 1, '2026-10-04 13:54:00', 80.00, 'kart'),
(231, 2, '2026-10-04 15:07:00', 300.00, 'kart'),
(232, 2, '2026-10-04 16:03:00', 1350.00, 'kart'),
(233, 2, '2026-10-04 16:51:00', 650.00, 'kart'),
(234, 1, '2026-10-04 18:34:00', 175.00, 'kart'),
(235, 2, '2026-10-04 19:43:00', 120.00, 'kart'),
(236, 2, '2026-10-05 10:09:00', 250.00, 'kart'),
(237, 2, '2026-10-05 12:26:00', 480.00, 'kart'),
(238, 2, '2026-10-05 13:18:00', 305.00, 'nakit'),
(239, 2, '2026-10-05 15:12:00', 130.00, 'nakit'),
(240, 2, '2026-10-05 16:32:00', 240.00, 'kart'),
(241, 2, '2026-10-05 16:38:00', 275.00, 'kart'),
(242, 2, '2026-10-05 17:22:00', 225.00, 'kart'),
(243, 2, '2026-10-05 19:05:00', 650.00, 'kart'),
(244, 2, '2026-10-06 12:19:00', 980.00, 'nakit'),
(245, 2, '2026-10-06 12:34:00', 275.00, 'kart'),
(246, 2, '2026-10-06 14:30:00', 890.00, 'kart'),
(247, 1, '2026-10-06 17:27:00', 460.00, 'kart'),
(248, 2, '2026-10-06 18:51:00', 70.00, 'kart'),
(249, 2, '2026-10-07 11:34:00', 270.00, 'nakit'),
(250, 1, '2026-10-07 14:45:00', 75.00, 'kart'),
(251, 1, '2026-10-07 17:00:00', 340.00, 'kart'),
(252, 2, '2026-10-07 17:34:00', 790.00, 'nakit'),
(253, 1, '2026-10-08 11:20:00', 135.00, 'kart'),
(254, 2, '2026-10-08 11:48:00', 670.00, 'kart'),
(255, 2, '2026-10-08 13:49:00', 720.00, 'kart'),
(256, 2, '2026-10-08 14:57:00', 400.00, 'kart'),
(257, 1, '2026-10-08 15:52:00', 760.00, 'nakit'),
(258, 1, '2026-10-08 18:07:00', 355.00, 'nakit'),
(259, 1, '2026-10-08 18:55:00', 275.00, 'kart'),
(260, 2, '2026-10-09 11:10:00', 300.00, 'kart'),
(261, 1, '2026-10-09 12:21:00', 240.00, 'kart'),
(262, 1, '2026-10-09 15:53:00', 1080.00, 'nakit'),
(263, 1, '2026-10-09 17:25:00', 1025.00, 'kart'),
(264, 1, '2026-10-09 19:00:00', 470.00, 'kart'),
(265, 2, '2026-10-10 10:10:00', 750.00, 'nakit'),
(266, 2, '2026-10-10 11:09:00', 380.00, 'kart'),
(267, 2, '2026-10-10 12:58:00', 200.00, 'kart'),
(268, 2, '2026-10-10 13:52:00', 150.00, 'nakit'),
(269, 2, '2026-10-10 14:35:00', 180.00, 'kart'),
(270, 2, '2026-10-10 15:22:00', 780.00, 'kart'),
(271, 1, '2026-10-10 16:16:00', 250.00, 'kart'),
(272, 2, '2026-10-10 16:51:00', 390.00, 'nakit'),
(273, 2, '2026-10-10 17:07:00', 580.00, 'kart'),
(274, 2, '2026-10-10 18:19:00', 320.00, 'nakit'),
(275, 2, '2026-10-10 19:17:00', 260.00, 'kart'),
(276, 2, '2026-10-11 10:41:00', 260.00, 'nakit'),
(277, 2, '2026-10-11 11:18:00', 175.00, 'kart'),
(278, 2, '2026-10-11 12:07:00', 335.00, 'nakit'),
(279, 2, '2026-10-11 13:33:00', 780.00, 'kart'),
(280, 2, '2026-10-11 13:34:00', 220.00, 'kart'),
(281, 2, '2026-10-11 14:11:00', 210.00, 'kart'),
(282, 1, '2026-10-11 15:13:00', 150.00, 'kart'),
(283, 1, '2026-10-11 16:14:00', 630.00, 'nakit'),
(284, 1, '2026-10-11 17:50:00', 415.00, 'kart'),
(285, 2, '2026-10-11 18:54:00', 100.00, 'kart'),
(286, 2, '2026-10-11 19:57:00', 675.00, 'nakit'),
(287, 2, '2026-10-12 10:21:00', 60.00, 'nakit'),
(288, 2, '2026-10-12 12:53:00', 500.00, 'kart'),
(289, 1, '2026-10-12 14:53:00', 450.00, 'kart'),
(290, 2, '2026-10-12 15:09:00', 1070.00, 'kart'),
(291, 2, '2026-10-12 16:59:00', 805.00, 'kart'),
(292, 2, '2026-10-12 18:48:00', 250.00, 'kart'),
(293, 2, '2026-10-13 10:55:00', 135.00, 'kart'),
(294, 2, '2026-10-13 13:16:00', 150.00, 'kart'),
(295, 2, '2026-10-13 14:29:00', 175.00, 'kart'),
(296, 2, '2026-10-13 15:42:00', 350.00, 'kart'),
(297, 1, '2026-10-13 17:29:00', 50.00, 'kart'),
(298, 2, '2026-10-13 19:24:00', 240.00, 'kart'),
(299, 2, '2026-10-14 11:19:00', 570.00, 'kart'),
(300, 2, '2026-10-14 12:03:00', 270.00, 'nakit'),
(301, 2, '2026-10-14 13:37:00', 170.00, 'kart'),
(302, 1, '2026-10-14 14:39:00', 470.00, 'nakit'),
(303, 2, '2026-10-14 16:43:00', 220.00, 'kart'),
(304, 2, '2026-10-14 18:18:00', 820.00, 'kart'),
(305, 2, '2026-10-14 19:17:00', 900.00, 'nakit'),
(306, 2, '2026-10-15 10:53:00', 40.00, 'kart'),
(307, 2, '2026-10-15 12:25:00', 1300.00, 'kart'),
(308, 2, '2026-10-15 13:27:00', 560.00, 'nakit'),
(309, 1, '2026-10-15 13:56:00', 570.00, 'kart'),
(310, 2, '2026-10-15 15:13:00', 450.00, 'kart'),
(311, 1, '2026-10-15 17:11:00', 110.00, 'nakit'),
(312, 2, '2026-10-15 18:01:00', 400.00, 'nakit'),
(313, 2, '2026-10-15 19:31:00', 280.00, 'kart'),
(314, 2, '2026-10-16 11:06:00', 235.00, 'nakit'),
(315, 2, '2026-10-16 12:50:00', 125.00, 'nakit'),
(316, 1, '2026-10-16 16:53:00', 350.00, 'kart'),
(317, 2, '2026-10-16 19:34:00', 1200.00, 'kart'),
(318, 1, '2026-10-17 10:41:00', 250.00, 'kart'),
(319, 2, '2026-10-17 10:57:00', 340.00, 'nakit'),
(320, 2, '2026-10-17 12:35:00', 1200.00, 'nakit'),
(321, 1, '2026-10-17 12:43:00', 1400.00, 'kart'),
(322, 1, '2026-10-17 13:38:00', 655.00, 'kart'),
(323, 2, '2026-10-17 15:26:00', 375.00, 'kart'),
(324, 2, '2026-10-17 15:28:00', 140.00, 'kart'),
(325, 2, '2026-10-17 17:04:00', 340.00, 'nakit'),
(326, 2, '2026-10-17 17:27:00', 110.00, 'kart'),
(327, 2, '2026-10-17 18:44:00', 825.00, 'kart'),
(328, 1, '2026-10-17 19:28:00', 550.00, 'kart'),
(329, 2, '2026-10-18 11:02:00', 460.00, 'kart'),
(330, 2, '2026-10-18 11:37:00', 615.00, 'nakit'),
(331, 2, '2026-10-18 13:18:00', 375.00, 'kart'),
(332, 1, '2026-10-18 14:51:00', 510.00, 'nakit'),
(333, 2, '2026-10-18 15:41:00', 350.00, 'kart'),
(334, 2, '2026-10-18 17:24:00', 840.00, 'nakit'),
(335, 2, '2026-10-18 18:10:00', 50.00, 'nakit'),
(336, 1, '2026-10-18 19:51:00', 200.00, 'kart'),
(337, 2, '2026-10-19 10:19:00', 360.00, 'nakit'),
(338, 2, '2026-10-19 12:55:00', 1000.00, 'kart'),
(339, 2, '2026-10-19 13:39:00', 390.00, 'nakit'),
(340, 2, '2026-10-19 14:43:00', 640.00, 'nakit'),
(341, 2, '2026-10-19 16:05:00', 550.00, 'kart'),
(342, 2, '2026-10-19 18:08:00', 500.00, 'kart'),
(343, 2, '2026-10-19 19:50:00', 245.00, 'kart'),
(344, 1, '2026-10-20 10:05:00', 700.00, 'kart'),
(345, 2, '2026-10-20 12:22:00', 300.00, 'kart'),
(346, 2, '2026-10-20 13:19:00', 350.00, 'kart'),
(347, 1, '2026-10-20 14:54:00', 375.00, 'nakit'),
(348, 2, '2026-10-20 15:55:00', 1100.00, 'nakit'),
(349, 2, '2026-10-20 16:55:00', 390.00, 'kart'),
(350, 2, '2026-10-20 18:16:00', 560.00, 'kart'),
(351, 2, '2026-10-20 19:19:00', 550.00, 'kart'),
(352, 2, '2026-10-21 10:26:00', 140.00, 'kart'),
(353, 1, '2026-10-21 12:06:00', 850.00, 'kart'),
(354, 1, '2026-10-21 13:00:00', 400.00, 'nakit'),
(355, 2, '2026-10-21 14:19:00', 310.00, 'kart'),
(356, 1, '2026-10-21 15:47:00', 220.00, 'kart'),
(357, 2, '2026-10-21 16:55:00', 340.00, 'kart'),
(358, 1, '2026-10-21 18:35:00', 345.00, 'nakit'),
(359, 2, '2026-10-21 18:50:00', 250.00, 'kart'),
(360, 2, '2026-10-22 11:34:00', 585.00, 'nakit'),
(361, 2, '2026-10-22 12:18:00', 560.00, 'kart'),
(362, 1, '2026-10-22 14:30:00', 340.00, 'kart'),
(363, 2, '2026-10-22 16:22:00', 610.00, 'kart'),
(364, 2, '2026-10-22 19:36:00', 1270.00, 'nakit'),
(365, 2, '2026-10-23 10:34:00', 1245.00, 'nakit'),
(366, 1, '2026-10-23 11:47:00', 500.00, 'nakit'),
(367, 1, '2026-10-23 13:39:00', 175.00, 'nakit'),
(368, 2, '2026-10-23 14:20:00', 150.00, 'kart'),
(369, 2, '2026-10-23 16:10:00', 300.00, 'kart'),
(370, 2, '2026-10-23 18:27:00', 320.00, 'kart'),
(371, 2, '2026-10-23 19:17:00', 390.00, 'kart'),
(372, 1, '2026-10-24 10:54:00', 200.00, 'kart'),
(373, 1, '2026-10-24 11:53:00', 375.00, 'kart'),
(374, 1, '2026-10-24 13:40:00', 150.00, 'kart'),
(375, 1, '2026-10-24 14:12:00', 200.00, 'nakit'),
(376, 2, '2026-10-24 15:19:00', 280.00, 'nakit'),
(377, 1, '2026-10-24 16:58:00', 285.00, 'kart'),
(378, 2, '2026-10-24 17:34:00', 350.00, 'kart'),
(379, 2, '2026-10-24 19:07:00', 110.00, 'nakit'),
(380, 1, '2026-10-25 10:15:00', 200.00, 'kart'),
(381, 2, '2026-10-25 11:17:00', 1280.00, 'kart'),
(382, 2, '2026-10-25 12:22:00', 190.00, 'kart'),
(383, 2, '2026-10-25 14:11:00', 950.00, 'nakit'),
(384, 1, '2026-10-25 15:27:00', 760.00, 'kart'),
(385, 2, '2026-10-25 15:55:00', 210.00, 'kart'),
(386, 2, '2026-10-25 17:23:00', 1200.00, 'kart'),
(387, 2, '2026-10-25 17:59:00', 200.00, 'kart'),
(388, 2, '2026-10-25 19:20:00', 120.00, 'nakit'),
(389, 2, '2026-10-26 11:14:00', 1200.00, 'kart'),
(390, 1, '2026-10-26 12:25:00', 300.00, 'kart'),
(391, 1, '2026-10-26 13:39:00', 470.00, 'kart'),
(392, 1, '2026-10-26 14:13:00', 820.00, 'kart'),
(393, 2, '2026-10-26 15:54:00', 195.00, 'kart'),
(394, 2, '2026-10-26 16:15:00', 415.00, 'kart'),
(395, 2, '2026-10-26 18:08:00', 210.00, 'kart'),
(396, 1, '2026-10-26 19:14:00', 900.00, 'kart'),
(397, 2, '2026-10-27 10:55:00', 110.00, 'kart'),
(398, 2, '2026-10-27 14:54:00', 1020.00, 'nakit'),
(399, 1, '2026-10-27 17:21:00', 230.00, 'nakit'),
(400, 1, '2026-10-27 19:23:00', 230.00, 'kart'),
(401, 2, '2026-10-28 10:54:00', 540.00, 'nakit'),
(402, 2, '2026-10-28 13:01:00', 1070.00, 'nakit'),
(403, 1, '2026-10-28 16:21:00', 170.00, 'kart'),
(404, 2, '2026-10-28 18:10:00', 200.00, 'kart'),
(405, 2, '2026-10-29 11:03:00', 1050.00, 'nakit'),
(406, 2, '2026-10-29 12:05:00', 425.00, 'kart'),
(407, 2, '2026-10-29 13:44:00', 170.00, 'kart'),
(408, 1, '2026-10-29 14:58:00', 375.00, 'kart'),
(409, 2, '2026-10-29 15:24:00', 210.00, 'nakit'),
(410, 2, '2026-10-29 15:46:00', 550.00, 'nakit'),
(411, 2, '2026-10-29 16:55:00', 340.00, 'nakit'),
(412, 2, '2026-10-29 18:00:00', 425.00, 'nakit'),
(413, 2, '2026-10-29 19:48:00', 475.00, 'nakit'),
(414, 2, '2026-10-30 11:32:00', 245.00, 'kart'),
(415, 2, '2026-10-30 14:01:00', 380.00, 'kart'),
(416, 2, '2026-10-30 15:52:00', 230.00, 'kart'),
(417, 2, '2026-10-30 17:43:00', 1080.00, 'kart'),
(418, 2, '2026-10-31 10:37:00', 150.00, 'nakit'),
(419, 1, '2026-10-31 11:39:00', 1450.00, 'kart'),
(420, 1, '2026-10-31 13:11:00', 535.00, 'kart'),
(421, 1, '2026-10-31 13:35:00', 760.00, 'kart'),
(422, 2, '2026-10-31 15:21:00', 420.00, 'nakit'),
(423, 2, '2026-10-31 16:27:00', 950.00, 'kart'),
(424, 2, '2026-10-31 16:51:00', 700.00, 'kart'),
(425, 2, '2026-10-31 18:52:00', 285.00, 'kart'),
(426, 1, '2026-10-31 19:01:00', 395.00, 'kart'),
(427, 2, '2026-11-01 10:42:00', 300.00, 'kart'),
(428, 2, '2026-11-01 12:44:00', 80.00, 'nakit'),
(429, 2, '2026-11-01 13:02:00', 880.00, 'nakit'),
(430, 2, '2026-11-01 14:40:00', 495.00, 'kart'),
(431, 1, '2026-11-01 17:05:00', 130.00, 'kart'),
(432, 2, '2026-11-01 18:26:00', 90.00, 'kart'),
(433, 2, '2026-11-01 18:53:00', 290.00, 'nakit'),
(434, 2, '2026-11-02 11:36:00', 510.00, 'kart'),
(435, 1, '2026-11-02 13:59:00', 1010.00, 'nakit'),
(436, 2, '2026-11-02 15:23:00', 520.00, 'nakit'),
(437, 2, '2026-11-02 17:59:00', 100.00, 'kart'),
(438, 2, '2026-11-02 19:02:00', 1100.00, 'nakit'),
(439, 1, '2026-11-03 10:44:00', 100.00, 'kart'),
(440, 2, '2026-11-03 12:51:00', 2180.00, 'nakit'),
(441, 2, '2026-11-03 14:12:00', 210.00, 'nakit'),
(442, 1, '2026-11-03 16:33:00', 735.00, 'nakit'),
(443, 1, '2026-11-03 19:12:00', 100.00, 'kart'),
(444, 2, '2026-11-04 10:15:00', 165.00, 'kart'),
(445, 2, '2026-11-04 12:40:00', 340.00, 'kart'),
(446, 2, '2026-11-04 14:59:00', 585.00, 'nakit'),
(447, 2, '2026-11-04 15:01:00', 375.00, 'kart'),
(448, 1, '2026-11-04 18:01:00', 135.00, 'kart'),
(449, 1, '2026-11-04 18:58:00', 100.00, 'kart'),
(450, 2, '2026-11-05 10:24:00', 400.00, 'kart'),
(451, 1, '2026-11-05 12:20:00', 100.00, 'kart'),
(452, 1, '2026-11-05 14:02:00', 560.00, 'kart'),
(453, 1, '2026-11-05 16:10:00', 135.00, 'nakit'),
(454, 1, '2026-11-05 18:11:00', 110.00, 'nakit'),
(455, 2, '2026-11-05 19:21:00', 390.00, 'kart'),
(456, 1, '2026-11-06 10:07:00', 240.00, 'kart'),
(457, 1, '2026-11-06 13:04:00', 415.00, 'nakit'),
(458, 2, '2026-11-06 14:53:00', 100.00, 'kart'),
(459, 2, '2026-11-06 15:31:00', 110.00, 'nakit'),
(460, 1, '2026-11-06 17:09:00', 720.00, 'nakit'),
(461, 1, '2026-11-06 19:28:00', 220.00, 'kart'),
(462, 2, '2026-11-07 10:07:00', 340.00, 'kart'),
(463, 2, '2026-11-07 11:40:00', 300.00, 'nakit'),
(464, 2, '2026-11-07 12:27:00', 1425.00, 'kart'),
(465, 1, '2026-11-07 13:16:00', 1140.00, 'nakit'),
(466, 2, '2026-11-07 14:14:00', 450.00, 'nakit'),
(467, 2, '2026-11-07 15:33:00', 350.00, 'kart'),
(468, 1, '2026-11-07 16:44:00', 1000.00, 'kart'),
(469, 1, '2026-11-07 17:38:00', 75.00, 'kart'),
(470, 1, '2026-11-07 18:56:00', 355.00, 'nakit'),
(471, 2, '2026-11-07 19:07:00', 680.00, 'kart'),
(472, 2, '2026-11-08 10:25:00', 450.00, 'nakit'),
(473, 2, '2026-11-08 12:02:00', 330.00, 'kart'),
(474, 2, '2026-11-08 12:39:00', 490.00, 'kart'),
(475, 2, '2026-11-08 13:40:00', 560.00, 'nakit'),
(476, 2, '2026-11-08 14:32:00', 340.00, 'kart'),
(477, 2, '2026-11-08 15:19:00', 600.00, 'kart'),
(478, 2, '2026-11-08 15:38:00', 600.00, 'kart'),
(479, 2, '2026-11-08 16:02:00', 175.00, 'nakit'),
(480, 1, '2026-11-08 17:22:00', 40.00, 'kart'),
(481, 1, '2026-11-08 17:55:00', 100.00, 'kart'),
(482, 2, '2026-11-08 19:06:00', 340.00, 'kart'),
(483, 2, '2026-11-09 11:09:00', 175.00, 'kart'),
(484, 2, '2026-11-09 14:46:00', 200.00, 'nakit'),
(485, 2, '2026-11-09 16:49:00', 700.00, 'kart'),
(486, 2, '2026-11-09 18:32:00', 150.00, 'nakit'),
(487, 1, '2026-11-10 10:40:00', 280.00, 'nakit'),
(488, 1, '2026-11-10 14:34:00', 200.00, 'nakit'),
(489, 1, '2026-11-10 15:03:00', 1020.00, 'nakit'),
(490, 1, '2026-11-10 18:47:00', 570.00, 'nakit'),
(491, 1, '2026-11-11 10:43:00', 480.00, 'nakit'),
(492, 2, '2026-11-11 11:48:00', 400.00, 'kart'),
(493, 1, '2026-11-11 13:10:00', 110.00, 'nakit'),
(494, 1, '2026-11-11 14:00:00', 130.00, 'kart'),
(495, 1, '2026-11-11 15:48:00', 545.00, 'nakit'),
(496, 2, '2026-11-11 17:03:00', 355.00, 'nakit'),
(497, 2, '2026-11-11 18:16:00', 340.00, 'nakit'),
(498, 2, '2026-11-11 18:51:00', 1200.00, 'kart'),
(499, 2, '2026-11-12 11:56:00', 170.00, 'kart'),
(500, 1, '2026-11-12 13:27:00', 150.00, 'kart'),
(501, 2, '2026-11-12 14:59:00', 1050.00, 'kart'),
(502, 2, '2026-11-12 17:57:00', 50.00, 'nakit'),
(503, 2, '2026-11-12 19:17:00', 400.00, 'kart'),
(504, 2, '2026-11-13 11:07:00', 220.00, 'nakit'),
(505, 2, '2026-11-13 13:50:00', 800.00, 'nakit'),
(506, 2, '2026-11-13 15:33:00', 70.00, 'nakit'),
(507, 2, '2026-11-13 16:11:00', 110.00, 'nakit'),
(508, 1, '2026-11-13 19:17:00', 180.00, 'kart'),
(509, 2, '2026-11-14 10:05:00', 500.00, 'kart'),
(510, 2, '2026-11-14 11:11:00', 90.00, 'kart'),
(511, 2, '2026-11-14 12:31:00', 1320.00, 'kart'),
(512, 2, '2026-11-14 13:41:00', 245.00, 'nakit'),
(513, 1, '2026-11-14 14:32:00', 1040.00, 'kart'),
(514, 1, '2026-11-14 15:17:00', 610.00, 'nakit'),
(515, 1, '2026-11-14 16:50:00', 130.00, 'kart'),
(516, 2, '2026-11-14 17:37:00', 1855.00, 'kart'),
(517, 1, '2026-11-14 18:34:00', 530.00, 'nakit'),
(518, 2, '2026-11-14 19:04:00', 250.00, 'kart'),
(519, 1, '2026-11-15 10:14:00', 500.00, 'kart'),
(520, 2, '2026-11-15 11:42:00', 340.00, 'kart'),
(521, 1, '2026-11-15 12:49:00', 170.00, 'kart'),
(522, 1, '2026-11-15 14:05:00', 300.00, 'kart'),
(523, 2, '2026-11-15 15:42:00', 350.00, 'kart'),
(524, 2, '2026-11-15 16:51:00', 1200.00, 'nakit'),
(525, 2, '2026-11-15 18:30:00', 740.00, 'nakit'),
(526, 2, '2026-11-15 19:49:00', 400.00, 'kart'),
(527, 2, '2026-11-16 11:07:00', 435.00, 'nakit'),
(528, 1, '2026-11-16 12:09:00', 170.00, 'kart'),
(529, 1, '2026-11-16 13:18:00', 590.00, 'nakit'),
(530, 1, '2026-11-16 15:39:00', 490.00, 'nakit'),
(531, 2, '2026-11-16 16:16:00', 550.00, 'kart'),
(532, 1, '2026-11-16 18:03:00', 670.00, 'kart'),
(533, 1, '2026-11-16 19:36:00', 650.00, 'kart'),
(534, 2, '2026-11-17 11:01:00', 340.00, 'nakit'),
(535, 2, '2026-11-17 12:10:00', 580.00, 'kart'),
(536, 1, '2026-11-17 12:57:00', 410.00, 'kart'),
(537, 2, '2026-11-17 14:17:00', 150.00, 'nakit'),
(538, 1, '2026-11-17 15:20:00', 150.00, 'nakit'),
(539, 2, '2026-11-17 16:20:00', 475.00, 'kart'),
(540, 2, '2026-11-17 17:40:00', 450.00, 'nakit'),
(541, 2, '2026-11-17 18:57:00', 890.00, 'kart'),
(542, 2, '2026-11-18 10:58:00', 750.00, 'kart'),
(543, 2, '2026-11-18 12:43:00', 200.00, 'kart'),
(544, 1, '2026-11-18 13:09:00', 665.00, 'kart'),
(545, 2, '2026-11-18 13:10:00', 340.00, 'kart'),
(546, 1, '2026-11-18 14:29:00', 750.00, 'kart'),
(547, 2, '2026-11-18 16:02:00', 135.00, 'nakit'),
(548, 2, '2026-11-18 17:50:00', 1475.00, 'nakit'),
(549, 2, '2026-11-18 18:45:00', 150.00, 'kart'),
(550, 2, '2026-11-19 11:45:00', 600.00, 'nakit'),
(551, 2, '2026-11-19 13:58:00', 140.00, 'nakit'),
(552, 2, '2026-11-19 16:45:00', 300.00, 'kart'),
(553, 2, '2026-11-19 19:30:00', 300.00, 'kart'),
(554, 2, '2026-11-20 10:54:00', 1025.00, 'kart'),
(555, 2, '2026-11-20 13:21:00', 700.00, 'kart'),
(556, 2, '2026-11-20 14:01:00', 210.00, 'kart'),
(557, 1, '2026-11-20 17:49:00', 390.00, 'kart'),
(558, 1, '2026-11-20 18:46:00', 960.00, 'kart'),
(559, 2, '2026-11-21 11:22:00', 300.00, 'kart'),
(560, 2, '2026-11-21 11:53:00', 460.00, 'kart'),
(561, 2, '2026-11-21 13:41:00', 350.00, 'kart'),
(562, 1, '2026-11-21 14:21:00', 460.00, 'nakit'),
(563, 2, '2026-11-21 17:05:00', 110.00, 'kart'),
(564, 2, '2026-11-21 17:21:00', 350.00, 'nakit'),
(565, 2, '2026-11-21 19:44:00', 1100.00, 'nakit'),
(566, 1, '2026-11-22 10:59:00', 250.00, 'kart'),
(567, 2, '2026-11-22 11:43:00', 1060.00, 'kart'),
(568, 2, '2026-11-22 12:08:00', 2050.00, 'kart'),
(569, 1, '2026-11-22 13:17:00', 550.00, 'nakit'),
(570, 1, '2026-11-22 14:57:00', 730.00, 'nakit'),
(571, 2, '2026-11-22 15:04:00', 1100.00, 'nakit'),
(572, 2, '2026-11-22 16:28:00', 120.00, 'kart'),
(573, 2, '2026-11-22 17:22:00', 390.00, 'nakit'),
(574, 2, '2026-11-22 18:12:00', 300.00, 'kart'),
(575, 2, '2026-11-22 19:08:00', 120.00, 'kart'),
(576, 1, '2026-11-23 12:27:00', 135.00, 'nakit'),
(577, 2, '2026-11-23 12:40:00', 175.00, 'kart'),
(578, 1, '2026-11-23 16:00:00', 645.00, 'kart'),
(579, 1, '2026-11-23 18:33:00', 135.00, 'nakit'),
(580, 2, '2026-11-24 11:42:00', 350.00, 'nakit'),
(581, 2, '2026-11-24 13:26:00', 550.00, 'kart'),
(582, 2, '2026-11-24 14:35:00', 305.00, 'nakit'),
(583, 1, '2026-11-24 17:54:00', 400.00, 'nakit'),
(584, 1, '2026-11-24 18:25:00', 510.00, 'kart'),
(585, 1, '2026-11-25 10:04:00', 200.00, 'nakit'),
(586, 2, '2026-11-25 12:32:00', 300.00, 'nakit'),
(587, 1, '2026-11-25 14:42:00', 810.00, 'kart'),
(588, 2, '2026-11-25 16:37:00', 460.00, 'nakit'),
(589, 1, '2026-11-25 18:38:00', 100.00, 'nakit'),
(590, 1, '2026-11-26 10:46:00', 100.00, 'kart'),
(591, 2, '2026-11-26 12:24:00', 595.00, 'nakit'),
(592, 2, '2026-11-26 13:21:00', 325.00, 'nakit'),
(593, 1, '2026-11-26 16:28:00', 490.00, 'nakit'),
(594, 2, '2026-11-26 16:48:00', 230.00, 'kart'),
(595, 2, '2026-11-26 19:49:00', 125.00, 'kart'),
(596, 1, '2026-11-27 11:54:00', 370.00, 'nakit'),
(597, 2, '2026-11-27 12:48:00', 270.00, 'nakit'),
(598, 1, '2026-11-27 15:31:00', 60.00, 'kart'),
(599, 1, '2026-11-27 16:45:00', 450.00, 'nakit'),
(600, 1, '2026-11-27 18:52:00', 220.00, 'kart');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `satis_detay`
--

DROP TABLE IF EXISTS `satis_detay`;
CREATE TABLE IF NOT EXISTS `satis_detay` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `satis_id` int UNSIGNED NOT NULL,
  `urun_id` int UNSIGNED NOT NULL,
  `adet` int UNSIGNED NOT NULL,
  `birim_fiyat` decimal(10,2) NOT NULL,
  `alis_fiyati` decimal(10,2) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_sd_urun` (`urun_id`),
  KEY `fk_sd_satis` (`satis_id`)
) ENGINE=InnoDB AUTO_INCREMENT=958 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `satis_detay`
--

INSERT INTO `satis_detay` (`id`, `satis_id`, `urun_id`, `adet`, `birim_fiyat`, `alis_fiyati`) VALUES
(1, 1, 100, 1, 110.00, 65.00),
(2, 2, 13, 1, 400.00, 300.00),
(3, 2, 45, 1, 220.00, 170.00),
(4, 3, 20, 1, 100.00, 60.00),
(5, 4, 1, 1, 150.00, 100.00),
(6, 4, 107, 1, 190.00, 140.00),
(7, 4, 69, 1, 350.00, 250.00),
(8, 5, 126, 1, 1000.00, 750.00),
(9, 6, 43, 2, 150.00, 100.00),
(10, 7, 79, 1, 125.00, 75.00),
(11, 7, 45, 1, 220.00, 170.00),
(12, 8, 85, 1, 125.00, 85.00),
(13, 8, 31, 1, 700.00, 500.00),
(14, 9, 96, 1, 70.00, 40.00),
(15, 10, 47, 1, 375.00, 350.00),
(16, 10, 118, 2, 230.00, 180.00),
(17, 11, 12, 2, 400.00, 300.00),
(18, 12, 80, 1, 100.00, 60.00),
(19, 13, 80, 1, 100.00, 60.00),
(20, 14, 17, 1, 90.00, 50.00),
(21, 15, 17, 1, 90.00, 50.00),
(22, 15, 146, 1, 350.00, 250.00),
(23, 16, 4, 1, 135.00, 85.00),
(24, 17, 106, 1, 110.00, 65.00),
(25, 18, 98, 1, 70.00, 40.00),
(26, 19, 96, 1, 70.00, 40.00),
(27, 20, 82, 1, 100.00, 60.00),
(28, 21, 61, 1, 200.00, 150.00),
(29, 22, 41, 2, 230.00, 100.00),
(30, 22, 4, 1, 135.00, 85.00),
(31, 23, 89, 1, 150.00, 100.00),
(32, 24, 24, 1, 650.00, 400.00),
(33, 25, 40, 1, 550.00, 400.00),
(34, 25, 52, 2, 100.00, 50.00),
(35, 25, 104, 1, 120.00, 70.00),
(36, 26, 19, 1, 50.00, 30.00),
(37, 26, 141, 2, 460.00, 300.00),
(38, 27, 61, 1, 200.00, 150.00),
(39, 27, 142, 1, 375.00, 250.00),
(40, 27, 81, 2, 250.00, 200.00),
(41, 28, 76, 1, 40.00, 25.00),
(42, 29, 67, 1, 110.00, 65.00),
(43, 30, 2, 1, 150.00, 100.00),
(44, 31, 77, 1, 100.00, 60.00),
(45, 31, 87, 1, 150.00, 100.00),
(46, 32, 20, 1, 100.00, 60.00),
(47, 33, 52, 1, 100.00, 50.00),
(48, 34, 121, 1, 245.00, 195.00),
(49, 34, 19, 1, 50.00, 30.00),
(50, 34, 114, 1, 500.00, 400.00),
(51, 35, 95, 2, 200.00, 100.00),
(52, 35, 45, 1, 220.00, 170.00),
(53, 35, 99, 2, 50.00, 30.00),
(54, 36, 63, 1, 275.00, 250.00),
(55, 37, 17, 2, 90.00, 50.00),
(56, 37, 74, 1, 330.00, 280.00),
(57, 37, 1, 1, 150.00, 100.00),
(58, 38, 20, 1, 100.00, 60.00),
(59, 39, 107, 1, 190.00, 140.00),
(60, 39, 82, 2, 100.00, 60.00),
(61, 40, 25, 1, 200.00, 150.00),
(62, 40, 42, 2, 400.00, 300.00),
(63, 41, 46, 2, 390.00, 280.00),
(64, 41, 6, 1, 175.00, 125.00),
(65, 42, 62, 2, 350.00, 300.00),
(66, 42, 99, 1, 50.00, 30.00),
(67, 42, 85, 1, 125.00, 85.00),
(68, 43, 5, 1, 175.00, 125.00),
(69, 44, 85, 1, 125.00, 85.00),
(70, 44, 60, 1, 280.00, 230.00),
(71, 45, 117, 2, 200.00, 150.00),
(72, 46, 76, 1, 40.00, 25.00),
(73, 47, 122, 1, 480.00, 380.00),
(74, 48, 7, 1, 175.00, 125.00),
(75, 48, 71, 1, 120.00, 60.00),
(76, 49, 43, 2, 150.00, 100.00),
(77, 49, 78, 1, 55.00, 35.00),
(78, 50, 94, 1, 90.00, 55.00),
(79, 50, 137, 1, 860.00, 700.00),
(80, 51, 90, 2, 1400.00, 1000.00),
(81, 51, 29, 1, 170.00, 120.00),
(82, 52, 26, 1, 150.00, 120.00),
(83, 52, 103, 1, 135.00, 85.00),
(84, 52, 43, 1, 150.00, 100.00),
(85, 53, 21, 1, 75.00, 40.00),
(86, 53, 99, 1, 50.00, 30.00),
(87, 54, 5, 1, 175.00, 125.00),
(88, 55, 63, 1, 275.00, 250.00),
(89, 56, 1, 1, 150.00, 100.00),
(90, 57, 23, 1, 390.00, 250.00),
(91, 57, 92, 1, 135.00, 85.00),
(92, 58, 61, 1, 200.00, 150.00),
(93, 59, 100, 1, 110.00, 65.00),
(94, 60, 79, 2, 125.00, 75.00),
(95, 60, 96, 1, 70.00, 40.00),
(96, 60, 118, 1, 230.00, 180.00),
(97, 61, 53, 1, 200.00, 150.00),
(98, 61, 2, 2, 150.00, 100.00),
(99, 62, 151, 1, 650.00, 550.00),
(100, 63, 13, 1, 400.00, 300.00),
(101, 63, 97, 1, 80.00, 50.00),
(102, 64, 78, 1, 55.00, 35.00),
(103, 64, 67, 2, 110.00, 65.00),
(104, 65, 4, 1, 135.00, 85.00),
(105, 65, 86, 1, 150.00, 100.00),
(106, 66, 15, 1, 150.00, 100.00),
(107, 66, 101, 1, 250.00, 200.00),
(108, 67, 86, 1, 150.00, 100.00),
(109, 68, 9, 2, 200.00, 150.00),
(110, 68, 88, 1, 260.00, 200.00),
(111, 69, 9, 1, 200.00, 150.00),
(112, 69, 82, 2, 100.00, 60.00),
(113, 69, 26, 1, 150.00, 120.00),
(114, 70, 85, 1, 125.00, 85.00),
(115, 70, 26, 2, 150.00, 120.00),
(116, 70, 19, 2, 50.00, 30.00),
(117, 71, 69, 1, 350.00, 250.00),
(118, 71, 91, 1, 130.00, 80.00),
(119, 72, 29, 2, 170.00, 120.00),
(120, 72, 6, 1, 175.00, 125.00),
(121, 73, 103, 1, 135.00, 85.00),
(122, 74, 103, 1, 135.00, 85.00),
(123, 75, 54, 1, 60.00, 35.00),
(124, 76, 104, 1, 120.00, 70.00),
(125, 77, 143, 1, 480.00, 350.00),
(126, 78, 21, 1, 75.00, 40.00),
(127, 79, 52, 1, 100.00, 50.00),
(128, 79, 38, 1, 250.00, 150.00),
(129, 80, 18, 1, 180.00, 130.00),
(130, 80, 146, 1, 350.00, 250.00),
(131, 81, 106, 1, 110.00, 65.00),
(132, 82, 52, 1, 100.00, 50.00),
(133, 82, 72, 1, 350.00, 300.00),
(134, 83, 18, 1, 180.00, 130.00),
(135, 84, 51, 2, 375.00, 325.00),
(136, 84, 124, 1, 250.00, 200.00),
(137, 85, 44, 1, 170.00, 120.00),
(138, 86, 59, 1, 500.00, 400.00),
(139, 87, 84, 1, 200.00, 150.00),
(140, 88, 42, 1, 400.00, 300.00),
(141, 89, 26, 2, 150.00, 120.00),
(142, 89, 73, 1, 560.00, 460.00),
(143, 90, 44, 2, 170.00, 120.00),
(144, 90, 93, 2, 40.00, 25.00),
(145, 91, 95, 2, 200.00, 100.00),
(146, 92, 96, 1, 70.00, 40.00),
(147, 92, 8, 1, 250.00, 200.00),
(148, 93, 91, 1, 130.00, 80.00),
(149, 94, 40, 2, 550.00, 400.00),
(150, 94, 17, 1, 90.00, 50.00),
(151, 94, 100, 2, 110.00, 65.00),
(152, 95, 121, 2, 245.00, 195.00),
(153, 95, 25, 1, 200.00, 150.00),
(154, 96, 99, 1, 50.00, 30.00),
(155, 96, 13, 1, 400.00, 300.00),
(156, 96, 22, 1, 470.00, 290.00),
(157, 97, 18, 1, 180.00, 130.00),
(158, 98, 78, 1, 55.00, 35.00),
(159, 99, 47, 1, 375.00, 350.00),
(160, 100, 54, 1, 60.00, 35.00),
(161, 101, 82, 1, 100.00, 60.00),
(162, 102, 26, 1, 150.00, 120.00),
(163, 102, 108, 1, 350.00, 250.00),
(164, 102, 121, 1, 245.00, 195.00),
(165, 103, 9, 1, 200.00, 150.00),
(166, 103, 82, 2, 100.00, 60.00),
(167, 104, 76, 1, 40.00, 25.00),
(168, 104, 94, 2, 90.00, 55.00),
(169, 105, 84, 1, 200.00, 150.00),
(170, 106, 78, 1, 55.00, 35.00),
(171, 107, 88, 1, 260.00, 200.00),
(172, 107, 105, 1, 200.00, 150.00),
(173, 107, 54, 1, 60.00, 35.00),
(174, 108, 20, 2, 100.00, 60.00),
(175, 109, 71, 2, 120.00, 60.00),
(176, 109, 80, 1, 100.00, 60.00),
(177, 110, 118, 2, 230.00, 180.00),
(178, 111, 39, 2, 340.00, 250.00),
(179, 111, 80, 1, 100.00, 60.00),
(180, 112, 28, 1, 150.00, 100.00),
(181, 113, 17, 2, 90.00, 50.00),
(182, 114, 41, 1, 230.00, 100.00),
(183, 114, 6, 1, 175.00, 125.00),
(184, 115, 100, 1, 110.00, 65.00),
(185, 115, 17, 1, 90.00, 50.00),
(186, 116, 87, 1, 150.00, 100.00),
(187, 117, 104, 1, 120.00, 70.00),
(188, 117, 116, 2, 210.00, 160.00),
(189, 118, 60, 1, 280.00, 230.00),
(190, 118, 67, 1, 110.00, 65.00),
(191, 118, 6, 1, 175.00, 125.00),
(192, 119, 103, 1, 135.00, 85.00),
(193, 120, 70, 2, 550.00, 350.00),
(194, 121, 111, 1, 110.00, 65.00),
(195, 122, 3, 2, 175.00, 125.00),
(196, 122, 13, 1, 400.00, 300.00),
(197, 123, 90, 2, 1400.00, 1000.00),
(198, 124, 17, 1, 90.00, 50.00),
(199, 124, 82, 1, 100.00, 60.00),
(200, 125, 15, 1, 150.00, 100.00),
(201, 126, 2, 1, 150.00, 100.00),
(202, 126, 7, 2, 175.00, 125.00),
(203, 127, 26, 1, 150.00, 120.00),
(204, 128, 14, 2, 500.00, 350.00),
(205, 129, 26, 1, 150.00, 120.00),
(206, 130, 146, 1, 350.00, 250.00),
(207, 130, 16, 1, 210.00, 150.00),
(208, 131, 66, 1, 150.00, 100.00),
(209, 132, 43, 1, 150.00, 100.00),
(210, 133, 146, 1, 350.00, 250.00),
(211, 134, 86, 1, 150.00, 100.00),
(212, 134, 84, 2, 200.00, 150.00),
(213, 135, 53, 1, 200.00, 150.00),
(214, 136, 81, 1, 250.00, 200.00),
(215, 137, 115, 1, 300.00, 250.00),
(216, 138, 51, 1, 375.00, 325.00),
(217, 139, 25, 1, 200.00, 150.00),
(218, 139, 4, 1, 135.00, 85.00),
(219, 139, 85, 1, 125.00, 85.00),
(220, 140, 144, 1, 610.00, 450.00),
(221, 141, 63, 1, 275.00, 250.00),
(222, 142, 143, 1, 480.00, 350.00),
(223, 143, 5, 1, 175.00, 125.00),
(224, 144, 86, 1, 150.00, 100.00),
(225, 144, 93, 1, 40.00, 25.00),
(226, 145, 116, 1, 210.00, 160.00),
(227, 146, 73, 1, 560.00, 460.00),
(228, 147, 152, 1, 470.00, 350.00),
(229, 147, 86, 1, 150.00, 100.00),
(230, 147, 149, 1, 450.00, 300.00),
(231, 148, 141, 1, 460.00, 300.00),
(232, 149, 40, 1, 550.00, 400.00),
(233, 149, 63, 1, 275.00, 250.00),
(234, 150, 17, 1, 90.00, 50.00),
(235, 151, 81, 1, 250.00, 200.00),
(236, 151, 50, 1, 450.00, 350.00),
(237, 152, 152, 1, 470.00, 350.00),
(238, 152, 39, 1, 340.00, 250.00),
(239, 152, 67, 2, 110.00, 65.00),
(240, 153, 21, 1, 75.00, 40.00),
(241, 154, 105, 1, 200.00, 150.00),
(242, 155, 98, 1, 70.00, 40.00),
(243, 156, 107, 1, 190.00, 140.00),
(244, 157, 104, 1, 120.00, 70.00),
(245, 157, 29, 1, 170.00, 120.00),
(246, 158, 63, 1, 275.00, 250.00),
(247, 159, 118, 2, 230.00, 180.00),
(248, 159, 54, 1, 60.00, 35.00),
(249, 160, 45, 1, 220.00, 170.00),
(250, 160, 71, 1, 120.00, 60.00),
(251, 161, 84, 1, 200.00, 150.00),
(252, 161, 60, 1, 280.00, 230.00),
(253, 162, 110, 1, 490.00, 390.00),
(254, 163, 15, 1, 150.00, 100.00),
(255, 163, 6, 1, 175.00, 125.00),
(256, 164, 143, 1, 480.00, 350.00),
(257, 164, 10, 1, 200.00, 150.00),
(258, 165, 15, 1, 150.00, 100.00),
(259, 165, 145, 2, 500.00, 400.00),
(260, 166, 93, 1, 40.00, 25.00),
(261, 167, 98, 1, 70.00, 40.00),
(262, 167, 41, 2, 230.00, 100.00),
(263, 168, 54, 1, 60.00, 35.00),
(264, 168, 63, 1, 275.00, 250.00),
(265, 169, 22, 1, 470.00, 290.00),
(266, 170, 94, 1, 90.00, 55.00),
(267, 171, 117, 1, 200.00, 150.00),
(268, 171, 91, 2, 130.00, 80.00),
(269, 172, 88, 1, 260.00, 200.00),
(270, 173, 66, 1, 150.00, 100.00),
(271, 173, 85, 2, 125.00, 85.00),
(272, 174, 113, 1, 340.00, 290.00),
(273, 174, 104, 1, 120.00, 70.00),
(274, 174, 97, 1, 80.00, 50.00),
(275, 175, 14, 1, 500.00, 350.00),
(276, 176, 1, 1, 150.00, 100.00),
(277, 177, 44, 2, 170.00, 120.00),
(278, 178, 148, 1, 800.00, 600.00),
(279, 178, 4, 1, 135.00, 85.00),
(280, 179, 92, 2, 135.00, 85.00),
(281, 180, 6, 1, 175.00, 125.00),
(282, 180, 108, 1, 350.00, 250.00),
(283, 181, 26, 1, 150.00, 120.00),
(284, 182, 83, 2, 90.00, 60.00),
(285, 183, 81, 1, 250.00, 200.00),
(286, 184, 86, 1, 150.00, 100.00),
(287, 184, 116, 2, 210.00, 160.00),
(288, 185, 14, 1, 500.00, 350.00),
(289, 186, 87, 1, 150.00, 100.00),
(290, 186, 69, 2, 350.00, 250.00),
(291, 187, 91, 1, 130.00, 80.00),
(292, 188, 95, 1, 200.00, 100.00),
(293, 189, 123, 2, 460.00, 360.00),
(294, 190, 66, 1, 150.00, 100.00),
(295, 191, 99, 1, 50.00, 30.00),
(296, 191, 22, 2, 470.00, 290.00),
(297, 192, 55, 1, 475.00, 375.00),
(298, 193, 102, 1, 300.00, 250.00),
(299, 193, 106, 1, 110.00, 65.00),
(300, 194, 51, 1, 375.00, 325.00),
(301, 194, 29, 1, 170.00, 120.00),
(302, 195, 91, 1, 130.00, 80.00),
(303, 196, 89, 2, 150.00, 100.00),
(304, 197, 82, 1, 100.00, 60.00),
(305, 198, 74, 2, 330.00, 280.00),
(306, 198, 43, 1, 150.00, 100.00),
(307, 198, 51, 1, 375.00, 325.00),
(308, 199, 91, 1, 130.00, 80.00),
(309, 199, 100, 1, 110.00, 65.00),
(310, 199, 17, 1, 90.00, 50.00),
(311, 200, 23, 2, 390.00, 250.00),
(312, 201, 71, 1, 120.00, 60.00),
(313, 202, 83, 2, 90.00, 60.00),
(314, 202, 143, 1, 480.00, 350.00),
(315, 203, 103, 2, 135.00, 85.00),
(316, 203, 76, 1, 40.00, 25.00),
(317, 203, 105, 1, 200.00, 150.00),
(318, 204, 17, 1, 90.00, 50.00),
(319, 204, 107, 2, 190.00, 140.00),
(320, 204, 66, 1, 150.00, 100.00),
(321, 205, 45, 1, 220.00, 170.00),
(322, 206, 95, 1, 200.00, 100.00),
(323, 206, 76, 1, 40.00, 25.00),
(324, 207, 99, 2, 50.00, 30.00),
(325, 208, 83, 1, 90.00, 60.00),
(326, 209, 20, 1, 100.00, 60.00),
(327, 210, 18, 1, 180.00, 130.00),
(328, 210, 57, 1, 400.00, 300.00),
(329, 211, 7, 1, 175.00, 125.00),
(330, 212, 152, 1, 470.00, 350.00),
(331, 212, 48, 1, 380.00, 330.00),
(332, 213, 136, 1, 660.00, 500.00),
(333, 213, 112, 1, 225.00, 175.00),
(334, 214, 46, 1, 390.00, 280.00),
(335, 215, 23, 1, 390.00, 250.00),
(336, 215, 20, 1, 100.00, 60.00),
(337, 215, 46, 1, 390.00, 280.00),
(338, 216, 88, 1, 260.00, 200.00),
(339, 217, 79, 1, 125.00, 75.00),
(340, 218, 93, 1, 40.00, 25.00),
(341, 219, 88, 1, 260.00, 200.00),
(342, 220, 96, 2, 70.00, 40.00),
(343, 221, 35, 1, 2050.00, 1700.00),
(344, 221, 86, 1, 150.00, 100.00),
(345, 222, 96, 1, 70.00, 40.00),
(346, 223, 26, 1, 150.00, 120.00),
(347, 223, 86, 1, 150.00, 100.00),
(348, 224, 69, 1, 350.00, 250.00),
(349, 225, 108, 1, 350.00, 250.00),
(350, 225, 53, 1, 200.00, 150.00),
(351, 226, 87, 1, 150.00, 100.00),
(352, 226, 101, 1, 250.00, 200.00),
(353, 227, 66, 1, 150.00, 100.00),
(354, 228, 88, 1, 260.00, 200.00),
(355, 229, 58, 1, 350.00, 300.00),
(356, 229, 112, 1, 225.00, 175.00),
(357, 229, 65, 1, 340.00, 290.00),
(358, 230, 76, 2, 40.00, 25.00),
(359, 231, 98, 1, 70.00, 40.00),
(360, 231, 15, 1, 150.00, 100.00),
(361, 231, 97, 1, 80.00, 50.00),
(362, 232, 62, 1, 350.00, 300.00),
(363, 232, 68, 1, 1000.00, 800.00),
(364, 233, 38, 1, 250.00, 150.00),
(365, 233, 89, 1, 150.00, 100.00),
(366, 233, 124, 1, 250.00, 200.00),
(367, 234, 7, 1, 175.00, 125.00),
(368, 235, 71, 1, 120.00, 60.00),
(369, 236, 38, 1, 250.00, 150.00),
(370, 237, 71, 1, 120.00, 60.00),
(371, 237, 88, 1, 260.00, 200.00),
(372, 237, 82, 1, 100.00, 60.00),
(373, 238, 78, 1, 55.00, 35.00),
(374, 238, 64, 1, 250.00, 200.00),
(375, 239, 91, 1, 130.00, 80.00),
(376, 240, 94, 1, 90.00, 55.00),
(377, 240, 86, 1, 150.00, 100.00),
(378, 241, 63, 1, 275.00, 250.00),
(379, 242, 6, 1, 175.00, 125.00),
(380, 242, 99, 1, 50.00, 30.00),
(381, 243, 1, 1, 150.00, 100.00),
(382, 243, 85, 1, 125.00, 85.00),
(383, 243, 47, 1, 375.00, 350.00),
(384, 244, 111, 1, 110.00, 65.00),
(385, 244, 46, 1, 390.00, 280.00),
(386, 244, 143, 1, 480.00, 350.00),
(387, 245, 63, 1, 275.00, 250.00),
(388, 246, 12, 2, 400.00, 300.00),
(389, 246, 17, 1, 90.00, 50.00),
(390, 247, 118, 2, 230.00, 180.00),
(391, 248, 96, 1, 70.00, 40.00),
(392, 249, 4, 2, 135.00, 85.00),
(393, 250, 21, 1, 75.00, 40.00),
(394, 251, 26, 1, 150.00, 120.00),
(395, 251, 77, 1, 100.00, 60.00),
(396, 251, 17, 1, 90.00, 50.00),
(397, 252, 50, 1, 450.00, 350.00),
(398, 252, 65, 1, 340.00, 290.00),
(399, 253, 92, 1, 135.00, 85.00),
(400, 254, 19, 1, 50.00, 30.00),
(401, 254, 39, 1, 340.00, 250.00),
(402, 254, 60, 1, 280.00, 230.00),
(403, 255, 151, 1, 650.00, 550.00),
(404, 255, 96, 1, 70.00, 40.00),
(405, 256, 11, 1, 400.00, 300.00),
(406, 257, 91, 2, 130.00, 80.00),
(407, 257, 30, 1, 500.00, 350.00),
(408, 258, 103, 1, 135.00, 85.00),
(409, 258, 45, 1, 220.00, 170.00),
(410, 259, 63, 1, 275.00, 250.00),
(411, 260, 115, 1, 300.00, 250.00),
(412, 261, 21, 2, 75.00, 40.00),
(413, 261, 17, 1, 90.00, 50.00),
(414, 262, 130, 1, 840.00, 600.00),
(415, 262, 104, 2, 120.00, 70.00),
(416, 263, 72, 1, 350.00, 300.00),
(417, 263, 26, 2, 150.00, 120.00),
(418, 263, 47, 1, 375.00, 350.00),
(419, 264, 71, 2, 120.00, 60.00),
(420, 264, 118, 1, 230.00, 180.00),
(421, 265, 47, 2, 375.00, 350.00),
(422, 266, 18, 1, 180.00, 130.00),
(423, 266, 82, 2, 100.00, 60.00),
(424, 267, 117, 1, 200.00, 150.00),
(425, 268, 86, 1, 150.00, 100.00),
(426, 269, 18, 1, 180.00, 130.00),
(427, 270, 23, 2, 390.00, 250.00),
(428, 271, 124, 1, 250.00, 200.00),
(429, 272, 23, 1, 390.00, 250.00),
(430, 273, 152, 1, 470.00, 350.00),
(431, 273, 111, 1, 110.00, 65.00),
(432, 274, 25, 1, 200.00, 150.00),
(433, 274, 71, 1, 120.00, 60.00),
(434, 275, 83, 1, 90.00, 60.00),
(435, 275, 44, 1, 170.00, 120.00),
(436, 276, 67, 1, 110.00, 65.00),
(437, 276, 43, 1, 150.00, 100.00),
(438, 277, 3, 1, 175.00, 125.00),
(439, 278, 117, 1, 200.00, 150.00),
(440, 278, 4, 1, 135.00, 85.00),
(441, 279, 23, 2, 390.00, 250.00),
(442, 280, 67, 2, 110.00, 65.00),
(443, 281, 16, 1, 210.00, 150.00),
(444, 282, 21, 2, 75.00, 40.00),
(445, 283, 97, 1, 80.00, 50.00),
(446, 283, 70, 1, 550.00, 350.00),
(447, 284, 76, 1, 40.00, 25.00),
(448, 284, 101, 1, 250.00, 200.00),
(449, 284, 79, 1, 125.00, 75.00),
(450, 285, 52, 1, 100.00, 50.00),
(451, 286, 26, 1, 150.00, 120.00),
(452, 286, 86, 1, 150.00, 100.00),
(453, 286, 51, 1, 375.00, 325.00),
(454, 287, 54, 1, 60.00, 35.00),
(455, 288, 38, 2, 250.00, 150.00),
(456, 289, 109, 1, 450.00, 350.00),
(457, 290, 143, 2, 480.00, 350.00),
(458, 290, 100, 1, 110.00, 65.00),
(459, 291, 7, 2, 175.00, 125.00),
(460, 291, 142, 1, 375.00, 250.00),
(461, 291, 97, 1, 80.00, 50.00),
(462, 292, 101, 1, 250.00, 200.00),
(463, 293, 92, 1, 135.00, 85.00),
(464, 294, 89, 1, 150.00, 100.00),
(465, 295, 3, 1, 175.00, 125.00),
(466, 296, 5, 2, 175.00, 125.00),
(467, 297, 19, 1, 50.00, 30.00),
(468, 298, 96, 1, 70.00, 40.00),
(469, 298, 44, 1, 170.00, 120.00),
(470, 299, 67, 2, 110.00, 65.00),
(471, 299, 72, 1, 350.00, 300.00),
(472, 300, 107, 1, 190.00, 140.00),
(473, 300, 97, 1, 80.00, 50.00),
(474, 301, 29, 1, 170.00, 120.00),
(475, 302, 22, 1, 470.00, 290.00),
(476, 303, 106, 2, 110.00, 65.00),
(477, 304, 92, 2, 135.00, 85.00),
(478, 304, 9, 1, 200.00, 150.00),
(479, 304, 108, 1, 350.00, 250.00),
(480, 305, 70, 1, 550.00, 350.00),
(481, 305, 146, 1, 350.00, 250.00),
(482, 306, 76, 1, 40.00, 25.00),
(483, 307, 105, 2, 200.00, 150.00),
(484, 307, 32, 1, 900.00, 650.00),
(485, 308, 100, 2, 110.00, 65.00),
(486, 308, 29, 2, 170.00, 120.00),
(487, 309, 138, 1, 570.00, 400.00),
(488, 310, 87, 1, 150.00, 100.00),
(489, 310, 26, 2, 150.00, 120.00),
(490, 311, 106, 1, 110.00, 65.00),
(491, 312, 43, 1, 150.00, 100.00),
(492, 312, 28, 1, 150.00, 100.00),
(493, 312, 20, 1, 100.00, 60.00),
(494, 313, 60, 1, 280.00, 230.00),
(495, 314, 103, 1, 135.00, 85.00),
(496, 314, 20, 1, 100.00, 60.00),
(497, 315, 85, 1, 125.00, 85.00),
(498, 316, 72, 1, 350.00, 300.00),
(499, 317, 58, 1, 350.00, 300.00),
(500, 317, 8, 1, 250.00, 200.00),
(501, 317, 115, 2, 300.00, 250.00),
(502, 318, 101, 1, 250.00, 200.00),
(503, 319, 39, 1, 340.00, 250.00),
(504, 320, 59, 2, 500.00, 400.00),
(505, 320, 25, 1, 200.00, 150.00),
(506, 321, 55, 2, 475.00, 375.00),
(507, 321, 1, 1, 150.00, 100.00),
(508, 321, 119, 1, 300.00, 250.00),
(509, 322, 143, 1, 480.00, 350.00),
(510, 322, 77, 1, 100.00, 60.00),
(511, 322, 21, 1, 75.00, 40.00),
(512, 323, 51, 1, 375.00, 325.00),
(513, 324, 98, 2, 70.00, 40.00),
(514, 325, 65, 1, 340.00, 290.00),
(515, 326, 78, 2, 55.00, 35.00),
(516, 327, 70, 1, 550.00, 350.00),
(517, 327, 112, 1, 225.00, 175.00),
(518, 327, 99, 1, 50.00, 30.00),
(519, 328, 83, 2, 90.00, 60.00),
(520, 328, 44, 1, 170.00, 120.00),
(521, 328, 9, 1, 200.00, 150.00),
(522, 329, 44, 1, 170.00, 120.00),
(523, 329, 45, 1, 220.00, 170.00),
(524, 329, 96, 1, 70.00, 40.00),
(525, 330, 47, 1, 375.00, 350.00),
(526, 330, 71, 2, 120.00, 60.00),
(527, 331, 51, 1, 375.00, 325.00),
(528, 332, 98, 1, 70.00, 40.00),
(529, 332, 83, 1, 90.00, 60.00),
(530, 332, 56, 1, 350.00, 200.00),
(531, 333, 146, 1, 350.00, 250.00),
(532, 334, 57, 2, 400.00, 300.00),
(533, 334, 93, 1, 40.00, 25.00),
(534, 335, 99, 1, 50.00, 30.00),
(535, 336, 84, 1, 200.00, 150.00),
(536, 337, 16, 1, 210.00, 150.00),
(537, 337, 28, 1, 150.00, 100.00),
(538, 338, 59, 2, 500.00, 400.00),
(539, 339, 23, 1, 390.00, 250.00),
(540, 340, 76, 1, 40.00, 25.00),
(541, 340, 75, 1, 500.00, 400.00),
(542, 340, 82, 1, 100.00, 60.00),
(543, 341, 63, 2, 275.00, 250.00),
(544, 342, 124, 1, 250.00, 200.00),
(545, 342, 81, 1, 250.00, 200.00),
(546, 343, 121, 1, 245.00, 195.00),
(547, 344, 108, 2, 350.00, 250.00),
(548, 345, 26, 2, 150.00, 120.00),
(549, 346, 5, 2, 175.00, 125.00),
(550, 347, 47, 1, 375.00, 350.00),
(551, 348, 70, 2, 550.00, 350.00),
(552, 349, 46, 1, 390.00, 280.00),
(553, 350, 16, 2, 210.00, 150.00),
(554, 350, 96, 2, 70.00, 40.00),
(555, 351, 70, 1, 550.00, 350.00),
(556, 352, 96, 2, 70.00, 40.00),
(557, 353, 61, 1, 200.00, 150.00),
(558, 353, 151, 1, 650.00, 550.00),
(559, 354, 11, 1, 400.00, 300.00),
(560, 355, 97, 2, 80.00, 50.00),
(561, 355, 89, 1, 150.00, 100.00),
(562, 356, 45, 1, 220.00, 170.00),
(563, 357, 60, 1, 280.00, 230.00),
(564, 357, 54, 1, 60.00, 35.00),
(565, 358, 79, 1, 125.00, 75.00),
(566, 358, 45, 1, 220.00, 170.00),
(567, 359, 38, 1, 250.00, 150.00),
(568, 360, 7, 1, 175.00, 125.00),
(569, 360, 63, 1, 300.00, 250.00),
(570, 360, 67, 1, 110.00, 65.00),
(571, 361, 85, 1, 125.00, 85.00),
(572, 361, 54, 1, 60.00, 35.00),
(573, 361, 142, 1, 375.00, 250.00),
(574, 362, 65, 1, 340.00, 290.00),
(575, 363, 96, 2, 70.00, 40.00),
(576, 363, 22, 1, 470.00, 290.00),
(577, 364, 132, 1, 1100.00, 850.00),
(578, 364, 29, 1, 170.00, 120.00),
(579, 365, 126, 1, 1000.00, 750.00),
(580, 365, 121, 1, 245.00, 195.00),
(581, 366, 52, 1, 100.00, 50.00),
(582, 366, 10, 2, 200.00, 150.00),
(583, 367, 6, 1, 175.00, 125.00),
(584, 368, 2, 1, 150.00, 100.00),
(585, 369, 63, 1, 300.00, 250.00),
(586, 370, 67, 1, 110.00, 65.00),
(587, 370, 16, 1, 210.00, 150.00),
(588, 371, 104, 2, 120.00, 70.00),
(589, 371, 21, 2, 75.00, 40.00),
(590, 372, 99, 1, 50.00, 30.00),
(591, 372, 86, 1, 150.00, 100.00),
(592, 373, 3, 1, 175.00, 125.00),
(593, 373, 20, 2, 100.00, 60.00),
(594, 374, 43, 1, 150.00, 100.00),
(595, 375, 10, 1, 200.00, 150.00),
(596, 376, 97, 1, 80.00, 50.00),
(597, 376, 10, 1, 200.00, 150.00),
(598, 377, 100, 1, 110.00, 65.00),
(599, 377, 3, 1, 175.00, 125.00),
(600, 378, 82, 1, 100.00, 60.00),
(601, 378, 52, 2, 100.00, 50.00),
(602, 378, 99, 1, 50.00, 30.00),
(603, 379, 106, 1, 110.00, 65.00),
(604, 380, 25, 1, 200.00, 150.00),
(605, 381, 43, 2, 150.00, 100.00),
(606, 381, 23, 2, 390.00, 250.00),
(607, 381, 9, 1, 200.00, 150.00),
(608, 382, 107, 1, 190.00, 140.00),
(609, 383, 104, 1, 120.00, 70.00),
(610, 383, 18, 1, 180.00, 130.00),
(611, 383, 34, 1, 650.00, 500.00),
(612, 384, 48, 2, 380.00, 330.00),
(613, 385, 116, 1, 210.00, 160.00),
(614, 386, 56, 1, 350.00, 200.00),
(615, 386, 109, 1, 450.00, 350.00),
(616, 386, 84, 2, 200.00, 150.00),
(617, 387, 84, 1, 200.00, 150.00),
(618, 388, 54, 2, 60.00, 35.00),
(619, 389, 27, 2, 600.00, 500.00),
(620, 390, 89, 2, 150.00, 100.00),
(621, 391, 65, 1, 340.00, 290.00),
(622, 391, 91, 1, 130.00, 80.00),
(623, 392, 29, 1, 170.00, 120.00),
(624, 392, 88, 2, 260.00, 200.00),
(625, 392, 91, 1, 130.00, 80.00),
(626, 393, 21, 1, 75.00, 40.00),
(627, 393, 71, 1, 120.00, 60.00),
(628, 394, 83, 1, 90.00, 60.00),
(629, 394, 79, 1, 125.00, 75.00),
(630, 394, 95, 1, 200.00, 100.00),
(631, 395, 111, 1, 110.00, 65.00),
(632, 395, 17, 1, 100.00, 50.00),
(633, 396, 109, 2, 450.00, 350.00),
(634, 397, 100, 1, 110.00, 65.00),
(635, 398, 67, 2, 110.00, 65.00),
(636, 398, 13, 1, 400.00, 300.00),
(637, 398, 12, 1, 400.00, 300.00),
(638, 399, 83, 1, 90.00, 60.00),
(639, 399, 98, 2, 70.00, 40.00),
(640, 400, 118, 1, 230.00, 180.00),
(641, 401, 59, 1, 500.00, 400.00),
(642, 401, 93, 1, 40.00, 25.00),
(643, 402, 26, 1, 170.00, 120.00),
(644, 402, 149, 2, 450.00, 300.00),
(645, 403, 44, 1, 170.00, 120.00),
(646, 404, 9, 1, 200.00, 150.00),
(647, 405, 32, 1, 900.00, 650.00),
(648, 405, 1, 1, 150.00, 100.00),
(649, 406, 106, 1, 110.00, 65.00),
(650, 406, 85, 1, 125.00, 85.00),
(651, 406, 107, 1, 190.00, 140.00),
(652, 407, 26, 1, 170.00, 120.00),
(653, 408, 53, 1, 200.00, 150.00),
(654, 408, 7, 1, 175.00, 125.00),
(655, 409, 93, 1, 40.00, 25.00),
(656, 409, 29, 1, 170.00, 120.00),
(657, 410, 70, 1, 550.00, 350.00),
(658, 411, 113, 1, 340.00, 290.00),
(659, 412, 5, 1, 175.00, 125.00),
(660, 412, 85, 2, 125.00, 85.00),
(661, 413, 77, 1, 100.00, 60.00),
(662, 413, 47, 1, 375.00, 350.00),
(663, 414, 121, 1, 245.00, 195.00),
(664, 415, 48, 1, 380.00, 330.00),
(665, 416, 41, 1, 230.00, 100.00),
(666, 417, 38, 1, 250.00, 150.00),
(667, 417, 44, 1, 170.00, 120.00),
(668, 417, 136, 1, 660.00, 500.00),
(669, 418, 15, 1, 150.00, 100.00),
(670, 419, 147, 2, 600.00, 450.00),
(671, 419, 124, 1, 250.00, 200.00),
(672, 420, 103, 1, 135.00, 85.00),
(673, 420, 57, 1, 400.00, 300.00),
(674, 421, 4, 1, 135.00, 85.00),
(675, 421, 81, 1, 250.00, 200.00),
(676, 421, 51, 1, 375.00, 325.00),
(677, 422, 16, 2, 210.00, 150.00),
(678, 423, 133, 1, 950.00, 700.00),
(679, 424, 69, 2, 350.00, 250.00),
(680, 425, 67, 1, 110.00, 65.00),
(681, 425, 104, 1, 120.00, 70.00),
(682, 425, 78, 1, 55.00, 35.00),
(683, 426, 113, 1, 340.00, 290.00),
(684, 426, 78, 1, 55.00, 35.00),
(685, 427, 95, 1, 200.00, 100.00),
(686, 427, 20, 1, 100.00, 60.00),
(687, 428, 97, 1, 80.00, 50.00),
(688, 429, 83, 2, 90.00, 60.00),
(689, 429, 56, 2, 350.00, 200.00),
(690, 430, 71, 1, 120.00, 60.00),
(691, 430, 47, 1, 375.00, 350.00),
(692, 431, 91, 1, 130.00, 80.00),
(693, 432, 94, 1, 90.00, 55.00),
(694, 433, 93, 1, 40.00, 25.00),
(695, 433, 66, 1, 150.00, 100.00),
(696, 433, 82, 1, 100.00, 60.00),
(697, 434, 50, 1, 450.00, 350.00),
(698, 434, 54, 1, 60.00, 35.00),
(699, 435, 144, 1, 610.00, 450.00),
(700, 435, 11, 1, 400.00, 300.00),
(701, 436, 22, 1, 470.00, 290.00),
(702, 436, 19, 1, 50.00, 30.00),
(703, 437, 80, 1, 100.00, 60.00),
(704, 438, 40, 2, 550.00, 400.00),
(705, 439, 83, 1, 100.00, 60.00),
(706, 440, 48, 1, 380.00, 330.00),
(707, 440, 59, 2, 500.00, 400.00),
(708, 440, 148, 1, 800.00, 600.00),
(709, 441, 54, 1, 60.00, 35.00),
(710, 441, 66, 1, 150.00, 100.00),
(711, 442, 18, 2, 180.00, 130.00),
(712, 442, 51, 1, 375.00, 325.00),
(713, 443, 80, 1, 100.00, 60.00),
(714, 444, 67, 1, 110.00, 65.00),
(715, 444, 78, 1, 55.00, 35.00),
(716, 445, 65, 1, 340.00, 290.00),
(717, 446, 85, 1, 125.00, 85.00),
(718, 446, 6, 2, 175.00, 125.00),
(719, 446, 106, 1, 110.00, 65.00),
(720, 447, 51, 1, 375.00, 325.00),
(721, 448, 4, 1, 135.00, 85.00),
(722, 449, 82, 1, 100.00, 60.00),
(723, 450, 15, 1, 150.00, 100.00),
(724, 450, 64, 1, 250.00, 200.00),
(725, 451, 83, 1, 100.00, 60.00),
(726, 452, 17, 1, 100.00, 50.00),
(727, 452, 67, 1, 110.00, 65.00),
(728, 452, 146, 1, 350.00, 250.00),
(729, 453, 4, 1, 135.00, 85.00),
(730, 454, 111, 1, 110.00, 65.00),
(731, 455, 120, 1, 390.00, 340.00),
(732, 456, 94, 1, 90.00, 55.00),
(733, 456, 2, 1, 150.00, 100.00),
(734, 457, 21, 1, 75.00, 40.00),
(735, 457, 113, 1, 340.00, 290.00),
(736, 458, 77, 1, 100.00, 60.00),
(737, 459, 67, 1, 110.00, 65.00),
(738, 460, 71, 1, 120.00, 60.00),
(739, 460, 13, 1, 400.00, 300.00),
(740, 460, 82, 2, 100.00, 60.00),
(741, 461, 54, 2, 60.00, 35.00),
(742, 461, 77, 1, 100.00, 60.00),
(743, 462, 65, 1, 340.00, 290.00),
(744, 463, 43, 2, 150.00, 100.00),
(745, 464, 34, 1, 650.00, 500.00),
(746, 464, 12, 1, 400.00, 300.00),
(747, 464, 51, 1, 375.00, 325.00),
(748, 465, 47, 2, 375.00, 350.00),
(749, 465, 64, 1, 250.00, 200.00),
(750, 465, 98, 2, 70.00, 40.00),
(751, 466, 50, 1, 450.00, 350.00),
(752, 467, 146, 1, 350.00, 250.00),
(753, 468, 68, 1, 1000.00, 800.00),
(754, 469, 21, 1, 75.00, 40.00),
(755, 470, 106, 2, 110.00, 65.00),
(756, 470, 92, 1, 135.00, 85.00),
(757, 471, 99, 2, 50.00, 30.00),
(758, 471, 77, 1, 100.00, 60.00),
(759, 471, 143, 1, 480.00, 350.00),
(760, 472, 1, 2, 150.00, 100.00),
(761, 472, 15, 1, 150.00, 100.00),
(762, 473, 2, 1, 150.00, 100.00),
(763, 473, 94, 2, 90.00, 55.00),
(764, 474, 107, 1, 190.00, 140.00),
(765, 474, 83, 1, 100.00, 60.00),
(766, 474, 61, 1, 200.00, 150.00),
(767, 475, 60, 2, 280.00, 230.00),
(768, 476, 65, 1, 340.00, 290.00),
(769, 477, 27, 1, 600.00, 500.00),
(770, 478, 27, 1, 600.00, 500.00),
(771, 479, 6, 1, 175.00, 125.00),
(772, 480, 76, 1, 40.00, 25.00),
(773, 481, 17, 1, 100.00, 50.00),
(774, 482, 113, 1, 340.00, 290.00),
(775, 483, 3, 1, 175.00, 125.00),
(776, 484, 61, 1, 200.00, 150.00),
(777, 485, 72, 2, 350.00, 300.00),
(778, 486, 21, 2, 75.00, 40.00),
(779, 487, 60, 1, 280.00, 230.00),
(780, 488, 9, 1, 200.00, 150.00),
(781, 489, 8, 2, 250.00, 200.00),
(782, 489, 116, 2, 210.00, 160.00),
(783, 489, 77, 1, 100.00, 60.00),
(784, 490, 19, 1, 50.00, 30.00),
(785, 490, 88, 2, 260.00, 200.00),
(786, 491, 122, 1, 480.00, 380.00),
(787, 492, 117, 2, 200.00, 150.00),
(788, 493, 106, 1, 110.00, 65.00),
(789, 494, 91, 1, 130.00, 80.00),
(790, 495, 142, 1, 375.00, 250.00),
(791, 495, 26, 1, 170.00, 120.00),
(792, 496, 45, 1, 220.00, 170.00),
(793, 496, 103, 1, 135.00, 85.00),
(794, 497, 65, 1, 340.00, 290.00),
(795, 498, 135, 2, 600.00, 450.00),
(796, 499, 29, 1, 170.00, 120.00),
(797, 500, 89, 1, 150.00, 100.00),
(798, 501, 84, 2, 200.00, 150.00),
(799, 501, 24, 1, 650.00, 400.00),
(800, 502, 19, 1, 50.00, 30.00),
(801, 503, 11, 1, 400.00, 300.00),
(802, 504, 106, 1, 110.00, 65.00),
(803, 504, 111, 1, 110.00, 65.00),
(804, 505, 11, 2, 400.00, 300.00),
(805, 506, 98, 1, 70.00, 40.00),
(806, 507, 100, 1, 110.00, 65.00),
(807, 508, 17, 1, 100.00, 50.00),
(808, 508, 97, 1, 80.00, 50.00),
(809, 509, 9, 1, 200.00, 150.00),
(810, 509, 119, 1, 300.00, 250.00),
(811, 510, 94, 1, 90.00, 55.00),
(812, 511, 69, 2, 350.00, 250.00),
(813, 511, 129, 1, 620.00, 450.00),
(814, 512, 85, 1, 125.00, 85.00),
(815, 512, 104, 1, 120.00, 70.00),
(816, 513, 46, 1, 390.00, 280.00),
(817, 513, 89, 2, 150.00, 100.00),
(818, 513, 72, 1, 350.00, 300.00),
(819, 514, 69, 1, 350.00, 250.00),
(820, 514, 88, 1, 260.00, 200.00),
(821, 515, 91, 1, 130.00, 80.00),
(822, 516, 70, 2, 550.00, 350.00),
(823, 516, 107, 2, 190.00, 140.00),
(824, 516, 47, 1, 375.00, 350.00),
(825, 517, 9, 2, 200.00, 150.00),
(826, 517, 91, 1, 130.00, 80.00),
(827, 518, 101, 1, 250.00, 200.00),
(828, 519, 14, 1, 500.00, 350.00),
(829, 520, 113, 1, 340.00, 290.00),
(830, 521, 26, 1, 170.00, 120.00),
(831, 522, 83, 1, 100.00, 60.00),
(832, 522, 25, 1, 200.00, 150.00),
(833, 523, 146, 1, 350.00, 250.00),
(834, 524, 135, 2, 600.00, 450.00),
(835, 525, 99, 2, 50.00, 30.00),
(836, 525, 29, 1, 170.00, 120.00),
(837, 525, 152, 1, 470.00, 350.00),
(838, 526, 57, 1, 400.00, 300.00),
(839, 527, 87, 2, 150.00, 100.00),
(840, 527, 103, 1, 135.00, 85.00),
(841, 528, 29, 1, 170.00, 120.00),
(842, 529, 110, 1, 490.00, 390.00),
(843, 529, 82, 1, 100.00, 60.00),
(844, 530, 94, 1, 90.00, 55.00),
(845, 530, 10, 2, 200.00, 150.00),
(846, 531, 6, 2, 175.00, 125.00),
(847, 531, 61, 1, 200.00, 150.00),
(848, 532, 98, 1, 70.00, 40.00),
(849, 532, 77, 1, 100.00, 60.00),
(850, 532, 114, 1, 500.00, 400.00),
(851, 533, 123, 1, 460.00, 360.00),
(852, 533, 80, 1, 100.00, 60.00),
(853, 533, 94, 1, 90.00, 55.00),
(854, 534, 107, 1, 190.00, 140.00),
(855, 534, 87, 1, 150.00, 100.00),
(856, 535, 97, 1, 80.00, 50.00),
(857, 535, 59, 1, 500.00, 400.00),
(858, 536, 104, 2, 120.00, 70.00),
(859, 536, 26, 1, 170.00, 120.00),
(860, 537, 21, 2, 75.00, 40.00),
(861, 538, 89, 1, 150.00, 100.00),
(862, 539, 39, 1, 340.00, 250.00),
(863, 539, 92, 1, 135.00, 85.00),
(864, 540, 112, 2, 225.00, 175.00),
(865, 541, 39, 1, 340.00, 250.00),
(866, 541, 33, 1, 550.00, 400.00),
(867, 542, 47, 2, 375.00, 350.00),
(868, 543, 25, 1, 200.00, 150.00),
(869, 544, 39, 1, 340.00, 250.00),
(870, 544, 95, 1, 200.00, 100.00),
(871, 544, 79, 1, 125.00, 75.00),
(872, 545, 65, 1, 340.00, 290.00),
(873, 546, 51, 2, 375.00, 325.00),
(874, 547, 4, 1, 135.00, 85.00),
(875, 548, 6, 1, 175.00, 125.00),
(876, 548, 27, 2, 600.00, 500.00),
(877, 548, 17, 1, 100.00, 50.00),
(878, 549, 28, 1, 150.00, 100.00),
(879, 550, 15, 1, 150.00, 100.00),
(880, 550, 112, 2, 225.00, 175.00),
(881, 551, 98, 2, 70.00, 40.00),
(882, 552, 66, 2, 150.00, 100.00),
(883, 553, 115, 1, 300.00, 250.00),
(884, 554, 142, 1, 375.00, 250.00),
(885, 554, 112, 2, 225.00, 175.00),
(886, 554, 117, 1, 200.00, 150.00),
(887, 555, 77, 1, 100.00, 60.00),
(888, 555, 119, 2, 300.00, 250.00),
(889, 556, 116, 1, 210.00, 160.00),
(890, 557, 120, 1, 390.00, 340.00),
(891, 558, 119, 1, 300.00, 250.00),
(892, 558, 136, 1, 660.00, 500.00),
(893, 559, 115, 1, 300.00, 250.00),
(894, 560, 123, 1, 460.00, 360.00),
(895, 561, 83, 1, 100.00, 60.00),
(896, 561, 52, 1, 100.00, 50.00),
(897, 561, 15, 1, 150.00, 100.00),
(898, 562, 141, 1, 460.00, 300.00),
(899, 563, 67, 1, 110.00, 65.00),
(900, 564, 25, 1, 200.00, 150.00),
(901, 564, 28, 1, 150.00, 100.00),
(902, 565, 33, 2, 550.00, 400.00),
(903, 566, 38, 1, 250.00, 150.00),
(904, 567, 59, 1, 500.00, 400.00),
(905, 567, 16, 1, 210.00, 150.00),
(906, 567, 62, 1, 350.00, 300.00),
(907, 568, 125, 2, 850.00, 700.00),
(908, 568, 2, 1, 150.00, 100.00),
(909, 568, 77, 2, 100.00, 60.00),
(910, 569, 101, 1, 250.00, 200.00),
(911, 569, 115, 1, 300.00, 250.00),
(912, 570, 46, 1, 390.00, 280.00),
(913, 570, 67, 1, 110.00, 65.00),
(914, 570, 118, 1, 230.00, 180.00),
(915, 571, 83, 1, 100.00, 60.00),
(916, 571, 30, 2, 500.00, 350.00),
(917, 572, 104, 1, 120.00, 70.00),
(918, 573, 94, 1, 90.00, 55.00),
(919, 573, 10, 1, 200.00, 150.00),
(920, 573, 17, 1, 100.00, 50.00),
(921, 574, 86, 2, 150.00, 100.00),
(922, 575, 71, 1, 120.00, 60.00),
(923, 576, 103, 1, 135.00, 85.00),
(924, 577, 3, 1, 175.00, 125.00),
(925, 578, 39, 1, 340.00, 250.00),
(926, 578, 112, 1, 225.00, 175.00),
(927, 578, 97, 1, 80.00, 50.00),
(928, 579, 103, 1, 135.00, 85.00),
(929, 580, 69, 1, 350.00, 250.00),
(930, 581, 33, 1, 550.00, 400.00),
(931, 582, 92, 1, 135.00, 85.00),
(932, 582, 44, 1, 170.00, 120.00),
(933, 583, 47, 1, 400.00, 350.00),
(934, 584, 106, 1, 110.00, 65.00),
(935, 584, 12, 1, 400.00, 300.00),
(936, 585, 53, 1, 200.00, 150.00),
(937, 586, 28, 2, 150.00, 100.00),
(938, 587, 123, 1, 460.00, 360.00),
(939, 587, 62, 1, 350.00, 300.00),
(940, 588, 123, 1, 460.00, 360.00),
(941, 589, 80, 1, 100.00, 60.00),
(942, 590, 83, 1, 100.00, 60.00),
(943, 591, 21, 1, 75.00, 40.00),
(944, 591, 42, 1, 400.00, 300.00),
(945, 591, 54, 2, 60.00, 35.00),
(946, 592, 79, 1, 125.00, 75.00),
(947, 592, 20, 2, 100.00, 60.00),
(948, 593, 86, 2, 150.00, 100.00),
(949, 593, 107, 1, 190.00, 140.00),
(950, 594, 41, 1, 230.00, 100.00),
(951, 595, 79, 1, 125.00, 75.00),
(952, 596, 99, 2, 50.00, 30.00),
(953, 596, 85, 2, 135.00, 85.00),
(954, 597, 92, 2, 135.00, 85.00),
(955, 598, 54, 1, 60.00, 35.00),
(956, 599, 50, 1, 450.00, 350.00),
(957, 600, 111, 2, 110.00, 65.00);

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `siparisler`
--

DROP TABLE IF EXISTS `siparisler`;
CREATE TABLE IF NOT EXISTS `siparisler` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `kullanici_id` int UNSIGNED NOT NULL,
  `olusturma_tarihi` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `verilme_tarihi` datetime DEFAULT NULL,
  `teslim_tarihi` datetime DEFAULT NULL,
  `durum` enum('taslak','verildi','teslim_alindi') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL DEFAULT 'taslak',
  `aciklama` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_siparis_durum` (`durum`),
  KEY `fk_siparis_kullanici` (`kullanici_id`)
) ENGINE=InnoDB AUTO_INCREMENT=14 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `siparisler`
--

INSERT INTO `siparisler` (`id`, `kullanici_id`, `olusturma_tarihi`, `verilme_tarihi`, `teslim_tarihi`, `durum`, `aciklama`) VALUES
(1, 1, '2026-09-07 09:00:00', '2026-09-07 10:00:00', '2026-09-12 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(2, 1, '2026-09-14 09:00:00', '2026-09-14 10:00:00', '2026-09-17 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(3, 1, '2026-09-21 09:00:00', '2026-09-21 10:00:00', '2026-09-24 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(4, 1, '2026-09-28 09:00:00', '2026-09-28 10:00:00', '2026-10-03 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(5, 1, '2026-10-05 09:00:00', '2026-10-05 10:00:00', '2026-10-08 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(6, 1, '2026-10-12 09:00:00', '2026-10-12 10:00:00', '2026-10-17 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(7, 1, '2026-10-19 09:00:00', '2026-10-19 10:00:00', '2026-10-22 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(8, 1, '2026-10-26 09:00:00', '2026-10-26 10:00:00', '2026-10-29 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(9, 1, '2026-11-02 09:00:00', '2026-11-02 10:00:00', '2026-11-06 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(10, 1, '2026-11-09 09:00:00', '2026-11-09 10:00:00', '2026-11-14 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(11, 1, '2026-11-16 09:00:00', '2026-11-16 10:00:00', NULL, 'verildi', 'Haftalık kritik stok siparişi'),
(12, 1, '2026-11-23 09:00:00', '2026-11-23 10:00:00', '2026-11-25 09:30:00', 'teslim_alindi', 'Haftalık kritik stok siparişi'),
(13, 1, '2026-11-27 18:30:00', NULL, NULL, 'taslak', 'Hazırlanıyor, henüz verilmedi');

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `siparis_detay`
--

DROP TABLE IF EXISTS `siparis_detay`;
CREATE TABLE IF NOT EXISTS `siparis_detay` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `siparis_id` int UNSIGNED NOT NULL,
  `urun_id` int UNSIGNED NOT NULL,
  `adet` int UNSIGNED NOT NULL,
  `gelen_adet` int UNSIGNED NOT NULL DEFAULT '0',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_siparis_urun` (`siparis_id`,`urun_id`),
  KEY `fk_spd_urun` (`urun_id`)
) ENGINE=InnoDB AUTO_INCREMENT=140 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `siparis_detay`
--

INSERT INTO `siparis_detay` (`id`, `siparis_id`, `urun_id`, `adet`, `gelen_adet`) VALUES
(1, 1, 3, 7, 7),
(2, 1, 4, 5, 5),
(3, 1, 7, 7, 7),
(4, 1, 29, 6, 6),
(5, 1, 31, 2, 2),
(6, 1, 41, 12, 12),
(7, 1, 50, 7, 7),
(8, 1, 51, 7, 7),
(9, 1, 55, 5, 5),
(10, 1, 62, 4, 3),
(11, 1, 65, 3, 3),
(12, 1, 75, 2, 2),
(13, 1, 79, 8, 8),
(14, 1, 81, 15, 15),
(15, 1, 89, 5, 5),
(16, 1, 93, 5, 5),
(17, 1, 120, 3, 3),
(18, 1, 141, 4, 4),
(19, 1, 151, 4, 4),
(20, 2, 9, 3, 3),
(21, 2, 26, 9, 9),
(22, 2, 90, 2, 2),
(23, 2, 103, 5, 5),
(24, 3, 6, 6, 6),
(25, 3, 13, 7, 7),
(26, 3, 14, 4, 4),
(27, 3, 60, 5, 5),
(28, 3, 70, 3, 3),
(29, 3, 90, 2, 2),
(30, 3, 94, 6, 6),
(31, 3, 116, 6, 6),
(32, 3, 121, 4, 4),
(33, 4, 1, 5, 5),
(34, 4, 15, 6, 6),
(35, 4, 22, 3, 3),
(36, 4, 63, 6, 6),
(37, 4, 69, 5, 5),
(38, 4, 85, 7, 7),
(39, 4, 91, 5, 5),
(40, 4, 93, 4, 4),
(41, 4, 118, 6, 6),
(42, 4, 145, 3, 3),
(43, 5, 7, 5, 5),
(44, 5, 23, 5, 5),
(45, 5, 26, 5, 5),
(46, 5, 29, 5, 5),
(47, 5, 48, 7, 7),
(48, 5, 53, 5, 5),
(49, 5, 74, 4, 4),
(50, 5, 76, 7, 7),
(51, 6, 4, 6, 6),
(52, 6, 12, 8, 8),
(53, 6, 16, 3, 3),
(54, 6, 18, 6, 6),
(55, 6, 23, 5, 5),
(56, 6, 30, 3, 3),
(57, 6, 40, 6, 6),
(58, 6, 46, 7, 7),
(59, 6, 63, 3, 3),
(60, 6, 67, 11, 11),
(61, 6, 71, 10, 10),
(62, 6, 91, 5, 5),
(63, 7, 5, 5, 5),
(64, 7, 9, 3, 3),
(65, 7, 22, 3, 2),
(66, 7, 26, 6, 6),
(67, 7, 51, 8, 8),
(68, 7, 57, 5, 5),
(69, 7, 65, 3, 3),
(70, 7, 70, 3, 3),
(71, 7, 72, 4, 4),
(72, 7, 92, 15, 15),
(73, 7, 103, 5, 5),
(74, 7, 115, 6, 6),
(75, 7, 119, 3, 3),
(76, 7, 143, 9, 9),
(77, 8, 10, 8, 8),
(78, 8, 11, 7, 7),
(79, 8, 16, 4, 4),
(80, 8, 54, 10, 9),
(81, 8, 56, 5, 5),
(82, 8, 59, 6, 6),
(83, 8, 63, 4, 4),
(84, 8, 70, 3, 3),
(85, 8, 84, 10, 10),
(86, 8, 89, 5, 5),
(87, 8, 96, 17, 17),
(88, 8, 132, 2, 2),
(89, 9, 27, 8, 8),
(90, 9, 29, 6, 6),
(91, 9, 38, 11, 11),
(92, 9, 79, 5, 4),
(93, 9, 85, 6, 6),
(94, 9, 93, 5, 5),
(95, 9, 107, 10, 10),
(96, 9, 121, 3, 3),
(97, 10, 1, 5, 5),
(98, 10, 2, 8, 8),
(99, 10, 6, 7, 6),
(100, 10, 17, 21, 21),
(101, 10, 21, 14, 14),
(102, 10, 22, 3, 3),
(103, 10, 60, 6, 6),
(104, 10, 65, 5, 5),
(105, 10, 67, 10, 10),
(106, 10, 68, 4, 4),
(107, 10, 82, 21, 21),
(108, 10, 83, 16, 16),
(109, 10, 94, 6, 6),
(110, 11, 3, 7, 0),
(111, 11, 8, 4, 0),
(112, 11, 9, 6, 0),
(113, 11, 14, 3, 0),
(114, 11, 24, 2, 0),
(115, 11, 26, 6, 0),
(116, 11, 47, 17, 0),
(117, 11, 61, 7, 0),
(118, 11, 69, 6, 0),
(119, 11, 70, 3, 0),
(120, 11, 72, 3, 0),
(121, 11, 89, 5, 0),
(122, 11, 91, 6, 0),
(123, 11, 101, 7, 0),
(124, 11, 116, 6, 0),
(125, 12, 15, 6, 6),
(126, 12, 16, 3, 3),
(127, 12, 25, 9, 9),
(128, 12, 28, 6, 5),
(129, 12, 62, 4, 4),
(130, 12, 66, 10, 10),
(131, 12, 87, 8, 8),
(132, 12, 110, 3, 3),
(133, 12, 118, 5, 5),
(134, 12, 119, 4, 4),
(135, 12, 141, 2, 2),
(136, 13, 86, 16, 0),
(137, 13, 103, 5, 0),
(138, 13, 106, 15, 0),
(139, 13, 111, 8, 0);

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `stok_hareketleri`
--

DROP TABLE IF EXISTS `stok_hareketleri`;
CREATE TABLE IF NOT EXISTS `stok_hareketleri` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `urun_id` int UNSIGNED NOT NULL,
  `kullanici_id` int UNSIGNED NOT NULL,
  `tur` enum('giris','satis','iade','fire','takim_bozma') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `miktar` int UNSIGNED NOT NULL,
  `birim_maliyet` decimal(10,2) DEFAULT NULL,
  `fire_nedeni` enum('rafta_kirildi','kusurlu_iade','nakliye_hasari','takim_bozma','diger') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci DEFAULT NULL,
  `tarih` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `aciklama` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci DEFAULT NULL,
  `iptal_tarihi` datetime DEFAULT NULL,
  `satis_id` int UNSIGNED DEFAULT NULL,
  `siparis_id` int UNSIGNED DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_sh_urun_tarih` (`urun_id`,`tarih`),
  KEY `ix_sh_tur_tarih` (`tur`,`tarih`),
  KEY `ix_sh_satis` (`satis_id`),
  KEY `ix_sh_siparis` (`siparis_id`),
  KEY `fk_sh_kullanici` (`kullanici_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1254 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `stok_hareketleri`
--

INSERT INTO `stok_hareketleri` (`id`, `urun_id`, `kullanici_id`, `tur`, `miktar`, `birim_maliyet`, `fire_nedeni`, `tarih`, `aciklama`, `iptal_tarihi`, `satis_id`, `siparis_id`) VALUES
(1, 1, 1, 'giris', 9, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(2, 2, 1, 'giris', 11, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(3, 3, 1, 'giris', 5, 125.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(4, 4, 1, 'giris', 7, 85.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(5, 5, 1, 'giris', 10, 125.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(6, 6, 1, 'giris', 8, 125.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(7, 7, 1, 'giris', 3, 125.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(8, 8, 1, 'giris', 6, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(9, 9, 1, 'giris', 5, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(10, 10, 1, 'giris', 7, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(11, 11, 1, 'giris', 5, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(12, 12, 1, 'giris', 6, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(13, 13, 1, 'giris', 7, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(14, 14, 1, 'giris', 4, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(15, 15, 1, 'giris', 8, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(16, 16, 1, 'giris', 5, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(17, 17, 1, 'giris', 22, 50.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(18, 18, 1, 'giris', 10, 130.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(19, 19, 1, 'giris', 16, 30.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(20, 20, 1, 'giris', 20, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(21, 21, 1, 'giris', 18, 40.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(22, 22, 1, 'giris', 4, 290.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(23, 23, 1, 'giris', 5, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(24, 24, 1, 'giris', 3, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(25, 25, 1, 'giris', 11, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(26, 26, 1, 'giris', 7, 120.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(27, 27, 1, 'giris', 4, 500.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(28, 28, 1, 'giris', 9, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(29, 29, 1, 'giris', 4, 120.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(30, 30, 1, 'giris', 4, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(31, 31, 1, 'giris', 3, 500.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(32, 32, 1, 'giris', 6, 650.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(33, 33, 1, 'giris', 8, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(34, 34, 1, 'giris', 7, 500.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(35, 35, 1, 'giris', 4, 1700.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(36, 36, 1, 'giris', 6, 2500.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(37, 37, 1, 'giris', 3, 2950.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(38, 38, 1, 'giris', 11, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(39, 39, 1, 'giris', 15, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(40, 40, 1, 'giris', 9, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(41, 41, 1, 'giris', 5, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(42, 42, 1, 'giris', 15, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(43, 43, 1, 'giris', 27, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(44, 44, 1, 'giris', 21, 120.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(45, 45, 1, 'giris', 17, 170.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(46, 46, 1, 'giris', 8, 280.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(47, 47, 1, 'giris', 16, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(48, 48, 1, 'giris', 4, 330.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(49, 49, 1, 'giris', 5, 600.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(50, 50, 1, 'giris', 3, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(51, 51, 1, 'giris', 3, 325.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(52, 52, 1, 'giris', 28, 50.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(53, 53, 1, 'giris', 8, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(54, 54, 1, 'giris', 14, 35.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(55, 55, 1, 'giris', 3, 375.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(56, 56, 1, 'giris', 5, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(57, 57, 1, 'giris', 6, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(58, 58, 1, 'giris', 9, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(59, 59, 1, 'giris', 8, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(60, 60, 1, 'giris', 5, 230.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(61, 61, 1, 'giris', 9, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(62, 62, 1, 'giris', 4, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(63, 63, 1, 'giris', 6, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(64, 64, 1, 'giris', 7, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(65, 65, 1, 'giris', 3, 290.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(66, 66, 1, 'giris', 14, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(67, 67, 1, 'giris', 13, 65.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(68, 68, 1, 'giris', 4, 800.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(69, 69, 1, 'giris', 7, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(70, 70, 1, 'giris', 5, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(71, 71, 1, 'giris', 15, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(72, 72, 1, 'giris', 6, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(73, 73, 1, 'giris', 8, 460.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(74, 74, 1, 'giris', 5, 280.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(75, 75, 1, 'giris', 3, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(76, 76, 1, 'giris', 10, 25.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(77, 77, 1, 'giris', 19, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(78, 78, 1, 'giris', 16, 35.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(79, 79, 1, 'giris', 3, 75.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(80, 80, 1, 'giris', 27, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(81, 81, 1, 'giris', 12, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(82, 82, 1, 'giris', 28, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(83, 83, 1, 'giris', 25, 60.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(84, 84, 1, 'giris', 19, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(85, 85, 1, 'giris', 11, 85.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(86, 86, 1, 'giris', 21, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(87, 87, 1, 'giris', 12, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(88, 88, 1, 'giris', 18, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(89, 89, 1, 'giris', 6, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(90, 90, 1, 'giris', 4, 1000.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(91, 91, 1, 'giris', 10, 80.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(92, 92, 1, 'giris', 17, 85.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(93, 93, 1, 'giris', 3, 25.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(94, 94, 1, 'giris', 7, 55.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(95, 95, 1, 'giris', 15, 100.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(96, 96, 1, 'giris', 17, 40.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(97, 97, 1, 'giris', 20, 50.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(98, 98, 1, 'giris', 23, 40.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(99, 99, 1, 'giris', 27, 30.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(100, 100, 1, 'giris', 21, 65.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(101, 101, 1, 'giris', 9, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(102, 102, 1, 'giris', 6, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(103, 103, 1, 'giris', 8, 85.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(104, 104, 1, 'giris', 21, 70.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(105, 105, 1, 'giris', 16, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(106, 106, 1, 'giris', 19, 65.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(107, 107, 1, 'giris', 13, 140.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(108, 108, 1, 'giris', 15, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(109, 109, 1, 'giris', 16, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(110, 110, 1, 'giris', 5, 390.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(111, 111, 1, 'giris', 12, 65.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(112, 112, 1, 'giris', 26, 175.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(113, 113, 1, 'giris', 22, 290.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(114, 114, 1, 'giris', 14, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(115, 115, 1, 'giris', 7, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(116, 116, 1, 'giris', 5, 160.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(117, 117, 1, 'giris', 16, 150.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(118, 118, 1, 'giris', 8, 180.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(119, 119, 1, 'giris', 4, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(120, 120, 1, 'giris', 3, 340.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(121, 121, 1, 'giris', 6, 195.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(122, 122, 1, 'giris', 9, 380.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(123, 123, 1, 'giris', 13, 360.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(124, 124, 1, 'giris', 19, 200.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(125, 125, 1, 'giris', 15, 700.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(126, 126, 1, 'giris', 6, 750.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(127, 127, 1, 'giris', 3, 1000.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(128, 128, 1, 'giris', 7, 800.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(129, 129, 1, 'giris', 14, 450.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(130, 130, 1, 'giris', 5, 600.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(131, 131, 1, 'giris', 3, 950.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(132, 132, 1, 'giris', 3, 850.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(133, 133, 1, 'giris', 6, 700.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(134, 134, 1, 'giris', 16, 410.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(135, 135, 1, 'giris', 15, 450.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(136, 136, 1, 'giris', 12, 500.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(137, 137, 1, 'giris', 10, 700.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(138, 138, 1, 'giris', 8, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(139, 139, 1, 'giris', 3, 1000.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(140, 140, 1, 'giris', 4, 1300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(141, 141, 1, 'giris', 3, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(142, 142, 1, 'giris', 13, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(143, 143, 1, 'giris', 9, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(144, 144, 1, 'giris', 6, 450.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(145, 145, 1, 'giris', 6, 400.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(146, 146, 1, 'giris', 13, 250.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(147, 147, 1, 'giris', 6, 450.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(148, 148, 1, 'giris', 7, 600.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(149, 149, 1, 'giris', 11, 300.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(150, 150, 1, 'giris', 4, 600.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(151, 151, 1, 'giris', 2, 550.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(152, 152, 1, 'giris', 15, 350.00, NULL, '2026-09-01 09:00:00', 'Açılış stoğu (eski kayıtlardan aktarım)', NULL, NULL, NULL),
(153, 100, 2, 'satis', 1, NULL, NULL, '2026-09-01 11:07:00', NULL, NULL, 1, NULL),
(154, 13, 1, 'satis', 1, NULL, NULL, '2026-09-01 11:27:00', NULL, NULL, 2, NULL),
(155, 45, 1, 'satis', 1, NULL, NULL, '2026-09-01 11:27:00', NULL, NULL, 2, NULL),
(156, 20, 1, 'satis', 1, NULL, NULL, '2026-09-01 12:50:00', NULL, NULL, 3, NULL),
(157, 1, 2, 'satis', 1, NULL, NULL, '2026-09-01 14:45:00', NULL, NULL, 4, NULL),
(158, 107, 2, 'satis', 1, NULL, NULL, '2026-09-01 14:45:00', NULL, NULL, 4, NULL),
(159, 69, 2, 'satis', 1, NULL, NULL, '2026-09-01 14:45:00', NULL, NULL, 4, NULL),
(160, 126, 2, 'satis', 1, NULL, NULL, '2026-09-01 15:38:00', NULL, NULL, 5, NULL),
(161, 43, 1, 'satis', 2, NULL, NULL, '2026-09-01 17:29:00', NULL, NULL, 6, NULL),
(162, 79, 2, 'satis', 1, NULL, NULL, '2026-09-01 18:19:00', NULL, NULL, 7, NULL),
(163, 45, 2, 'satis', 1, NULL, NULL, '2026-09-01 18:19:00', NULL, NULL, 7, NULL),
(164, 85, 2, 'satis', 1, NULL, NULL, '2026-09-01 19:02:00', NULL, NULL, 8, NULL),
(165, 31, 2, 'satis', 1, NULL, NULL, '2026-09-01 19:02:00', NULL, NULL, 8, NULL),
(166, 96, 2, 'satis', 1, NULL, NULL, '2026-09-02 11:52:00', NULL, NULL, 9, NULL),
(167, 47, 1, 'satis', 1, NULL, NULL, '2026-09-02 14:48:00', NULL, NULL, 10, NULL),
(168, 118, 1, 'satis', 2, NULL, NULL, '2026-09-02 14:48:00', NULL, NULL, 10, NULL),
(169, 12, 1, 'satis', 2, NULL, NULL, '2026-09-02 16:49:00', NULL, NULL, 11, NULL),
(170, 23, 1, 'fire', 1, 250.00, 'rafta_kirildi', '2026-09-02 17:22:00', 'Rafta kırıldı', NULL, NULL, NULL),
(171, 80, 1, 'satis', 1, NULL, NULL, '2026-09-02 17:47:00', NULL, NULL, 12, NULL),
(172, 80, 2, 'satis', 1, NULL, NULL, '2026-09-03 10:24:00', NULL, NULL, 13, NULL),
(173, 17, 2, 'satis', 1, NULL, NULL, '2026-09-03 11:57:00', NULL, NULL, 14, NULL),
(174, 17, 2, 'satis', 1, NULL, NULL, '2026-09-03 13:34:00', NULL, NULL, 15, NULL),
(175, 146, 2, 'satis', 1, NULL, NULL, '2026-09-03 13:34:00', NULL, NULL, 15, NULL),
(176, 4, 1, 'satis', 1, NULL, NULL, '2026-09-03 14:25:00', NULL, NULL, 16, NULL),
(177, 106, 2, 'satis', 1, NULL, NULL, '2026-09-03 15:49:00', NULL, NULL, 17, NULL),
(178, 98, 2, 'satis', 1, NULL, NULL, '2026-09-03 17:46:00', NULL, NULL, 18, NULL),
(179, 96, 2, 'satis', 1, NULL, NULL, '2026-09-03 18:49:00', NULL, NULL, 19, NULL),
(180, 82, 1, 'satis', 1, NULL, NULL, '2026-09-04 10:50:00', NULL, NULL, 20, NULL),
(181, 61, 2, 'satis', 1, NULL, NULL, '2026-09-04 12:47:00', NULL, NULL, 21, NULL),
(182, 41, 1, 'satis', 2, NULL, NULL, '2026-09-04 14:25:00', NULL, NULL, 22, NULL),
(183, 4, 1, 'satis', 1, NULL, NULL, '2026-09-04 14:25:00', NULL, NULL, 22, NULL),
(184, 89, 1, 'satis', 1, NULL, NULL, '2026-09-04 15:59:00', NULL, NULL, 23, NULL),
(185, 24, 2, 'satis', 1, NULL, NULL, '2026-09-04 18:01:00', NULL, NULL, 24, NULL),
(186, 40, 1, 'satis', 1, NULL, NULL, '2026-09-04 18:26:00', NULL, NULL, 25, NULL),
(187, 52, 1, 'satis', 2, NULL, NULL, '2026-09-04 18:26:00', NULL, NULL, 25, NULL),
(188, 104, 1, 'satis', 1, NULL, NULL, '2026-09-04 18:26:00', NULL, NULL, 25, NULL),
(189, 19, 2, 'satis', 1, NULL, NULL, '2026-09-05 10:28:00', NULL, NULL, 26, NULL),
(190, 141, 2, 'satis', 2, NULL, NULL, '2026-09-05 10:28:00', NULL, NULL, 26, NULL),
(191, 61, 2, 'satis', 1, NULL, NULL, '2026-09-05 11:32:00', NULL, NULL, 27, NULL),
(192, 142, 2, 'satis', 1, NULL, NULL, '2026-09-05 11:32:00', NULL, NULL, 27, NULL),
(193, 81, 2, 'satis', 2, NULL, NULL, '2026-09-05 11:32:00', NULL, NULL, 27, NULL),
(194, 76, 2, 'satis', 1, NULL, NULL, '2026-09-05 12:58:00', NULL, NULL, 28, NULL),
(195, 67, 2, 'satis', 1, NULL, NULL, '2026-09-05 13:49:00', NULL, NULL, 29, NULL),
(196, 2, 1, 'satis', 1, NULL, NULL, '2026-09-05 14:54:00', NULL, NULL, 30, NULL),
(197, 77, 2, 'satis', 1, NULL, NULL, '2026-09-05 15:41:00', NULL, NULL, 31, NULL),
(198, 87, 2, 'satis', 1, NULL, NULL, '2026-09-05 15:41:00', NULL, NULL, 31, NULL),
(199, 20, 2, 'satis', 1, NULL, NULL, '2026-09-05 16:00:00', NULL, NULL, 32, NULL),
(200, 52, 2, 'satis', 1, NULL, NULL, '2026-09-05 17:03:00', NULL, NULL, 33, NULL),
(201, 121, 2, 'satis', 1, NULL, NULL, '2026-09-05 18:44:00', NULL, NULL, 34, NULL),
(202, 19, 2, 'satis', 1, NULL, NULL, '2026-09-05 18:44:00', NULL, NULL, 34, NULL),
(203, 114, 2, 'satis', 1, NULL, NULL, '2026-09-05 18:44:00', NULL, NULL, 34, NULL),
(204, 95, 2, 'satis', 2, NULL, NULL, '2026-09-05 19:50:00', NULL, NULL, 35, NULL),
(205, 45, 2, 'satis', 1, NULL, NULL, '2026-09-05 19:50:00', NULL, NULL, 35, NULL),
(206, 99, 2, 'satis', 2, NULL, NULL, '2026-09-05 19:50:00', NULL, NULL, 35, NULL),
(207, 63, 1, 'satis', 1, NULL, NULL, '2026-09-06 10:14:00', NULL, NULL, 36, NULL),
(208, 17, 2, 'satis', 2, NULL, NULL, '2026-09-06 11:13:00', NULL, NULL, 37, NULL),
(209, 74, 2, 'satis', 1, NULL, NULL, '2026-09-06 11:13:00', NULL, NULL, 37, NULL),
(210, 1, 2, 'satis', 1, NULL, NULL, '2026-09-06 11:13:00', NULL, NULL, 37, NULL),
(211, 20, 2, 'satis', 1, NULL, NULL, '2026-09-06 11:52:00', NULL, NULL, 38, NULL),
(212, 107, 1, 'satis', 1, NULL, NULL, '2026-09-06 13:26:00', NULL, NULL, 39, NULL),
(213, 82, 1, 'satis', 2, NULL, NULL, '2026-09-06 13:26:00', NULL, NULL, 39, NULL),
(214, 25, 1, 'satis', 1, NULL, NULL, '2026-09-06 14:07:00', NULL, NULL, 40, NULL),
(215, 42, 1, 'satis', 2, NULL, NULL, '2026-09-06 14:07:00', NULL, NULL, 40, NULL),
(216, 46, 2, 'satis', 2, NULL, NULL, '2026-09-06 15:05:00', NULL, NULL, 41, NULL),
(217, 6, 2, 'satis', 1, NULL, NULL, '2026-09-06 15:05:00', NULL, NULL, 41, NULL),
(218, 62, 1, 'satis', 2, NULL, NULL, '2026-09-06 15:45:00', NULL, NULL, 42, NULL),
(219, 99, 1, 'satis', 1, NULL, NULL, '2026-09-06 15:45:00', NULL, NULL, 42, NULL),
(220, 85, 1, 'satis', 1, NULL, NULL, '2026-09-06 15:45:00', NULL, NULL, 42, NULL),
(221, 5, 1, 'satis', 1, NULL, NULL, '2026-09-06 16:49:00', NULL, NULL, 43, NULL),
(222, 85, 2, 'satis', 1, NULL, NULL, '2026-09-06 17:45:00', NULL, NULL, 44, NULL),
(223, 60, 2, 'satis', 1, NULL, NULL, '2026-09-06 17:45:00', NULL, NULL, 44, NULL),
(224, 80, 2, 'iade', 1, NULL, NULL, '2026-09-06 18:17:00', 'Müşteri iadesi', NULL, 12, NULL),
(225, 80, 2, 'fire', 1, 60.00, 'kusurlu_iade', '2026-09-06 18:18:00', 'Kusurlu iade - satılamaz', NULL, 12, NULL),
(226, 117, 2, 'satis', 2, NULL, NULL, '2026-09-06 18:52:00', NULL, NULL, 45, NULL),
(227, 76, 2, 'satis', 1, NULL, NULL, '2026-09-06 19:50:00', NULL, NULL, 46, NULL),
(228, 122, 1, 'satis', 1, NULL, NULL, '2026-09-07 10:29:00', NULL, NULL, 47, NULL),
(229, 7, 1, 'satis', 1, NULL, NULL, '2026-09-07 11:56:00', NULL, NULL, 48, NULL),
(230, 71, 1, 'satis', 1, NULL, NULL, '2026-09-07 11:56:00', NULL, NULL, 48, NULL),
(231, 43, 2, 'satis', 2, NULL, NULL, '2026-09-07 12:51:00', NULL, NULL, 49, NULL),
(232, 78, 2, 'satis', 1, NULL, NULL, '2026-09-07 12:51:00', NULL, NULL, 49, NULL),
(233, 94, 1, 'satis', 1, NULL, NULL, '2026-09-07 15:26:00', NULL, NULL, 50, NULL),
(234, 137, 1, 'satis', 1, NULL, NULL, '2026-09-07 15:26:00', NULL, NULL, 50, NULL),
(235, 90, 2, 'satis', 2, NULL, NULL, '2026-09-07 16:29:00', NULL, NULL, 51, NULL),
(236, 29, 2, 'satis', 1, NULL, NULL, '2026-09-07 16:29:00', NULL, NULL, 51, NULL),
(237, 26, 2, 'satis', 1, NULL, NULL, '2026-09-07 17:10:00', NULL, NULL, 52, NULL),
(238, 103, 2, 'satis', 1, NULL, NULL, '2026-09-07 17:10:00', NULL, NULL, 52, NULL),
(239, 43, 2, 'satis', 1, NULL, NULL, '2026-09-07 17:10:00', NULL, NULL, 52, NULL),
(240, 21, 2, 'satis', 1, NULL, NULL, '2026-09-07 19:36:00', NULL, NULL, 53, NULL),
(241, 99, 2, 'satis', 1, NULL, NULL, '2026-09-07 19:36:00', NULL, NULL, 53, NULL),
(242, 5, 2, 'satis', 1, NULL, NULL, '2026-09-08 11:44:00', NULL, NULL, 54, NULL),
(243, 63, 2, 'satis', 1, NULL, NULL, '2026-09-08 13:57:00', NULL, NULL, 55, NULL),
(244, 1, 2, 'satis', 1, NULL, NULL, '2026-09-08 17:25:00', NULL, NULL, 56, NULL),
(245, 23, 2, 'satis', 1, NULL, NULL, '2026-09-08 19:36:00', NULL, NULL, 57, NULL),
(246, 92, 2, 'satis', 1, NULL, NULL, '2026-09-08 19:36:00', NULL, NULL, 57, NULL),
(247, 61, 1, 'satis', 1, NULL, NULL, '2026-09-09 11:33:00', NULL, NULL, 58, NULL),
(248, 100, 2, 'satis', 1, NULL, NULL, '2026-09-09 11:56:00', NULL, NULL, 59, NULL),
(249, 79, 1, 'satis', 2, NULL, NULL, '2026-09-09 14:09:00', NULL, NULL, 60, NULL),
(250, 96, 1, 'satis', 1, NULL, NULL, '2026-09-09 14:09:00', NULL, NULL, 60, NULL),
(251, 118, 1, 'satis', 1, NULL, NULL, '2026-09-09 14:09:00', NULL, NULL, 60, NULL),
(252, 53, 1, 'satis', 1, NULL, NULL, '2026-09-09 15:31:00', NULL, NULL, 61, NULL),
(253, 2, 1, 'satis', 2, NULL, NULL, '2026-09-09 15:31:00', NULL, NULL, 61, NULL),
(254, 151, 1, 'satis', 1, NULL, NULL, '2026-09-09 18:12:00', NULL, NULL, 62, NULL),
(255, 13, 2, 'satis', 1, NULL, NULL, '2026-09-09 18:31:00', NULL, NULL, 63, NULL),
(256, 97, 2, 'satis', 1, NULL, NULL, '2026-09-09 18:31:00', NULL, NULL, 63, NULL),
(257, 78, 1, 'satis', 1, NULL, NULL, '2026-09-10 11:09:00', NULL, NULL, 64, NULL),
(258, 67, 1, 'satis', 2, NULL, NULL, '2026-09-10 11:09:00', NULL, NULL, 64, NULL),
(259, 4, 2, 'satis', 1, NULL, NULL, '2026-09-10 12:14:00', NULL, NULL, 65, NULL),
(260, 86, 2, 'satis', 1, NULL, NULL, '2026-09-10 12:14:00', NULL, NULL, 65, NULL),
(261, 81, 2, 'iade', 1, NULL, NULL, '2026-09-10 12:41:00', 'Müşteri iadesi', NULL, 27, NULL),
(262, 81, 2, 'fire', 1, 200.00, 'kusurlu_iade', '2026-09-10 12:42:00', 'Kusurlu iade - satılamaz', NULL, 27, NULL),
(263, 15, 2, 'satis', 1, NULL, NULL, '2026-09-10 13:09:00', NULL, NULL, 66, NULL),
(264, 101, 2, 'satis', 1, NULL, NULL, '2026-09-10 13:09:00', NULL, NULL, 66, NULL),
(265, 86, 2, 'satis', 1, NULL, NULL, '2026-09-10 14:13:00', NULL, NULL, 67, NULL),
(266, 9, 2, 'satis', 2, NULL, NULL, '2026-09-10 15:57:00', NULL, NULL, 68, NULL),
(267, 88, 2, 'satis', 1, NULL, NULL, '2026-09-10 15:57:00', NULL, NULL, 68, NULL),
(268, 9, 2, 'satis', 1, NULL, NULL, '2026-09-10 16:20:00', NULL, NULL, 69, NULL),
(269, 82, 2, 'satis', 2, NULL, NULL, '2026-09-10 16:20:00', NULL, NULL, 69, NULL),
(270, 26, 2, 'satis', 1, NULL, NULL, '2026-09-10 16:20:00', NULL, NULL, 69, NULL),
(271, 85, 2, 'satis', 1, NULL, NULL, '2026-09-10 17:48:00', NULL, NULL, 70, NULL),
(272, 26, 2, 'satis', 2, NULL, NULL, '2026-09-10 17:48:00', NULL, NULL, 70, NULL),
(273, 19, 2, 'satis', 2, NULL, NULL, '2026-09-10 17:48:00', NULL, NULL, 70, NULL),
(274, 69, 1, 'satis', 1, NULL, NULL, '2026-09-10 18:48:00', NULL, NULL, 71, NULL),
(275, 91, 1, 'satis', 1, NULL, NULL, '2026-09-10 18:48:00', NULL, NULL, 71, NULL),
(276, 29, 1, 'satis', 2, NULL, NULL, '2026-09-11 12:06:00', NULL, NULL, 72, NULL),
(277, 6, 1, 'satis', 1, NULL, NULL, '2026-09-11 12:06:00', NULL, NULL, 72, NULL),
(278, 103, 2, 'satis', 1, NULL, NULL, '2026-09-11 13:30:00', NULL, NULL, 73, NULL),
(279, 118, 2, 'iade', 1, NULL, NULL, '2026-09-11 16:12:00', 'Müşteri iadesi', NULL, 60, NULL),
(280, 103, 1, 'satis', 1, NULL, NULL, '2026-09-11 17:23:00', NULL, NULL, 74, NULL),
(281, 54, 2, 'satis', 1, NULL, NULL, '2026-09-11 18:08:00', NULL, NULL, 75, NULL),
(282, 3, 1, 'giris', 7, 125.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(283, 4, 1, 'giris', 5, 85.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(284, 7, 1, 'giris', 7, 125.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(285, 29, 1, 'giris', 6, 120.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(286, 31, 1, 'giris', 2, 500.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(287, 41, 1, 'giris', 12, 100.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(288, 50, 1, 'giris', 7, 350.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(289, 51, 1, 'giris', 7, 325.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(290, 55, 1, 'giris', 5, 375.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(291, 62, 1, 'giris', 3, 300.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(292, 65, 1, 'giris', 3, 290.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(293, 75, 1, 'giris', 2, 400.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(294, 79, 1, 'giris', 8, 75.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(295, 81, 1, 'giris', 15, 200.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(296, 89, 1, 'giris', 5, 100.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(297, 93, 1, 'giris', 5, 25.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(298, 120, 1, 'giris', 3, 340.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(299, 141, 1, 'giris', 4, 300.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(300, 151, 1, 'giris', 4, 550.00, NULL, '2026-09-12 09:30:00', 'Sipariş #1 mal kabul', NULL, NULL, 1),
(301, 104, 2, 'satis', 1, NULL, NULL, '2026-09-12 10:11:00', NULL, NULL, 76, NULL),
(302, 143, 1, 'satis', 1, NULL, NULL, '2026-09-12 11:52:00', NULL, NULL, 77, NULL),
(303, 21, 2, 'satis', 1, NULL, NULL, '2026-09-12 13:31:00', NULL, NULL, 78, NULL),
(304, 52, 1, 'satis', 1, NULL, NULL, '2026-09-12 15:37:00', NULL, NULL, 79, NULL),
(305, 38, 1, 'satis', 1, NULL, NULL, '2026-09-12 15:37:00', NULL, NULL, 79, NULL),
(306, 18, 2, 'satis', 1, NULL, NULL, '2026-09-12 16:40:00', NULL, NULL, 80, NULL),
(307, 146, 2, 'satis', 1, NULL, NULL, '2026-09-12 16:40:00', NULL, NULL, 80, NULL),
(308, 106, 1, 'satis', 1, NULL, NULL, '2026-09-12 17:18:00', NULL, NULL, 81, NULL),
(309, 52, 1, 'satis', 1, NULL, NULL, '2026-09-12 18:57:00', NULL, NULL, 82, NULL),
(310, 72, 1, 'satis', 1, NULL, NULL, '2026-09-12 18:57:00', NULL, NULL, 82, NULL),
(311, 18, 2, 'satis', 1, NULL, NULL, '2026-09-13 10:13:00', NULL, NULL, 83, NULL),
(312, 51, 1, 'satis', 2, NULL, NULL, '2026-09-13 12:33:00', NULL, NULL, 84, NULL),
(313, 124, 1, 'satis', 1, NULL, NULL, '2026-09-13 12:33:00', NULL, NULL, 84, NULL),
(314, 9, 2, 'iade', 1, NULL, NULL, '2026-09-13 13:15:00', 'Müşteri iadesi', NULL, 68, NULL),
(315, 44, 2, 'satis', 1, NULL, NULL, '2026-09-13 13:16:00', NULL, NULL, 85, NULL),
(316, 59, 2, 'satis', 1, NULL, NULL, '2026-09-13 15:07:00', NULL, NULL, 86, NULL),
(317, 84, 2, 'satis', 1, NULL, NULL, '2026-09-13 16:57:00', NULL, NULL, 87, NULL),
(318, 42, 1, 'satis', 1, NULL, NULL, '2026-09-13 17:22:00', NULL, NULL, 88, NULL),
(319, 26, 1, 'satis', 2, NULL, NULL, '2026-09-13 19:01:00', NULL, NULL, 89, NULL),
(320, 73, 1, 'satis', 1, NULL, NULL, '2026-09-13 19:01:00', NULL, NULL, 89, NULL),
(321, 44, 1, 'satis', 2, NULL, NULL, '2026-09-14 12:01:00', NULL, NULL, 90, NULL),
(322, 93, 1, 'satis', 2, NULL, NULL, '2026-09-14 12:01:00', NULL, NULL, 90, NULL),
(323, 95, 2, 'satis', 2, NULL, NULL, '2026-09-14 14:35:00', NULL, NULL, 91, NULL),
(324, 96, 1, 'satis', 1, NULL, NULL, '2026-09-14 16:44:00', NULL, NULL, 92, NULL),
(325, 8, 1, 'satis', 1, NULL, NULL, '2026-09-14 16:44:00', NULL, NULL, 92, NULL),
(326, 91, 2, 'satis', 1, NULL, NULL, '2026-09-14 19:43:00', NULL, NULL, 93, NULL),
(327, 40, 1, 'satis', 2, NULL, NULL, '2026-09-15 10:28:00', NULL, NULL, 94, NULL),
(328, 17, 1, 'satis', 1, NULL, NULL, '2026-09-15 10:28:00', NULL, NULL, 94, NULL),
(329, 100, 1, 'satis', 2, NULL, NULL, '2026-09-15 10:28:00', NULL, NULL, 94, NULL),
(330, 121, 2, 'satis', 2, NULL, NULL, '2026-09-15 11:29:00', NULL, NULL, 95, NULL),
(331, 25, 2, 'satis', 1, NULL, NULL, '2026-09-15 11:29:00', NULL, NULL, 95, NULL),
(332, 99, 1, 'satis', 1, NULL, NULL, '2026-09-15 13:59:00', NULL, NULL, 96, NULL),
(333, 13, 1, 'satis', 1, NULL, NULL, '2026-09-15 13:59:00', NULL, NULL, 96, NULL),
(334, 22, 1, 'satis', 1, NULL, NULL, '2026-09-15 13:59:00', NULL, NULL, 96, NULL),
(335, 18, 2, 'satis', 1, NULL, NULL, '2026-09-15 15:37:00', NULL, NULL, 97, NULL),
(336, 78, 2, 'satis', 1, NULL, NULL, '2026-09-15 15:58:00', NULL, NULL, 98, NULL),
(337, 47, 2, 'satis', 1, NULL, NULL, '2026-09-15 18:03:00', NULL, NULL, 99, NULL),
(338, 54, 2, 'satis', 1, NULL, NULL, '2026-09-15 19:31:00', NULL, NULL, 100, NULL),
(339, 82, 1, 'satis', 1, NULL, NULL, '2026-09-16 11:03:00', NULL, NULL, 101, NULL),
(340, 26, 2, 'satis', 1, NULL, NULL, '2026-09-16 12:55:00', NULL, NULL, 102, NULL),
(341, 108, 2, 'satis', 1, NULL, NULL, '2026-09-16 12:55:00', NULL, NULL, 102, NULL),
(342, 121, 2, 'satis', 1, NULL, NULL, '2026-09-16 12:55:00', NULL, NULL, 102, NULL),
(343, 9, 2, 'satis', 1, NULL, NULL, '2026-09-16 14:00:00', NULL, NULL, 103, NULL),
(344, 82, 2, 'satis', 2, NULL, NULL, '2026-09-16 14:00:00', NULL, NULL, 103, NULL),
(345, 76, 2, 'satis', 1, NULL, NULL, '2026-09-16 15:19:00', NULL, NULL, 104, NULL),
(346, 94, 2, 'satis', 2, NULL, NULL, '2026-09-16 15:19:00', NULL, NULL, 104, NULL),
(347, 84, 1, 'satis', 1, NULL, NULL, '2026-09-16 16:51:00', NULL, NULL, 105, NULL),
(348, 78, 2, 'satis', 1, NULL, NULL, '2026-09-16 18:30:00', NULL, NULL, 106, NULL),
(349, 9, 1, 'giris', 3, 150.00, NULL, '2026-09-17 09:30:00', 'Sipariş #2 mal kabul', NULL, NULL, 2),
(350, 26, 1, 'giris', 9, 120.00, NULL, '2026-09-17 09:30:00', 'Sipariş #2 mal kabul', NULL, NULL, 2),
(351, 90, 1, 'giris', 2, 1000.00, NULL, '2026-09-17 09:30:00', 'Sipariş #2 mal kabul', NULL, NULL, 2),
(352, 103, 1, 'giris', 5, 85.00, NULL, '2026-09-17 09:30:00', 'Sipariş #2 mal kabul', NULL, NULL, 2),
(353, 88, 2, 'satis', 1, NULL, NULL, '2026-09-17 10:36:00', NULL, NULL, 107, NULL),
(354, 105, 2, 'satis', 1, NULL, NULL, '2026-09-17 10:36:00', NULL, NULL, 107, NULL),
(355, 54, 2, 'satis', 1, NULL, NULL, '2026-09-17 10:36:00', NULL, NULL, 107, NULL),
(356, 20, 2, 'satis', 2, NULL, NULL, '2026-09-17 13:18:00', NULL, NULL, 108, NULL),
(357, 71, 2, 'satis', 2, NULL, NULL, '2026-09-17 14:10:00', NULL, NULL, 109, NULL),
(358, 80, 2, 'satis', 1, NULL, NULL, '2026-09-17 14:10:00', NULL, NULL, 109, NULL),
(359, 118, 2, 'satis', 2, NULL, NULL, '2026-09-17 16:39:00', NULL, NULL, 110, NULL),
(360, 39, 1, 'satis', 2, NULL, NULL, '2026-09-17 18:06:00', NULL, NULL, 111, NULL),
(361, 80, 1, 'satis', 1, NULL, NULL, '2026-09-17 18:06:00', NULL, NULL, 111, NULL),
(362, 28, 1, 'satis', 1, NULL, NULL, '2026-09-17 19:17:00', NULL, NULL, 112, NULL),
(363, 17, 2, 'satis', 2, NULL, NULL, '2026-09-18 10:35:00', NULL, NULL, 113, NULL),
(364, 41, 1, 'satis', 1, NULL, NULL, '2026-09-18 12:18:00', NULL, NULL, 114, NULL),
(365, 6, 1, 'satis', 1, NULL, NULL, '2026-09-18 12:18:00', NULL, NULL, 114, NULL),
(366, 100, 2, 'satis', 1, NULL, NULL, '2026-09-18 12:58:00', NULL, NULL, 115, NULL),
(367, 17, 2, 'satis', 1, NULL, NULL, '2026-09-18 12:58:00', NULL, NULL, 115, NULL),
(368, 87, 1, 'satis', 1, NULL, NULL, '2026-09-18 14:00:00', NULL, NULL, 116, NULL),
(369, 104, 2, 'satis', 1, NULL, NULL, '2026-09-18 15:50:00', NULL, NULL, 117, NULL),
(370, 116, 2, 'satis', 2, NULL, NULL, '2026-09-18 15:50:00', NULL, NULL, 117, NULL),
(371, 60, 2, 'satis', 1, NULL, NULL, '2026-09-18 17:27:00', NULL, NULL, 118, NULL),
(372, 67, 2, 'satis', 1, NULL, NULL, '2026-09-18 17:27:00', NULL, NULL, 118, NULL),
(373, 6, 2, 'satis', 1, NULL, NULL, '2026-09-18 17:27:00', NULL, NULL, 118, NULL),
(374, 103, 2, 'satis', 1, NULL, NULL, '2026-09-18 17:40:00', NULL, NULL, 119, NULL),
(375, 70, 2, 'satis', 2, NULL, NULL, '2026-09-18 18:55:00', NULL, NULL, 120, NULL),
(376, 111, 2, 'satis', 1, NULL, NULL, '2026-09-19 10:04:00', NULL, NULL, 121, NULL),
(377, 3, 1, 'satis', 2, NULL, NULL, '2026-09-19 11:37:00', NULL, NULL, 122, NULL),
(378, 13, 1, 'satis', 1, NULL, NULL, '2026-09-19 11:37:00', NULL, NULL, 122, NULL),
(379, 90, 2, 'satis', 2, NULL, NULL, '2026-09-19 11:59:00', NULL, NULL, 123, NULL),
(380, 17, 2, 'satis', 1, NULL, NULL, '2026-09-19 13:41:00', NULL, NULL, 124, NULL),
(381, 82, 2, 'satis', 1, NULL, NULL, '2026-09-19 13:41:00', NULL, NULL, 124, NULL),
(382, 15, 2, 'satis', 1, NULL, NULL, '2026-09-19 14:20:00', NULL, NULL, 125, NULL),
(383, 2, 2, 'satis', 1, NULL, NULL, '2026-09-19 15:20:00', NULL, NULL, 126, NULL),
(384, 7, 2, 'satis', 2, NULL, NULL, '2026-09-19 15:20:00', NULL, NULL, 126, NULL),
(385, 26, 2, 'satis', 1, NULL, NULL, '2026-09-19 15:49:00', NULL, NULL, 127, NULL),
(386, 14, 1, 'satis', 2, NULL, NULL, '2026-09-19 16:16:00', NULL, NULL, 128, NULL),
(387, 26, 2, 'satis', 1, NULL, NULL, '2026-09-19 16:34:00', NULL, NULL, 129, NULL),
(388, 146, 2, 'satis', 1, NULL, NULL, '2026-09-19 17:38:00', NULL, NULL, 130, NULL),
(389, 16, 2, 'satis', 1, NULL, NULL, '2026-09-19 17:38:00', NULL, NULL, 130, NULL),
(390, 66, 2, 'satis', 1, NULL, NULL, '2026-09-19 18:46:00', NULL, NULL, 131, NULL),
(391, 43, 2, 'satis', 1, NULL, NULL, '2026-09-20 10:59:00', NULL, NULL, 132, NULL),
(392, 146, 1, 'satis', 1, NULL, NULL, '2026-09-20 11:17:00', NULL, NULL, 133, NULL),
(393, 86, 2, 'satis', 1, NULL, NULL, '2026-09-20 13:02:00', NULL, NULL, 134, NULL),
(394, 84, 2, 'satis', 2, NULL, NULL, '2026-09-20 13:02:00', NULL, NULL, 134, NULL),
(395, 53, 2, 'satis', 1, NULL, NULL, '2026-09-20 13:35:00', NULL, NULL, 135, NULL),
(396, 81, 1, 'satis', 1, NULL, NULL, '2026-09-20 15:28:00', NULL, NULL, 136, NULL),
(397, 115, 2, 'satis', 1, NULL, NULL, '2026-09-20 15:37:00', NULL, NULL, 137, NULL),
(398, 51, 2, 'satis', 1, NULL, NULL, '2026-09-20 16:57:00', NULL, NULL, 138, NULL),
(399, 25, 2, 'satis', 1, NULL, NULL, '2026-09-20 18:06:00', NULL, NULL, 139, NULL),
(400, 4, 2, 'satis', 1, NULL, NULL, '2026-09-20 18:06:00', NULL, NULL, 139, NULL),
(401, 85, 2, 'satis', 1, NULL, NULL, '2026-09-20 18:06:00', NULL, NULL, 139, NULL),
(402, 144, 1, 'satis', 1, NULL, NULL, '2026-09-20 19:41:00', NULL, NULL, 140, NULL),
(403, 63, 2, 'satis', 1, NULL, NULL, '2026-09-21 10:56:00', NULL, NULL, 141, NULL),
(404, 143, 2, 'satis', 1, NULL, NULL, '2026-09-21 11:22:00', NULL, NULL, 142, NULL),
(405, 5, 2, 'satis', 1, NULL, NULL, '2026-09-21 12:42:00', NULL, NULL, 143, NULL),
(406, 86, 2, 'satis', 1, NULL, NULL, '2026-09-21 14:11:00', NULL, NULL, 144, NULL),
(407, 93, 2, 'satis', 1, NULL, NULL, '2026-09-21 14:11:00', NULL, NULL, 144, NULL),
(408, 116, 1, 'satis', 1, NULL, NULL, '2026-09-21 16:03:00', NULL, NULL, 145, NULL),
(409, 73, 2, 'satis', 1, NULL, NULL, '2026-09-21 16:40:00', NULL, NULL, 146, NULL),
(410, 152, 2, 'satis', 1, NULL, NULL, '2026-09-21 18:26:00', NULL, NULL, 147, NULL),
(411, 86, 2, 'satis', 1, NULL, NULL, '2026-09-21 18:26:00', NULL, NULL, 147, NULL),
(412, 149, 2, 'satis', 1, NULL, NULL, '2026-09-21 18:26:00', NULL, NULL, 147, NULL),
(413, 141, 2, 'satis', 1, NULL, NULL, '2026-09-21 19:05:00', NULL, NULL, 148, NULL),
(414, 40, 2, 'satis', 1, NULL, NULL, '2026-09-22 10:46:00', NULL, NULL, 149, NULL),
(415, 63, 2, 'satis', 1, NULL, NULL, '2026-09-22 10:46:00', NULL, NULL, 149, NULL),
(416, 17, 2, 'satis', 1, NULL, NULL, '2026-09-22 11:42:00', NULL, NULL, 150, NULL),
(417, 81, 1, 'satis', 1, NULL, NULL, '2026-09-22 13:37:00', NULL, NULL, 151, NULL),
(418, 50, 1, 'satis', 1, NULL, NULL, '2026-09-22 13:37:00', NULL, NULL, 151, NULL),
(419, 152, 2, 'satis', 1, NULL, NULL, '2026-09-22 14:53:00', NULL, NULL, 152, NULL),
(420, 39, 2, 'satis', 1, NULL, NULL, '2026-09-22 14:53:00', NULL, NULL, 152, NULL),
(421, 67, 2, 'satis', 2, NULL, NULL, '2026-09-22 14:53:00', NULL, NULL, 152, NULL),
(422, 21, 1, 'satis', 1, NULL, NULL, '2026-09-22 15:03:00', NULL, NULL, 153, NULL),
(423, 105, 2, 'satis', 1, NULL, NULL, '2026-09-22 16:21:00', NULL, NULL, 154, NULL),
(424, 98, 2, 'satis', 1, NULL, NULL, '2026-09-22 18:24:00', NULL, NULL, 155, NULL),
(425, 107, 2, 'satis', 1, NULL, NULL, '2026-09-22 19:14:00', NULL, NULL, 156, NULL),
(426, 104, 2, 'satis', 1, NULL, NULL, '2026-09-23 10:45:00', NULL, NULL, 157, NULL),
(427, 29, 2, 'satis', 1, NULL, NULL, '2026-09-23 10:45:00', NULL, NULL, 157, NULL),
(428, 63, 2, 'satis', 1, NULL, NULL, '2026-09-23 11:48:00', NULL, NULL, 158, NULL),
(429, 118, 2, 'satis', 2, NULL, NULL, '2026-09-23 13:23:00', NULL, NULL, 159, NULL),
(430, 54, 2, 'satis', 1, NULL, NULL, '2026-09-23 13:23:00', NULL, NULL, 159, NULL),
(431, 45, 2, 'satis', 1, NULL, NULL, '2026-09-23 16:18:00', NULL, NULL, 160, NULL),
(432, 71, 2, 'satis', 1, NULL, NULL, '2026-09-23 16:18:00', NULL, NULL, 160, NULL),
(433, 84, 2, 'satis', 1, NULL, NULL, '2026-09-23 17:46:00', NULL, NULL, 161, NULL),
(434, 60, 2, 'satis', 1, NULL, NULL, '2026-09-23 17:46:00', NULL, NULL, 161, NULL),
(435, 110, 2, 'satis', 1, NULL, NULL, '2026-09-23 18:33:00', NULL, NULL, 162, NULL),
(436, 6, 1, 'giris', 6, 125.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(437, 13, 1, 'giris', 7, 300.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(438, 14, 1, 'giris', 4, 350.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(439, 60, 1, 'giris', 5, 230.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(440, 70, 1, 'giris', 3, 350.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(441, 90, 1, 'giris', 2, 1000.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(442, 94, 1, 'giris', 6, 55.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(443, 116, 1, 'giris', 6, 160.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(444, 121, 1, 'giris', 4, 195.00, NULL, '2026-09-24 09:30:00', 'Sipariş #3 mal kabul', NULL, NULL, 3),
(445, 15, 2, 'satis', 1, NULL, NULL, '2026-09-24 10:53:00', NULL, NULL, 163, NULL),
(446, 6, 2, 'satis', 1, NULL, NULL, '2026-09-24 10:53:00', NULL, NULL, 163, NULL),
(447, 145, 1, 'fire', 1, 400.00, 'rafta_kirildi', '2026-09-24 11:48:00', 'Rafta kırıldı', NULL, NULL, NULL),
(448, 143, 2, 'satis', 1, NULL, NULL, '2026-09-24 13:14:00', NULL, NULL, 164, NULL),
(449, 10, 2, 'satis', 1, NULL, NULL, '2026-09-24 13:14:00', NULL, NULL, 164, NULL),
(450, 15, 2, 'satis', 1, NULL, NULL, '2026-09-24 15:05:00', NULL, NULL, 165, NULL),
(451, 145, 2, 'satis', 2, NULL, NULL, '2026-09-24 15:05:00', NULL, NULL, 165, NULL),
(452, 93, 2, 'satis', 1, NULL, NULL, '2026-09-24 18:22:00', NULL, NULL, 166, NULL),
(453, 98, 1, 'satis', 1, NULL, NULL, '2026-09-25 10:01:00', NULL, NULL, 167, NULL),
(454, 41, 1, 'satis', 2, NULL, NULL, '2026-09-25 10:01:00', NULL, NULL, 167, NULL),
(455, 54, 2, 'satis', 1, NULL, NULL, '2026-09-25 13:47:00', NULL, NULL, 168, NULL),
(456, 63, 2, 'satis', 1, NULL, NULL, '2026-09-25 13:47:00', NULL, NULL, 168, NULL),
(457, 22, 2, 'satis', 1, NULL, NULL, '2026-09-25 14:59:00', NULL, NULL, 169, NULL),
(458, 94, 2, 'satis', 1, NULL, NULL, '2026-09-25 16:59:00', NULL, NULL, 170, NULL),
(459, 117, 2, 'satis', 1, NULL, NULL, '2026-09-25 18:43:00', NULL, NULL, 171, NULL),
(460, 91, 2, 'satis', 2, NULL, NULL, '2026-09-25 18:43:00', NULL, NULL, 171, NULL),
(461, 88, 1, 'satis', 1, NULL, NULL, '2026-09-26 10:04:00', NULL, NULL, 172, NULL),
(462, 66, 1, 'satis', 1, NULL, NULL, '2026-09-26 12:09:00', NULL, NULL, 173, NULL),
(463, 85, 1, 'satis', 2, NULL, NULL, '2026-09-26 12:09:00', NULL, NULL, 173, NULL),
(464, 113, 2, 'satis', 1, NULL, NULL, '2026-09-26 13:55:00', NULL, NULL, 174, NULL),
(465, 104, 2, 'satis', 1, NULL, NULL, '2026-09-26 13:55:00', NULL, NULL, 174, NULL),
(466, 97, 2, 'satis', 1, NULL, NULL, '2026-09-26 13:55:00', NULL, NULL, 174, NULL),
(467, 14, 2, 'satis', 1, NULL, NULL, '2026-09-26 15:18:00', NULL, NULL, 175, NULL),
(468, 1, 1, 'satis', 1, NULL, NULL, '2026-09-26 15:41:00', NULL, NULL, 176, NULL),
(469, 44, 1, 'satis', 2, NULL, NULL, '2026-09-26 17:04:00', NULL, NULL, 177, NULL),
(470, 148, 2, 'satis', 1, NULL, NULL, '2026-09-26 17:26:00', NULL, NULL, 178, NULL),
(471, 4, 2, 'satis', 1, NULL, NULL, '2026-09-26 17:26:00', NULL, NULL, 178, NULL),
(472, 92, 2, 'satis', 2, NULL, NULL, '2026-09-26 18:51:00', NULL, NULL, 179, NULL),
(473, 6, 1, 'satis', 1, NULL, NULL, '2026-09-27 10:07:00', NULL, NULL, 180, NULL),
(474, 108, 1, 'satis', 1, NULL, NULL, '2026-09-27 10:07:00', NULL, NULL, 180, NULL),
(475, 26, 2, 'satis', 1, NULL, NULL, '2026-09-27 12:00:00', NULL, NULL, 181, NULL),
(476, 83, 1, 'satis', 2, NULL, NULL, '2026-09-27 12:44:00', NULL, NULL, 182, NULL),
(477, 81, 2, 'satis', 1, NULL, NULL, '2026-09-27 13:33:00', NULL, NULL, 183, NULL),
(478, 86, 2, 'satis', 1, NULL, NULL, '2026-09-27 15:07:00', NULL, NULL, 184, NULL),
(479, 116, 2, 'satis', 2, NULL, NULL, '2026-09-27 15:07:00', NULL, NULL, 184, NULL),
(480, 14, 2, 'satis', 1, NULL, NULL, '2026-09-27 15:43:00', NULL, NULL, 185, NULL),
(481, 87, 2, 'satis', 1, NULL, NULL, '2026-09-27 15:49:00', NULL, NULL, 186, NULL),
(482, 69, 2, 'satis', 2, NULL, NULL, '2026-09-27 15:49:00', NULL, NULL, 186, NULL),
(483, 91, 1, 'satis', 1, NULL, NULL, '2026-09-27 17:42:00', NULL, NULL, 187, NULL),
(484, 95, 2, 'satis', 1, NULL, NULL, '2026-09-27 18:46:00', NULL, NULL, 188, NULL),
(485, 123, 1, 'satis', 2, NULL, NULL, '2026-09-27 19:52:00', NULL, NULL, 189, NULL),
(486, 66, 2, 'satis', 1, NULL, NULL, '2026-09-28 11:19:00', NULL, NULL, 190, NULL),
(487, 99, 2, 'satis', 1, NULL, NULL, '2026-09-28 13:31:00', NULL, NULL, 191, NULL),
(488, 22, 2, 'satis', 2, NULL, NULL, '2026-09-28 13:31:00', NULL, NULL, 191, NULL),
(489, 55, 2, 'satis', 1, NULL, NULL, '2026-09-28 15:09:00', NULL, NULL, 192, NULL),
(490, 102, 1, 'satis', 1, NULL, NULL, '2026-09-28 19:12:00', NULL, NULL, 193, NULL),
(491, 106, 1, 'satis', 1, NULL, NULL, '2026-09-28 19:12:00', NULL, NULL, 193, NULL),
(492, 51, 2, 'satis', 1, NULL, NULL, '2026-09-29 11:27:00', NULL, NULL, 194, NULL),
(493, 29, 2, 'satis', 1, NULL, NULL, '2026-09-29 11:27:00', NULL, NULL, 194, NULL),
(494, 91, 2, 'satis', 1, NULL, NULL, '2026-09-29 12:45:00', NULL, NULL, 195, NULL),
(495, 89, 2, 'satis', 2, NULL, NULL, '2026-09-29 15:41:00', NULL, NULL, 196, NULL),
(496, 82, 2, 'satis', 1, NULL, NULL, '2026-09-29 17:31:00', NULL, NULL, 197, NULL),
(497, 74, 2, 'satis', 2, NULL, NULL, '2026-09-29 18:27:00', NULL, NULL, 198, NULL),
(498, 43, 2, 'satis', 1, NULL, NULL, '2026-09-29 18:27:00', NULL, NULL, 198, NULL),
(499, 51, 2, 'satis', 1, NULL, NULL, '2026-09-29 18:27:00', NULL, NULL, 198, NULL),
(500, 91, 2, 'satis', 1, NULL, NULL, '2026-09-30 11:19:00', NULL, NULL, 199, NULL),
(501, 100, 2, 'satis', 1, NULL, NULL, '2026-09-30 11:19:00', NULL, NULL, 199, NULL),
(502, 17, 2, 'satis', 1, NULL, NULL, '2026-09-30 11:19:00', NULL, NULL, 199, NULL),
(503, 23, 1, 'satis', 2, NULL, NULL, '2026-09-30 12:40:00', NULL, NULL, 200, NULL),
(504, 71, 2, 'satis', 1, NULL, NULL, '2026-09-30 13:45:00', NULL, NULL, 201, NULL),
(505, 83, 2, 'satis', 2, NULL, NULL, '2026-09-30 15:20:00', NULL, NULL, 202, NULL),
(506, 143, 2, 'satis', 1, NULL, NULL, '2026-09-30 15:20:00', NULL, NULL, 202, NULL),
(507, 103, 2, 'satis', 2, NULL, NULL, '2026-09-30 16:39:00', NULL, NULL, 203, NULL),
(508, 76, 2, 'satis', 1, NULL, NULL, '2026-09-30 16:39:00', NULL, NULL, 203, NULL),
(509, 105, 2, 'satis', 1, NULL, NULL, '2026-09-30 16:39:00', NULL, NULL, 203, NULL),
(510, 17, 2, 'satis', 1, NULL, NULL, '2026-09-30 17:14:00', NULL, NULL, 204, NULL),
(511, 107, 2, 'satis', 2, NULL, NULL, '2026-09-30 17:14:00', NULL, NULL, 204, NULL),
(512, 66, 2, 'satis', 1, NULL, NULL, '2026-09-30 17:14:00', NULL, NULL, 204, NULL),
(513, 45, 2, 'satis', 1, NULL, NULL, '2026-09-30 19:33:00', NULL, NULL, 205, NULL),
(514, 95, 2, 'satis', 1, NULL, NULL, '2026-10-01 10:50:00', NULL, NULL, 206, NULL),
(515, 76, 2, 'satis', 1, NULL, NULL, '2026-10-01 10:50:00', NULL, NULL, 206, NULL),
(516, 99, 2, 'satis', 2, NULL, NULL, '2026-10-01 11:45:00', NULL, NULL, 207, NULL),
(517, 83, 2, 'satis', 1, NULL, NULL, '2026-10-01 13:16:00', NULL, NULL, 208, NULL),
(518, 20, 2, 'satis', 1, NULL, NULL, '2026-10-01 14:38:00', NULL, NULL, 209, NULL),
(519, 18, 2, 'satis', 1, NULL, NULL, '2026-10-01 16:07:00', NULL, NULL, 210, NULL),
(520, 57, 2, 'satis', 1, NULL, NULL, '2026-10-01 16:07:00', NULL, NULL, 210, NULL),
(521, 7, 1, 'satis', 1, NULL, NULL, '2026-10-01 16:52:00', NULL, NULL, 211, NULL),
(522, 152, 1, 'satis', 1, NULL, NULL, '2026-10-01 18:20:00', NULL, NULL, 212, NULL),
(523, 48, 1, 'satis', 1, NULL, NULL, '2026-10-01 18:20:00', NULL, NULL, 212, NULL),
(524, 136, 2, 'satis', 1, NULL, NULL, '2026-10-01 19:21:00', NULL, NULL, 213, NULL),
(525, 112, 2, 'satis', 1, NULL, NULL, '2026-10-01 19:21:00', NULL, NULL, 213, NULL),
(526, 46, 2, 'satis', 1, NULL, NULL, '2026-10-02 10:05:00', NULL, NULL, 214, NULL);
INSERT INTO `stok_hareketleri` (`id`, `urun_id`, `kullanici_id`, `tur`, `miktar`, `birim_maliyet`, `fire_nedeni`, `tarih`, `aciklama`, `iptal_tarihi`, `satis_id`, `siparis_id`) VALUES
(527, 23, 2, 'satis', 1, NULL, NULL, '2026-10-02 12:49:00', NULL, NULL, 215, NULL),
(528, 20, 2, 'satis', 1, NULL, NULL, '2026-10-02 12:49:00', NULL, NULL, 215, NULL),
(529, 46, 2, 'satis', 1, NULL, NULL, '2026-10-02 12:49:00', NULL, NULL, 215, NULL),
(530, 88, 2, 'satis', 1, NULL, NULL, '2026-10-02 14:16:00', NULL, NULL, 216, NULL),
(531, 79, 2, 'satis', 1, NULL, NULL, '2026-10-02 16:11:00', NULL, NULL, 217, NULL),
(532, 93, 2, 'satis', 1, NULL, NULL, '2026-10-02 18:49:00', NULL, NULL, 218, NULL),
(533, 1, 1, 'giris', 5, 100.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(534, 15, 1, 'giris', 6, 100.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(535, 22, 1, 'giris', 3, 290.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(536, 63, 1, 'giris', 6, 250.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(537, 69, 1, 'giris', 5, 250.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(538, 85, 1, 'giris', 7, 85.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(539, 91, 1, 'giris', 5, 80.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(540, 93, 1, 'giris', 4, 25.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(541, 118, 1, 'giris', 6, 180.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(542, 145, 1, 'giris', 3, 400.00, NULL, '2026-10-03 09:30:00', 'Sipariş #4 mal kabul', NULL, NULL, 4),
(543, 88, 2, 'satis', 1, NULL, NULL, '2026-10-03 10:55:00', NULL, NULL, 219, NULL),
(544, 96, 2, 'satis', 2, NULL, NULL, '2026-10-03 12:25:00', NULL, NULL, 220, NULL),
(545, 35, 2, 'satis', 1, NULL, NULL, '2026-10-03 13:16:00', NULL, NULL, 221, NULL),
(546, 86, 2, 'satis', 1, NULL, NULL, '2026-10-03 13:16:00', NULL, NULL, 221, NULL),
(547, 96, 2, 'satis', 1, NULL, NULL, '2026-10-03 14:12:00', NULL, NULL, 222, NULL),
(548, 26, 1, 'satis', 1, NULL, NULL, '2026-10-03 16:12:00', NULL, NULL, 223, NULL),
(549, 86, 1, 'satis', 1, NULL, NULL, '2026-10-03 16:12:00', NULL, NULL, 223, NULL),
(550, 69, 2, 'satis', 1, NULL, NULL, '2026-10-03 16:42:00', NULL, NULL, 224, NULL),
(551, 108, 1, 'satis', 1, NULL, NULL, '2026-10-03 17:38:00', NULL, NULL, 225, NULL),
(552, 53, 1, 'satis', 1, NULL, NULL, '2026-10-03 17:38:00', NULL, NULL, 225, NULL),
(553, 87, 2, 'satis', 1, NULL, NULL, '2026-10-03 19:06:00', NULL, NULL, 226, NULL),
(554, 101, 2, 'satis', 1, NULL, NULL, '2026-10-03 19:06:00', NULL, NULL, 226, NULL),
(555, 66, 2, 'satis', 1, NULL, NULL, '2026-10-04 11:01:00', NULL, NULL, 227, NULL),
(556, 88, 1, 'satis', 1, NULL, NULL, '2026-10-04 11:08:00', NULL, NULL, 228, NULL),
(557, 58, 2, 'satis', 1, NULL, NULL, '2026-10-04 12:21:00', NULL, NULL, 229, NULL),
(558, 112, 2, 'satis', 1, NULL, NULL, '2026-10-04 12:21:00', NULL, NULL, 229, NULL),
(559, 65, 2, 'satis', 1, NULL, NULL, '2026-10-04 12:21:00', NULL, NULL, 229, NULL),
(560, 76, 1, 'satis', 2, NULL, NULL, '2026-10-04 13:54:00', NULL, NULL, 230, NULL),
(561, 98, 2, 'satis', 1, NULL, NULL, '2026-10-04 15:07:00', NULL, NULL, 231, NULL),
(562, 15, 2, 'satis', 1, NULL, NULL, '2026-10-04 15:07:00', NULL, NULL, 231, NULL),
(563, 97, 2, 'satis', 1, NULL, NULL, '2026-10-04 15:07:00', NULL, NULL, 231, NULL),
(564, 62, 2, 'satis', 1, NULL, NULL, '2026-10-04 16:03:00', NULL, NULL, 232, NULL),
(565, 68, 2, 'satis', 1, NULL, NULL, '2026-10-04 16:03:00', NULL, NULL, 232, NULL),
(566, 38, 2, 'satis', 1, NULL, NULL, '2026-10-04 16:51:00', NULL, NULL, 233, NULL),
(567, 89, 2, 'satis', 1, NULL, NULL, '2026-10-04 16:51:00', NULL, NULL, 233, NULL),
(568, 124, 2, 'satis', 1, NULL, NULL, '2026-10-04 16:51:00', NULL, NULL, 233, NULL),
(569, 7, 1, 'satis', 1, NULL, NULL, '2026-10-04 18:34:00', NULL, NULL, 234, NULL),
(570, 71, 2, 'satis', 1, NULL, NULL, '2026-10-04 19:43:00', NULL, NULL, 235, NULL),
(571, 38, 2, 'satis', 1, NULL, NULL, '2026-10-05 10:09:00', NULL, NULL, 236, NULL),
(572, 71, 2, 'satis', 1, NULL, NULL, '2026-10-05 12:26:00', NULL, NULL, 237, NULL),
(573, 88, 2, 'satis', 1, NULL, NULL, '2026-10-05 12:26:00', NULL, NULL, 237, NULL),
(574, 82, 2, 'satis', 1, NULL, NULL, '2026-10-05 12:26:00', NULL, NULL, 237, NULL),
(575, 78, 2, 'satis', 1, NULL, NULL, '2026-10-05 13:18:00', NULL, NULL, 238, NULL),
(576, 64, 2, 'satis', 1, NULL, NULL, '2026-10-05 13:18:00', NULL, NULL, 238, NULL),
(577, 91, 2, 'satis', 1, NULL, NULL, '2026-10-05 15:12:00', NULL, NULL, 239, NULL),
(578, 94, 2, 'satis', 1, NULL, NULL, '2026-10-05 16:32:00', NULL, NULL, 240, NULL),
(579, 86, 2, 'satis', 1, NULL, NULL, '2026-10-05 16:32:00', NULL, NULL, 240, NULL),
(580, 63, 2, 'satis', 1, NULL, NULL, '2026-10-05 16:38:00', NULL, NULL, 241, NULL),
(581, 6, 2, 'satis', 1, NULL, NULL, '2026-10-05 17:22:00', NULL, NULL, 242, NULL),
(582, 99, 2, 'satis', 1, NULL, NULL, '2026-10-05 17:22:00', NULL, NULL, 242, NULL),
(583, 1, 2, 'satis', 1, NULL, NULL, '2026-10-05 19:05:00', NULL, NULL, 243, NULL),
(584, 85, 2, 'satis', 1, NULL, NULL, '2026-10-05 19:05:00', NULL, NULL, 243, NULL),
(585, 47, 2, 'satis', 1, NULL, NULL, '2026-10-05 19:05:00', NULL, NULL, 243, NULL),
(586, 111, 2, 'satis', 1, NULL, NULL, '2026-10-06 12:19:00', NULL, NULL, 244, NULL),
(587, 46, 2, 'satis', 1, NULL, NULL, '2026-10-06 12:19:00', NULL, NULL, 244, NULL),
(588, 143, 2, 'satis', 1, NULL, NULL, '2026-10-06 12:19:00', NULL, NULL, 244, NULL),
(589, 63, 2, 'satis', 1, NULL, NULL, '2026-10-06 12:34:00', NULL, NULL, 245, NULL),
(590, 12, 2, 'satis', 2, NULL, NULL, '2026-10-06 14:30:00', NULL, NULL, 246, NULL),
(591, 17, 2, 'satis', 1, NULL, NULL, '2026-10-06 14:30:00', NULL, NULL, 246, NULL),
(592, 118, 1, 'satis', 2, NULL, NULL, '2026-10-06 17:27:00', NULL, NULL, 247, NULL),
(593, 96, 2, 'satis', 1, NULL, NULL, '2026-10-06 18:51:00', NULL, NULL, 248, NULL),
(594, 4, 2, 'satis', 2, NULL, NULL, '2026-10-07 11:34:00', NULL, NULL, 249, NULL),
(595, 21, 1, 'satis', 1, NULL, NULL, '2026-10-07 14:45:00', NULL, NULL, 250, NULL),
(596, 26, 1, 'satis', 1, NULL, NULL, '2026-10-07 17:00:00', NULL, NULL, 251, NULL),
(597, 77, 1, 'satis', 1, NULL, NULL, '2026-10-07 17:00:00', NULL, NULL, 251, NULL),
(598, 17, 1, 'satis', 1, NULL, NULL, '2026-10-07 17:00:00', NULL, NULL, 251, NULL),
(599, 152, 2, 'iade', 1, NULL, NULL, '2026-10-07 17:10:00', 'Müşteri iadesi', NULL, 212, NULL),
(600, 50, 2, 'satis', 1, NULL, NULL, '2026-10-07 17:34:00', NULL, NULL, 252, NULL),
(601, 65, 2, 'satis', 1, NULL, NULL, '2026-10-07 17:34:00', NULL, NULL, 252, NULL),
(602, 7, 1, 'giris', 5, 125.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(603, 23, 1, 'giris', 5, 250.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(604, 26, 1, 'giris', 5, 120.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(605, 29, 1, 'giris', 5, 120.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(606, 48, 1, 'giris', 7, 330.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(607, 53, 1, 'giris', 5, 150.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(608, 74, 1, 'giris', 4, 280.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(609, 76, 1, 'giris', 7, 25.00, NULL, '2026-10-08 09:30:00', 'Sipariş #5 mal kabul', NULL, NULL, 5),
(610, 92, 1, 'satis', 1, NULL, NULL, '2026-10-08 11:20:00', NULL, NULL, 253, NULL),
(611, 19, 2, 'satis', 1, NULL, NULL, '2026-10-08 11:48:00', NULL, NULL, 254, NULL),
(612, 39, 2, 'satis', 1, NULL, NULL, '2026-10-08 11:48:00', NULL, NULL, 254, NULL),
(613, 60, 2, 'satis', 1, NULL, NULL, '2026-10-08 11:48:00', NULL, NULL, 254, NULL),
(614, 151, 2, 'satis', 1, NULL, NULL, '2026-10-08 13:49:00', NULL, NULL, 255, NULL),
(615, 96, 2, 'satis', 1, NULL, NULL, '2026-10-08 13:49:00', NULL, NULL, 255, NULL),
(616, 11, 2, 'satis', 1, NULL, NULL, '2026-10-08 14:57:00', NULL, NULL, 256, NULL),
(617, 91, 1, 'satis', 2, NULL, NULL, '2026-10-08 15:52:00', NULL, NULL, 257, NULL),
(618, 30, 1, 'satis', 1, NULL, NULL, '2026-10-08 15:52:00', NULL, NULL, 257, NULL),
(619, 103, 1, 'satis', 1, NULL, NULL, '2026-10-08 18:07:00', NULL, NULL, 258, NULL),
(620, 45, 1, 'satis', 1, NULL, NULL, '2026-10-08 18:07:00', NULL, NULL, 258, NULL),
(621, 63, 1, 'satis', 1, NULL, NULL, '2026-10-08 18:55:00', NULL, NULL, 259, NULL),
(622, 115, 2, 'satis', 1, NULL, NULL, '2026-10-09 11:10:00', NULL, NULL, 260, NULL),
(623, 40, 1, 'fire', 1, 400.00, 'rafta_kirildi', '2026-10-09 11:24:00', 'Rafta kırıldı', NULL, NULL, NULL),
(624, 21, 1, 'satis', 2, NULL, NULL, '2026-10-09 12:21:00', NULL, NULL, 261, NULL),
(625, 17, 1, 'satis', 1, NULL, NULL, '2026-10-09 12:21:00', NULL, NULL, 261, NULL),
(626, 130, 1, 'satis', 1, NULL, NULL, '2026-10-09 15:53:00', NULL, NULL, 262, NULL),
(627, 104, 1, 'satis', 2, NULL, NULL, '2026-10-09 15:53:00', NULL, NULL, 262, NULL),
(628, 72, 1, 'satis', 1, NULL, NULL, '2026-10-09 17:25:00', NULL, NULL, 263, NULL),
(629, 26, 1, 'satis', 2, NULL, NULL, '2026-10-09 17:25:00', NULL, NULL, 263, NULL),
(630, 47, 1, 'satis', 1, NULL, NULL, '2026-10-09 17:25:00', NULL, NULL, 263, NULL),
(631, 71, 1, 'satis', 2, NULL, NULL, '2026-10-09 19:00:00', NULL, NULL, 264, NULL),
(632, 118, 1, 'satis', 1, NULL, NULL, '2026-10-09 19:00:00', NULL, NULL, 264, NULL),
(633, 47, 2, 'satis', 2, NULL, NULL, '2026-10-10 10:10:00', NULL, NULL, 265, NULL),
(634, 18, 2, 'satis', 1, NULL, NULL, '2026-10-10 11:09:00', NULL, NULL, 266, NULL),
(635, 82, 2, 'satis', 2, NULL, NULL, '2026-10-10 11:09:00', NULL, NULL, 266, NULL),
(636, 117, 2, 'satis', 1, NULL, NULL, '2026-10-10 12:58:00', NULL, NULL, 267, NULL),
(637, 86, 2, 'satis', 1, NULL, NULL, '2026-10-10 13:52:00', NULL, NULL, 268, NULL),
(638, 18, 2, 'satis', 1, NULL, NULL, '2026-10-10 14:35:00', NULL, NULL, 269, NULL),
(639, 23, 2, 'satis', 2, NULL, NULL, '2026-10-10 15:22:00', NULL, NULL, 270, NULL),
(640, 124, 1, 'satis', 1, NULL, NULL, '2026-10-10 16:16:00', NULL, NULL, 271, NULL),
(641, 23, 2, 'satis', 1, NULL, NULL, '2026-10-10 16:51:00', NULL, NULL, 272, NULL),
(642, 152, 2, 'satis', 1, NULL, NULL, '2026-10-10 17:07:00', NULL, NULL, 273, NULL),
(643, 111, 2, 'satis', 1, NULL, NULL, '2026-10-10 17:07:00', NULL, NULL, 273, NULL),
(644, 25, 2, 'satis', 1, NULL, NULL, '2026-10-10 18:19:00', NULL, NULL, 274, NULL),
(645, 71, 2, 'satis', 1, NULL, NULL, '2026-10-10 18:19:00', NULL, NULL, 274, NULL),
(646, 83, 2, 'satis', 1, NULL, NULL, '2026-10-10 19:17:00', NULL, NULL, 275, NULL),
(647, 44, 2, 'satis', 1, NULL, NULL, '2026-10-10 19:17:00', NULL, NULL, 275, NULL),
(648, 67, 2, 'satis', 1, NULL, NULL, '2026-10-11 10:41:00', NULL, NULL, 276, NULL),
(649, 43, 2, 'satis', 1, NULL, NULL, '2026-10-11 10:41:00', NULL, NULL, 276, NULL),
(650, 3, 2, 'satis', 1, NULL, NULL, '2026-10-11 11:18:00', NULL, NULL, 277, NULL),
(651, 117, 2, 'satis', 1, NULL, NULL, '2026-10-11 12:07:00', NULL, NULL, 278, NULL),
(652, 4, 2, 'satis', 1, NULL, NULL, '2026-10-11 12:07:00', NULL, NULL, 278, NULL),
(653, 23, 2, 'satis', 2, NULL, NULL, '2026-10-11 13:33:00', NULL, NULL, 279, NULL),
(654, 67, 2, 'satis', 2, NULL, NULL, '2026-10-11 13:34:00', NULL, NULL, 280, NULL),
(655, 16, 2, 'satis', 1, NULL, NULL, '2026-10-11 14:11:00', NULL, NULL, 281, NULL),
(656, 21, 1, 'satis', 2, NULL, NULL, '2026-10-11 15:13:00', NULL, NULL, 282, NULL),
(657, 97, 1, 'satis', 1, NULL, NULL, '2026-10-11 16:14:00', NULL, NULL, 283, NULL),
(658, 70, 1, 'satis', 1, NULL, NULL, '2026-10-11 16:14:00', NULL, NULL, 283, NULL),
(659, 76, 1, 'satis', 1, NULL, NULL, '2026-10-11 17:50:00', NULL, NULL, 284, NULL),
(660, 101, 1, 'satis', 1, NULL, NULL, '2026-10-11 17:50:00', NULL, NULL, 284, NULL),
(661, 79, 1, 'satis', 1, NULL, NULL, '2026-10-11 17:50:00', NULL, NULL, 284, NULL),
(662, 52, 2, 'satis', 1, NULL, NULL, '2026-10-11 18:54:00', NULL, NULL, 285, NULL),
(663, 26, 2, 'satis', 1, NULL, NULL, '2026-10-11 19:57:00', NULL, NULL, 286, NULL),
(664, 86, 2, 'satis', 1, NULL, NULL, '2026-10-11 19:57:00', NULL, NULL, 286, NULL),
(665, 51, 2, 'satis', 1, NULL, NULL, '2026-10-11 19:57:00', NULL, NULL, 286, NULL),
(666, 54, 2, 'satis', 1, NULL, NULL, '2026-10-12 10:21:00', NULL, NULL, 287, NULL),
(667, 38, 2, 'satis', 2, NULL, NULL, '2026-10-12 12:53:00', NULL, NULL, 288, NULL),
(668, 109, 1, 'satis', 1, NULL, NULL, '2026-10-12 14:53:00', NULL, NULL, 289, NULL),
(669, 143, 2, 'satis', 2, NULL, NULL, '2026-10-12 15:09:00', NULL, NULL, 290, NULL),
(670, 100, 2, 'satis', 1, NULL, NULL, '2026-10-12 15:09:00', NULL, NULL, 290, NULL),
(671, 7, 2, 'satis', 2, NULL, NULL, '2026-10-12 16:59:00', NULL, NULL, 291, NULL),
(672, 142, 2, 'satis', 1, NULL, NULL, '2026-10-12 16:59:00', NULL, NULL, 291, NULL),
(673, 97, 2, 'satis', 1, NULL, NULL, '2026-10-12 16:59:00', NULL, NULL, 291, NULL),
(674, 79, 2, 'iade', 1, NULL, NULL, '2026-10-12 17:43:00', 'Müşteri iadesi', NULL, 217, NULL),
(675, 101, 2, 'satis', 1, NULL, NULL, '2026-10-12 18:48:00', NULL, NULL, 292, NULL),
(676, 92, 2, 'satis', 1, NULL, NULL, '2026-10-13 10:55:00', NULL, NULL, 293, NULL),
(677, 89, 2, 'satis', 1, NULL, NULL, '2026-10-13 13:16:00', NULL, NULL, 294, NULL),
(678, 3, 2, 'satis', 1, NULL, NULL, '2026-10-13 14:29:00', NULL, NULL, 295, NULL),
(679, 5, 2, 'satis', 2, NULL, NULL, '2026-10-13 15:42:00', NULL, NULL, 296, NULL),
(680, 19, 1, 'satis', 1, NULL, NULL, '2026-10-13 17:29:00', NULL, NULL, 297, NULL),
(681, 96, 2, 'satis', 1, NULL, NULL, '2026-10-13 19:24:00', NULL, NULL, 298, NULL),
(682, 44, 2, 'satis', 1, NULL, NULL, '2026-10-13 19:24:00', NULL, NULL, 298, NULL),
(683, 67, 2, 'satis', 2, NULL, NULL, '2026-10-14 11:19:00', NULL, NULL, 299, NULL),
(684, 72, 2, 'satis', 1, NULL, NULL, '2026-10-14 11:19:00', NULL, NULL, 299, NULL),
(685, 107, 2, 'satis', 1, NULL, NULL, '2026-10-14 12:03:00', NULL, NULL, 300, NULL),
(686, 97, 2, 'satis', 1, NULL, NULL, '2026-10-14 12:03:00', NULL, NULL, 300, NULL),
(687, 29, 2, 'satis', 1, NULL, NULL, '2026-10-14 13:37:00', NULL, NULL, 301, NULL),
(688, 22, 1, 'satis', 1, NULL, NULL, '2026-10-14 14:39:00', NULL, NULL, 302, NULL),
(689, 106, 2, 'satis', 2, NULL, NULL, '2026-10-14 16:43:00', NULL, NULL, 303, NULL),
(690, 92, 2, 'satis', 2, NULL, NULL, '2026-10-14 18:18:00', NULL, NULL, 304, NULL),
(691, 9, 2, 'satis', 1, NULL, NULL, '2026-10-14 18:18:00', NULL, NULL, 304, NULL),
(692, 108, 2, 'satis', 1, NULL, NULL, '2026-10-14 18:18:00', NULL, NULL, 304, NULL),
(693, 70, 2, 'satis', 1, NULL, NULL, '2026-10-14 19:17:00', NULL, NULL, 305, NULL),
(694, 146, 2, 'satis', 1, NULL, NULL, '2026-10-14 19:17:00', NULL, NULL, 305, NULL),
(695, 76, 2, 'satis', 1, NULL, NULL, '2026-10-15 10:53:00', NULL, NULL, 306, NULL),
(696, 105, 2, 'satis', 2, NULL, NULL, '2026-10-15 12:25:00', NULL, NULL, 307, NULL),
(697, 32, 2, 'satis', 1, NULL, NULL, '2026-10-15 12:25:00', NULL, NULL, 307, NULL),
(698, 100, 2, 'satis', 2, NULL, NULL, '2026-10-15 13:27:00', NULL, NULL, 308, NULL),
(699, 29, 2, 'satis', 2, NULL, NULL, '2026-10-15 13:27:00', NULL, NULL, 308, NULL),
(700, 138, 1, 'satis', 1, NULL, NULL, '2026-10-15 13:56:00', NULL, NULL, 309, NULL),
(701, 87, 2, 'satis', 1, NULL, NULL, '2026-10-15 15:13:00', NULL, NULL, 310, NULL),
(702, 26, 2, 'satis', 2, NULL, NULL, '2026-10-15 15:13:00', NULL, NULL, 310, NULL),
(703, 106, 1, 'satis', 1, NULL, NULL, '2026-10-15 17:11:00', NULL, NULL, 311, NULL),
(704, 43, 2, 'satis', 1, NULL, NULL, '2026-10-15 18:01:00', NULL, NULL, 312, NULL),
(705, 28, 2, 'satis', 1, NULL, NULL, '2026-10-15 18:01:00', NULL, NULL, 312, NULL),
(706, 20, 2, 'satis', 1, NULL, NULL, '2026-10-15 18:01:00', NULL, NULL, 312, NULL),
(707, 60, 2, 'satis', 1, NULL, NULL, '2026-10-15 19:31:00', NULL, NULL, 313, NULL),
(708, 103, 2, 'satis', 1, NULL, NULL, '2026-10-16 11:06:00', NULL, NULL, 314, NULL),
(709, 20, 2, 'satis', 1, NULL, NULL, '2026-10-16 11:06:00', NULL, NULL, 314, NULL),
(710, 85, 2, 'satis', 1, NULL, NULL, '2026-10-16 12:50:00', NULL, NULL, 315, NULL),
(711, 72, 1, 'satis', 1, NULL, NULL, '2026-10-16 16:53:00', NULL, NULL, 316, NULL),
(712, 58, 2, 'satis', 1, NULL, NULL, '2026-10-16 19:34:00', NULL, NULL, 317, NULL),
(713, 8, 2, 'satis', 1, NULL, NULL, '2026-10-16 19:34:00', NULL, NULL, 317, NULL),
(714, 115, 2, 'satis', 2, NULL, NULL, '2026-10-16 19:34:00', NULL, NULL, 317, NULL),
(715, 4, 1, 'giris', 6, 85.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(716, 12, 1, 'giris', 8, 300.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(717, 16, 1, 'giris', 3, 150.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(718, 18, 1, 'giris', 6, 130.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(719, 23, 1, 'giris', 5, 250.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(720, 30, 1, 'giris', 3, 350.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(721, 40, 1, 'giris', 6, 400.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(722, 46, 1, 'giris', 7, 280.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(723, 63, 1, 'giris', 3, 250.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(724, 67, 1, 'giris', 11, 65.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(725, 71, 1, 'giris', 10, 60.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(726, 91, 1, 'giris', 5, 80.00, NULL, '2026-10-17 09:30:00', 'Sipariş #6 mal kabul', NULL, NULL, 6),
(727, 101, 1, 'satis', 1, NULL, NULL, '2026-10-17 10:41:00', NULL, NULL, 318, NULL),
(728, 39, 2, 'satis', 1, NULL, NULL, '2026-10-17 10:57:00', NULL, NULL, 319, NULL),
(729, 59, 2, 'satis', 2, NULL, NULL, '2026-10-17 12:35:00', NULL, NULL, 320, NULL),
(730, 25, 2, 'satis', 1, NULL, NULL, '2026-10-17 12:35:00', NULL, NULL, 320, NULL),
(731, 55, 1, 'satis', 2, NULL, NULL, '2026-10-17 12:43:00', NULL, NULL, 321, NULL),
(732, 1, 1, 'satis', 1, NULL, NULL, '2026-10-17 12:43:00', NULL, NULL, 321, NULL),
(733, 119, 1, 'satis', 1, NULL, NULL, '2026-10-17 12:43:00', NULL, NULL, 321, NULL),
(734, 143, 1, 'satis', 1, NULL, NULL, '2026-10-17 13:38:00', NULL, NULL, 322, NULL),
(735, 77, 1, 'satis', 1, NULL, NULL, '2026-10-17 13:38:00', NULL, NULL, 322, NULL),
(736, 21, 1, 'satis', 1, NULL, NULL, '2026-10-17 13:38:00', NULL, NULL, 322, NULL),
(737, 51, 2, 'satis', 1, NULL, NULL, '2026-10-17 15:26:00', NULL, NULL, 323, NULL),
(738, 98, 2, 'satis', 2, NULL, NULL, '2026-10-17 15:28:00', NULL, NULL, 324, NULL),
(739, 65, 2, 'satis', 1, NULL, NULL, '2026-10-17 17:04:00', NULL, NULL, 325, NULL),
(740, 78, 2, 'satis', 2, NULL, NULL, '2026-10-17 17:27:00', NULL, NULL, 326, NULL),
(741, 70, 2, 'satis', 1, NULL, NULL, '2026-10-17 18:44:00', NULL, NULL, 327, NULL),
(742, 112, 2, 'satis', 1, NULL, NULL, '2026-10-17 18:44:00', NULL, NULL, 327, NULL),
(743, 99, 2, 'satis', 1, NULL, NULL, '2026-10-17 18:44:00', NULL, NULL, 327, NULL),
(744, 83, 1, 'satis', 2, NULL, NULL, '2026-10-17 19:28:00', NULL, NULL, 328, NULL),
(745, 44, 1, 'satis', 1, NULL, NULL, '2026-10-17 19:28:00', NULL, NULL, 328, NULL),
(746, 9, 1, 'satis', 1, NULL, NULL, '2026-10-17 19:28:00', NULL, NULL, 328, NULL),
(747, 44, 2, 'satis', 1, NULL, NULL, '2026-10-18 11:02:00', NULL, NULL, 329, NULL),
(748, 45, 2, 'satis', 1, NULL, NULL, '2026-10-18 11:02:00', NULL, NULL, 329, NULL),
(749, 96, 2, 'satis', 1, NULL, NULL, '2026-10-18 11:02:00', NULL, NULL, 329, NULL),
(750, 47, 2, 'satis', 1, NULL, NULL, '2026-10-18 11:37:00', NULL, NULL, 330, NULL),
(751, 71, 2, 'satis', 2, NULL, NULL, '2026-10-18 11:37:00', NULL, NULL, 330, NULL),
(752, 51, 2, 'satis', 1, NULL, NULL, '2026-10-18 13:18:00', NULL, NULL, 331, NULL),
(753, 98, 1, 'satis', 1, NULL, NULL, '2026-10-18 14:51:00', NULL, NULL, 332, NULL),
(754, 83, 1, 'satis', 1, NULL, NULL, '2026-10-18 14:51:00', NULL, NULL, 332, NULL),
(755, 56, 1, 'satis', 1, NULL, NULL, '2026-10-18 14:51:00', NULL, NULL, 332, NULL),
(756, 146, 2, 'satis', 1, NULL, NULL, '2026-10-18 15:41:00', NULL, NULL, 333, NULL),
(757, 57, 2, 'satis', 2, NULL, NULL, '2026-10-18 17:24:00', NULL, NULL, 334, NULL),
(758, 93, 2, 'satis', 1, NULL, NULL, '2026-10-18 17:24:00', NULL, NULL, 334, NULL),
(759, 99, 2, 'satis', 1, NULL, NULL, '2026-10-18 18:10:00', NULL, NULL, 335, NULL),
(760, 84, 1, 'satis', 1, NULL, NULL, '2026-10-18 19:51:00', NULL, NULL, 336, NULL),
(761, 16, 2, 'satis', 1, NULL, NULL, '2026-10-19 10:19:00', NULL, NULL, 337, NULL),
(762, 28, 2, 'satis', 1, NULL, NULL, '2026-10-19 10:19:00', NULL, NULL, 337, NULL),
(763, 59, 2, 'satis', 2, NULL, NULL, '2026-10-19 12:55:00', NULL, NULL, 338, NULL),
(764, 23, 2, 'satis', 1, NULL, NULL, '2026-10-19 13:39:00', NULL, NULL, 339, NULL),
(765, 76, 2, 'satis', 1, NULL, NULL, '2026-10-19 14:43:00', NULL, NULL, 340, NULL),
(766, 75, 2, 'satis', 1, NULL, NULL, '2026-10-19 14:43:00', NULL, NULL, 340, NULL),
(767, 82, 2, 'satis', 1, NULL, NULL, '2026-10-19 14:43:00', NULL, NULL, 340, NULL),
(768, 63, 2, 'satis', 2, NULL, NULL, '2026-10-19 16:05:00', NULL, NULL, 341, NULL),
(769, 124, 2, 'satis', 1, NULL, NULL, '2026-10-19 18:08:00', NULL, NULL, 342, NULL),
(770, 81, 2, 'satis', 1, NULL, NULL, '2026-10-19 18:08:00', NULL, NULL, 342, NULL),
(771, 121, 2, 'satis', 1, NULL, NULL, '2026-10-19 19:50:00', NULL, NULL, 343, NULL),
(772, 108, 1, 'satis', 2, NULL, NULL, '2026-10-20 10:05:00', NULL, NULL, 344, NULL),
(773, 26, 2, 'satis', 2, NULL, NULL, '2026-10-20 12:22:00', NULL, NULL, 345, NULL),
(774, 5, 2, 'satis', 2, NULL, NULL, '2026-10-20 13:19:00', NULL, NULL, 346, NULL),
(775, 47, 1, 'satis', 1, NULL, NULL, '2026-10-20 14:54:00', NULL, NULL, 347, NULL),
(776, 70, 2, 'satis', 2, NULL, NULL, '2026-10-20 15:55:00', NULL, NULL, 348, NULL),
(777, 46, 2, 'satis', 1, NULL, NULL, '2026-10-20 16:55:00', NULL, NULL, 349, NULL),
(778, 16, 2, 'satis', 2, NULL, NULL, '2026-10-20 18:16:00', NULL, NULL, 350, NULL),
(779, 96, 2, 'satis', 2, NULL, NULL, '2026-10-20 18:16:00', NULL, NULL, 350, NULL),
(780, 70, 2, 'satis', 1, NULL, NULL, '2026-10-20 19:19:00', NULL, NULL, 351, NULL),
(781, 96, 2, 'satis', 2, NULL, NULL, '2026-10-21 10:26:00', NULL, NULL, 352, NULL),
(782, 61, 1, 'satis', 1, NULL, NULL, '2026-10-21 12:06:00', NULL, NULL, 353, NULL),
(783, 151, 1, 'satis', 1, NULL, NULL, '2026-10-21 12:06:00', NULL, NULL, 353, NULL),
(784, 11, 1, 'satis', 1, NULL, NULL, '2026-10-21 13:00:00', NULL, NULL, 354, NULL),
(785, 97, 2, 'satis', 2, NULL, NULL, '2026-10-21 14:19:00', NULL, NULL, 355, NULL),
(786, 89, 2, 'satis', 1, NULL, NULL, '2026-10-21 14:19:00', NULL, NULL, 355, NULL),
(787, 45, 1, 'satis', 1, NULL, NULL, '2026-10-21 15:47:00', NULL, NULL, 356, NULL),
(788, 60, 2, 'satis', 1, NULL, NULL, '2026-10-21 16:55:00', NULL, NULL, 357, NULL),
(789, 54, 2, 'satis', 1, NULL, NULL, '2026-10-21 16:55:00', NULL, NULL, 357, NULL),
(790, 79, 1, 'satis', 1, NULL, NULL, '2026-10-21 18:35:00', NULL, NULL, 358, NULL),
(791, 45, 1, 'satis', 1, NULL, NULL, '2026-10-21 18:35:00', NULL, NULL, 358, NULL),
(792, 38, 2, 'satis', 1, NULL, NULL, '2026-10-21 18:50:00', NULL, NULL, 359, NULL),
(793, 5, 1, 'giris', 5, 125.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(794, 9, 1, 'giris', 3, 150.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(795, 22, 1, 'giris', 2, 290.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(796, 26, 1, 'giris', 6, 120.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(797, 51, 1, 'giris', 8, 325.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(798, 57, 1, 'giris', 5, 300.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(799, 65, 1, 'giris', 3, 290.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(800, 70, 1, 'giris', 3, 350.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(801, 72, 1, 'giris', 4, 300.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(802, 92, 1, 'giris', 15, 85.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(803, 103, 1, 'giris', 5, 85.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(804, 115, 1, 'giris', 6, 250.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(805, 119, 1, 'giris', 3, 250.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(806, 143, 1, 'giris', 9, 350.00, NULL, '2026-10-22 09:30:00', 'Sipariş #7 mal kabul', NULL, NULL, 7),
(807, 7, 2, 'satis', 1, NULL, NULL, '2026-10-22 11:34:00', NULL, NULL, 360, NULL),
(808, 63, 2, 'satis', 1, NULL, NULL, '2026-10-22 11:34:00', NULL, NULL, 360, NULL),
(809, 67, 2, 'satis', 1, NULL, NULL, '2026-10-22 11:34:00', NULL, NULL, 360, NULL),
(810, 85, 2, 'satis', 1, NULL, NULL, '2026-10-22 12:18:00', NULL, NULL, 361, NULL),
(811, 54, 2, 'satis', 1, NULL, NULL, '2026-10-22 12:18:00', NULL, NULL, 361, NULL),
(812, 142, 2, 'satis', 1, NULL, NULL, '2026-10-22 12:18:00', NULL, NULL, 361, NULL),
(813, 65, 1, 'satis', 1, NULL, NULL, '2026-10-22 14:30:00', NULL, NULL, 362, NULL),
(814, 96, 2, 'satis', 2, NULL, NULL, '2026-10-22 16:22:00', NULL, NULL, 363, NULL),
(815, 22, 2, 'satis', 1, NULL, NULL, '2026-10-22 16:22:00', NULL, NULL, 363, NULL),
(816, 132, 2, 'satis', 1, NULL, NULL, '2026-10-22 19:36:00', NULL, NULL, 364, NULL),
(817, 29, 2, 'satis', 1, NULL, NULL, '2026-10-22 19:36:00', NULL, NULL, 364, NULL),
(818, 126, 2, 'satis', 1, NULL, NULL, '2026-10-23 10:34:00', NULL, NULL, 365, NULL),
(819, 121, 2, 'satis', 1, NULL, NULL, '2026-10-23 10:34:00', NULL, NULL, 365, NULL),
(820, 52, 1, 'satis', 1, NULL, NULL, '2026-10-23 11:47:00', NULL, NULL, 366, NULL),
(821, 10, 1, 'satis', 2, NULL, NULL, '2026-10-23 11:47:00', NULL, NULL, 366, NULL),
(822, 6, 1, 'satis', 1, NULL, NULL, '2026-10-23 13:39:00', NULL, NULL, 367, NULL),
(823, 2, 2, 'satis', 1, NULL, NULL, '2026-10-23 14:20:00', NULL, NULL, 368, NULL),
(824, 63, 2, 'satis', 1, NULL, NULL, '2026-10-23 16:10:00', NULL, NULL, 369, NULL),
(825, 67, 2, 'satis', 1, NULL, NULL, '2026-10-23 18:27:00', NULL, NULL, 370, NULL),
(826, 16, 2, 'satis', 1, NULL, NULL, '2026-10-23 18:27:00', NULL, NULL, 370, NULL),
(827, 104, 2, 'satis', 2, NULL, NULL, '2026-10-23 19:17:00', NULL, NULL, 371, NULL),
(828, 21, 2, 'satis', 2, NULL, NULL, '2026-10-23 19:17:00', NULL, NULL, 371, NULL),
(829, 99, 1, 'satis', 1, NULL, NULL, '2026-10-24 10:54:00', NULL, NULL, 372, NULL),
(830, 86, 1, 'satis', 1, NULL, NULL, '2026-10-24 10:54:00', NULL, NULL, 372, NULL),
(831, 3, 1, 'satis', 1, NULL, NULL, '2026-10-24 11:53:00', NULL, NULL, 373, NULL),
(832, 20, 1, 'satis', 2, NULL, NULL, '2026-10-24 11:53:00', NULL, NULL, 373, NULL),
(833, 43, 1, 'satis', 1, NULL, NULL, '2026-10-24 13:40:00', NULL, NULL, 374, NULL),
(834, 10, 1, 'satis', 1, NULL, NULL, '2026-10-24 14:12:00', NULL, NULL, 375, NULL),
(835, 97, 2, 'satis', 1, NULL, NULL, '2026-10-24 15:19:00', NULL, NULL, 376, NULL),
(836, 10, 2, 'satis', 1, NULL, NULL, '2026-10-24 15:19:00', NULL, NULL, 376, NULL),
(837, 23, 2, 'iade', 1, NULL, NULL, '2026-10-24 15:59:00', 'Müşteri iadesi', NULL, 270, NULL),
(838, 100, 1, 'satis', 1, NULL, NULL, '2026-10-24 16:58:00', NULL, NULL, 377, NULL),
(839, 3, 1, 'satis', 1, NULL, NULL, '2026-10-24 16:58:00', NULL, NULL, 377, NULL),
(840, 82, 2, 'satis', 1, NULL, NULL, '2026-10-24 17:34:00', NULL, NULL, 378, NULL),
(841, 52, 2, 'satis', 2, NULL, NULL, '2026-10-24 17:34:00', NULL, NULL, 378, NULL),
(842, 99, 2, 'satis', 1, NULL, NULL, '2026-10-24 17:34:00', NULL, NULL, 378, NULL),
(843, 106, 2, 'satis', 1, NULL, NULL, '2026-10-24 19:07:00', NULL, NULL, 379, NULL),
(844, 25, 1, 'satis', 1, NULL, NULL, '2026-10-25 10:15:00', NULL, NULL, 380, NULL),
(845, 43, 2, 'satis', 2, NULL, NULL, '2026-10-25 11:17:00', NULL, NULL, 381, NULL),
(846, 23, 2, 'satis', 2, NULL, NULL, '2026-10-25 11:17:00', NULL, NULL, 381, NULL),
(847, 9, 2, 'satis', 1, NULL, NULL, '2026-10-25 11:17:00', NULL, NULL, 381, NULL),
(848, 107, 2, 'satis', 1, NULL, NULL, '2026-10-25 12:22:00', NULL, NULL, 382, NULL),
(849, 104, 2, 'satis', 1, NULL, NULL, '2026-10-25 14:11:00', NULL, NULL, 383, NULL),
(850, 18, 2, 'satis', 1, NULL, NULL, '2026-10-25 14:11:00', NULL, NULL, 383, NULL),
(851, 34, 2, 'satis', 1, NULL, NULL, '2026-10-25 14:11:00', NULL, NULL, 383, NULL),
(852, 48, 1, 'satis', 2, NULL, NULL, '2026-10-25 15:27:00', NULL, NULL, 384, NULL),
(853, 116, 2, 'satis', 1, NULL, NULL, '2026-10-25 15:55:00', NULL, NULL, 385, NULL),
(854, 56, 2, 'satis', 1, NULL, NULL, '2026-10-25 17:23:00', NULL, NULL, 386, NULL),
(855, 109, 2, 'satis', 1, NULL, NULL, '2026-10-25 17:23:00', NULL, NULL, 386, NULL),
(856, 84, 2, 'satis', 2, NULL, NULL, '2026-10-25 17:23:00', NULL, NULL, 386, NULL),
(857, 84, 2, 'satis', 1, NULL, NULL, '2026-10-25 17:59:00', NULL, NULL, 387, NULL),
(858, 54, 2, 'satis', 2, NULL, NULL, '2026-10-25 19:20:00', NULL, NULL, 388, NULL),
(859, 27, 2, 'satis', 2, NULL, NULL, '2026-10-26 11:14:00', NULL, NULL, 389, NULL),
(860, 89, 1, 'satis', 2, NULL, NULL, '2026-10-26 12:25:00', NULL, NULL, 390, NULL),
(861, 65, 1, 'satis', 1, NULL, NULL, '2026-10-26 13:39:00', NULL, NULL, 391, NULL),
(862, 91, 1, 'satis', 1, NULL, NULL, '2026-10-26 13:39:00', NULL, NULL, 391, NULL),
(863, 29, 1, 'satis', 1, NULL, NULL, '2026-10-26 14:13:00', NULL, NULL, 392, NULL),
(864, 88, 1, 'satis', 2, NULL, NULL, '2026-10-26 14:13:00', NULL, NULL, 392, NULL),
(865, 91, 1, 'satis', 1, NULL, NULL, '2026-10-26 14:13:00', NULL, NULL, 392, NULL),
(866, 21, 2, 'satis', 1, NULL, NULL, '2026-10-26 15:54:00', NULL, NULL, 393, NULL),
(867, 71, 2, 'satis', 1, NULL, NULL, '2026-10-26 15:54:00', NULL, NULL, 393, NULL),
(868, 83, 2, 'satis', 1, NULL, NULL, '2026-10-26 16:15:00', NULL, NULL, 394, NULL),
(869, 79, 2, 'satis', 1, NULL, NULL, '2026-10-26 16:15:00', NULL, NULL, 394, NULL),
(870, 95, 2, 'satis', 1, NULL, NULL, '2026-10-26 16:15:00', NULL, NULL, 394, NULL),
(871, 111, 2, 'satis', 1, NULL, NULL, '2026-10-26 18:08:00', NULL, NULL, 395, NULL),
(872, 17, 2, 'satis', 1, NULL, NULL, '2026-10-26 18:08:00', NULL, NULL, 395, NULL),
(873, 109, 1, 'satis', 2, NULL, NULL, '2026-10-26 19:14:00', NULL, NULL, 396, NULL),
(874, 100, 2, 'satis', 1, NULL, NULL, '2026-10-27 10:55:00', NULL, NULL, 397, NULL),
(875, 67, 2, 'satis', 2, NULL, NULL, '2026-10-27 14:54:00', NULL, NULL, 398, NULL),
(876, 13, 2, 'satis', 1, NULL, NULL, '2026-10-27 14:54:00', NULL, NULL, 398, NULL),
(877, 12, 2, 'satis', 1, NULL, NULL, '2026-10-27 14:54:00', NULL, NULL, 398, NULL),
(878, 83, 1, 'satis', 1, NULL, NULL, '2026-10-27 17:21:00', NULL, NULL, 399, NULL),
(879, 98, 1, 'satis', 2, NULL, NULL, '2026-10-27 17:21:00', NULL, NULL, 399, NULL),
(880, 118, 1, 'satis', 1, NULL, NULL, '2026-10-27 19:23:00', NULL, NULL, 400, NULL),
(881, 59, 2, 'satis', 1, NULL, NULL, '2026-10-28 10:54:00', NULL, NULL, 401, NULL),
(882, 93, 2, 'satis', 1, NULL, NULL, '2026-10-28 10:54:00', NULL, NULL, 401, NULL),
(883, 26, 2, 'satis', 1, NULL, NULL, '2026-10-28 13:01:00', NULL, NULL, 402, NULL),
(884, 149, 2, 'satis', 2, NULL, NULL, '2026-10-28 13:01:00', NULL, NULL, 402, NULL),
(885, 44, 1, 'satis', 1, NULL, NULL, '2026-10-28 16:21:00', NULL, NULL, 403, NULL),
(886, 9, 2, 'satis', 1, NULL, NULL, '2026-10-28 18:10:00', NULL, NULL, 404, NULL),
(887, 10, 1, 'giris', 8, 150.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(888, 11, 1, 'giris', 7, 300.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(889, 16, 1, 'giris', 4, 150.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(890, 54, 1, 'giris', 9, 35.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(891, 56, 1, 'giris', 5, 200.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(892, 59, 1, 'giris', 6, 400.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(893, 63, 1, 'giris', 4, 250.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(894, 70, 1, 'giris', 3, 350.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(895, 84, 1, 'giris', 10, 150.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(896, 89, 1, 'giris', 5, 100.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(897, 96, 1, 'giris', 17, 40.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(898, 132, 1, 'giris', 2, 850.00, NULL, '2026-10-29 09:30:00', 'Sipariş #8 mal kabul', NULL, NULL, 8),
(899, 32, 2, 'satis', 1, NULL, NULL, '2026-10-29 11:03:00', NULL, NULL, 405, NULL),
(900, 1, 2, 'satis', 1, NULL, NULL, '2026-10-29 11:03:00', NULL, NULL, 405, NULL),
(901, 106, 2, 'satis', 1, NULL, NULL, '2026-10-29 12:05:00', NULL, NULL, 406, NULL),
(902, 85, 2, 'satis', 1, NULL, NULL, '2026-10-29 12:05:00', NULL, NULL, 406, NULL),
(903, 107, 2, 'satis', 1, NULL, NULL, '2026-10-29 12:05:00', NULL, NULL, 406, NULL),
(904, 26, 2, 'satis', 1, NULL, NULL, '2026-10-29 13:44:00', NULL, NULL, 407, NULL),
(905, 53, 1, 'satis', 1, NULL, NULL, '2026-10-29 14:58:00', NULL, NULL, 408, NULL),
(906, 7, 1, 'satis', 1, NULL, NULL, '2026-10-29 14:58:00', NULL, NULL, 408, NULL),
(907, 93, 2, 'satis', 1, NULL, NULL, '2026-10-29 15:24:00', NULL, NULL, 409, NULL),
(908, 29, 2, 'satis', 1, NULL, NULL, '2026-10-29 15:24:00', NULL, NULL, 409, NULL),
(909, 70, 2, 'satis', 1, NULL, NULL, '2026-10-29 15:46:00', NULL, NULL, 410, NULL),
(910, 113, 2, 'satis', 1, NULL, NULL, '2026-10-29 16:55:00', NULL, NULL, 411, NULL),
(911, 5, 2, 'satis', 1, NULL, NULL, '2026-10-29 18:00:00', NULL, NULL, 412, NULL),
(912, 85, 2, 'satis', 2, NULL, NULL, '2026-10-29 18:00:00', NULL, NULL, 412, NULL),
(913, 77, 2, 'satis', 1, NULL, NULL, '2026-10-29 19:48:00', NULL, NULL, 413, NULL),
(914, 47, 2, 'satis', 1, NULL, NULL, '2026-10-29 19:48:00', NULL, NULL, 413, NULL),
(915, 121, 2, 'satis', 1, NULL, NULL, '2026-10-30 11:32:00', NULL, NULL, 414, NULL),
(916, 48, 2, 'satis', 1, NULL, NULL, '2026-10-30 14:01:00', NULL, NULL, 415, NULL),
(917, 41, 2, 'satis', 1, NULL, NULL, '2026-10-30 15:52:00', NULL, NULL, 416, NULL),
(918, 38, 2, 'satis', 1, NULL, NULL, '2026-10-30 17:43:00', NULL, NULL, 417, NULL),
(919, 44, 2, 'satis', 1, NULL, NULL, '2026-10-30 17:43:00', NULL, NULL, 417, NULL),
(920, 136, 2, 'satis', 1, NULL, NULL, '2026-10-30 17:43:00', NULL, NULL, 417, NULL),
(921, 15, 2, 'satis', 1, NULL, NULL, '2026-10-31 10:37:00', NULL, NULL, 418, NULL),
(922, 147, 1, 'satis', 2, NULL, NULL, '2026-10-31 11:39:00', NULL, NULL, 419, NULL),
(923, 124, 1, 'satis', 1, NULL, NULL, '2026-10-31 11:39:00', NULL, NULL, 419, NULL),
(924, 103, 1, 'satis', 1, NULL, NULL, '2026-10-31 13:11:00', NULL, NULL, 420, NULL),
(925, 57, 1, 'satis', 1, NULL, NULL, '2026-10-31 13:11:00', NULL, NULL, 420, NULL),
(926, 4, 1, 'satis', 1, NULL, NULL, '2026-10-31 13:35:00', NULL, NULL, 421, NULL),
(927, 81, 1, 'satis', 1, NULL, NULL, '2026-10-31 13:35:00', NULL, NULL, 421, NULL),
(928, 51, 1, 'satis', 1, NULL, NULL, '2026-10-31 13:35:00', NULL, NULL, 421, NULL),
(929, 16, 2, 'satis', 2, NULL, NULL, '2026-10-31 15:21:00', NULL, NULL, 422, NULL),
(930, 133, 2, 'satis', 1, NULL, NULL, '2026-10-31 16:27:00', NULL, NULL, 423, NULL),
(931, 69, 2, 'satis', 2, NULL, NULL, '2026-10-31 16:51:00', NULL, NULL, 424, NULL),
(932, 67, 2, 'satis', 1, NULL, NULL, '2026-10-31 18:52:00', NULL, NULL, 425, NULL),
(933, 104, 2, 'satis', 1, NULL, NULL, '2026-10-31 18:52:00', NULL, NULL, 425, NULL),
(934, 78, 2, 'satis', 1, NULL, NULL, '2026-10-31 18:52:00', NULL, NULL, 425, NULL),
(935, 113, 1, 'satis', 1, NULL, NULL, '2026-10-31 19:01:00', NULL, NULL, 426, NULL),
(936, 78, 1, 'satis', 1, NULL, NULL, '2026-10-31 19:01:00', NULL, NULL, 426, NULL),
(937, 95, 2, 'satis', 1, NULL, NULL, '2026-11-01 10:42:00', NULL, NULL, 427, NULL),
(938, 20, 2, 'satis', 1, NULL, NULL, '2026-11-01 10:42:00', NULL, NULL, 427, NULL),
(939, 97, 2, 'satis', 1, NULL, NULL, '2026-11-01 12:44:00', NULL, NULL, 428, NULL),
(940, 83, 2, 'satis', 2, NULL, NULL, '2026-11-01 13:02:00', NULL, NULL, 429, NULL),
(941, 56, 2, 'satis', 2, NULL, NULL, '2026-11-01 13:02:00', NULL, NULL, 429, NULL),
(942, 71, 2, 'satis', 1, NULL, NULL, '2026-11-01 14:40:00', NULL, NULL, 430, NULL),
(943, 47, 2, 'satis', 1, NULL, NULL, '2026-11-01 14:40:00', NULL, NULL, 430, NULL),
(944, 91, 1, 'satis', 1, NULL, NULL, '2026-11-01 17:05:00', NULL, NULL, 431, NULL),
(945, 94, 2, 'satis', 1, NULL, NULL, '2026-11-01 18:26:00', NULL, NULL, 432, NULL),
(946, 93, 2, 'satis', 1, NULL, NULL, '2026-11-01 18:53:00', NULL, NULL, 433, NULL),
(947, 66, 2, 'satis', 1, NULL, NULL, '2026-11-01 18:53:00', NULL, NULL, 433, NULL),
(948, 82, 2, 'satis', 1, NULL, NULL, '2026-11-01 18:53:00', NULL, NULL, 433, NULL),
(949, 50, 2, 'satis', 1, NULL, NULL, '2026-11-02 11:36:00', NULL, NULL, 434, NULL),
(950, 54, 2, 'satis', 1, NULL, NULL, '2026-11-02 11:36:00', NULL, NULL, 434, NULL),
(951, 144, 1, 'satis', 1, NULL, NULL, '2026-11-02 13:59:00', NULL, NULL, 435, NULL),
(952, 11, 1, 'satis', 1, NULL, NULL, '2026-11-02 13:59:00', NULL, NULL, 435, NULL),
(953, 38, 2, 'iade', 1, NULL, NULL, '2026-11-02 15:20:00', 'Müşteri iadesi', NULL, 417, NULL),
(954, 22, 2, 'satis', 1, NULL, NULL, '2026-11-02 15:23:00', NULL, NULL, 436, NULL),
(955, 19, 2, 'satis', 1, NULL, NULL, '2026-11-02 15:23:00', NULL, NULL, 436, NULL),
(956, 80, 2, 'satis', 1, NULL, NULL, '2026-11-02 17:59:00', NULL, NULL, 437, NULL),
(957, 40, 2, 'satis', 2, NULL, NULL, '2026-11-02 19:02:00', NULL, NULL, 438, NULL),
(958, 83, 1, 'satis', 1, NULL, NULL, '2026-11-03 10:44:00', NULL, NULL, 439, NULL),
(959, 48, 2, 'satis', 1, NULL, NULL, '2026-11-03 12:51:00', NULL, NULL, 440, NULL),
(960, 59, 2, 'satis', 2, NULL, NULL, '2026-11-03 12:51:00', NULL, NULL, 440, NULL),
(961, 148, 2, 'satis', 1, NULL, NULL, '2026-11-03 12:51:00', NULL, NULL, 440, NULL),
(962, 54, 2, 'satis', 1, NULL, NULL, '2026-11-03 14:12:00', NULL, NULL, 441, NULL),
(963, 66, 2, 'satis', 1, NULL, NULL, '2026-11-03 14:12:00', NULL, NULL, 441, NULL),
(964, 18, 1, 'satis', 2, NULL, NULL, '2026-11-03 16:33:00', NULL, NULL, 442, NULL),
(965, 51, 1, 'satis', 1, NULL, NULL, '2026-11-03 16:33:00', NULL, NULL, 442, NULL),
(966, 80, 1, 'satis', 1, NULL, NULL, '2026-11-03 19:12:00', NULL, NULL, 443, NULL),
(967, 67, 2, 'satis', 1, NULL, NULL, '2026-11-04 10:15:00', NULL, NULL, 444, NULL),
(968, 78, 2, 'satis', 1, NULL, NULL, '2026-11-04 10:15:00', NULL, NULL, 444, NULL),
(969, 65, 2, 'satis', 1, NULL, NULL, '2026-11-04 12:40:00', NULL, NULL, 445, NULL),
(970, 85, 2, 'satis', 1, NULL, NULL, '2026-11-04 14:59:00', NULL, NULL, 446, NULL),
(971, 6, 2, 'satis', 2, NULL, NULL, '2026-11-04 14:59:00', NULL, NULL, 446, NULL),
(972, 106, 2, 'satis', 1, NULL, NULL, '2026-11-04 14:59:00', NULL, NULL, 446, NULL),
(973, 51, 2, 'satis', 1, NULL, NULL, '2026-11-04 15:01:00', NULL, NULL, 447, NULL),
(974, 4, 1, 'satis', 1, NULL, NULL, '2026-11-04 18:01:00', NULL, NULL, 448, NULL),
(975, 82, 1, 'satis', 1, NULL, NULL, '2026-11-04 18:58:00', NULL, NULL, 449, NULL),
(976, 15, 2, 'satis', 1, NULL, NULL, '2026-11-05 10:24:00', NULL, NULL, 450, NULL),
(977, 64, 2, 'satis', 1, NULL, NULL, '2026-11-05 10:24:00', NULL, NULL, 450, NULL),
(978, 83, 1, 'satis', 1, NULL, NULL, '2026-11-05 12:20:00', NULL, NULL, 451, NULL),
(979, 17, 1, 'satis', 1, NULL, NULL, '2026-11-05 14:02:00', NULL, NULL, 452, NULL),
(980, 67, 1, 'satis', 1, NULL, NULL, '2026-11-05 14:02:00', NULL, NULL, 452, NULL),
(981, 146, 1, 'satis', 1, NULL, NULL, '2026-11-05 14:02:00', NULL, NULL, 452, NULL),
(982, 4, 1, 'satis', 1, NULL, NULL, '2026-11-05 16:10:00', NULL, NULL, 453, NULL),
(983, 111, 1, 'satis', 1, NULL, NULL, '2026-11-05 18:11:00', NULL, NULL, 454, NULL),
(984, 120, 2, 'satis', 1, NULL, NULL, '2026-11-05 19:21:00', NULL, NULL, 455, NULL),
(985, 27, 1, 'giris', 8, 500.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(986, 29, 1, 'giris', 6, 120.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(987, 38, 1, 'giris', 11, 150.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(988, 79, 1, 'giris', 4, 75.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(989, 85, 1, 'giris', 6, 85.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(990, 93, 1, 'giris', 5, 25.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(991, 107, 1, 'giris', 10, 140.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(992, 121, 1, 'giris', 3, 195.00, NULL, '2026-11-06 09:30:00', 'Sipariş #9 mal kabul', NULL, NULL, 9),
(993, 94, 1, 'satis', 1, NULL, NULL, '2026-11-06 10:07:00', NULL, NULL, 456, NULL),
(994, 2, 1, 'satis', 1, NULL, NULL, '2026-11-06 10:07:00', NULL, NULL, 456, NULL),
(995, 21, 1, 'satis', 1, NULL, NULL, '2026-11-06 13:04:00', NULL, NULL, 457, NULL),
(996, 113, 1, 'satis', 1, NULL, NULL, '2026-11-06 13:04:00', NULL, NULL, 457, NULL),
(997, 77, 2, 'satis', 1, NULL, NULL, '2026-11-06 14:53:00', NULL, NULL, 458, NULL),
(998, 67, 2, 'satis', 1, NULL, NULL, '2026-11-06 15:31:00', NULL, NULL, 459, NULL),
(999, 71, 1, 'satis', 1, NULL, NULL, '2026-11-06 17:09:00', NULL, NULL, 460, NULL),
(1000, 13, 1, 'satis', 1, NULL, NULL, '2026-11-06 17:09:00', NULL, NULL, 460, NULL),
(1001, 82, 1, 'satis', 2, NULL, NULL, '2026-11-06 17:09:00', NULL, NULL, 460, NULL),
(1002, 54, 1, 'satis', 2, NULL, NULL, '2026-11-06 19:28:00', NULL, NULL, 461, NULL),
(1003, 77, 1, 'satis', 1, NULL, NULL, '2026-11-06 19:28:00', NULL, NULL, 461, NULL),
(1004, 65, 2, 'satis', 1, NULL, NULL, '2026-11-07 10:07:00', NULL, NULL, 462, NULL),
(1005, 43, 2, 'satis', 2, NULL, NULL, '2026-11-07 11:40:00', NULL, NULL, 463, NULL),
(1006, 34, 2, 'satis', 1, NULL, NULL, '2026-11-07 12:27:00', NULL, NULL, 464, NULL),
(1007, 12, 2, 'satis', 1, NULL, NULL, '2026-11-07 12:27:00', NULL, NULL, 464, NULL),
(1008, 51, 2, 'satis', 1, NULL, NULL, '2026-11-07 12:27:00', NULL, NULL, 464, NULL),
(1009, 47, 1, 'satis', 2, NULL, NULL, '2026-11-07 13:16:00', NULL, NULL, 465, NULL),
(1010, 64, 1, 'satis', 1, NULL, NULL, '2026-11-07 13:16:00', NULL, NULL, 465, NULL),
(1011, 98, 1, 'satis', 2, NULL, NULL, '2026-11-07 13:16:00', NULL, NULL, 465, NULL),
(1012, 50, 2, 'satis', 1, NULL, NULL, '2026-11-07 14:14:00', NULL, NULL, 466, NULL),
(1013, 146, 2, 'satis', 1, NULL, NULL, '2026-11-07 15:33:00', NULL, NULL, 467, NULL),
(1014, 68, 1, 'satis', 1, NULL, NULL, '2026-11-07 16:44:00', NULL, NULL, 468, NULL),
(1015, 21, 1, 'satis', 1, NULL, NULL, '2026-11-07 17:38:00', NULL, NULL, 469, NULL),
(1016, 106, 1, 'satis', 2, NULL, NULL, '2026-11-07 18:56:00', NULL, NULL, 470, NULL),
(1017, 92, 1, 'satis', 1, NULL, NULL, '2026-11-07 18:56:00', NULL, NULL, 470, NULL),
(1018, 99, 2, 'satis', 2, NULL, NULL, '2026-11-07 19:07:00', NULL, NULL, 471, NULL),
(1019, 77, 2, 'satis', 1, NULL, NULL, '2026-11-07 19:07:00', NULL, NULL, 471, NULL),
(1020, 143, 2, 'satis', 1, NULL, NULL, '2026-11-07 19:07:00', NULL, NULL, 471, NULL),
(1021, 1, 2, 'satis', 2, NULL, NULL, '2026-11-08 10:25:00', NULL, NULL, 472, NULL),
(1022, 15, 2, 'satis', 1, NULL, NULL, '2026-11-08 10:25:00', NULL, NULL, 472, NULL),
(1023, 2, 2, 'satis', 1, NULL, NULL, '2026-11-08 12:02:00', NULL, NULL, 473, NULL),
(1024, 94, 2, 'satis', 2, NULL, NULL, '2026-11-08 12:02:00', NULL, NULL, 473, NULL),
(1025, 107, 2, 'satis', 1, NULL, NULL, '2026-11-08 12:39:00', NULL, NULL, 474, NULL),
(1026, 83, 2, 'satis', 1, NULL, NULL, '2026-11-08 12:39:00', NULL, NULL, 474, NULL),
(1027, 61, 2, 'satis', 1, NULL, NULL, '2026-11-08 12:39:00', NULL, NULL, 474, NULL),
(1028, 60, 2, 'satis', 2, NULL, NULL, '2026-11-08 13:40:00', NULL, NULL, 475, NULL),
(1029, 65, 2, 'satis', 1, NULL, NULL, '2026-11-08 14:32:00', NULL, NULL, 476, NULL),
(1030, 27, 2, 'satis', 1, NULL, NULL, '2026-11-08 15:19:00', NULL, NULL, 477, NULL),
(1031, 27, 2, 'satis', 1, NULL, NULL, '2026-11-08 15:38:00', NULL, NULL, 478, NULL),
(1032, 6, 2, 'satis', 1, NULL, NULL, '2026-11-08 16:02:00', NULL, NULL, 479, NULL),
(1033, 76, 1, 'satis', 1, NULL, NULL, '2026-11-08 17:22:00', NULL, NULL, 480, NULL),
(1034, 17, 1, 'satis', 1, NULL, NULL, '2026-11-08 17:55:00', NULL, NULL, 481, NULL),
(1035, 113, 2, 'satis', 1, NULL, NULL, '2026-11-08 19:06:00', NULL, NULL, 482, NULL),
(1036, 3, 2, 'satis', 1, NULL, NULL, '2026-11-09 11:09:00', NULL, NULL, 483, NULL),
(1037, 61, 2, 'satis', 1, NULL, NULL, '2026-11-09 14:46:00', NULL, NULL, 484, NULL),
(1038, 72, 2, 'satis', 2, NULL, NULL, '2026-11-09 16:49:00', NULL, NULL, 485, NULL),
(1039, 21, 2, 'satis', 2, NULL, NULL, '2026-11-09 18:32:00', NULL, NULL, 486, NULL),
(1040, 60, 1, 'satis', 1, NULL, NULL, '2026-11-10 10:40:00', NULL, NULL, 487, NULL),
(1041, 9, 1, 'satis', 1, NULL, NULL, '2026-11-10 14:34:00', NULL, NULL, 488, NULL),
(1042, 8, 1, 'satis', 2, NULL, NULL, '2026-11-10 15:03:00', NULL, NULL, 489, NULL),
(1043, 116, 1, 'satis', 2, NULL, NULL, '2026-11-10 15:03:00', NULL, NULL, 489, NULL),
(1044, 77, 1, 'satis', 1, NULL, NULL, '2026-11-10 15:03:00', NULL, NULL, 489, NULL),
(1045, 19, 1, 'satis', 1, NULL, NULL, '2026-11-10 18:47:00', NULL, NULL, 490, NULL),
(1046, 88, 1, 'satis', 2, NULL, NULL, '2026-11-10 18:47:00', NULL, NULL, 490, NULL),
(1047, 122, 1, 'satis', 1, NULL, NULL, '2026-11-11 10:43:00', NULL, NULL, 491, NULL),
(1048, 117, 2, 'satis', 2, NULL, NULL, '2026-11-11 11:48:00', NULL, NULL, 492, NULL),
(1049, 106, 1, 'satis', 1, NULL, NULL, '2026-11-11 13:10:00', NULL, NULL, 493, NULL),
(1050, 91, 1, 'satis', 1, NULL, NULL, '2026-11-11 14:00:00', NULL, NULL, 494, NULL),
(1051, 142, 1, 'satis', 1, NULL, NULL, '2026-11-11 15:48:00', NULL, NULL, 495, NULL),
(1052, 26, 1, 'satis', 1, NULL, NULL, '2026-11-11 15:48:00', NULL, NULL, 495, NULL),
(1053, 45, 2, 'satis', 1, NULL, NULL, '2026-11-11 17:03:00', NULL, NULL, 496, NULL),
(1054, 103, 2, 'satis', 1, NULL, NULL, '2026-11-11 17:03:00', NULL, NULL, 496, NULL),
(1055, 83, 2, 'iade', 1, NULL, NULL, '2026-11-11 17:31:00', 'Müşteri iadesi', NULL, 439, NULL),
(1056, 65, 2, 'satis', 1, NULL, NULL, '2026-11-11 18:16:00', NULL, NULL, 497, NULL),
(1057, 135, 2, 'satis', 2, NULL, NULL, '2026-11-11 18:51:00', NULL, NULL, 498, NULL),
(1058, 29, 2, 'satis', 1, NULL, NULL, '2026-11-12 11:56:00', NULL, NULL, 499, NULL),
(1059, 89, 1, 'satis', 1, NULL, NULL, '2026-11-12 13:27:00', NULL, NULL, 500, NULL),
(1060, 84, 2, 'satis', 2, NULL, NULL, '2026-11-12 14:59:00', NULL, NULL, 501, NULL),
(1061, 24, 2, 'satis', 1, NULL, NULL, '2026-11-12 14:59:00', NULL, NULL, 501, NULL),
(1062, 19, 2, 'satis', 1, NULL, NULL, '2026-11-12 17:57:00', NULL, NULL, 502, NULL),
(1063, 11, 2, 'satis', 1, NULL, NULL, '2026-11-12 19:17:00', NULL, NULL, 503, NULL),
(1064, 106, 2, 'satis', 1, NULL, NULL, '2026-11-13 11:07:00', NULL, NULL, 504, NULL),
(1065, 111, 2, 'satis', 1, NULL, NULL, '2026-11-13 11:07:00', NULL, NULL, 504, NULL),
(1066, 11, 2, 'satis', 2, NULL, NULL, '2026-11-13 13:50:00', NULL, NULL, 505, NULL),
(1067, 98, 2, 'satis', 1, NULL, NULL, '2026-11-13 15:33:00', NULL, NULL, 506, NULL),
(1068, 100, 2, 'satis', 1, NULL, NULL, '2026-11-13 16:11:00', NULL, NULL, 507, NULL),
(1069, 17, 1, 'satis', 1, NULL, NULL, '2026-11-13 19:17:00', NULL, NULL, 508, NULL),
(1070, 97, 1, 'satis', 1, NULL, NULL, '2026-11-13 19:17:00', NULL, NULL, 508, NULL),
(1071, 1, 1, 'giris', 5, 100.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1072, 2, 1, 'giris', 8, 100.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1073, 6, 1, 'giris', 6, 125.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1074, 17, 1, 'giris', 21, 50.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1075, 21, 1, 'giris', 14, 40.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1076, 22, 1, 'giris', 3, 290.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1077, 60, 1, 'giris', 6, 230.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1078, 65, 1, 'giris', 5, 290.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1079, 67, 1, 'giris', 10, 65.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1080, 68, 1, 'giris', 4, 800.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1081, 82, 1, 'giris', 21, 60.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1082, 83, 1, 'giris', 16, 60.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1083, 94, 1, 'giris', 6, 55.00, NULL, '2026-11-14 09:30:00', 'Sipariş #10 mal kabul', NULL, NULL, 10),
(1084, 9, 2, 'satis', 1, NULL, NULL, '2026-11-14 10:05:00', NULL, NULL, 509, NULL),
(1085, 119, 2, 'satis', 1, NULL, NULL, '2026-11-14 10:05:00', NULL, NULL, 509, NULL),
(1086, 94, 2, 'satis', 1, NULL, NULL, '2026-11-14 11:11:00', NULL, NULL, 510, NULL),
(1087, 69, 2, 'satis', 2, NULL, NULL, '2026-11-14 12:31:00', NULL, NULL, 511, NULL),
(1088, 129, 2, 'satis', 1, NULL, NULL, '2026-11-14 12:31:00', NULL, NULL, 511, NULL),
(1089, 85, 2, 'satis', 1, NULL, NULL, '2026-11-14 13:41:00', NULL, NULL, 512, NULL),
(1090, 104, 2, 'satis', 1, NULL, NULL, '2026-11-14 13:41:00', NULL, NULL, 512, NULL),
(1091, 46, 1, 'satis', 1, NULL, NULL, '2026-11-14 14:32:00', NULL, NULL, 513, NULL),
(1092, 89, 1, 'satis', 2, NULL, NULL, '2026-11-14 14:32:00', NULL, NULL, 513, NULL),
(1093, 72, 1, 'satis', 1, NULL, NULL, '2026-11-14 14:32:00', NULL, NULL, 513, NULL),
(1094, 69, 1, 'satis', 1, NULL, NULL, '2026-11-14 15:17:00', NULL, NULL, 514, NULL),
(1095, 88, 1, 'satis', 1, NULL, NULL, '2026-11-14 15:17:00', NULL, NULL, 514, NULL),
(1096, 91, 1, 'satis', 1, NULL, NULL, '2026-11-14 16:50:00', NULL, NULL, 515, NULL),
(1097, 70, 2, 'satis', 2, NULL, NULL, '2026-11-14 17:37:00', NULL, NULL, 516, NULL),
(1098, 107, 2, 'satis', 2, NULL, NULL, '2026-11-14 17:37:00', NULL, NULL, 516, NULL),
(1099, 47, 2, 'satis', 1, NULL, NULL, '2026-11-14 17:37:00', NULL, NULL, 516, NULL),
(1100, 9, 1, 'satis', 2, NULL, NULL, '2026-11-14 18:34:00', NULL, NULL, 517, NULL),
(1101, 91, 1, 'satis', 1, NULL, NULL, '2026-11-14 18:34:00', NULL, NULL, 517, NULL),
(1102, 101, 2, 'satis', 1, NULL, NULL, '2026-11-14 19:04:00', NULL, NULL, 518, NULL),
(1103, 14, 1, 'satis', 1, NULL, NULL, '2026-11-15 10:14:00', NULL, NULL, 519, NULL),
(1104, 113, 2, 'satis', 1, NULL, NULL, '2026-11-15 11:42:00', NULL, NULL, 520, NULL),
(1105, 26, 1, 'satis', 1, NULL, NULL, '2026-11-15 12:49:00', NULL, NULL, 521, NULL),
(1106, 83, 1, 'satis', 1, NULL, NULL, '2026-11-15 14:05:00', NULL, NULL, 522, NULL),
(1107, 25, 1, 'satis', 1, NULL, NULL, '2026-11-15 14:05:00', NULL, NULL, 522, NULL),
(1108, 146, 2, 'satis', 1, NULL, NULL, '2026-11-15 15:42:00', NULL, NULL, 523, NULL),
(1109, 135, 2, 'satis', 2, NULL, NULL, '2026-11-15 16:51:00', NULL, NULL, 524, NULL),
(1110, 99, 2, 'satis', 2, NULL, NULL, '2026-11-15 18:30:00', NULL, NULL, 525, NULL),
(1111, 29, 2, 'satis', 1, NULL, NULL, '2026-11-15 18:30:00', NULL, NULL, 525, NULL),
(1112, 152, 2, 'satis', 1, NULL, NULL, '2026-11-15 18:30:00', NULL, NULL, 525, NULL),
(1113, 57, 2, 'satis', 1, NULL, NULL, '2026-11-15 19:49:00', NULL, NULL, 526, NULL);
INSERT INTO `stok_hareketleri` (`id`, `urun_id`, `kullanici_id`, `tur`, `miktar`, `birim_maliyet`, `fire_nedeni`, `tarih`, `aciklama`, `iptal_tarihi`, `satis_id`, `siparis_id`) VALUES
(1114, 87, 2, 'satis', 2, NULL, NULL, '2026-11-16 11:07:00', NULL, NULL, 527, NULL),
(1115, 103, 2, 'satis', 1, NULL, NULL, '2026-11-16 11:07:00', NULL, NULL, 527, NULL),
(1116, 29, 1, 'satis', 1, NULL, NULL, '2026-11-16 12:09:00', NULL, NULL, 528, NULL),
(1117, 110, 1, 'satis', 1, NULL, NULL, '2026-11-16 13:18:00', NULL, NULL, 529, NULL),
(1118, 82, 1, 'satis', 1, NULL, NULL, '2026-11-16 13:18:00', NULL, NULL, 529, NULL),
(1119, 94, 1, 'satis', 1, NULL, NULL, '2026-11-16 15:39:00', NULL, NULL, 530, NULL),
(1120, 10, 1, 'satis', 2, NULL, NULL, '2026-11-16 15:39:00', NULL, NULL, 530, NULL),
(1121, 6, 2, 'satis', 2, NULL, NULL, '2026-11-16 16:16:00', NULL, NULL, 531, NULL),
(1122, 61, 2, 'satis', 1, NULL, NULL, '2026-11-16 16:16:00', NULL, NULL, 531, NULL),
(1123, 98, 1, 'satis', 1, NULL, NULL, '2026-11-16 18:03:00', NULL, NULL, 532, NULL),
(1124, 77, 1, 'satis', 1, NULL, NULL, '2026-11-16 18:03:00', NULL, NULL, 532, NULL),
(1125, 114, 1, 'satis', 1, NULL, NULL, '2026-11-16 18:03:00', NULL, NULL, 532, NULL),
(1126, 24, 1, 'fire', 1, 400.00, 'rafta_kirildi', '2026-11-16 18:33:00', 'Rafta kırıldı', NULL, NULL, NULL),
(1127, 123, 1, 'satis', 1, NULL, NULL, '2026-11-16 19:36:00', NULL, NULL, 533, NULL),
(1128, 80, 1, 'satis', 1, NULL, NULL, '2026-11-16 19:36:00', NULL, NULL, 533, NULL),
(1129, 94, 1, 'satis', 1, NULL, NULL, '2026-11-16 19:36:00', NULL, NULL, 533, NULL),
(1130, 107, 2, 'satis', 1, NULL, NULL, '2026-11-17 11:01:00', NULL, NULL, 534, NULL),
(1131, 87, 2, 'satis', 1, NULL, NULL, '2026-11-17 11:01:00', NULL, NULL, 534, NULL),
(1132, 97, 2, 'satis', 1, NULL, NULL, '2026-11-17 12:10:00', NULL, NULL, 535, NULL),
(1133, 59, 2, 'satis', 1, NULL, NULL, '2026-11-17 12:10:00', NULL, NULL, 535, NULL),
(1134, 62, 1, 'fire', 1, 300.00, 'rafta_kirildi', '2026-11-17 12:35:00', 'Rafta kırıldı', NULL, NULL, NULL),
(1135, 104, 1, 'satis', 2, NULL, NULL, '2026-11-17 12:57:00', NULL, NULL, 536, NULL),
(1136, 26, 1, 'satis', 1, NULL, NULL, '2026-11-17 12:57:00', NULL, NULL, 536, NULL),
(1137, 21, 2, 'satis', 2, NULL, NULL, '2026-11-17 14:17:00', NULL, NULL, 537, NULL),
(1138, 89, 1, 'satis', 1, NULL, NULL, '2026-11-17 15:20:00', NULL, NULL, 538, NULL),
(1139, 39, 2, 'satis', 1, NULL, NULL, '2026-11-17 16:20:00', NULL, NULL, 539, NULL),
(1140, 92, 2, 'satis', 1, NULL, NULL, '2026-11-17 16:20:00', NULL, NULL, 539, NULL),
(1141, 112, 2, 'satis', 2, NULL, NULL, '2026-11-17 17:40:00', NULL, NULL, 540, NULL),
(1142, 39, 2, 'satis', 1, NULL, NULL, '2026-11-17 18:57:00', NULL, NULL, 541, NULL),
(1143, 33, 2, 'satis', 1, NULL, NULL, '2026-11-17 18:57:00', NULL, NULL, 541, NULL),
(1144, 47, 2, 'satis', 2, NULL, NULL, '2026-11-18 10:58:00', NULL, NULL, 542, NULL),
(1145, 25, 2, 'satis', 1, NULL, NULL, '2026-11-18 12:43:00', NULL, NULL, 543, NULL),
(1146, 39, 1, 'satis', 1, NULL, NULL, '2026-11-18 13:09:00', NULL, NULL, 544, NULL),
(1147, 95, 1, 'satis', 1, NULL, NULL, '2026-11-18 13:09:00', NULL, NULL, 544, NULL),
(1148, 79, 1, 'satis', 1, NULL, NULL, '2026-11-18 13:09:00', NULL, NULL, 544, NULL),
(1149, 65, 2, 'satis', 1, NULL, NULL, '2026-11-18 13:10:00', NULL, NULL, 545, NULL),
(1150, 51, 1, 'satis', 2, NULL, NULL, '2026-11-18 14:29:00', NULL, NULL, 546, NULL),
(1151, 4, 2, 'satis', 1, NULL, NULL, '2026-11-18 16:02:00', NULL, NULL, 547, NULL),
(1152, 6, 2, 'satis', 1, NULL, NULL, '2026-11-18 17:50:00', NULL, NULL, 548, NULL),
(1153, 27, 2, 'satis', 2, NULL, NULL, '2026-11-18 17:50:00', NULL, NULL, 548, NULL),
(1154, 17, 2, 'satis', 1, NULL, NULL, '2026-11-18 17:50:00', NULL, NULL, 548, NULL),
(1155, 28, 2, 'satis', 1, NULL, NULL, '2026-11-18 18:45:00', NULL, NULL, 549, NULL),
(1156, 15, 2, 'satis', 1, NULL, NULL, '2026-11-19 11:45:00', NULL, NULL, 550, NULL),
(1157, 112, 2, 'satis', 2, NULL, NULL, '2026-11-19 11:45:00', NULL, NULL, 550, NULL),
(1158, 98, 2, 'satis', 2, NULL, NULL, '2026-11-19 13:58:00', NULL, NULL, 551, NULL),
(1159, 66, 2, 'satis', 2, NULL, NULL, '2026-11-19 16:45:00', NULL, NULL, 552, NULL),
(1160, 115, 2, 'satis', 1, NULL, NULL, '2026-11-19 19:30:00', NULL, NULL, 553, NULL),
(1161, 142, 2, 'satis', 1, NULL, NULL, '2026-11-20 10:54:00', NULL, NULL, 554, NULL),
(1162, 112, 2, 'satis', 2, NULL, NULL, '2026-11-20 10:54:00', NULL, NULL, 554, NULL),
(1163, 117, 2, 'satis', 1, NULL, NULL, '2026-11-20 10:54:00', NULL, NULL, 554, NULL),
(1164, 77, 2, 'satis', 1, NULL, NULL, '2026-11-20 13:21:00', NULL, NULL, 555, NULL),
(1165, 119, 2, 'satis', 2, NULL, NULL, '2026-11-20 13:21:00', NULL, NULL, 555, NULL),
(1166, 116, 2, 'satis', 1, NULL, NULL, '2026-11-20 14:01:00', NULL, NULL, 556, NULL),
(1167, 120, 1, 'satis', 1, NULL, NULL, '2026-11-20 17:49:00', NULL, NULL, 557, NULL),
(1168, 119, 1, 'satis', 1, NULL, NULL, '2026-11-20 18:46:00', NULL, NULL, 558, NULL),
(1169, 136, 1, 'satis', 1, NULL, NULL, '2026-11-20 18:46:00', NULL, NULL, 558, NULL),
(1170, 115, 2, 'satis', 1, NULL, NULL, '2026-11-21 11:22:00', NULL, NULL, 559, NULL),
(1171, 123, 2, 'satis', 1, NULL, NULL, '2026-11-21 11:53:00', NULL, NULL, 560, NULL),
(1172, 83, 2, 'satis', 1, NULL, NULL, '2026-11-21 13:41:00', NULL, NULL, 561, NULL),
(1173, 52, 2, 'satis', 1, NULL, NULL, '2026-11-21 13:41:00', NULL, NULL, 561, NULL),
(1174, 15, 2, 'satis', 1, NULL, NULL, '2026-11-21 13:41:00', NULL, NULL, 561, NULL),
(1175, 141, 1, 'satis', 1, NULL, NULL, '2026-11-21 14:21:00', NULL, NULL, 562, NULL),
(1176, 67, 2, 'satis', 1, NULL, NULL, '2026-11-21 17:05:00', NULL, NULL, 563, NULL),
(1177, 25, 2, 'satis', 1, NULL, NULL, '2026-11-21 17:21:00', NULL, NULL, 564, NULL),
(1178, 28, 2, 'satis', 1, NULL, NULL, '2026-11-21 17:21:00', NULL, NULL, 564, NULL),
(1179, 33, 2, 'satis', 2, NULL, NULL, '2026-11-21 19:44:00', NULL, NULL, 565, NULL),
(1180, 38, 1, 'satis', 1, NULL, NULL, '2026-11-22 10:59:00', NULL, NULL, 566, NULL),
(1181, 59, 2, 'satis', 1, NULL, NULL, '2026-11-22 11:43:00', NULL, NULL, 567, NULL),
(1182, 16, 2, 'satis', 1, NULL, NULL, '2026-11-22 11:43:00', NULL, NULL, 567, NULL),
(1183, 62, 2, 'satis', 1, NULL, NULL, '2026-11-22 11:43:00', NULL, NULL, 567, NULL),
(1184, 125, 2, 'satis', 2, NULL, NULL, '2026-11-22 12:08:00', NULL, NULL, 568, NULL),
(1185, 2, 2, 'satis', 1, NULL, NULL, '2026-11-22 12:08:00', NULL, NULL, 568, NULL),
(1186, 77, 2, 'satis', 2, NULL, NULL, '2026-11-22 12:08:00', NULL, NULL, 568, NULL),
(1187, 101, 1, 'satis', 1, NULL, NULL, '2026-11-22 13:17:00', NULL, NULL, 569, NULL),
(1188, 115, 1, 'satis', 1, NULL, NULL, '2026-11-22 13:17:00', NULL, NULL, 569, NULL),
(1189, 46, 1, 'satis', 1, NULL, NULL, '2026-11-22 14:57:00', NULL, NULL, 570, NULL),
(1190, 67, 1, 'satis', 1, NULL, NULL, '2026-11-22 14:57:00', NULL, NULL, 570, NULL),
(1191, 118, 1, 'satis', 1, NULL, NULL, '2026-11-22 14:57:00', NULL, NULL, 570, NULL),
(1192, 83, 2, 'satis', 1, NULL, NULL, '2026-11-22 15:04:00', NULL, NULL, 571, NULL),
(1193, 30, 2, 'satis', 2, NULL, NULL, '2026-11-22 15:04:00', NULL, NULL, 571, NULL),
(1194, 104, 2, 'satis', 1, NULL, NULL, '2026-11-22 16:28:00', NULL, NULL, 572, NULL),
(1195, 94, 2, 'satis', 1, NULL, NULL, '2026-11-22 17:22:00', NULL, NULL, 573, NULL),
(1196, 10, 2, 'satis', 1, NULL, NULL, '2026-11-22 17:22:00', NULL, NULL, 573, NULL),
(1197, 17, 2, 'satis', 1, NULL, NULL, '2026-11-22 17:22:00', NULL, NULL, 573, NULL),
(1198, 86, 2, 'satis', 2, NULL, NULL, '2026-11-22 18:12:00', NULL, NULL, 574, NULL),
(1199, 71, 2, 'satis', 1, NULL, NULL, '2026-11-22 19:08:00', NULL, NULL, 575, NULL),
(1200, 103, 1, 'satis', 1, NULL, NULL, '2026-11-23 12:27:00', NULL, NULL, 576, NULL),
(1201, 3, 2, 'satis', 1, NULL, NULL, '2026-11-23 12:40:00', NULL, NULL, 577, NULL),
(1202, 36, 1, 'fire', 1, 2500.00, 'rafta_kirildi', '2026-11-23 13:14:00', 'Rafta kırıldı', NULL, NULL, NULL),
(1203, 39, 1, 'satis', 1, NULL, NULL, '2026-11-23 16:00:00', NULL, NULL, 578, NULL),
(1204, 112, 1, 'satis', 1, NULL, NULL, '2026-11-23 16:00:00', NULL, NULL, 578, NULL),
(1205, 97, 1, 'satis', 1, NULL, NULL, '2026-11-23 16:00:00', NULL, NULL, 578, NULL),
(1206, 103, 1, 'satis', 1, NULL, NULL, '2026-11-23 18:33:00', NULL, NULL, 579, NULL),
(1207, 69, 2, 'satis', 1, NULL, NULL, '2026-11-24 11:42:00', NULL, NULL, 580, NULL),
(1208, 33, 2, 'satis', 1, NULL, NULL, '2026-11-24 13:26:00', NULL, NULL, 581, NULL),
(1209, 92, 2, 'satis', 1, NULL, NULL, '2026-11-24 14:35:00', NULL, NULL, 582, NULL),
(1210, 44, 2, 'satis', 1, NULL, NULL, '2026-11-24 14:35:00', NULL, NULL, 582, NULL),
(1211, 45, 2, 'iade', 1, NULL, NULL, '2026-11-24 14:58:00', 'Müşteri iadesi', NULL, 496, NULL),
(1212, 47, 1, 'satis', 1, NULL, NULL, '2026-11-24 17:54:00', NULL, NULL, 583, NULL),
(1213, 106, 1, 'satis', 1, NULL, NULL, '2026-11-24 18:25:00', NULL, NULL, 584, NULL),
(1214, 12, 1, 'satis', 1, NULL, NULL, '2026-11-24 18:25:00', NULL, NULL, 584, NULL),
(1215, 15, 1, 'giris', 6, 100.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1216, 16, 1, 'giris', 3, 150.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1217, 25, 1, 'giris', 9, 150.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1218, 28, 1, 'giris', 5, 100.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1219, 62, 1, 'giris', 4, 300.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1220, 66, 1, 'giris', 10, 100.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1221, 87, 1, 'giris', 8, 100.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1222, 110, 1, 'giris', 3, 390.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1223, 118, 1, 'giris', 5, 180.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1224, 119, 1, 'giris', 4, 250.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1225, 141, 1, 'giris', 2, 300.00, NULL, '2026-11-25 09:30:00', 'Sipariş #12 mal kabul', NULL, NULL, 12),
(1226, 53, 1, 'satis', 1, NULL, NULL, '2026-11-25 10:04:00', NULL, NULL, 585, NULL),
(1227, 28, 2, 'satis', 2, NULL, NULL, '2026-11-25 12:32:00', NULL, NULL, 586, NULL),
(1228, 123, 1, 'satis', 1, NULL, NULL, '2026-11-25 14:42:00', NULL, NULL, 587, NULL),
(1229, 62, 1, 'satis', 1, NULL, NULL, '2026-11-25 14:42:00', NULL, NULL, 587, NULL),
(1230, 119, 2, 'iade', 1, NULL, NULL, '2026-11-25 15:44:00', 'Müşteri iadesi', NULL, 558, NULL),
(1231, 123, 2, 'satis', 1, NULL, NULL, '2026-11-25 16:37:00', NULL, NULL, 588, NULL),
(1232, 80, 1, 'satis', 1, NULL, NULL, '2026-11-25 18:38:00', NULL, NULL, 589, NULL),
(1233, 83, 1, 'satis', 1, NULL, NULL, '2026-11-26 10:46:00', NULL, NULL, 590, NULL),
(1234, 21, 2, 'satis', 1, NULL, NULL, '2026-11-26 12:24:00', NULL, NULL, 591, NULL),
(1235, 42, 2, 'satis', 1, NULL, NULL, '2026-11-26 12:24:00', NULL, NULL, 591, NULL),
(1236, 54, 2, 'satis', 2, NULL, NULL, '2026-11-26 12:24:00', NULL, NULL, 591, NULL),
(1237, 79, 2, 'satis', 1, NULL, NULL, '2026-11-26 13:21:00', NULL, NULL, 592, NULL),
(1238, 20, 2, 'satis', 2, NULL, NULL, '2026-11-26 13:21:00', NULL, NULL, 592, NULL),
(1239, 86, 1, 'satis', 2, NULL, NULL, '2026-11-26 16:28:00', NULL, NULL, 593, NULL),
(1240, 107, 1, 'satis', 1, NULL, NULL, '2026-11-26 16:28:00', NULL, NULL, 593, NULL),
(1241, 41, 2, 'satis', 1, NULL, NULL, '2026-11-26 16:48:00', NULL, NULL, 594, NULL),
(1242, 113, 2, 'fire', 1, 290.00, 'rafta_kirildi', '2026-11-26 18:10:00', 'Rafta kırıldı', '2026-11-27 10:05:00', NULL, NULL),
(1243, 79, 2, 'satis', 1, NULL, NULL, '2026-11-26 19:49:00', NULL, NULL, 595, NULL),
(1244, 99, 1, 'satis', 2, NULL, NULL, '2026-11-27 11:54:00', NULL, NULL, 596, NULL),
(1245, 85, 1, 'satis', 2, NULL, NULL, '2026-11-27 11:54:00', NULL, NULL, 596, NULL),
(1246, 92, 2, 'satis', 2, NULL, NULL, '2026-11-27 12:48:00', NULL, NULL, 597, NULL),
(1247, 54, 1, 'satis', 1, NULL, NULL, '2026-11-27 15:31:00', NULL, NULL, 598, NULL),
(1248, 50, 1, 'satis', 1, NULL, NULL, '2026-11-27 16:45:00', NULL, NULL, 599, NULL),
(1249, 97, 2, 'iade', 1, NULL, NULL, '2026-11-27 17:25:00', 'Müşteri iadesi', NULL, 508, NULL),
(1250, 111, 1, 'satis', 2, NULL, NULL, '2026-11-27 18:52:00', NULL, NULL, 600, NULL),
(1251, 22, 1, 'takim_bozma', 1, 290.00, NULL, '2026-11-28 15:30:31', 'Takım bozuldu. 2 tabak 1 bardak kırık', NULL, NULL, NULL),
(1252, 22, 1, 'fire', 4, 24.17, 'takim_bozma', '2026-11-28 15:30:31', 'Takımdan 4 parça fire. 2 tabak 1 bardak kırık', NULL, NULL, NULL),
(1253, 153, 1, 'giris', 1, 193.36, NULL, '2026-11-28 15:30:31', 'Takım bozmadan (ürün #22)', NULL, NULL, NULL);

--
-- Tetikleyiciler `stok_hareketleri`
--
DROP TRIGGER IF EXISTS `trg_sh_birim_maliyet`;
DELIMITER $$
CREATE TRIGGER `trg_sh_birim_maliyet` BEFORE INSERT ON `stok_hareketleri` FOR EACH ROW BEGIN
  IF NEW.birim_maliyet IS NULL AND NEW.tur IN ('giris','fire','takim_bozma') THEN
    SET NEW.birim_maliyet = (SELECT alis_fiyati FROM urunler WHERE id = NEW.urun_id);
  END IF;
  IF NEW.tur = 'fire' AND NEW.fire_nedeni IS NULL THEN
    SET NEW.fire_nedeni = 'diger';
  END IF;
END
$$
DELIMITER ;

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `urunler`
--

DROP TABLE IF EXISTS `urunler`;
CREATE TABLE IF NOT EXISTS `urunler` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `barkod` varchar(32) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `marka_id` int UNSIGNED NOT NULL,
  `kategori_id` int UNSIGNED NOT NULL,
  `urun_adi` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL,
  `varyant` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci DEFAULT NULL,
  `paket_adedi` int UNSIGNED NOT NULL DEFAULT '1',
  `alis_fiyati` decimal(10,2) NOT NULL DEFAULT '0.00',
  `satis_fiyati` decimal(10,2) NOT NULL DEFAULT '0.00',
  `stok_miktari` int NOT NULL DEFAULT '0',
  `kritik_stok_seviyesi` int UNSIGNED NOT NULL DEFAULT '2',
  `hedef_stok` int UNSIGNED NOT NULL DEFAULT '0',
  `aktif` tinyint(1) NOT NULL DEFAULT '1',
  `fiyat_onay_bekliyor` tinyint(1) NOT NULL DEFAULT '0',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_barkod` (`barkod`),
  KEY `ix_urun_kategori` (`kategori_id`),
  KEY `ix_urun_marka` (`marka_id`)
) ENGINE=InnoDB AUTO_INCREMENT=154 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `urunler`
--

INSERT INTO `urunler` (`id`, `barkod`, `marka_id`, `kategori_id`, `urun_adi`, `varyant`, `paket_adedi`, `alis_fiyati`, `satis_fiyati`, `stok_miktari`, `kritik_stok_seviyesi`, `hedef_stok`, `aktif`) VALUES
(1, '8693357592407', 43, 1, 'Scala Su Bardağı', '330 cc', 3, 100.00, 150.00, 10, 5, 10, 1),
(2, '8693357592285', 43, 1, 'Echo Su Bardağı', '260 cc', 3, 100.00, 150.00, 11, 5, 12, 1),
(3, '8693357596399', 43, 1, 'Echo Meşrubat Bardağı', '350 cc', 3, 125.00, 175.00, 4, 5, 12, 1),
(4, '8693357592094', 43, 1, 'Rain su bardağı', '250 cc', 3, 85.00, 135.00, 6, 5, 10, 1),
(5, '8693357154131', 43, 1, 'Toros klasik su bardağı', '200 cc', 6, 125.00, 175.00, 7, 5, 10, 1),
(6, '8698268824630', 12, 1, 'Kahve yanı bardağı', '100 cc', 6, 125.00, 175.00, 6, 5, 10, 1),
(7, '8698268823534', 12, 1, 'Kupa seti', '150 cc', 2, 125.00, 175.00, 6, 5, 10, 1),
(8, '8698268822575', 12, 1, 'Tombik çay bardağı', '170 cc', 6, 200.00, 250.00, 2, 3, 6, 1),
(9, '8693357423817', 43, 1, 'Linka kahve yanı bardağı', '52 cc', 6, 150.00, 200.00, 0, 3, 6, 1),
(10, '8693357472822', 43, 1, 'Ölçü bardağı', '200 cc', 3, 150.00, 200.00, 7, 3, 10, 1),
(11, '8693357255340', 43, 1, 'Kristal çay bardağı', '150 cc', 6, 300.00, 400.00, 6, 3, 10, 1),
(12, '8693357586284', 43, 1, 'Elysia çay bardağı', '170 cc', 6, 300.00, 400.00, 7, 3, 10, 1),
(13, '8693357646117', 43, 1, 'Buket çay bardağı', '140 cc', 6, 300.00, 400.00, 8, 3, 10, 1),
(14, '8680530434821', 44, 1, 'Lüster çay takımı', '6 kişilik', 12, 350.00, 500.00, 3, 3, 6, 1),
(15, '8693357543881', 43, 1, 'Vefa İnce Belli çay bardağı', '130 cc', 6, 100.00, 150.00, 10, 5, 10, 1),
(16, '6933890382359', 21, 1, 'Cam Bardak', '250 cc', 6, 150.00, 210.00, 6, 3, 6, 1),
(17, '8681145149445', 1, 1, 'Kulplu Bardak', '300 cc', 1, 50.00, 100.00, 22, 5, 25, 1),
(18, '8699038108943', 28, 1, 'Borosilikat kupa', '350 cc', 3, 130.00, 180.00, 7, 5, 10, 1),
(19, 'IC-0001', 44, 1, 'Tekli kupa', NULL, 1, 30.00, 50.00, 7, 5, 20, 1),
(20, 'IC-0002', 26, 1, 'Tekli kupa', NULL, 1, 60.00, 100.00, 6, 5, 20, 1),
(21, 'IC-0003', 46, 1, 'Tekli kupa', NULL, 1, 40.00, 85.00, 13, 5, 18, 1),
(22, '8693357627055', 43, 1, 'Misis Çay Takımı', '6 kişilik', 12, 290.00, 470.00, 4, 2, 5, 1),
(23, '6933890391788', 32, 1, 'Kupa Çay Seti', '170 cc', 6, 250.00, 390.00, 3, 2, 5, 1),
(24, '6933890358521', 32, 1, 'Cam Çay Seti', '6 kişilik', 12, 400.00, 650.00, 0, 1, 3, 1),
(25, '8693357645974', 43, 2, 'Kademeli çay tabağı', NULL, 6, 150.00, 200.00, 11, 3, 11, 1),
(26, '8681149259829', 49, 2, 'Cam salata kasesi', NULL, 1, 120.00, 170.00, 3, 5, 10, 1),
(27, '8694565714490', 14, 2, 'Porselen yemek tabağı', NULL, 6, 500.00, 600.00, 6, 3, 10, 1),
(28, 'IC-0004', 58, 2, 'Plastik çay tabağı', NULL, 6, 100.00, 150.00, 7, 5, 10, 1),
(29, '8693357379886', 43, 2, 'Çay Tabağı', NULL, 6, 120.00, 170.00, 7, 5, 10, 1),
(30, '8698811364170', 55, 2, 'Porselen düz tabak', NULL, 6, 350.00, 500.00, 4, 3, 6, 1),
(31, '8698811364323', 55, 2, 'Çukur yemek tabağı', NULL, 6, 500.00, 700.00, 4, 2, 4, 1),
(32, '8694565726370', 21, 2, 'Çukur yemek tabağı', NULL, 6, 650.00, 900.00, 4, 2, 6, 1),
(33, 'IC-0005', 26, 2, 'Düz beyaz tabak', NULL, 6, 400.00, 550.00, 4, 3, 8, 1),
(34, 'IC-0006', 25, 2, 'Düz beyaz tabak', NULL, 6, 500.00, 650.00, 5, 2, 7, 1),
(35, '8694565711767', 14, 2, 'Porselen Yemek Takımı', '6 kişilik', 24, 1700.00, 2050.00, 3, 2, 8, 1),
(36, '8681145114788', 1, 2, 'Purity Yemek Takımı', '6 kişilik', 27, 2500.00, 3000.00, 5, 2, 8, 1),
(37, '8681145125128', 1, 2, 'Diamond Yemek Takımı', '6 kişilik', 29, 2950.00, 3200.00, 3, 2, 8, 1),
(38, '8693357618558', 43, 2, 'Joy Kase', NULL, 4, 150.00, 250.00, 15, 4, 15, 1),
(39, '8693357488830', 43, 2, 'Elysia Kase', '510cc', 2, 250.00, 340.00, 6, 4, 15, 1),
(40, '8694565715749', 13, 2, 'Çorba Kasesi', '14cm', 6, 400.00, 550.00, 8, 4, 10, 1),
(41, '8693357641907', 43, 2, 'Uno Cam Kase', '295cc', 4, 100.00, 230.00, 10, 5, 15, 1),
(42, '8876139454180', 14, 3, 'Borosilikat Oval Kavanoz', '27 cm', 6, 300.00, 400.00, 11, 3, 15, 1),
(43, '8699038114470', 29, 3, 'Dikdörtgen Saklama Kabı', NULL, 5, 100.00, 150.00, 13, 5, 30, 1),
(44, '8691459729004', 61, 3, 'Contalı Saklama Kabı Seti', NULL, 3, 120.00, 170.00, 9, 5, 25, 1),
(45, '8694565715596', 14, 3, 'Cam Kavanoz', '12 Cm', 1, 170.00, 220.00, 8, 3, 25, 1),
(46, '8684180930252', 40, 3, 'Akasya Kapaklı Borosilikat Cam Kavanoz', '950 cc', 1, 280.00, 390.00, 7, 3, 10, 1),
(47, '8684180927634', 40, 3, 'Gri Kapaklı Cam Saklama Kabı', '470cc', 1, 350.00, 400.00, 0, 3, 20, 1),
(48, '8693357506503', 43, 3, 'Snow Box Saklama Kabı', '275 cc', 4, 330.00, 380.00, 6, 3, 10, 1),
(49, '8684212011843', 36, 3, 'Cam saklama kabı', '2620ml', 1, 600.00, 700.00, 5, 2, 10, 1),
(50, '8684212011836', 36, 3, 'Cam saklama kabı', '1380ml', 1, 350.00, 450.00, 5, 3, 10, 1),
(51, '8684212011829', 36, 3, 'Cam saklama kabı', '800ml', 1, 325.00, 375.00, 4, 3, 10, 1),
(52, 'IC-0007', 16, 3, 'Saklama kabı', '3000ml', 1, 50.00, 100.00, 18, 10, 30, 1),
(53, 'IC-0008', 24, 3, 'Saklama kabı', '5000ml', 1, 150.00, 200.00, 8, 5, 10, 1),
(54, 'IC-0009', 15, 3, '3 bölmeli saklama kabı', NULL, 1, 35.00, 70.00, 6, 5, 14, 1),
(55, '8693357192324', 43, 4, 'Kapaklı borcam', 'Kapaklı', 1, 375.00, 475.00, 5, 3, 8, 1),
(56, '8693357424357', 43, 4, 'Yuvarlak borcam', 'Standart', 1, 200.00, 350.00, 6, 3, 8, 1),
(57, '8693357609495', 43, 4, 'Borcam tepsi', 'Kapaksız', 1, 300.00, 400.00, 6, 3, 8, 1),
(58, '8693357192423', 43, 4, 'Yuvarlak borcam', '32cm', 1, 300.00, 350.00, 7, 3, 8, 1),
(59, '8693357192904', 43, 4, 'Desenli yuvarlak borcam', '32cm', 1, 400.00, 500.00, 4, 3, 9, 1),
(60, '8693357149601', 43, 5, 'Rings sürahi', '1700cc', 1, 230.00, 280.00, 7, 3, 8, 1),
(61, '8693357148833', 43, 5, 'Köşem sürahi', '1700cc', 1, 150.00, 200.00, 2, 3, 10, 1),
(62, '8693357338746', 43, 5, 'Azur kapaklı sürahi', '2500cc', 1, 300.00, 350.00, 5, 3, 6, 1),
(63, '8693357449985', 43, 5, 'City kapaklı sürahi', '1000cc', 1, 250.00, 300.00, 6, 3, 6, 1),
(64, '6933890382045', 21, 5, 'Cam sürahi', '1300cc', 1, 200.00, 250.00, 4, 3, 7, 1),
(65, '6933890396295', 32, 5, 'Cam sürahi', '1600cc', 1, 290.00, 340.00, 4, 3, 6, 1),
(66, '8680510036823', 17, 6, 'French press', NULL, 1, 100.00, 150.00, 15, 5, 15, 1),
(67, '8698322012638', 52, 6, 'Cam Cezve', NULL, 1, 65.00, 110.00, 13, 5, 15, 1),
(68, '8693115079119', 14, 6, 'Çelik Termos', NULL, 1, 800.00, 1000.00, 6, 2, 6, 1),
(69, '8681469801296', 4, 6, 'Çaydanlık', NULL, 1, 250.00, 350.00, 1, 3, 8, 1),
(70, '8699349300081', 53, 6, 'Çaydanlık', NULL, 1, 350.00, 600.00, 3, 3, 6, 1),
(71, '8697901105952', 60, 6, 'Çelik cezve', NULL, 1, 60.00, 120.00, 9, 5, 15, 1),
(72, '8693807252363', 51, 6, 'Elektrikli cezve', NULL, 1, 300.00, 350.00, 3, 3, 6, 1),
(73, 'IC-0010', 27, 6, 'Kettle', NULL, 1, 460.00, 560.00, 6, 3, 10, 1),
(74, 'IC-0011', 30, 7, 'Bulaşık Sepeti', NULL, 1, 280.00, 330.00, 6, 3, 6, 1),
(75, 'IC-0012', 39, 7, '2 katlı bulaşık sepeti', NULL, 1, 400.00, 500.00, 4, 3, 5, 1),
(76, 'IC-0013', 47, 7, 'Leğen', '2.5lt', 1, 25.00, 40.00, 6, 5, 10, 1),
(77, 'IC-0014', 30, 7, 'Kulplu badya', '1.5lt', 1, 60.00, 100.00, 7, 5, 20, 1),
(78, 'IC-0015', 56, 7, 'Badya', '1lt', 1, 35.00, 55.00, 6, 5, 20, 1),
(79, 'IC-0016', 45, 7, 'Katlanır Badya', '5.25lt', 1, 75.00, 125.00, 6, 5, 10, 1),
(80, 'IC-0017', 19, 8, 'Yemek çatalı', NULL, 6, 60.00, 100.00, 19, 10, 30, 1),
(81, 'IC-0018', 35, 8, 'Yemek çatalı', NULL, 6, 200.00, 250.00, 20, 10, 25, 1),
(82, 'IC-0019', 19, 8, 'Yemek kaşığı', NULL, 6, 60.00, 100.00, 29, 10, 30, 1),
(83, 'IC-0020', 38, 8, 'Tatlı çatalı', NULL, 6, 60.00, 100.00, 22, 10, 25, 1),
(84, 'IC-0021', 35, 8, 'Yemek kaşığı', NULL, 6, 150.00, 200.00, 18, 10, 20, 1),
(85, '8697681211089', 59, 8, 'Tatlı kaşığı', NULL, 6, 85.00, 135.00, 7, 5, 11, 1),
(86, '8697681211058', 59, 8, 'Yemek kaşığı', NULL, 6, 100.00, 150.00, 5, 5, 21, 1),
(87, '8697681211065', 59, 8, 'Yemek çatalı', NULL, 6, 100.00, 150.00, 12, 5, 12, 1),
(88, '4400000007638', 59, 8, 'Yemek bıçağı', NULL, 3, 200.00, 260.00, 6, 5, 20, 1),
(89, '8697681211485', 59, 8, 'Dondurma kaşığı', NULL, 6, 100.00, 150.00, 4, 5, 10, 1),
(90, '4400000007560', 59, 8, '30 parça gümüş set', NULL, 30, 1000.00, 1400.00, 4, 2, 4, 1),
(91, '2200007573004', 7, 8, 'Tatlı kaşığı', NULL, 6, 80.00, 130.00, 4, 5, 10, 1),
(92, '8684089204607', 31, 9, 'Silikon Kepçe', NULL, 1, 85.00, 150.00, 20, 10, 25, 1),
(93, '8682852306354', 3, 9, 'Saplı hazneli rende', NULL, 1, 25.00, 40.00, 8, 5, 8, 1),
(94, 'IC-0022', 2, 9, 'Soyacak', NULL, 1, 55.00, 90.00, 6, 5, 10, 1),
(95, '6985315182273', 18, 9, 'Metal Rende', NULL, 1, 100.00, 200.00, 6, 5, 15, 1),
(96, '8680510056210', 59, 9, 'Küçük rende', NULL, 1, 40.00, 70.00, 17, 5, 17, 1),
(97, '6921064301053', 5, 9, 'Büyük Boy Kevgir', '16cm', 1, 50.00, 80.00, 8, 5, 20, 1),
(98, '6921064301046', 5, 9, 'Orta Boy Kevgir', '14cm', 1, 40.00, 70.00, 8, 5, 25, 1),
(99, '8684089216365', 31, 9, 'Çırpıcı', '35cm', 1, 30.00, 50.00, 8, 5, 30, 1),
(100, '8697635574499', 25, 9, 'Kesme Tahtası', NULL, 1, 65.00, 110.00, 9, 5, 25, 1),
(101, 'IC-0023', 11, 9, 'El rondosu', NULL, 1, 200.00, 250.00, 2, 3, 10, 1),
(102, 'IC-0024', 57, 9, 'El rondosu', NULL, 1, 250.00, 300.00, 5, 3, 10, 1),
(103, 'IC-0025', 50, 10, 'Fırın Eldiveni', NULL, 1, 85.00, 135.00, 5, 5, 10, 1),
(104, 'IC-0026', 41, 10, 'Mutfak önlüğü', NULL, 1, 70.00, 120.00, 6, 5, 25, 1),
(105, 'IC-0027', 10, 10, 'Mutfak önlüğü', NULL, 1, 150.00, 200.00, 11, 3, 20, 1),
(106, 'IC-0028', 34, 10, 'Mutfak bezi', NULL, 1, 65.00, 110.00, 5, 5, 20, 1),
(107, 'IC-0029', 9, 10, 'Mutfak Bezi', NULL, 1, 140.00, 190.00, 10, 5, 15, 1),
(108, '8693357537316', 43, 11, 'Madlen servis tabağı', NULL, 1, 250.00, 350.00, 9, 3, 15, 1),
(109, '8693357609624', 43, 11, 'Elegant servis tabağı', NULL, 1, 350.00, 450.00, 12, 3, 16, 1),
(110, '8693357179325', 43, 11, 'Ayaklı Cam Servis Tabağı', '32 cm', 1, 390.00, 490.00, 6, 3, 6, 1),
(111, '8693357153950', 43, 11, 'Oval Servis Tabağı', '29x22cm', 1, 65.00, 110.00, 4, 5, 12, 1),
(112, '8699885932838', 8, 11, 'Kuş Desenli Tepsi', '32x23 cm', 1, 175.00, 225.00, 16, 3, 30, 1),
(113, '8694565712434', 14, 11, 'Metal Tepsi', '35 cm', 1, 290.00, 340.00, 16, 3, 30, 1),
(114, '8963333029556', 14, 11, 'Cam Sosluk', '250 ml', 2, 400.00, 500.00, 12, 3, 30, 1),
(115, '8689878525482', 14, 11, 'Porselen Çerezlik', '10 cm', 6, 250.00, 300.00, 6, 4, 9, 1),
(116, '8693357460034', 43, 11, 'Oval Çerezlik', '15x10cm', 3, 160.00, 210.00, 2, 4, 9, 1),
(117, '8680510057484', 17, 11, 'Metal Tuzluk', NULL, 2, 150.00, 200.00, 8, 3, 16, 1),
(118, '8694565715350', 14, 11, 'Cam Tuzluk-Biberlik', NULL, 2, 180.00, 230.00, 8, 3, 8, 1),
(119, '8693357192584', 43, 4, 'Kare Borcam Fırın Tepsisi', '1950 cc', 1, 250.00, 300.00, 7, 3, 6, 1),
(120, '8693357532588', 43, 4, 'Borcam Fırın Tepsisi', '2850 cc', 1, 340.00, 390.00, 4, 3, 6, 1),
(121, '8693357349407', 43, 4, 'Borcam Cam Fırın Kasesi', '21.5 cm', 1, 195.00, 245.00, 6, 3, 6, 1),
(122, '8694565712281', 14, 4, 'Kelepçeli Kek Kalıbı', '20 cm', 1, 380.00, 480.00, 7, 3, 9, 1),
(123, '8684712691057', 21, 4, 'Granit Keskin Döküm Kek Kalıbı', '26 cm', 1, 360.00, 460.00, 7, 3, 15, 1),
(124, '8697713192539', 20, 4, 'Metal Pizza Tepsisi', '34 cm', 1, 200.00, 250.00, 14, 3, 20, 1),
(125, '8697408413543', 54, 12, 'Granit Kısa Tencere', '20 cm', 1, 700.00, 850.00, 13, 2, 15, 1),
(126, '8697408413529', 54, 12, 'Granit Kısa Tencere', '22 cm', 1, 750.00, 1000.00, 4, 2, 8, 1),
(127, '8680672034842', 42, 12, 'Derin Granit Tencere', '20 cm', 1, 1000.00, 1200.00, 3, 2, 5, 1),
(128, '8680672020395', 42, 12, 'Kısa Granit Tencere', '24 cm', 1, 800.00, 1000.00, 7, 2, 7, 1),
(129, '8680672014486', 42, 12, 'Mini çelik tencere', '12x8 cm', 1, 450.00, 620.00, 13, 2, 15, 1),
(130, '8697449797909', 42, 12, 'Mini çelik tencere', '16x5 cm', 1, 600.00, 840.00, 4, 2, 5, 1),
(131, '8680672045237', 42, 12, 'Derin çelik tencere', '20x10 cm', 1, 950.00, 1170.00, 3, 2, 4, 1),
(132, '8697418720273', 33, 12, 'Kısa teflon tencere', '22 cm', 1, 850.00, 1100.00, 4, 2, 4, 1),
(133, '8697418720297', 33, 12, 'Kısa teflon tencere', '26 cm', 1, 700.00, 950.00, 5, 2, 6, 1),
(134, '8682798400037', 37, 13, 'Natura tava', '18 cm', 1, 410.00, 560.00, 16, 3, 15, 1),
(135, '8682798400044', 37, 13, 'Natura tava', '20 cm', 1, 450.00, 600.00, 11, 3, 15, 1),
(136, '8698322010733', 22, 13, 'Granit tava', '28 cm', 1, 500.00, 660.00, 9, 2, 15, 1),
(137, '8698322010740', 22, 13, 'Granit tava', '32 cm', 1, 700.00, 860.00, 9, 2, 10, 1),
(138, '8697418720402', 33, 13, 'Teflon tava', '20 cm', 1, 400.00, 570.00, 7, 3, 10, 1),
(139, '8680672003077', 42, 13, 'Metal hamsi tava', '28x4 cm', 1, 1000.00, 1400.00, 3, 2, 5, 1),
(140, '8697455021289', 6, 13, 'Teflon krep tavası', '24 cm', 1, 1300.00, 1600.00, 4, 2, 5, 1),
(141, '8698322012485', 48, 13, 'Metal krep tavası', '18 cm', 1, 300.00, 460.00, 5, 3, 5, 1),
(142, '8684712693334', 48, 13, 'Metal sahan', '22 cm', 1, 250.00, 375.00, 8, 3, 12, 1),
(143, '8698322010719', 22, 13, 'Granit sahan', '22 cm', 1, 350.00, 480.00, 9, 3, 10, 1),
(144, '8682798400006', 37, 13, 'Natura sahan', '18 cm', 1, 450.00, 610.00, 4, 2, 8, 1),
(145, '8697635576912', 25, 14, 'Kahve takımı', '6 kişilik', 12, 400.00, 500.00, 6, 3, 6, 1),
(146, '8694565711598', 14, 14, 'Kahve takımı', '2 kişilik', 4, 250.00, 350.00, 4, 3, 13, 1),
(147, 'IC-0030', 23, 14, 'Kahve Takımı', '6 kişilik', 12, 450.00, 600.00, 4, 3, 6, 1),
(148, '8681145152865', 1, 14, 'Porselen Kahve Seti', '6 kişilik', 12, 600.00, 800.00, 5, 3, 8, 1),
(149, '8684180936520', 40, 14, 'Çiçekli Kahve Seti', '2 kişilik', 4, 300.00, 450.00, 8, 5, 16, 1),
(150, '8694565698936', 14, 14, 'Porselen Fincan Takımı', '6 kişilik', 12, 600.00, 700.00, 4, 2, 6, 1),
(151, '8691850200249', 26, 14, 'Topkapı Fincan Takımı', '6 kişilik', 12, 550.00, 650.00, 3, 2, 6, 1),
(152, '8697635571580', 25, 14, 'Beyaz Fincan Takımı', '2 kişilik', 4, 350.00, 470.00, 11, 4, 20, 1),
(153, 'TB-22-8-1795869031', 43, 1, 'Misis Çay Takımı (eksik)', '4 kişilik', 8, 193.36, 300.00, 1, 0, 0, 1);

-- --------------------------------------------------------

--
-- Tablo için tablo yapısı `urun_talepleri`
--

DROP TABLE IF EXISTS `urun_talepleri`;
CREATE TABLE IF NOT EXISTS `urun_talepleri` (
  `id` int UNSIGNED NOT NULL AUTO_INCREMENT,
  `musteri_id` int UNSIGNED NOT NULL,
  `urun_id` int UNSIGNED NOT NULL,
  `kullanici_id` int UNSIGNED NOT NULL,
  `adet` int UNSIGNED NOT NULL DEFAULT '1',
  `talep_tarihi` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `durum` enum('bekliyor','bildirildi','tamamlandi','iptal') CHARACTER SET utf8mb4 COLLATE utf8mb4_turkish_ci NOT NULL DEFAULT 'bekliyor',
  `bildirim_tarihi` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_talep_durum` (`durum`),
  KEY `ix_talep_urun` (`urun_id`),
  KEY `fk_talep_musteri` (`musteri_id`),
  KEY `fk_talep_kullanici` (`kullanici_id`)
) ENGINE=InnoDB AUTO_INCREMENT=27 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_turkish_ci;

--
-- Tablo döküm verisi `urun_talepleri`
--

INSERT INTO `urun_talepleri` (`id`, `musteri_id`, `urun_id`, `kullanici_id`, `adet`, `talep_tarihi`, `durum`, `bildirim_tarihi`) VALUES
(1, 5, 90, 2, 3, '2026-09-12 15:59:00', 'tamamlandi', '2026-09-17 11:30:00'),
(2, 9, 26, 2, 1, '2026-09-16 15:40:00', 'tamamlandi', '2026-09-17 11:30:00'),
(3, 3, 26, 2, 1, '2026-09-16 17:25:00', 'tamamlandi', '2026-09-17 11:30:00'),
(4, 11, 14, 2, 3, '2026-09-20 15:54:00', 'tamamlandi', '2026-09-24 11:30:00'),
(5, 14, 14, 2, 3, '2026-09-21 17:14:00', 'tamamlandi', '2026-09-24 11:30:00'),
(6, 4, 63, 2, 1, '2026-09-25 16:20:00', 'tamamlandi', '2026-10-03 11:30:00'),
(7, 2, 63, 2, 1, '2026-09-28 15:21:00', 'tamamlandi', '2026-10-03 11:30:00'),
(8, 14, 23, 2, 1, '2026-10-02 15:24:00', 'tamamlandi', '2026-10-08 11:30:00'),
(9, 4, 23, 2, 1, '2026-10-03 17:23:00', 'iptal', '2026-10-08 11:30:00'),
(10, 8, 23, 1, 2, '2026-10-04 15:35:00', 'tamamlandi', '2026-10-08 11:30:00'),
(11, 15, 23, 2, 2, '2026-10-06 15:54:00', 'tamamlandi', '2026-10-08 11:30:00'),
(12, 9, 23, 2, 1, '2026-10-14 16:16:00', 'iptal', '2026-10-17 11:30:00'),
(13, 5, 23, 2, 1, '2026-10-16 18:52:00', 'tamamlandi', '2026-10-17 11:30:00'),
(14, 1, 70, 2, 1, '2026-10-21 18:50:00', 'tamamlandi', '2026-10-22 11:30:00'),
(15, 3, 27, 1, 3, '2026-10-29 17:57:00', 'tamamlandi', '2026-11-06 11:30:00'),
(16, 12, 27, 1, 3, '2026-11-01 18:14:00', 'tamamlandi', '2026-11-06 11:30:00'),
(17, 10, 60, 2, 2, '2026-11-11 17:20:00', 'bildirildi', '2026-11-14 11:30:00'),
(18, 10, 65, 1, 1, '2026-11-12 17:07:00', 'tamamlandi', '2026-11-14 11:30:00'),
(19, 13, 65, 1, 1, '2026-11-13 15:10:00', 'bildirildi', '2026-11-14 11:30:00'),
(20, 6, 9, 2, 1, '2026-11-15 15:14:00', 'bekliyor', NULL),
(21, 11, 24, 2, 1, '2026-11-17 18:04:00', 'bekliyor', NULL),
(22, 13, 24, 2, 1, '2026-11-19 18:39:00', 'bekliyor', NULL),
(23, 2, 25, 2, 4, '2026-11-22 16:40:00', 'bildirildi', '2026-11-25 11:30:00'),
(24, 5, 47, 2, 2, '2026-11-25 17:57:00', 'bekliyor', NULL),
(25, 12, 9, 2, 2, '2026-11-26 18:06:00', 'bekliyor', NULL),
(26, 7, 47, 2, 2, '2026-11-27 18:53:00', 'bekliyor', NULL);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_bekleyen_talepler`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_bekleyen_talepler`;
CREATE TABLE IF NOT EXISTS `v_bekleyen_talepler` (
`ad_soyad` varchar(100)
,`adet` int unsigned
,`durum` enum('bekliyor','bildirildi','tamamlandi','iptal')
,`id` int unsigned
,`stok_miktari` int
,`talep_tarihi` datetime
,`telefon` varchar(20)
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_bugun_fiyati_degisenler`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_bugun_fiyati_degisenler`;
CREATE TABLE IF NOT EXISTS `v_bugun_fiyati_degisenler` (
`barkod` varchar(32)
,`eski_fiyat` decimal(10,2)
,`etiket_degisti` tinyint(1)
,`id` int unsigned
,`marka` varchar(100)
,`tarih` datetime
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
,`yeni_fiyat` decimal(10,2)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_eksik_teslimatlar`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_eksik_teslimatlar`;
CREATE TABLE IF NOT EXISTS `v_eksik_teslimatlar` (
`eksik_adet` bigint unsigned
,`gelen_adet` int unsigned
,`siparis_adet` int unsigned
,`siparis_id` int unsigned
,`teslim_tarihi` datetime
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_fire_raporu`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_fire_raporu`;
CREATE TABLE IF NOT EXISTS `v_fire_raporu` (
`aciklama` varchar(255)
,`birim_maliyet` decimal(10,2)
,`fire_nedeni` enum('rafta_kirildi','kusurlu_iade','nakliye_hasari','takim_bozma','diger')
,`geri_alinabilir` int
,`id` int unsigned
,`iptal_tarihi` datetime
,`kategori` varchar(100)
,`kaydeden` varchar(100)
,`kayip_tl` decimal(20,2)
,`marka` varchar(100)
,`miktar` int unsigned
,`tarih` datetime
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_geciken_siparisler`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_geciken_siparisler`;
CREATE TABLE IF NOT EXISTS `v_geciken_siparisler` (
`gecen_gun` int
,`id` int unsigned
,`verilme_tarihi` datetime
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_gunluk_ciro`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_gunluk_ciro`;
CREATE TABLE IF NOT EXISTS `v_gunluk_ciro` (
`brut_ciro` decimal(32,2)
,`fire_kaybi` decimal(42,2)
,`gun` date
,`iade_tutari` decimal(42,2)
,`kart` decimal(32,2)
,`nakit` decimal(32,2)
,`net_ciro` decimal(43,2)
,`net_kar` decimal(65,2)
,`satis_sayisi` decimal(41,0)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_iade_tutarlari`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_iade_tutarlari`;
CREATE TABLE IF NOT EXISTS `v_iade_tutarlari` (
`hareket_id` int unsigned
,`kar` decimal(21,2)
,`miktar` int unsigned
,`satis_id` int unsigned
,`tarih` datetime
,`tutar` decimal(20,2)
,`urun_id` int unsigned
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_kategori_karlilik`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_kategori_karlilik`;
CREATE TABLE IF NOT EXISTS `v_kategori_karlilik` (
`fire_kaybi` decimal(64,2)
,`kar_marji_yuzde` decimal(61,1)
,`kategori` varchar(100)
,`net_ciro` decimal(65,2)
,`net_kar` decimal(65,2)
,`satilan_adet` decimal(54,0)
,`stoktaki_sermaye` decimal(42,2)
,`urun_sayisi` bigint
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_kritik_stok`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_kritik_stok`;
CREATE TABLE IF NOT EXISTS `v_kritik_stok` (
`barkod` varchar(32)
,`hedef_stok` int unsigned
,`id` int unsigned
,`kategori` varchar(100)
,`kritik_stok_seviyesi` int unsigned
,`marka` varchar(100)
,`onerilen_siparis` decimal(44,0)
,`stok_miktari` int
,`urun_adi` varchar(150)
,`varyant` varchar(100)
,`yoldaki_adet` decimal(43,0)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_saat_yogunlugu`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_saat_yogunlugu`;
CREATE TABLE IF NOT EXISTS `v_saat_yogunlugu` (
`ciro` decimal(32,2)
,`gun` varchar(9)
,`gun_no` int
,`saat` int
,`satis_sayisi` bigint
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_urun_performans`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_urun_performans`;
CREATE TABLE IF NOT EXISTS `v_urun_performans` (
`aktif` tinyint(1)
,`alis_fiyati` decimal(10,2)
,`barkod` varchar(32)
,`brut_ciro` decimal(42,2)
,`fire_kaybi` decimal(42,2)
,`iade_tutari` decimal(42,2)
,`kategori` varchar(100)
,`marka` varchar(100)
,`net_ciro` decimal(43,2)
,`net_kar` decimal(45,2)
,`satis_fiyati` decimal(10,2)
,`son_30_gun_satilan` decimal(31,0)
,`son_satis_tarihi` datetime
,`son_satistan_beri_gun` int
,`stok_miktari` int
,`stoktaki_sermaye` decimal(20,2)
,`toplam_satilan` decimal(32,0)
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı durumu `v_yavas_satanlar`
-- (Asıl görünüm için aşağıya bakın)
--
DROP VIEW IF EXISTS `v_yavas_satanlar`;
CREATE TABLE IF NOT EXISTS `v_yavas_satanlar` (
`barkod` varchar(32)
,`durum` varchar(19)
,`kategori` varchar(100)
,`marka` varchar(100)
,`satis_fiyati` decimal(10,2)
,`son_satis_tarihi` datetime
,`son_satistan_beri_gun` int
,`stok_miktari` int
,`stoktaki_sermaye` decimal(20,2)
,`toplam_satilan` decimal(32,0)
,`urun_adi` varchar(150)
,`urun_id` int unsigned
,`varyant` varchar(100)
);

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_bekleyen_talepler`
--
DROP TABLE IF EXISTS `v_bekleyen_talepler`;

DROP VIEW IF EXISTS `v_bekleyen_talepler`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_bekleyen_talepler`  AS SELECT `t`.`id` AS `id`, `t`.`talep_tarihi` AS `talep_tarihi`, `t`.`adet` AS `adet`, `t`.`durum` AS `durum`, `mu`.`ad_soyad` AS `ad_soyad`, `mu`.`telefon` AS `telefon`, `u`.`id` AS `urun_id`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `u`.`stok_miktari` AS `stok_miktari` FROM ((`urun_talepleri` `t` join `musteriler` `mu` on((`mu`.`id` = `t`.`musteri_id`))) join `urunler` `u` on((`u`.`id` = `t`.`urun_id`))) WHERE (`t`.`durum` in ('bekliyor','bildirildi')) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_bugun_fiyati_degisenler`
--
DROP TABLE IF EXISTS `v_bugun_fiyati_degisenler`;

DROP VIEW IF EXISTS `v_bugun_fiyati_degisenler`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_bugun_fiyati_degisenler`  AS SELECT `f`.`id` AS `id`, `f`.`tarih` AS `tarih`, `u`.`id` AS `urun_id`, `u`.`barkod` AS `barkod`, `m`.`ad` AS `marka`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `f`.`eski_fiyat` AS `eski_fiyat`, `f`.`yeni_fiyat` AS `yeni_fiyat`, `f`.`etiket_degisti` AS `etiket_degisti` FROM ((`fiyat_gecmisi` `f` join `urunler` `u` on((`u`.`id` = `f`.`urun_id`))) join `markalar` `m` on((`m`.`id` = `u`.`marka_id`))) WHERE ((`f`.`tarih` >= cast(convert_tz(utc_timestamp(),'+00:00','+03:00') as date)) AND (`f`.`tarih` < (cast(convert_tz(utc_timestamp(),'+00:00','+03:00') as date) + interval 1 day))) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_eksik_teslimatlar`
--
DROP TABLE IF EXISTS `v_eksik_teslimatlar`;

DROP VIEW IF EXISTS `v_eksik_teslimatlar`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_eksik_teslimatlar`  AS SELECT `s`.`id` AS `siparis_id`, `s`.`teslim_tarihi` AS `teslim_tarihi`, `u`.`id` AS `urun_id`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `sd`.`adet` AS `siparis_adet`, `sd`.`gelen_adet` AS `gelen_adet`, (`sd`.`adet` - `sd`.`gelen_adet`) AS `eksik_adet` FROM ((`siparis_detay` `sd` join `siparisler` `s` on((`s`.`id` = `sd`.`siparis_id`))) join `urunler` `u` on((`u`.`id` = `sd`.`urun_id`))) WHERE ((`s`.`durum` = 'teslim_alindi') AND (`sd`.`gelen_adet` < `sd`.`adet`)) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_fire_raporu`
--
DROP TABLE IF EXISTS `v_fire_raporu`;

DROP VIEW IF EXISTS `v_fire_raporu`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_fire_raporu`  AS SELECT `sh`.`id` AS `id`, `sh`.`tarih` AS `tarih`, `u`.`id` AS `urun_id`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `k`.`ad` AS `kategori`, `m`.`ad` AS `marka`, `sh`.`miktar` AS `miktar`, `sh`.`birim_maliyet` AS `birim_maliyet`, (`sh`.`miktar` * `sh`.`birim_maliyet`) AS `kayip_tl`, `sh`.`fire_nedeni` AS `fire_nedeni`, `sh`.`aciklama` AS `aciklama`, `ku`.`ad_soyad` AS `kaydeden`, `sh`.`iptal_tarihi` AS `iptal_tarihi`, ((`sh`.`iptal_tarihi` is null) and (`sh`.`fire_nedeni` <> 'takim_bozma')) AS `geri_alinabilir` FROM ((((`stok_hareketleri` `sh` join `urunler` `u` on((`u`.`id` = `sh`.`urun_id`))) join `kategoriler` `k` on((`k`.`id` = `u`.`kategori_id`))) join `markalar` `m` on((`m`.`id` = `u`.`marka_id`))) join `kullanicilar` `ku` on((`ku`.`id` = `sh`.`kullanici_id`))) WHERE (`sh`.`tur` = 'fire') ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_geciken_siparisler`
--
DROP TABLE IF EXISTS `v_geciken_siparisler`;

DROP VIEW IF EXISTS `v_geciken_siparisler`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_geciken_siparisler`  AS SELECT `s`.`id` AS `id`, `s`.`verilme_tarihi` AS `verilme_tarihi`, (to_days(convert_tz(utc_timestamp(),'+00:00','+03:00')) - to_days(`s`.`verilme_tarihi`)) AS `gecen_gun` FROM `siparisler` AS `s` WHERE ((`s`.`durum` = 'verildi') AND (`s`.`verilme_tarihi` < (convert_tz(utc_timestamp(),'+00:00','+03:00') - interval 5 day))) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_gunluk_ciro`
--
DROP TABLE IF EXISTS `v_gunluk_ciro`;

DROP VIEW IF EXISTS `v_gunluk_ciro`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_gunluk_ciro`  AS SELECT `x`.`gun` AS `gun`, sum(`x`.`satis_sayisi`) AS `satis_sayisi`, sum(`x`.`brut_ciro`) AS `brut_ciro`, sum(`x`.`nakit`) AS `nakit`, sum(`x`.`kart`) AS `kart`, sum(`x`.`iade_tutari`) AS `iade_tutari`, (sum(`x`.`brut_ciro`) - sum(`x`.`iade_tutari`)) AS `net_ciro`, sum(`x`.`fire_kaybi`) AS `fire_kaybi`, ((sum(`x`.`kar`) - sum(`x`.`iade_kar`)) - sum(`x`.`fire_kaybi`)) AS `net_kar` FROM (select cast(`s`.`tarih` as date) AS `gun`,1 AS `satis_sayisi`,`s`.`toplam_tutar` AS `brut_ciro`,(case when (`s`.`odeme_tipi` = 'nakit') then `s`.`toplam_tutar` else 0 end) AS `nakit`,(case when (`s`.`odeme_tipi` = 'kart') then `s`.`toplam_tutar` else 0 end) AS `kart`,(select sum((`d`.`adet` * (`d`.`birim_fiyat` - `d`.`alis_fiyati`))) from `satis_detay` `d` where (`d`.`satis_id` = `s`.`id`)) AS `kar`,0 AS `iade_tutari`,0 AS `iade_kar`,0 AS `fire_kaybi` from `satislar` `s` union all select cast(`i`.`tarih` as date) AS `DATE(i.tarih)`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,`i`.`tutar` AS `tutar`,`i`.`kar` AS `kar`,0 AS `0` from `v_iade_tutarlari` `i` union all select cast(`h`.`tarih` as date) AS `DATE(h.tarih)`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,0 AS `0`,(`h`.`miktar` * `h`.`birim_maliyet`) AS `h.miktar * h.birim_maliyet` from `stok_hareketleri` `h` where ((`h`.`tur` = 'fire') and (`h`.`iptal_tarihi` is null))) AS `x` GROUP BY `x`.`gun` ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_iade_tutarlari`
--
DROP TABLE IF EXISTS `v_iade_tutarlari`;

DROP VIEW IF EXISTS `v_iade_tutarlari`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_iade_tutarlari`  AS SELECT `h`.`id` AS `hareket_id`, `h`.`tarih` AS `tarih`, `h`.`urun_id` AS `urun_id`, `h`.`satis_id` AS `satis_id`, `h`.`miktar` AS `miktar`, (`h`.`miktar` * `d`.`birim_fiyat`) AS `tutar`, (`h`.`miktar` * (`d`.`birim_fiyat` - `d`.`alis_fiyati`)) AS `kar` FROM (`stok_hareketleri` `h` join `satis_detay` `d` on(((`d`.`satis_id` = `h`.`satis_id`) and (`d`.`urun_id` = `h`.`urun_id`)))) WHERE ((`h`.`tur` = 'iade') AND (`h`.`iptal_tarihi` is null)) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_kategori_karlilik`
--
DROP TABLE IF EXISTS `v_kategori_karlilik`;

DROP VIEW IF EXISTS `v_kategori_karlilik`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_kategori_karlilik`  AS SELECT `v_urun_performans`.`kategori` AS `kategori`, count(0) AS `urun_sayisi`, sum(`v_urun_performans`.`toplam_satilan`) AS `satilan_adet`, sum(`v_urun_performans`.`net_ciro`) AS `net_ciro`, sum(`v_urun_performans`.`fire_kaybi`) AS `fire_kaybi`, sum(`v_urun_performans`.`net_kar`) AS `net_kar`, round(((100 * sum(`v_urun_performans`.`net_kar`)) / nullif(sum(`v_urun_performans`.`net_ciro`),0)),1) AS `kar_marji_yuzde`, sum(`v_urun_performans`.`stoktaki_sermaye`) AS `stoktaki_sermaye` FROM `v_urun_performans` GROUP BY `v_urun_performans`.`kategori` ORDER BY `net_kar` DESC ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_kritik_stok`
--
DROP TABLE IF EXISTS `v_kritik_stok`;

DROP VIEW IF EXISTS `v_kritik_stok`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_kritik_stok`  AS SELECT `u`.`id` AS `id`, `u`.`barkod` AS `barkod`, `m`.`ad` AS `marka`, `k`.`ad` AS `kategori`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `u`.`stok_miktari` AS `stok_miktari`, `u`.`kritik_stok_seviyesi` AS `kritik_stok_seviyesi`, `u`.`hedef_stok` AS `hedef_stok`, coalesce(`y`.`yoldaki`,0) AS `yoldaki_adet`, greatest(((cast(`u`.`hedef_stok` as signed) - `u`.`stok_miktari`) - coalesce(`y`.`yoldaki`,0)),0) AS `onerilen_siparis` FROM (((`urunler` `u` join `markalar` `m` on((`m`.`id` = `u`.`marka_id`))) join `kategoriler` `k` on((`k`.`id` = `u`.`kategori_id`))) left join (select `sd`.`urun_id` AS `urun_id`,sum((case when (`s`.`durum` = 'verildi') then (cast(`sd`.`adet` as signed) - `sd`.`gelen_adet`) else `sd`.`adet` end)) AS `yoldaki` from (`siparis_detay` `sd` join `siparisler` `s` on((`s`.`id` = `sd`.`siparis_id`))) where (`s`.`durum` in ('taslak','verildi')) group by `sd`.`urun_id`) `y` on((`y`.`urun_id` = `u`.`id`))) WHERE ((`u`.`aktif` = 1) AND (`u`.`hedef_stok` > 0) AND (`u`.`stok_miktari` <= `u`.`kritik_stok_seviyesi`)) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_saat_yogunlugu`
--
DROP TABLE IF EXISTS `v_saat_yogunlugu`;

DROP VIEW IF EXISTS `v_saat_yogunlugu`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_saat_yogunlugu`  AS SELECT dayofweek(`s`.`tarih`) AS `gun_no`, elt(dayofweek(`s`.`tarih`),'Pazar','Pazartesi','Salı','Çarşamba','Perşembe','Cuma','Cumartesi') AS `gun`, hour(`s`.`tarih`) AS `saat`, count(0) AS `satis_sayisi`, sum(`s`.`toplam_tutar`) AS `ciro` FROM `satislar` AS `s` GROUP BY dayofweek(`s`.`tarih`), hour(`s`.`tarih`) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_urun_performans`
--
DROP TABLE IF EXISTS `v_urun_performans`;

DROP VIEW IF EXISTS `v_urun_performans`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_urun_performans`  AS SELECT `u`.`id` AS `urun_id`, `u`.`barkod` AS `barkod`, `m`.`ad` AS `marka`, `k`.`ad` AS `kategori`, `u`.`urun_adi` AS `urun_adi`, `u`.`varyant` AS `varyant`, `u`.`aktif` AS `aktif`, `u`.`alis_fiyati` AS `alis_fiyati`, `u`.`satis_fiyati` AS `satis_fiyati`, `u`.`stok_miktari` AS `stok_miktari`, (`u`.`stok_miktari` * `u`.`alis_fiyati`) AS `stoktaki_sermaye`, coalesce(`sd`.`adet`,0) AS `toplam_satilan`, coalesce(`sd`.`adet_30`,0) AS `son_30_gun_satilan`, `sd`.`son_satis` AS `son_satis_tarihi`, (to_days(cast(convert_tz(utc_timestamp(),'+00:00','+03:00') as date)) - to_days(`sd`.`son_satis`)) AS `son_satistan_beri_gun`, coalesce(`sd`.`ciro`,0) AS `brut_ciro`, coalesce(`ia`.`tutar`,0) AS `iade_tutari`, (coalesce(`sd`.`ciro`,0) - coalesce(`ia`.`tutar`,0)) AS `net_ciro`, coalesce(`fi`.`kayip`,0) AS `fire_kaybi`, ((coalesce(`sd`.`kar`,0) - coalesce(`ia`.`kar`,0)) - coalesce(`fi`.`kayip`,0)) AS `net_kar` FROM (((((`urunler` `u` join `markalar` `m` on((`m`.`id` = `u`.`marka_id`))) join `kategoriler` `k` on((`k`.`id` = `u`.`kategori_id`))) left join (select `d`.`urun_id` AS `urun_id`,sum(`d`.`adet`) AS `adet`,sum((case when (`s`.`tarih` >= (cast(convert_tz(utc_timestamp(),'+00:00','+03:00') as date) - interval 30 day)) then `d`.`adet` else 0 end)) AS `adet_30`,max(`s`.`tarih`) AS `son_satis`,sum((`d`.`adet` * `d`.`birim_fiyat`)) AS `ciro`,sum((`d`.`adet` * (`d`.`birim_fiyat` - `d`.`alis_fiyati`))) AS `kar` from (`satis_detay` `d` join `satislar` `s` on((`s`.`id` = `d`.`satis_id`))) group by `d`.`urun_id`) `sd` on((`sd`.`urun_id` = `u`.`id`))) left join (select `v_iade_tutarlari`.`urun_id` AS `urun_id`,sum(`v_iade_tutarlari`.`tutar`) AS `tutar`,sum(`v_iade_tutarlari`.`kar`) AS `kar` from `v_iade_tutarlari` group by `v_iade_tutarlari`.`urun_id`) `ia` on((`ia`.`urun_id` = `u`.`id`))) left join (select `stok_hareketleri`.`urun_id` AS `urun_id`,sum((`stok_hareketleri`.`miktar` * `stok_hareketleri`.`birim_maliyet`)) AS `kayip` from `stok_hareketleri` where ((`stok_hareketleri`.`tur` = 'fire') and (`stok_hareketleri`.`iptal_tarihi` is null)) group by `stok_hareketleri`.`urun_id`) `fi` on((`fi`.`urun_id` = `u`.`id`))) ;

-- --------------------------------------------------------

--
-- Görünüm yapısı `v_yavas_satanlar`
--
DROP TABLE IF EXISTS `v_yavas_satanlar`;

DROP VIEW IF EXISTS `v_yavas_satanlar`;
CREATE ALGORITHM=UNDEFINED SQL SECURITY INVOKER VIEW `v_yavas_satanlar`  AS SELECT `v_urun_performans`.`urun_id` AS `urun_id`, `v_urun_performans`.`barkod` AS `barkod`, `v_urun_performans`.`marka` AS `marka`, `v_urun_performans`.`kategori` AS `kategori`, `v_urun_performans`.`urun_adi` AS `urun_adi`, `v_urun_performans`.`varyant` AS `varyant`, `v_urun_performans`.`stok_miktari` AS `stok_miktari`, `v_urun_performans`.`satis_fiyati` AS `satis_fiyati`, `v_urun_performans`.`stoktaki_sermaye` AS `stoktaki_sermaye`, `v_urun_performans`.`toplam_satilan` AS `toplam_satilan`, `v_urun_performans`.`son_satis_tarihi` AS `son_satis_tarihi`, `v_urun_performans`.`son_satistan_beri_gun` AS `son_satistan_beri_gun`, (case when (`v_urun_performans`.`toplam_satilan` = 0) then 'Hiç satılmadı' else '30 gündür satış yok' end) AS `durum` FROM `v_urun_performans` WHERE ((`v_urun_performans`.`aktif` = 1) AND (`v_urun_performans`.`stok_miktari` > 0) AND (`v_urun_performans`.`son_30_gun_satilan` = 0)) ORDER BY `v_urun_performans`.`stoktaki_sermaye` DESC ;

--
-- Dökümü yapılmış tablolar için kısıtlamalar
--

--
-- Tablo kısıtlamaları `fiyat_gecmisi`
--
ALTER TABLE `fiyat_gecmisi`
  ADD CONSTRAINT `fk_fg_kullanici` FOREIGN KEY (`kullanici_id`) REFERENCES `kullanicilar` (`id`),
  ADD CONSTRAINT `fk_fg_urun` FOREIGN KEY (`urun_id`) REFERENCES `urunler` (`id`);

--
-- Tablo kısıtlamaları `satislar`
--
ALTER TABLE `satislar`
  ADD CONSTRAINT `fk_satis_kullanici` FOREIGN KEY (`kullanici_id`) REFERENCES `kullanicilar` (`id`);

--
-- Tablo kısıtlamaları `satis_detay`
--
ALTER TABLE `satis_detay`
  ADD CONSTRAINT `fk_sd_satis` FOREIGN KEY (`satis_id`) REFERENCES `satislar` (`id`) ON DELETE CASCADE,
  ADD CONSTRAINT `fk_sd_urun` FOREIGN KEY (`urun_id`) REFERENCES `urunler` (`id`);

--
-- Tablo kısıtlamaları `siparisler`
--
ALTER TABLE `siparisler`
  ADD CONSTRAINT `fk_siparis_kullanici` FOREIGN KEY (`kullanici_id`) REFERENCES `kullanicilar` (`id`);

--
-- Tablo kısıtlamaları `siparis_detay`
--
ALTER TABLE `siparis_detay`
  ADD CONSTRAINT `fk_spd_siparis` FOREIGN KEY (`siparis_id`) REFERENCES `siparisler` (`id`) ON DELETE CASCADE,
  ADD CONSTRAINT `fk_spd_urun` FOREIGN KEY (`urun_id`) REFERENCES `urunler` (`id`);

--
-- Tablo kısıtlamaları `stok_hareketleri`
--
ALTER TABLE `stok_hareketleri`
  ADD CONSTRAINT `fk_sh_kullanici` FOREIGN KEY (`kullanici_id`) REFERENCES `kullanicilar` (`id`),
  ADD CONSTRAINT `fk_sh_satis` FOREIGN KEY (`satis_id`) REFERENCES `satislar` (`id`),
  ADD CONSTRAINT `fk_sh_siparis` FOREIGN KEY (`siparis_id`) REFERENCES `siparisler` (`id`),
  ADD CONSTRAINT `fk_sh_urun` FOREIGN KEY (`urun_id`) REFERENCES `urunler` (`id`);

--
-- Tablo kısıtlamaları `urunler`
--
ALTER TABLE `urunler`
  ADD CONSTRAINT `fk_urun_kategori` FOREIGN KEY (`kategori_id`) REFERENCES `kategoriler` (`id`) ON UPDATE CASCADE,
  ADD CONSTRAINT `fk_urun_marka` FOREIGN KEY (`marka_id`) REFERENCES `markalar` (`id`) ON UPDATE CASCADE;

--
-- Tablo kısıtlamaları `urun_talepleri`
--
ALTER TABLE `urun_talepleri`
  ADD CONSTRAINT `fk_talep_kullanici` FOREIGN KEY (`kullanici_id`) REFERENCES `kullanicilar` (`id`),
  ADD CONSTRAINT `fk_talep_musteri` FOREIGN KEY (`musteri_id`) REFERENCES `musteriler` (`id`),
  ADD CONSTRAINT `fk_talep_urun` FOREIGN KEY (`urun_id`) REFERENCES `urunler` (`id`);
COMMIT;

/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
