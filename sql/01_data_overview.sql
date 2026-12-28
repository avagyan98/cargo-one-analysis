/* =====================================================================
   01 · DATA OVERVIEW — what is in the raw tables?
   ---------------------------------------------------------------------
   Layer   : RAW
   Purpose : first look at size, columns, ranges and the most common values
             before making any assumptions.
   ===================================================================== */
USE CargoOne;
SET NOCOUNT ON;

-- 1. Column inventory of both tables
SELECT TABLE_NAME, ORDINAL_POSITION, COLUMN_NAME, DATA_TYPE
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_NAME IN ('schedules', 'routings')
ORDER BY TABLE_NAME, ORDINAL_POSITION;

-- 2. Size and time window of each table
SELECT 'schedules'                                   AS table_name,
       COUNT(*)                                      AS row_count,
       MIN(CONVERT(date, FLIGHT_DATE, 103))          AS first_date,
       MAX(CONVERT(date, FLIGHT_DATE, 103))          AS last_date,
       COUNT(DISTINCT OPERATING_CARRIER)             AS carriers,
       COUNT(DISTINCT DEPARTURE_AIRPORT)             AS origin_airports
FROM dbo.schedules
UNION ALL
SELECT 'routings',
       COUNT(*),
       MIN(CAST(LEFT(departure_time, 10) AS date)),
       MAX(CAST(LEFT(departure_time, 10) AS date)),
       COUNT(DISTINCT LEFT(flight_number, 2)),
       COUNT(DISTINCT routing_origin)
FROM dbo.routings;

-- 3. Schedule: carriers × mode of transport
SELECT OPERATING_CARRIER, CARRIER_CD_ICAO, SURFACE_OR_AIR, COUNT(*) AS flights
FROM dbo.schedules
GROUP BY OPERATING_CARRIER, CARRIER_CD_ICAO, SURFACE_OR_AIR
ORDER BY flights DESC;

-- 4. Schedule: busiest departure airports
SELECT TOP 10 DEPARTURE_AIRPORT, COUNT(*) AS departures
FROM dbo.schedules
GROUP BY DEPARTURE_AIRPORT
ORDER BY departures DESC;

-- 5. Routings: how many bundles, and how many segments does a bundle have?
SELECT COUNT(DISTINCT routing_bundle)                                                   AS bundles,
       COUNT(DISTINCT CONCAT(routing_bundle, '|', routing_origin, '|', routing_destination)) AS origin_destination_routes
FROM dbo.routings;

-- 6. Routings: most common origins and destinations
SELECT TOP 10 routing_origin, routing_destination, COUNT(DISTINCT routing_bundle) AS bundles
FROM dbo.routings
GROUP BY routing_origin, routing_destination
ORDER BY bundles DESC;

-- 7. Routings: transport types and carriers used
SELECT LEFT(flight_number, 2) AS carrier, transport_type, COUNT(*) AS segments
FROM dbo.routings
GROUP BY LEFT(flight_number, 2), transport_type
ORDER BY segments DESC;
