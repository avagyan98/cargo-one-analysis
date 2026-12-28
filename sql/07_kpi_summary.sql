/* =====================================================================
   07 · KPI SUMMARY — the headline numbers used in the presentation
   ---------------------------------------------------------------------
   Layer : ANALYSIS   (run 00 → 06 first)
   Output: one row per KPI  →  results/kpi_summary.csv
   ===================================================================== */
USE CargoOne;
SET NOCOUNT ON;

DECLARE @routes   INT = (SELECT COUNT(*) FROM clean.route);
DECLARE @inst_sc  INT = (SELECT COUNT(*) FROM analysis.segment_match m JOIN clean.carrier c ON c.carrier_iata = m.carrier_iata
                         WHERE c.in_schedule = 1 AND m.transport_mode = 'AIR');

SELECT kpi_group, kpi, value, unit FROM (VALUES
 (1, 'Data',        'Scheduled flight legs',                         CAST((SELECT COUNT(*) FROM clean.flight_schedule) AS DECIMAL(12,1)), 'rows'),
 (2, 'Data',        'Offered routes (bundle + origin + destination)', CAST(@routes AS DECIMAL(12,1)), 'routes'),
 (3, 'Data',        'Route segments',                                 CAST((SELECT COUNT(*) FROM clean.route_segment) AS DECIMAL(12,1)), 'rows'),
 (4, 'Quality',     'Data quality issues found',                      13, 'issues'),
 (5, 'Quality',     'ROAD segments that are really AIR flights',      CAST((SELECT COUNT(*) FROM clean.route_segment WHERE transport_mode_raw = 'ROAD' AND transport_mode = 'AIR') AS DECIMAL(12,1)), 'segments'),
 (6, 'Matching',    'AIR flights found in schedule (carriers covered)',
        CAST(100.0 * (SELECT COUNT(*) FROM analysis.segment_match m JOIN clean.carrier c ON c.carrier_iata = m.carrier_iata
                      WHERE c.in_schedule = 1 AND m.transport_mode = 'AIR' AND m.match_status LIKE '[12]%') / @inst_sc AS DECIMAL(12,1)), '%'),
 (7, 'Matching',    'Truck legs found in schedule',
        CAST(100.0 * (SELECT COUNT(*) FROM analysis.segment_match WHERE transport_mode = 'SURFACE' AND match_status LIKE '[12]%')
                   / (SELECT COUNT(*) FROM analysis.segment_match WHERE transport_mode = 'SURFACE') AS DECIMAL(12,1)), '%'),
 (8, 'Matching',    'Routes fully verifiable against schedule',
        CAST(100.0 * (SELECT SUM(fully_verified) FROM analysis.v_route_verification) / @routes AS DECIMAL(12,1)), '%'),
 (9, 'Matching',    'Matched flights whose departure time changed',
        CAST(100.0 * (SELECT COUNT(*) FROM analysis.segment_match WHERE match_status LIKE '2%')
                   / (SELECT COUNT(*) FROM analysis.segment_match WHERE match_status LIKE '[12]%') AS DECIMAL(12,1)), '%'),
 (10, 'Transit',    'Average transit time (air-only routes)',          CAST((SELECT AVG(transit_hours) FROM clean.route WHERE surface_segments = 0) AS DECIMAL(12,1)), 'hours'),
 (11, 'Transit',    'Average transit time (routes with a truck leg)',  CAST((SELECT AVG(transit_hours) FROM clean.route WHERE surface_segments > 0) AS DECIMAL(12,1)), 'hours'),
 (12, 'Transit',    'Share of transit time spent waiting at hubs',
        CAST(100.0 * (SELECT SUM(layover_min) FROM analysis.connection)
             / ((SELECT SUM(layover_min) FROM analysis.connection) + (SELECT SUM(duration_min) FROM clean.route_segment)) AS DECIMAL(12,1)), '%'),
 (13, 'Transit',    'Transfers waiting more than 24 h',
        CAST(100.0 * (SELECT COUNT(*) FROM analysis.connection WHERE connection_type = 'Transfer' AND layover_min >= 1440)
                   / (SELECT COUNT(*) FROM analysis.connection WHERE connection_type = 'Transfer') AS DECIMAL(12,1)), '%'),
 (14, 'Capacity',   'TAP A330 flights with capacity missing',         CAST((SELECT COUNT(*) FROM clean.flight_schedule WHERE capacity_missing = 1 AND aircraft_type = '330') AS DECIMAL(12,1)), 'flights'),
 (15, 'Capacity',   'Routes using a flight with missing capacity',
        CAST(100.0 * (SELECT COUNT(DISTINCT s.route_id) FROM clean.route_segment s
                      JOIN analysis.segment_match m ON m.carrier_iata = s.carrier_iata AND m.flight_no = s.flight_no AND m.transport_mode = s.transport_mode
                       AND m.seg_origin = s.seg_origin AND m.seg_destination = s.seg_destination AND m.departure_utc = s.departure_utc
                       AND m.flight_suffix IS NULL AND s.flight_suffix IS NULL
                      JOIN clean.flight_schedule f ON f.flight_id = m.flight_id WHERE f.capacity_missing = 1) / @routes AS DECIMAL(12,1)), '%'),
 (16, 'Capacity',   N'Growth of weekly AIR flights (wk 18 → wk 29)',
        CAST(100.0 * ((SELECT COUNT(*) FROM clean.flight_schedule WHERE transport_mode = 'AIR' AND DATEPART(ISO_WEEK, flight_date) = 29)
                    - (SELECT COUNT(*) FROM clean.flight_schedule WHERE transport_mode = 'AIR' AND DATEPART(ISO_WEEK, flight_date) = 18))
                   / (SELECT COUNT(*) FROM clean.flight_schedule WHERE transport_mode = 'AIR' AND DATEPART(ISO_WEEK, flight_date) = 18) AS DECIMAL(12,1)), '%')
) k (id, kpi_group, kpi, value, unit)
ORDER BY id;
