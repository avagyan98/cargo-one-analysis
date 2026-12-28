/* =====================================================================
   06 · CAPACITY & NETWORK — what does the schedule offer?
   ---------------------------------------------------------------------
   Layer    : CLEAN
   Question : Q4  How much capacity (tons, ATK) does each carrier offer,
                  and how big is the gap caused by missing capacity data?
              Q5  How does capacity develop over the 13 weeks?
   ATK      : available tonne-kilometres = capacity tons × distance km
   ===================================================================== */
USE CargoOne;
GO
SET NOCOUNT ON;

-- R6.1 · Capacity by carrier and mode
SELECT f.carrier_iata, c.carrier_name, f.transport_mode,
       COUNT(*)                                                     AS flights,
       CAST(SUM(f.capacity_tons) AS DECIMAL(12,0))                  AS capacity_tons,
       CAST(SUM(f.atk) / 1e6 AS DECIMAL(9,1))                       AS atk_million,
       SUM(CAST(f.capacity_missing AS INT))                         AS flights_capacity_missing
FROM clean.flight_schedule f
JOIN clean.carrier c ON c.carrier_iata = f.carrier_iata
GROUP BY f.carrier_iata, c.carrier_name, f.transport_mode
ORDER BY atk_million DESC;

-- R6.2 · Fleet: average capacity per aircraft type (AIR only) — shows the A330 gap
SELECT TOP 10 aircraft_type,
       COUNT(*)                                          AS flights,
       SUM(CAST(capacity_missing AS INT))                AS capacity_missing,
       CAST(AVG(capacity_tons) AS DECIMAL(6,1))          AS avg_tons_when_known,
       CAST(AVG(distance_km)   AS DECIMAL(8,0))          AS avg_distance_km
FROM clean.flight_schedule
WHERE transport_mode = 'AIR'
GROUP BY aircraft_type
ORDER BY flights DESC;

-- R6.3 · Impact of the gap. ASSUMPTION: an A330 passenger aircraft carries ~15 t of belly cargo
--         (comparable 787 in this data: 41 t is a freighter mix; 15 t is a conservative belly figure).
DECLARE @a330_belly_tons DECIMAL(6,1) = 15.0;
SELECT COUNT(*)                                                             AS a330_flights_missing,
       CAST(SUM(distance_km) * @a330_belly_tons / 1e6 AS DECIMAL(9,1))      AS missing_atk_million_est,
       CAST(100.0 * SUM(distance_km) * @a330_belly_tons
            / (SELECT SUM(atk) FROM clean.flight_schedule WHERE carrier_iata = 'TP') AS DECIMAL(6,1)) AS pct_of_reported_tap_atk
FROM clean.flight_schedule
WHERE capacity_missing = 1 AND aircraft_type = '330';

-- R6.4 · How many sold routes ride on a flight with missing capacity?
SELECT COUNT(DISTINCT s.route_id) AS routes_on_capacity_missing_flight,
       CAST(100.0 * COUNT(DISTINCT s.route_id) / (SELECT COUNT(*) FROM clean.route) AS DECIMAL(5,1)) AS pct_of_routes
FROM clean.route_segment s
JOIN analysis.segment_match m
  ON  m.carrier_iata = s.carrier_iata AND m.flight_no = s.flight_no AND m.transport_mode = s.transport_mode
  AND m.seg_origin = s.seg_origin AND m.seg_destination = s.seg_destination AND m.departure_utc = s.departure_utc
  AND m.flight_suffix IS NULL AND s.flight_suffix IS NULL
JOIN clean.flight_schedule f ON f.flight_id = m.flight_id
WHERE f.capacity_missing = 1;

-- R6.5 · Weekly development (full weeks only: ISO weeks 18 and 30 are partial)
SELECT DATEPART(ISO_WEEK, flight_date)                         AS iso_week,
       MIN(flight_date)                                        AS week_start,
       COUNT(*)                                                AS flights,
       SUM(CASE WHEN transport_mode = 'AIR' THEN 1 ELSE 0 END) AS air_flights,
       CAST(SUM(atk) / 1e6 AS DECIMAL(9,1))                    AS atk_million
FROM clean.flight_schedule
GROUP BY DATEPART(ISO_WEEK, flight_date)
ORDER BY iso_week;

-- R6.6 · Top country pairs by ATK (AIR)
SELECT TOP 10 d.country_code + N'→' + a.country_code    AS country_pair,
       COUNT(*)                                          AS flights,
       CAST(SUM(f.atk) / 1e6 AS DECIMAL(9,1))            AS atk_million
FROM clean.flight_schedule f
JOIN clean.airport d ON d.airport_code = f.dep_airport
JOIN clean.airport a ON a.airport_code = f.arr_airport
WHERE f.transport_mode = 'AIR'
GROUP BY d.country_code, a.country_code
ORDER BY atk_million DESC;

-- R6.7 · Airport network: top airports by departures, split air / surface
SELECT TOP 10 dep_airport,
       COUNT(*)                                                     AS departures,
       SUM(CASE WHEN transport_mode = 'AIR' THEN 1 ELSE 0 END)      AS air,
       SUM(CASE WHEN transport_mode = 'SURFACE' THEN 1 ELSE 0 END)  AS surface
FROM clean.flight_schedule
GROUP BY dep_airport
ORDER BY departures DESC;
