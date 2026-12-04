.pager off
-- Oturum 4 ödevi | Trafik silver tablosu: Ocak'ın backfill'i ve API'nin iki günü
-- Çalıştırma: DuckDB'de .read sql/silver/trafik.sql
-- Dosya kendi başına çalışır: kullandığı görünümü ve tabloyu kendisi tanımlar.
-- Dosya ikinci kez çalıştığında tablo değişmez: satır sayısı, araç toplamı ve snapshot sayısı aynı kalır.
-- Dosya lake.silver.trafik tablosunu silmez; tablo yoksa kurar.
-- Ödevin adımları ödev belgesinde ve oturumlar/04/OKU-BENI.md dosyasının "Ödev" bölümündedir.

-- Adım 1: API yanıtlarının tipli görünümü. veri/api/trafik_1_subat ve veri/api/trafik_2_subat klasörlerinin
-- bütün dosyalarını okur.
CREATE OR REPLACE VIEW trafik_api AS
SELECT r.DATE_TIME::TIMESTAMP AS DATE_TIME,
       r.GEOHASH,
       r.LATITUDE::DOUBLE AS LATITUDE,
       r.LONGITUDE::DOUBLE AS LONGITUDE,
       r.MINIMUM_SPEED::BIGINT AS MINIMUM_SPEED,
       r.MAXIMUM_SPEED::BIGINT AS MAXIMUM_SPEED,
       r.AVERAGE_SPEED::BIGINT AS AVERAGE_SPEED,
       r.NUMBER_OF_VEHICLES::BIGINT AS NUMBER_OF_VEHICLES,
       parse_filename(filename) AS _kaynak_dosya,
       strptime(left(parse_filename(filename), 16), '%Y-%m-%dT%H-%M') AS _cekim_zamani
FROM (SELECT unnest(result.records) AS r, filename
      FROM read_json('veri/api/trafik_1_subat/*.json', filename = true)
      UNION ALL
      SELECT unnest(result.records) AS r, filename
      FROM read_json('veri/api/trafik_2_subat/*.json', filename = true));



-- Adım 2: silver trafik tablosu. Yoksa kurulur.
CREATE TABLE IF NOT EXISTS lake.silver.trafik (
    DATE_TIME TIMESTAMP,
    GEOHASH VARCHAR,
    LATITUDE DOUBLE,
    LONGITUDE DOUBLE,
    MINIMUM_SPEED BIGINT,
    MAXIMUM_SPEED BIGINT,
    AVERAGE_SPEED BIGINT,
    NUMBER_OF_VEHICLES BIGINT,
    _kaynak_dosya VARCHAR,
    _cekim_zamani TIMESTAMP)
PARTITIONED BY (month(DATE_TIME));



-- Adım 3: Ocak'ın backfill'i. lake.bronze.trafik tablosunun Ocak satırları MERGE ile gelir.
MERGE INTO lake.silver.trafik AS h
USING (SELECT * EXCLUDE (_yukleme_zamani),
              _yukleme_zamani AS _cekim_zamani
       FROM lake.bronze.trafik
       WHERE DATE_TIME >= TIMESTAMP '2024-01-01' AND DATE_TIME < TIMESTAMP '2024-02-01') AS k
ON h.DATE_TIME = k.DATE_TIME AND h.GEOHASH = k.GEOHASH
WHEN MATCHED AND k._cekim_zamani > h._cekim_zamani THEN UPDATE BY NAME
WHEN NOT MATCHED THEN INSERT BY NAME;



-- Adım 4: API kayıtları MERGE ile gelir.
MERGE INTO lake.silver.trafik AS h
USING (SELECT * FROM trafik_api
       QUALIFY row_number() OVER (PARTITION BY DATE_TIME, GEOHASH
                                 ORDER BY _cekim_zamani DESC) = 1) AS k
ON h.DATE_TIME = k.DATE_TIME AND h.GEOHASH = k.GEOHASH
WHEN MATCHED AND k._cekim_zamani > h._cekim_zamani THEN UPDATE BY NAME
WHEN NOT MATCHED THEN INSERT BY NAME;


-- Adım 5: kontrol. Güne göre satır ve araç sayısı.
SELECT date(DATE_TIME) AS gun, count(*) AS satir, sum(NUMBER_OF_VEHICLES) AS arac
FROM lake.silver.trafik
WHERE DATE_TIME >= TIMESTAMP '2024-01-01' AND DATE_TIME < TIMESTAMP '2024-02-03'
GROUP BY date(DATE_TIME)
ORDER BY gun;


-- 2 Şubat'ın ilk çekiminde aynı ölçümün yinelendiği kayıtlar: 40 ölçüm.
SELECT DATE_TIME, GEOHASH, _cekim_zamani, count(*) AS tekrar
FROM trafik_api
WHERE _cekim_zamani = TIMESTAMP '2024-02-03 01:10:00'
GROUP BY DATE_TIME, GEOHASH, _cekim_zamani
HAVING count(*) > 1
ORDER BY DATE_TIME, GEOHASH;

-- Yinelenen ölçümlerin bulunduğu sayfalar: her ölçüm iki dosyada birer kez geçer.
WITH yinelenen AS (
    SELECT DATE_TIME, GEOHASH, _cekim_zamani
    FROM trafik_api
    WHERE _cekim_zamani = TIMESTAMP '2024-02-03 01:10:00'
    GROUP BY DATE_TIME, GEOHASH, _cekim_zamani
    HAVING count(*) > 1
)
SELECT t.DATE_TIME, t.GEOHASH, t._cekim_zamani, t._kaynak_dosya
FROM trafik_api AS t
JOIN yinelenen AS y USING (DATE_TIME, GEOHASH, _cekim_zamani)
ORDER BY t.DATE_TIME, t.GEOHASH, t._kaynak_dosya;

