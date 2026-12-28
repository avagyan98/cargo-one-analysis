/* =====================================================================
   02 · DATA QUALITY CHECKS — find the problems before trusting the data
   ---------------------------------------------------------------------
   Layer   : RAW
   Purpose : every check returns the NUMBER OF ROWS affected.
             DQ-xx  = a documented issue, fixed or flagged in 03_clean_model.sql
             DQ-xxb = a follow-up check that PROVES the cause (0 = hypothesis confirmed)
             OK-xx  = a logical check that passed (kept as evidence)
             Numbering matches docs/data_quality_report.md (13 issues).
   ===================================================================== */
USE CargoOne;
SET NOCOUNT ON;

DROP TABLE IF EXISTS #dq;
CREATE TABLE #dq (check_id VARCHAR(6), table_name VARCHAR(12), description NVARCHAR(200), affected_rows INT, total_rows INT);

DECLARE @s INT = (SELECT COUNT(*) FROM dbo.schedules),
        @r INT = (SELECT COUNT(*) FROM dbo.routings),
        @last_schedule_date DATE = (SELECT MAX(CONVERT(date, FLIGHT_DATE, 103)) FROM dbo.schedules);
DECLARE @schedule_carriers TABLE (carrier NVARCHAR(5));
INSERT @schedule_carriers SELECT DISTINCT OPERATING_CARRIER FROM dbo.schedules;

/* ---------- SCHEDULES ---------- */

-- DQ-01 · Header lists GENACFT twice (second copy imported as GENACFT_2). Are they identical?
INSERT #dq SELECT 'DQ-01', 'schedules', 'Duplicate column GENACFT: rows where the two copies differ',
       SUM(CASE WHEN ISNULL(GENACFT, '') <> ISNULL(GENACFT_2, '') THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-02 · Shifted header: column "ARRAPT" never equals the arrival airport ...
INSERT #dq SELECT 'DQ-02', 'schedules', 'Column ARRAPT does not contain the arrival airport',
       SUM(CASE WHEN ARRAPT <> ARRIVAL_AIRPORT THEN 1 ELSE 0 END), @s FROM dbo.schedules;
-- ... it ALWAYS equals the departure country (first half of COUNTRY_PAIR) → mislabelled column
INSERT #dq SELECT 'DQ-02b', 'schedules', 'Column ARRAPT differs from departure country (0 = it IS the departure country)',
       SUM(CASE WHEN ARRAPT <> LEFT(COUNTRY_PAIR, 2) THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-03 · Redundant columns (copies of other columns)
INSERT #dq SELECT 'DQ-03', 'schedules', 'Redundant columns: FILE_DATE<>FLIGHT_DATE, FLTNO<>OPERATING_FLTNO, DEPAPT<>DEPARTURE_AIRPORT',
       SUM(CASE WHEN FILE_DATE <> FLIGHT_DATE OR FLTNO <> OPERATING_FLTNO OR DEPAPT <> DEPARTURE_AIRPORT THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-04 · All columns are text: dates in dd/mm/yyyy, times as HHMM integers ("700" = 07:00)
INSERT #dq SELECT 'DQ-04', 'schedules', 'Values that cannot be converted to the expected type (date/number/time)',
       SUM(CASE WHEN TRY_CONVERT(date, FLIGHT_DATE, 103) IS NULL
                  OR TRY_CAST(TONS AS DECIMAL(9,2)) IS NULL
                  OR TRY_CAST(DISTANCE_KM AS FLOAT) IS NULL
                  OR TRY_CAST(DEPTIM AS INT) NOT BETWEEN 0 AND 2359
                  OR TRY_CAST(DEPTIM AS INT) % 100 >= 60 THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-05 · ELPTIM looks like minutes but is HHMM (e.g. 1000 = 10h00, NOT 1000 minutes).
--         Proof: the last two digits are never >= 60.
INSERT #dq SELECT 'DQ-05', 'schedules', 'ELPTIM stored as HHMM, not minutes (rows with ELPTIM >= 100 that would be misread)',
       SUM(CASE WHEN TRY_CAST(ELPTIM AS INT) >= 100 THEN 1 ELSE 0 END), @s FROM dbo.schedules;
INSERT #dq SELECT 'DQ-05b', 'schedules', 'ELPTIM minute part >= 60 (0 = confirms HHMM format)',
       SUM(CASE WHEN TRY_CAST(ELPTIM AS INT) % 100 >= 60 THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-06 · ARRDAY is NULL for same-day arrivals (NULL means 0, not unknown)
INSERT #dq SELECT 'DQ-06', 'schedules', 'ARRDAY is NULL (means: arrives the same day)',
       SUM(CASE WHEN ARRDAY IS NULL THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-07 · Capacity = 0 tons on AIR flights. Almost all are TAP A330 wide-bodies → missing data, not "no capacity"
INSERT #dq SELECT 'DQ-07', 'schedules', 'AIR flights with TONS = 0 (capacity missing)',
       SUM(CASE WHEN SURFACE_OR_AIR = 'AIR' AND TRY_CAST(TONS AS FLOAT) = 0 THEN 1 ELSE 0 END), @s FROM dbo.schedules;
INSERT #dq SELECT 'DQ-07b', 'schedules', '... of which aircraft type 330 (A330)',
       SUM(CASE WHEN SURFACE_OR_AIR = 'AIR' AND TRY_CAST(TONS AS FLOAT) = 0 AND GENACFT = '330' THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- DQ-03b · Constant / empty columns that carry no information
INSERT #dq SELECT 'DQ-03b', 'schedules', 'Constant columns: FLIGHT_COUNT <> 1 or FLTSUFFX not empty',
       SUM(CASE WHEN FLIGHT_COUNT <> '1' OR ISNULL(FLTSUFFX, '') <> '' THEN 1 ELSE 0 END), @s FROM dbo.schedules;

-- OK-01 · Duplicate flights
INSERT #dq SELECT 'OK-01', 'schedules', 'Duplicate flights (same date, carrier, number, leg)',
       COUNT(*) - COUNT(DISTINCT CONCAT(FLIGHT_DATE, OPERATING_CARRIER, OPERATING_FLTNO, FLIGHT_LEG)), @s FROM dbo.schedules;

/* ---------- ROUTINGS ---------- */

-- DQ-08 · routing_bundle is NOT a route ID: one bundle holds several origins/destinations
INSERT #dq SELECT 'DQ-08', 'routings', 'Bundles that contain more than one origin/destination pair',
       COUNT(*), (SELECT COUNT(DISTINCT routing_bundle) FROM dbo.routings)
FROM (SELECT routing_bundle FROM dbo.routings GROUP BY routing_bundle
      HAVING COUNT(DISTINCT CONCAT(routing_origin, routing_destination)) > 1) x;
-- ... so (bundle, segment_number) is not unique, but (bundle, origin, destination, segment_number) is:
INSERT #dq SELECT 'DQ-08b', 'routings', 'Duplicate keys on (bundle, origin, destination, segment_number) (0 = valid key)',
       COUNT(*) - COUNT(DISTINCT CONCAT(routing_bundle, routing_origin, routing_destination, segment_number)), @r FROM dbo.routings;

-- DQ-09 · Flight number format differs from the schedule: "TP087" vs carrier "TP" + number "87"
INSERT #dq SELECT 'DQ-09', 'routings', 'Flight numbers with zero padding (e.g. TP087)',
       SUM(CASE WHEN SUBSTRING(flight_number, 3, 1) = '0' THEN 1 ELSE 0 END), @r FROM dbo.routings;
INSERT #dq SELECT 'DQ-09b', 'routings', 'Flight numbers with a letter suffix (e.g. TP5000D) — suffix never used in schedule',
       SUM(CASE WHEN flight_number LIKE '%[A-Z]' THEN 1 ELSE 0 END), @r FROM dbo.routings;

-- DQ-10 · Different vocabulary: ROAD (routings) vs SURFACE (schedules)
INSERT #dq SELECT 'DQ-10', 'routings', 'transport_type = ROAD (called SURFACE in schedules)',
       SUM(CASE WHEN transport_type = 'ROAD' THEN 1 ELSE 0 END), @r FROM dbo.routings;

-- DQ-11 · Time zones: routings are UTC text ("... UTC"), schedules are LOCAL time
INSERT #dq SELECT 'DQ-11', 'routings', 'Timestamps stored as text with " UTC" suffix',
       SUM(CASE WHEN departure_time LIKE '% UTC' THEN 1 ELSE 0 END), @r FROM dbo.routings;

-- DQ-13 · Routings use carriers that are not in the schedule extract at all
INSERT #dq SELECT 'DQ-13', 'routings', 'Segments by carriers missing from the schedule (TR, QJ, P3, WD)',
       COUNT(*), @r FROM dbo.routings WHERE LEFT(flight_number, 2) NOT IN (SELECT carrier FROM @schedule_carriers);

-- DQ-13b · Routings depart after the last schedule date (29 Jul 2021)
INSERT #dq SELECT 'DQ-13b', 'routings', 'Segments departing after the schedule window ends',
       SUM(CASE WHEN CAST(LEFT(departure_time, 10) AS date) > @last_schedule_date THEN 1 ELSE 0 END), @r FROM dbo.routings;

-- DQ-12 · Segments labelled ROAD whose flight number + leg is an AIR flight in the carrier's schedule
--         (e.g. RU518 FRA→SVO is a Boeing 747F, but appears 149× as "ROAD")
INSERT #dq SELECT 'DQ-12', 'routings', 'ROAD-labelled segments that are scheduled AIR flights (wrong transport type)',
       COUNT(*), @r
FROM dbo.routings r
WHERE r.transport_type = 'ROAD'
  AND EXISTS (SELECT 1 FROM dbo.schedules s
              WHERE s.OPERATING_CARRIER = LEFT(r.flight_number, 2)
                AND s.OPERATING_FLTNO   = SUBSTRING(r.flight_number, 3, 10)
                AND s.FLIGHT_LEG        = r.flight_origin + '-' + r.flight_destination
                AND s.SURFACE_OR_AIR    = 'AIR');

-- OK-02 · Logical checks that PASSED (kept as evidence)
INSERT #dq SELECT 'OK-02', 'routings', 'Arrival before departure',
       SUM(CASE WHEN arrival_time < departure_time THEN 1 ELSE 0 END), @r FROM dbo.routings;
INSERT #dq SELECT 'OK-03', 'routings', 'Broken chains (segment n ends where n+1 does not start)',
       COUNT(*), @r
FROM dbo.routings a
JOIN dbo.routings b ON b.routing_bundle = a.routing_bundle AND b.routing_origin = a.routing_origin
                   AND b.routing_destination = a.routing_destination AND b.segment_number = a.segment_number + 1
WHERE a.flight_destination <> b.flight_origin;

-- OK-04 · Every route ends at its destination
INSERT #dq SELECT 'OK-04', 'routings', 'Last segment does not end at the route destination',
       COUNT(*), @r
FROM dbo.routings a
WHERE a.segment_number = (SELECT MAX(b.segment_number) FROM dbo.routings b
                          WHERE b.routing_bundle = a.routing_bundle AND b.routing_origin = a.routing_origin
                            AND b.routing_destination = a.routing_destination)
  AND a.flight_destination <> a.routing_destination;

-- OK-05 · No gaps in segment numbering (1, 2, 3 … without holes)
INSERT #dq SELECT 'OK-05', 'routings', 'Routes with gaps in segment numbering',
       COUNT(*), @r
FROM (SELECT routing_bundle FROM dbo.routings
      GROUP BY routing_bundle, routing_origin, routing_destination
      HAVING MAX(segment_number) <> COUNT(DISTINCT segment_number)) g;

-- OK-06 · ATK_ESTIMATE = TONS × DISTANCE_KM
INSERT #dq SELECT 'OK-06', 'schedules', 'ATK_ESTIMATE differs from TONS × DISTANCE_KM',
       SUM(CASE WHEN ABS(CAST(TONS AS FLOAT) * CAST(DISTANCE_KM AS FLOAT) - CAST(ATK_ESTIMATE AS FLOAT)) > 1 THEN 1 ELSE 0 END), @s
FROM dbo.schedules;

-- RESULT
SELECT check_id, table_name, description, affected_rows, total_rows,
       CAST(100.0 * affected_rows / NULLIF(total_rows, 0) AS DECIMAL(5,1)) AS pct,
       CASE WHEN check_id LIKE 'OK%'                   THEN 'PASSED'
            WHEN check_id IN ('DQ-01', 'DQ-03', 'DQ-03b') THEN 'ISSUE: redundant (0 = exact copy / constant)'
            WHEN check_id = 'DQ-04'                     THEN 'ISSUE: all text (0 = every value convertible)'
            WHEN check_id LIKE 'DQ-__b' AND affected_rows = 0 THEN 'CAUSE PROVEN'
            ELSE 'ISSUE' END AS status
FROM #dq
ORDER BY CASE WHEN check_id LIKE 'OK%' THEN 1 ELSE 0 END, check_id;
