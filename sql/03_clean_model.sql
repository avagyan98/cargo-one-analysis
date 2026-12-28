/* =====================================================================
   03 · CLEAN MODEL — fix the problems found in 02 and build typed tables
   ---------------------------------------------------------------------
   Layer   : RAW (dbo)  ──►  CLEAN (clean.*)
   Tables  : clean.carrier, clean.airport, clean.flight_schedule,
             clean.route, clean.route_segment       (diagram: docs/diagrams)
   Fixes   : DQ-01 drop duplicate GENACFT        DQ-02 rename shifted columns
             DQ-04 proper DATE / TIME / DECIMAL   DQ-05 ELPTIM HHMM → minutes
             DQ-06 ARRDAY NULL → 0                DQ-07 flag missing capacity
             DQ-08 new route key (bundle+O+D)     DQ-09 split flight number
             DQ-10 ROAD → SURFACE                 DQ-11 text → DATETIME2 (UTC)
             DQ-12 "ROAD" segments that are scheduled AIR flights → AIR (raw label kept)
   ===================================================================== */
USE CargoOne;
GO
IF SCHEMA_ID('clean') IS NULL EXEC('CREATE SCHEMA clean');
GO
SET NOCOUNT ON;

-- analysis tables (04) reference clean tables → drop them first so this script can be re-run
IF OBJECT_ID('analysis.segment_match') IS NOT NULL DROP TABLE analysis.segment_match;
DROP TABLE IF EXISTS clean.route_segment, clean.route, clean.flight_schedule, clean.airport, clean.carrier;
GO

/* ---------- 1. CARRIER (dimension) ---------- */
CREATE TABLE clean.carrier (
    carrier_iata      CHAR(2)      NOT NULL PRIMARY KEY,
    carrier_icao      CHAR(3)      NULL,
    carrier_name      NVARCHAR(50) NULL,
    in_schedule       BIT          NOT NULL   -- 0 = carrier used in routings but absent from schedule extract (DQ-13)
);

INSERT clean.carrier (carrier_iata, carrier_icao, carrier_name, in_schedule)
SELECT c.carrier_iata, s.icao,
       CASE c.carrier_iata WHEN 'TP' THEN 'TAP Air Portugal'  WHEN 'RU' THEN 'AirBridgeCargo'
                           WHEN 'LY' THEN 'El Al' END,        -- others: not identifiable from the data
       CASE WHEN s.icao IS NULL THEN 0 ELSE 1 END
FROM (SELECT DISTINCT OPERATING_CARRIER AS carrier_iata FROM dbo.schedules
      UNION SELECT DISTINCT LEFT(flight_number, 2) FROM dbo.routings) c
LEFT JOIN (SELECT DISTINCT OPERATING_CARRIER, CARRIER_CD_ICAO AS icao FROM dbo.schedules) s
       ON s.OPERATING_CARRIER = c.carrier_iata;

/* ---------- 2. AIRPORT (dimension) ---------- */
CREATE TABLE clean.airport (
    airport_code      CHAR(3)       NOT NULL PRIMARY KEY,
    city_code         CHAR(3)       NULL,
    country_code      CHAR(2)       NULL,
    latitude          DECIMAL(9,6)  NULL,
    longitude         DECIMAL(9,6)  NULL,
    utc_offset_min    SMALLINT      NULL      -- inferred in 04 (schedule local time vs routing UTC time)
);

WITH codes AS (
    SELECT DEPARTURE_AIRPORT AS code FROM dbo.schedules UNION SELECT ARRIVAL_AIRPORT FROM dbo.schedules
    UNION SELECT flight_origin FROM dbo.routings     UNION SELECT flight_destination FROM dbo.routings
    UNION SELECT routing_origin FROM dbo.routings    UNION SELECT routing_destination FROM dbo.routings
),
geo AS (   -- coordinates come only from routings
    SELECT code, MAX(lat) AS lat, MAX(lon) AS lon FROM (
        SELECT flight_origin AS code, TRY_CAST(origin_lat AS DECIMAL(9,6)) lat, TRY_CAST(origin_lon AS DECIMAL(9,6)) lon FROM dbo.routings
        UNION ALL
        SELECT flight_destination, TRY_CAST(destination_lat AS DECIMAL(9,6)), TRY_CAST(destination_lon AS DECIMAL(9,6)) FROM dbo.routings) g
    GROUP BY code
),
loc AS (   -- city/country from schedules. NOTE DQ-02: raw "ARRAPT" is the DEPARTURE country
    SELECT code, MAX(city) AS city, MAX(ctry) AS ctry FROM (
        SELECT DEPARTURE_AIRPORT AS code, DEPCITY AS city, ARRAPT  AS ctry FROM dbo.schedules
        UNION ALL
        SELECT ARRIVAL_AIRPORT,           ARRCITY,         ARRCTRY        FROM dbo.schedules) l
    GROUP BY code
)
INSERT clean.airport (airport_code, city_code, country_code, latitude, longitude)
SELECT c.code, loc.city, loc.ctry, geo.lat, geo.lon
FROM codes c
LEFT JOIN geo ON geo.code = c.code
LEFT JOIN loc ON loc.code = c.code;

/* ---------- 3. FLIGHT_SCHEDULE (fact: one row per scheduled flight leg) ---------- */
CREATE TABLE clean.flight_schedule (
    flight_id           INT IDENTITY  NOT NULL PRIMARY KEY,
    flight_date         DATE          NOT NULL,               -- local departure date   (DQ-04)
    carrier_iata        CHAR(2)       NOT NULL REFERENCES clean.carrier,
    flight_no           SMALLINT      NOT NULL,               -- numeric, no padding    (DQ-09)
    dep_airport         CHAR(3)       NOT NULL REFERENCES clean.airport,
    arr_airport         CHAR(3)       NOT NULL REFERENCES clean.airport,
    transport_mode      VARCHAR(7)    NOT NULL CHECK (transport_mode IN ('AIR', 'SURFACE')),
    aircraft_type       VARCHAR(4)    NULL,                   -- GENACFT (copy GENACFT_2 dropped, DQ-01)
    aircraft_subtype    VARCHAR(4)    NULL,                   -- INPACFT
    capacity_tons       DECIMAL(6,1)  NULL,                   -- NULL when missing      (DQ-07)
    capacity_missing    BIT           NOT NULL,
    distance_km         DECIMAL(9,2)  NOT NULL,
    atk                 DECIMAL(12,1) NULL,                   -- available tonne-km = tons × km
    dep_time_local      TIME(0)       NOT NULL,               -- HHMM text → TIME       (DQ-04)
    arr_time_local      TIME(0)       NOT NULL,
    arr_day_offset      TINYINT       NOT NULL,               -- NULL → 0               (DQ-06)
    elapsed_min         INT           NOT NULL,               -- HHMM → minutes         (DQ-05)
    stops               TINYINT       NOT NULL,
    CONSTRAINT uq_flight UNIQUE (carrier_iata, flight_no, flight_date, dep_airport, arr_airport)
);

INSERT clean.flight_schedule (flight_date, carrier_iata, flight_no, dep_airport, arr_airport, transport_mode,
       aircraft_type, aircraft_subtype, capacity_tons, capacity_missing, distance_km, atk,
       dep_time_local, arr_time_local, arr_day_offset, elapsed_min, stops)
SELECT CONVERT(date, FLIGHT_DATE, 103),
       OPERATING_CARRIER,
       CAST(OPERATING_FLTNO AS SMALLINT),
       DEPARTURE_AIRPORT, ARRIVAL_AIRPORT,
       SURFACE_OR_AIR,
       GENACFT, INPACFT,
       -- An AIR flight with 0 t is a data gap (A330s carry ~15-20 t belly cargo). Surface "BUS" really carries 0 t.
       CASE WHEN SURFACE_OR_AIR = 'AIR' AND CAST(TONS AS DECIMAL(6,1)) = 0 THEN NULL ELSE CAST(TONS AS DECIMAL(6,1)) END,
       CASE WHEN SURFACE_OR_AIR = 'AIR' AND CAST(TONS AS DECIMAL(6,1)) = 0 THEN 1 ELSE 0 END,
       CAST(CAST(DISTANCE_KM AS FLOAT) AS DECIMAL(9,2)),
       CASE WHEN SURFACE_OR_AIR = 'AIR' AND CAST(TONS AS DECIMAL(6,1)) = 0 THEN NULL ELSE CAST(CAST(ATK_ESTIMATE AS FLOAT) AS DECIMAL(12,1)) END,
       TIMEFROMPARTS(CAST(DEPTIM AS INT) / 100, CAST(DEPTIM AS INT) % 100, 0, 0, 0),
       TIMEFROMPARTS(CAST(ARRTIM AS INT) / 100, CAST(ARRTIM AS INT) % 100, 0, 0, 0),
       ISNULL(CAST(ARRDAY AS TINYINT), 0),
       (CAST(ELPTIM AS INT) / 100) * 60 + CAST(ELPTIM AS INT) % 100,
       CAST(STOPS AS TINYINT)
FROM dbo.schedules;

/* ---------- 4. ROUTE (one row per offered origin → destination itinerary) ---------- */
CREATE TABLE clean.route (
    route_id              INT IDENTITY  NOT NULL PRIMARY KEY,
    routing_bundle        VARCHAR(12)   NOT NULL,
    origin                CHAR(3)       NOT NULL REFERENCES clean.airport,
    destination           CHAR(3)       NOT NULL REFERENCES clean.airport,
    segment_count         TINYINT       NOT NULL,
    surface_segments      TINYINT       NOT NULL,
    first_departure_utc   DATETIME2(0)  NOT NULL,
    last_arrival_utc      DATETIME2(0)  NOT NULL,
    transit_hours         AS CAST(DATEDIFF(MINUTE, first_departure_utc, last_arrival_utc) / 60.0 AS DECIMAL(6,1)),
    CONSTRAINT uq_route UNIQUE (routing_bundle, origin, destination)     -- DQ-08: the real business key
);

INSERT clean.route (routing_bundle, origin, destination, segment_count, surface_segments, first_departure_utc, last_arrival_utc)
SELECT routing_bundle, routing_origin, routing_destination,
       COUNT(*),
       SUM(CASE WHEN transport_type = 'ROAD' THEN 1 ELSE 0 END),
       MIN(CAST(REPLACE(departure_time, ' UTC', '') AS DATETIME2(0))),
       MAX(CAST(REPLACE(arrival_time,   ' UTC', '') AS DATETIME2(0)))
FROM dbo.routings
GROUP BY routing_bundle, routing_origin, routing_destination;

/* ---------- 5. ROUTE_SEGMENT (one row per leg of a route) ---------- */
CREATE TABLE clean.route_segment (
    route_id            INT           NOT NULL REFERENCES clean.route,
    segment_number      TINYINT       NOT NULL,
    flight_number_raw   VARCHAR(10)   NOT NULL,
    carrier_iata        CHAR(2)       NOT NULL REFERENCES clean.carrier,
    flight_no           SMALLINT      NOT NULL,                -- "TP087"   → 87       (DQ-09)
    flight_suffix       CHAR(1)       NULL,                    -- "TP5000D" → 'D'
    transport_mode_raw  VARCHAR(7)    NOT NULL,                -- as delivered: AIR / ROAD
    transport_mode      VARCHAR(7)    NOT NULL CHECK (transport_mode IN ('AIR', 'SURFACE')),  -- ROAD → SURFACE (DQ-10), corrected (DQ-12)
    seg_origin          CHAR(3)       NOT NULL REFERENCES clean.airport,
    seg_destination     CHAR(3)       NOT NULL REFERENCES clean.airport,
    departure_utc       DATETIME2(0)  NOT NULL,                -- text → DATETIME2     (DQ-11)
    arrival_utc         DATETIME2(0)  NOT NULL,
    duration_min        AS DATEDIFF(MINUTE, departure_utc, arrival_utc),
    CONSTRAINT pk_route_segment PRIMARY KEY (route_id, segment_number)
);

INSERT clean.route_segment (route_id, segment_number, flight_number_raw, carrier_iata, flight_no, flight_suffix,
       transport_mode_raw, transport_mode, seg_origin, seg_destination, departure_utc, arrival_utc)
SELECT r.route_id, s.segment_number, s.flight_number,
       LEFT(s.flight_number, 2),
       CAST(SUBSTRING(s.flight_number, 3, LEN(s.flight_number) - 2 - x.has_suffix) AS SMALLINT),
       CASE WHEN x.has_suffix = 1 THEN RIGHT(s.flight_number, 1) END,
       s.transport_type,
       CASE WHEN s.transport_type = 'AIR' THEN 'AIR'
            -- DQ-12: the carrier's own schedule says this flight number on this leg is an aircraft
            WHEN EXISTS (SELECT 1 FROM clean.flight_schedule f
                         WHERE f.carrier_iata = LEFT(s.flight_number, 2)
                           AND x.has_suffix = 0 AND f.flight_no = TRY_CAST(SUBSTRING(s.flight_number, 3, 10) AS SMALLINT)
                           AND f.dep_airport = s.flight_origin AND f.arr_airport = s.flight_destination
                           AND f.transport_mode = 'AIR') THEN 'AIR'
            ELSE 'SURFACE' END,
       s.flight_origin, s.flight_destination,
       CAST(REPLACE(s.departure_time, ' UTC', '') AS DATETIME2(0)),
       CAST(REPLACE(s.arrival_time,   ' UTC', '') AS DATETIME2(0))
FROM dbo.routings s
CROSS APPLY (SELECT CASE WHEN s.flight_number LIKE '%[A-Z]' THEN 1 ELSE 0 END AS has_suffix) x
JOIN clean.route r ON r.routing_bundle = s.routing_bundle AND r.origin = s.routing_origin AND r.destination = s.routing_destination;

-- recount surface legs per route with the corrected mode
UPDATE r SET r.surface_segments = x.n
FROM clean.route r
CROSS APPLY (SELECT COUNT(*) AS n FROM clean.route_segment s WHERE s.route_id = r.route_id AND s.transport_mode = 'SURFACE') x;

CREATE INDEX ix_flight_lookup ON clean.flight_schedule (carrier_iata, flight_no, dep_airport, arr_airport, flight_date);
CREATE INDEX ix_segment_flight ON clean.route_segment (carrier_iata, flight_no, seg_origin, seg_destination);
GO

/* ---------- 6. RECONCILIATION: nothing lost between RAW and CLEAN ---------- */
SELECT N'schedules → clean.flight_schedule' AS step, (SELECT COUNT(*) FROM dbo.schedules) AS raw_rows, (SELECT COUNT(*) FROM clean.flight_schedule) AS clean_rows
UNION ALL SELECT N'routings → clean.route_segment', (SELECT COUNT(*) FROM dbo.routings), (SELECT COUNT(*) FROM clean.route_segment)
UNION ALL SELECT N'distinct (bundle,O,D) → clean.route', (SELECT COUNT(DISTINCT CONCAT(routing_bundle, routing_origin, routing_destination)) FROM dbo.routings), (SELECT COUNT(*) FROM clean.route)
UNION ALL SELECT N'segments relabelled ROAD → AIR (DQ-12)', (SELECT COUNT(*) FROM dbo.routings WHERE transport_type = 'ROAD'), (SELECT COUNT(*) FROM clean.route_segment WHERE transport_mode_raw = 'ROAD' AND transport_mode = 'AIR')
UNION ALL SELECT 'airports', NULL, (SELECT COUNT(*) FROM clean.airport)
UNION ALL SELECT 'carriers', NULL, (SELECT COUNT(*) FROM clean.carrier);
