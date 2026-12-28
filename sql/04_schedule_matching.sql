/* =====================================================================
   04 · SCHEDULE MATCHING — can every offered segment be found in the schedule?
   ---------------------------------------------------------------------
   Layer    : CLEAN ──► ANALYSIS (analysis.segment_match)
   Question : Q1  What share of the route segments that are sold to customers
                  exists in the carrier's published flight schedule?
   Method   : 1) take every distinct flight instance used in a route
              2) look for the same carrier + flight number + leg in the schedule
                 on the UTC date or ±1 day (local date can differ from UTC date)
              3) keep the candidate whose local-vs-UTC difference is a real
                 time-zone offset (-12h … +14h)
              4) the most common offset per airport becomes that airport's
                 UTC offset → a match with a different offset = "time changed"
              5) every non-match gets ONE reason (waterfall, first rule wins)
   ===================================================================== */
USE CargoOne;
GO
IF SCHEMA_ID('analysis') IS NULL EXEC('CREATE SCHEMA analysis');
GO
SET NOCOUNT ON;

DROP TABLE IF EXISTS analysis.segment_match;
CREATE TABLE analysis.segment_match (
    instance_id       INT IDENTITY NOT NULL PRIMARY KEY,
    carrier_iata      CHAR(2)      NOT NULL,
    flight_no         SMALLINT     NOT NULL,
    flight_suffix     CHAR(1)      NULL,
    transport_mode    VARCHAR(7)   NOT NULL,
    seg_origin        CHAR(3)      NOT NULL,
    seg_destination   CHAR(3)      NOT NULL,
    departure_utc     DATETIME2(0) NOT NULL,
    arrival_utc       DATETIME2(0) NOT NULL,
    used_in_segments  INT          NOT NULL,   -- how many route segments use this flight instance
    flight_id         INT          NULL REFERENCES clean.flight_schedule,
    utc_offset_min    INT          NULL,       -- local schedule time − UTC routing time
    match_status      VARCHAR(40)  NULL,
    CONSTRAINT uq_instance UNIQUE (carrier_iata, flight_no, flight_suffix, transport_mode, seg_origin, seg_destination, departure_utc)
);

-- Step 1 · distinct flight instances
INSERT analysis.segment_match (carrier_iata, flight_no, flight_suffix, transport_mode, seg_origin, seg_destination,
                               departure_utc, arrival_utc, used_in_segments)
SELECT carrier_iata, flight_no, flight_suffix, transport_mode, seg_origin, seg_destination,
       departure_utc, MIN(arrival_utc), COUNT(*)
FROM clean.route_segment
GROUP BY carrier_iata, flight_no, flight_suffix, transport_mode, seg_origin, seg_destination, departure_utc;

-- Steps 2+3 · best schedule candidate (suffix flights are never in the schedule → excluded on purpose)
WITH cand AS (
    SELECT m.instance_id, f.flight_id,
           DATEDIFF(MINUTE, m.departure_utc,
                    DATEADD(MINUTE, DATEDIFF(MINUTE, '00:00', f.dep_time_local), CAST(f.flight_date AS DATETIME2(0)))) AS offset_min
    FROM analysis.segment_match m
    JOIN clean.flight_schedule f
      ON  f.carrier_iata = m.carrier_iata AND f.flight_no = m.flight_no
      AND f.dep_airport  = m.seg_origin   AND f.arr_airport = m.seg_destination
      AND f.flight_date BETWEEN DATEADD(DAY, -1, CAST(m.departure_utc AS DATE)) AND DATEADD(DAY, 1, CAST(m.departure_utc AS DATE))
    WHERE m.flight_suffix IS NULL
),
best AS (
    SELECT instance_id, flight_id, offset_min,
           ROW_NUMBER() OVER (PARTITION BY instance_id ORDER BY ABS(offset_min)) AS rn
    FROM cand
    WHERE offset_min BETWEEN -720 AND 840
)
UPDATE m SET m.flight_id = b.flight_id, m.utc_offset_min = b.offset_min
FROM analysis.segment_match m JOIN best b ON b.instance_id = m.instance_id AND b.rn = 1;

-- Step 4 · infer each airport's UTC offset (summer 2021) = most frequent offset
WITH o AS (
    SELECT seg_origin, utc_offset_min, COUNT(*) AS n,
           ROW_NUMBER() OVER (PARTITION BY seg_origin ORDER BY COUNT(*) DESC) AS rn
    FROM analysis.segment_match WHERE flight_id IS NOT NULL
    GROUP BY seg_origin, utc_offset_min
)
UPDATE a SET a.utc_offset_min = o.utc_offset_min
FROM clean.airport a JOIN o ON o.seg_origin = a.airport_code AND o.rn = 1;

-- Step 5 · one status per instance (waterfall)
DECLARE @first DATE = (SELECT MIN(flight_date) FROM clean.flight_schedule),
        @last  DATE = (SELECT MAX(flight_date) FROM clean.flight_schedule);

UPDATE m SET match_status =
    CASE
        WHEN m.flight_id IS NOT NULL AND m.utc_offset_min = a.utc_offset_min THEN '1 Matched'
        WHEN m.flight_id IS NOT NULL                                         THEN '2 Matched, departure time differs'
        WHEN c.in_schedule = 0                                               THEN '3 Carrier not in schedule extract'
        WHEN CAST(m.departure_utc AS DATE) NOT BETWEEN @first AND @last      THEN '4 Outside schedule window'
        WHEN m.flight_suffix IS NOT NULL                                     THEN '5 Suffix flight no. (truck code)'
        WHEN EXISTS (SELECT 1 FROM clean.flight_schedule f
                     WHERE f.carrier_iata = m.carrier_iata AND f.flight_no = m.flight_no
                       AND f.dep_airport = m.seg_origin AND f.arr_airport = m.seg_destination)
                                                                             THEN '6 Flight exists, not on this date'
        WHEN EXISTS (SELECT 1 FROM clean.flight_schedule f
                     WHERE f.carrier_iata = m.carrier_iata
                       AND f.dep_airport = m.seg_origin AND f.arr_airport = m.seg_destination)
                                                                             THEN '7 Leg exists, other flight no.'
        ELSE                                                                      '8 Not in schedule at all'
    END
FROM analysis.segment_match m
JOIN clean.carrier c ON c.carrier_iata = m.carrier_iata
LEFT JOIN clean.airport a ON a.airport_code = m.seg_origin;
GO

-- Route-level view: a route is "verified" only if ALL its segments are matched
CREATE OR ALTER VIEW analysis.v_route_verification AS
SELECT r.route_id, r.routing_bundle, r.origin, r.destination, r.segment_count, r.surface_segments, r.transit_hours,
       SUM(CASE WHEN m.match_status LIKE '[12]%' THEN 1 ELSE 0 END) AS matched_segments,
       CASE WHEN SUM(CASE WHEN m.match_status LIKE '[12]%' THEN 1 ELSE 0 END) = r.segment_count
            THEN 1 ELSE 0 END AS fully_verified
FROM clean.route r
JOIN clean.route_segment s ON s.route_id = r.route_id
JOIN analysis.segment_match m
  ON  m.carrier_iata = s.carrier_iata AND m.flight_no = s.flight_no
  AND ISNULL(m.flight_suffix, '') = ISNULL(s.flight_suffix, '')
  AND m.transport_mode = s.transport_mode
  AND m.seg_origin = s.seg_origin AND m.seg_destination = s.seg_destination AND m.departure_utc = s.departure_utc
GROUP BY r.route_id, r.routing_bundle, r.origin, r.destination, r.segment_count, r.surface_segments, r.transit_hours;
GO

/* ---------- RESULTS ---------- */

-- R4.1 · Match waterfall (flight instances and the route segments that use them)
SELECT match_status,
       COUNT(*)                                                         AS flight_instances,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1))    AS pct_instances,
       SUM(used_in_segments)                                            AS route_segments,
       CAST(100.0 * SUM(used_in_segments) / SUM(SUM(used_in_segments)) OVER () AS DECIMAL(5,1)) AS pct_segments
FROM analysis.segment_match
GROUP BY match_status
ORDER BY match_status;

-- R4.2 · Match rate by carrier and mode (only carriers that ARE in the schedule)
SELECT m.carrier_iata, m.transport_mode,
       COUNT(*) AS flight_instances,
       SUM(CASE WHEN match_status LIKE '[12]%' THEN 1 ELSE 0 END) AS matched,
       CAST(100.0 * SUM(CASE WHEN match_status LIKE '[12]%' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS match_pct
FROM analysis.segment_match m
JOIN clean.carrier c ON c.carrier_iata = m.carrier_iata AND c.in_schedule = 1
GROUP BY m.carrier_iata, m.transport_mode
ORDER BY flight_instances DESC;

-- R4.3 · Route verification
SELECT COUNT(*) AS routes,
       SUM(fully_verified) AS fully_verified_routes,
       CAST(100.0 * SUM(fully_verified) / COUNT(*) AS DECIMAL(5,1)) AS pct_verified,
       CAST(100.0 * SUM(CASE WHEN surface_segments = 0 THEN fully_verified END) / NULLIF(SUM(CASE WHEN surface_segments = 0 THEN 1 END), 0) AS DECIMAL(5,1)) AS pct_verified_air_only,
       CAST(100.0 * SUM(CASE WHEN surface_segments > 0 THEN fully_verified END) / NULLIF(SUM(CASE WHEN surface_segments > 0 THEN 1 END), 0) AS DECIMAL(5,1)) AS pct_verified_with_truck
FROM analysis.v_route_verification;

-- R4.4 · Inferred UTC offsets (sanity check vs real summer-2021 time zones: LIS +1h, FRA +2h, TLV +3h, KJA +7h)
SELECT airport_code, country_code, utc_offset_min / 60 AS utc_offset_hours
FROM clean.airport a
WHERE utc_offset_min IS NOT NULL
ORDER BY (SELECT COUNT(*) FROM clean.flight_schedule f WHERE f.dep_airport = a.airport_code) DESC;

-- R4.5 · Duration check on matched AIR flights: routing duration vs schedule elapsed time
SELECT m.transport_mode,
       COUNT(*) AS matched,
       SUM(CASE WHEN DATEDIFF(MINUTE, m.departure_utc, m.arrival_utc) = f.elapsed_min THEN 1 ELSE 0 END) AS same_duration,
       CAST(100.0 * SUM(CASE WHEN DATEDIFF(MINUTE, m.departure_utc, m.arrival_utc) = f.elapsed_min THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_same
FROM analysis.segment_match m
JOIN clean.flight_schedule f ON f.flight_id = m.flight_id
GROUP BY m.transport_mode;
