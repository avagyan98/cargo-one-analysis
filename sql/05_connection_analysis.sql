/* =====================================================================
   05 · CONNECTION & TRANSIT ANALYSIS — where does the time go?
   ---------------------------------------------------------------------
   Layer    : CLEAN ──► ANALYSIS (analysis.connection)
   Question : Q2  How long does cargo wait at transfer hubs?
              Q3  Do truck (surface) legs make routes slower?
   Note     : two consecutive segments with the SAME flight number are one
              aircraft making a stop (e.g. RU757 SVO→KJA→PVG). Those are
              not transfers and are kept apart, otherwise KJA would look
              like a hub with extremely tight connections.
   ===================================================================== */
USE CargoOne;
GO
SET NOCOUNT ON;

DROP TABLE IF EXISTS analysis.connection;
SELECT a.route_id,
       a.segment_number                                   AS from_segment,
       a.seg_destination                                  AS hub,
       a.carrier_iata + CAST(a.flight_no AS VARCHAR(5))   AS inbound_flight,
       b.carrier_iata + CAST(b.flight_no AS VARCHAR(5))   AS outbound_flight,
       a.transport_mode                                   AS inbound_mode,
       b.transport_mode                                   AS outbound_mode,
       DATEDIFF(MINUTE, a.arrival_utc, b.departure_utc)   AS layover_min,
       CASE WHEN a.carrier_iata = b.carrier_iata AND a.flight_no = b.flight_no THEN 'Same flight (stop-over)'
            ELSE 'Transfer' END                           AS connection_type,
       CASE WHEN a.carrier_iata = b.carrier_iata AND a.flight_no = b.flight_no THEN '0 Same aircraft'
            WHEN DATEDIFF(MINUTE, a.arrival_utc, b.departure_utc) <    120 THEN '1 < 2 h (tight)'
            WHEN DATEDIFF(MINUTE, a.arrival_utc, b.departure_utc) <    360 THEN '2 2–6 h'
            WHEN DATEDIFF(MINUTE, a.arrival_utc, b.departure_utc) <   1440 THEN '3 6–24 h'
            WHEN DATEDIFF(MINUTE, a.arrival_utc, b.departure_utc) <   2880 THEN '4 24–48 h'
            ELSE                                                               '5 > 48 h' END AS layover_band
INTO analysis.connection
FROM clean.route_segment a
JOIN clean.route_segment b ON b.route_id = a.route_id AND b.segment_number = a.segment_number + 1;
GO

-- R5.1 · Layover distribution
SELECT layover_band,
       COUNT(*)                                                       AS connections,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1))  AS pct
FROM analysis.connection
GROUP BY layover_band
ORDER BY layover_band;

-- R5.2 · Transfer hubs: how long does cargo wait?
WITH t AS (
    SELECT hub, layover_min,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY layover_min) OVER (PARTITION BY hub) AS median_min
    FROM analysis.connection WHERE connection_type = 'Transfer'
)
SELECT TOP 8 hub,
       COUNT(*)                                                                         AS transfers,
       CAST(MAX(median_min) / 60.0 AS DECIMAL(5,1))                                     AS median_wait_h,
       CAST(AVG(layover_min) / 60.0 AS DECIMAL(5,1))                                    AS avg_wait_h,
       CAST(100.0 * SUM(CASE WHEN layover_min < 120 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1))  AS pct_tight_lt2h,
       CAST(100.0 * SUM(CASE WHEN layover_min >= 1440 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_over_24h
FROM t
GROUP BY hub
ORDER BY transfers DESC;

-- R5.3 · Where does transit time go? moving vs waiting
SELECT CAST(SUM(s.duration_min) / 60.0 / COUNT(DISTINCT s.route_id) AS DECIMAL(6,1))                              AS avg_moving_h,
       CAST((SELECT SUM(layover_min) FROM analysis.connection) / 60.0 / COUNT(DISTINCT s.route_id) AS DECIMAL(6,1)) AS avg_waiting_h,
       CAST(100.0 * (SELECT SUM(layover_min) FROM analysis.connection)
            / (SUM(s.duration_min) + (SELECT SUM(layover_min) FROM analysis.connection)) AS DECIMAL(5,1))         AS pct_time_waiting
FROM clean.route_segment s;

-- R5.4 · Transit time by number of segments
SELECT segment_count,
       COUNT(*)                                       AS routes,
       CAST(AVG(transit_hours) AS DECIMAL(6,1))       AS avg_transit_h
FROM clean.route
GROUP BY segment_count
ORDER BY segment_count;

-- R5.5 · Cause → effect: truck feeder legs vs air-only, SAME destination (removes the destination effect)
WITH d AS (
    SELECT destination,
           COUNT(*)                                                               AS routes,
           AVG(CASE WHEN surface_segments = 0 THEN transit_hours END)             AS air_only_h,
           AVG(CASE WHEN surface_segments > 0 THEN transit_hours END)             AS with_truck_h,
           SUM(CASE WHEN surface_segments > 0 THEN 1 ELSE 0 END)                  AS truck_routes
    FROM clean.route
    GROUP BY destination
)
SELECT TOP 8 destination, routes, truck_routes,
       CAST(air_only_h   AS DECIMAL(6,1)) AS air_only_h,
       CAST(with_truck_h AS DECIMAL(6,1)) AS with_truck_h,
       CAST(with_truck_h - air_only_h AS DECIMAL(6,1)) AS truck_penalty_h
FROM d
WHERE air_only_h IS NOT NULL AND with_truck_h IS NOT NULL
ORDER BY routes DESC;

-- R5.6 · Overall
SELECT CASE WHEN surface_segments > 0 THEN 'With truck leg' ELSE 'Air only' END AS route_type,
       COUNT(*) AS routes,
       CAST(AVG(transit_hours) AS DECIMAL(6,1)) AS avg_transit_h,
       CAST(AVG(segment_count * 1.0) AS DECIMAL(4,2)) AS avg_segments
FROM clean.route
GROUP BY CASE WHEN surface_segments > 0 THEN 'With truck leg' ELSE 'Air only' END;
