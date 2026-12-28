/* =====================================================================
   00 · SETUP — create the database and load the raw CSV files
   ---------------------------------------------------------------------
   Layer   : RAW  (dbo.schedules, dbo.routings)
   Purpose : land both CSV files 1:1 as text, without any cleaning.
             Every column is NVARCHAR on purpose: typing happens in 03.
   Run     : copy the CSVs into the container first, e.g.
             docker cp "data/Data Analyst Interview _ Flight Schedule Extract.csv" sqlserver:/tmp/schedules.csv
             docker cp "data/Data Analyst Interview _ Routing Bundles.csv"         sqlserver:/tmp/routings.csv
   ===================================================================== */

IF DB_ID('CargoOne') IS NULL CREATE DATABASE CargoOne;
GO
USE CargoOne;
GO

DROP TABLE IF EXISTS dbo.schedules;
CREATE TABLE dbo.schedules (
    FILE_DATE          NVARCHAR(20),
    FLIGHT_DATE        NVARCHAR(20),
    OPERATING_CARRIER  NVARCHAR(5),
    OPERATING_FLTNO    NVARCHAR(10),
    FLIGHT_LEG         NVARCHAR(10),
    COUNTRY_PAIR       NVARCHAR(10),
    DEPARTURE_AIRPORT  NVARCHAR(5),
    ARRIVAL_AIRPORT    NVARCHAR(5),
    GENACFT            NVARCHAR(10),
    SURFACE_OR_AIR     NVARCHAR(10),
    TONS               NVARCHAR(20),
    DISTANCE_KM        NVARCHAR(30),
    ATK_ESTIMATE       NVARCHAR(30),
    FLIGHT_COUNT       NVARCHAR(10),
    CARRIER_CD_ICAO    NVARCHAR(5),
    FLTNO              NVARCHAR(10),
    FLTSUFFX           NVARCHAR(5),
    DEPAPT             NVARCHAR(5),
    DEPCITY            NVARCHAR(5),
    ARRAPT             NVARCHAR(5),   -- ⚠ header is wrong: holds the DEPARTURE COUNTRY (see 02)
    ARRCITY            NVARCHAR(5),
    ARRCTRY            NVARCHAR(5),
    DEPTIM             NVARCHAR(10),
    ARRTIM             NVARCHAR(10),
    ARRDAY             NVARCHAR(5),
    ELPTIM             NVARCHAR(10),
    STOPS              NVARCHAR(5),
    GENACFT_2          NVARCHAR(10),  -- ⚠ the CSV header repeats GENACFT; renamed on import
    INPACFT            NVARCHAR(10)
);

DROP TABLE IF EXISTS dbo.routings;
CREATE TABLE dbo.routings (
    routing_bundle       NVARCHAR(20),
    routing_origin       NVARCHAR(5),
    routing_destination  NVARCHAR(5),
    segment_number       INT,
    flight_number        NVARCHAR(10),
    transport_type       NVARCHAR(10),
    flight_origin        NVARCHAR(5),
    flight_destination   NVARCHAR(5),
    departure_time       NVARCHAR(30),
    arrival_time         NVARCHAR(30),
    origin_lat           NVARCHAR(20),
    origin_lon           NVARCHAR(20),
    destination_lat      NVARCHAR(20),
    destination_lon      NVARCHAR(20)
);
GO

-- The schedule file starts with a UTF-8 BOM; it is stripped from FILE_DATE right after the load.
BULK INSERT dbo.schedules FROM '/tmp/schedules.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', KEEPNULLS);

BULK INSERT dbo.routings FROM '/tmp/routings.csv'
WITH (FORMAT = 'CSV', FIRSTROW = 2, FIELDTERMINATOR = ',', ROWTERMINATOR = '0x0a', KEEPNULLS);
GO

-- Remove the UTF-8 byte-order mark (U+FEFF) that sticks to the first value of the schedule file
UPDATE dbo.schedules SET FILE_DATE = REPLACE(FILE_DATE, NCHAR(65279), N'') WHERE UNICODE(FILE_DATE) = 65279;
GO

-- Expected: schedules = 41 961 rows, routings = 13 813 rows
SELECT 'schedules' AS table_name, COUNT(*) AS row_count FROM dbo.schedules
UNION ALL
SELECT 'routings', COUNT(*) FROM dbo.routings;
