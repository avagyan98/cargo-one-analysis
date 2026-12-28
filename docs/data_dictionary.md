# 📖 Data dictionary

← back to [README](../README.md)

The database `CargoOne` has three schemas:

| Schema | Layer | Content |
|---|---|---|
| `dbo` | RAW | The CSV files 1:1, every column `NVARCHAR` |
| `clean` | CLEAN | Typed, keyed, constrained tables: the model used for analysis |
| `analysis` | ANALYSIS | Results of the matching and connection analysis |

---

## RAW layer

### `dbo.schedules`: Flight Schedule Extract (41 961 rows)

| Column | Meaning | Note |
|---|---|---|
| `FILE_DATE` | Date of the extract | Always equal to `FLIGHT_DATE` → redundant |
| `FLIGHT_DATE` | Local departure date, `dd/mm/yyyy` | |
| `OPERATING_CARRIER` | IATA carrier code (TP, RU, LY) | |
| `OPERATING_FLTNO` | Flight number without padding (`87`) | |
| `FLIGHT_LEG` | `DEP-ARR`, e.g. `LIS-GRU` | Derivable |
| `COUNTRY_PAIR` | `CC-CC`, e.g. `PT-BR` | |
| `DEPARTURE_AIRPORT` / `ARRIVAL_AIRPORT` | IATA airport codes | |
| `GENACFT` | Generic aircraft type (`330`, `74F`, `RFS` = truck, `BUS`) | **Appears twice** in the header → `GENACFT_2` |
| `SURFACE_OR_AIR` | `AIR` or `SURFACE` | |
| `TONS` | Cargo capacity in tonnes | 0 for 1 269 A330 flights → missing |
| `DISTANCE_KM` | Great-circle distance | |
| `ATK_ESTIMATE` | Available tonne-km = TONS × DISTANCE_KM | Verified: 0 mismatches |
| `FLIGHT_COUNT` | Always 1 | Constant |
| `CARRIER_CD_ICAO` | ICAO carrier code (TAP, ABW, ELY) | |
| `FLTNO`, `FLTSUFFX` | Flight number copy, suffix (always empty) | Redundant |
| `DEPAPT`, `DEPCITY` | Departure airport (copy), departure city | |
| `ARRAPT` | ⚠️ **Mislabelled**: contains the **departure country** | Header shifted |
| `ARRCITY` | Arrival city code (e.g. `PAR` for CDG) | |
| `ARRCTRY` | Arrival country | |
| `DEPTIM` / `ARRTIM` | Local time as an HHMM integer (`700` = 07:00, `1` = 00:01) | |
| `ARRDAY` | Day offset of the arrival (1, 2, 3, 4, 6); NULL = same day | |
| `ELPTIM` | ⚠️ Elapsed time as **HHMM** (`1000` = 10 h 00 min) | Not minutes |
| `STOPS` | Number of stops (0, 1, 2) | |
| `INPACFT` | Specific aircraft subtype (`32N`, `339`…) | |

### `dbo.routings`: Routing Bundles (13 813 rows)

| Column | Meaning | Note |
|---|---|---|
| `routing_bundle` | 12-character hex ID of a bundle | Not unique per route (see DQ-08) |
| `routing_origin` / `routing_destination` | Start and end of the whole route | |
| `segment_number` | 1…4, position of the leg in the route | |
| `flight_number` | Carrier + number, zero-padded, optional letter suffix (`TP087`, `TP5000D`) | |
| `transport_type` | `AIR` or `ROAD` | 1 027 `ROAD` are really aircraft |
| `flight_origin` / `flight_destination` | Airports of this leg | |
| `departure_time` / `arrival_time` | Text `yyyy-mm-dd hh:mm:ss UTC` | |
| `origin_lat/lon`, `destination_lat/lon` | Airport coordinates | |

---

## CLEAN layer

### `clean.carrier` (7 rows)

| Column | Type | Key | Description |
|---|---|---|---|
| `carrier_iata` | CHAR(2) | PK | IATA code |
| `carrier_icao` | CHAR(3) | | ICAO code (from the schedule) |
| `carrier_name` | NVARCHAR(50) | | Name, where it can be identified |
| `in_schedule` | BIT | | 0 = used in routings but absent from the schedule (TR, QJ, P3, WD) |

### `clean.airport` (186 rows)

| Column | Type | Key | Description |
|---|---|---|---|
| `airport_code` | CHAR(3) | PK | IATA airport code |
| `city_code` | CHAR(3) | | IATA city code (e.g. PAR) |
| `country_code` | CHAR(2) | | ISO country |
| `latitude`, `longitude` | DECIMAL(9,6) | | From routings (61 airports) |
| `utc_offset_min` | SMALLINT | | **Inferred** in `04` from local vs UTC times |

### `clean.flight_schedule` (41 961 rows), one row per scheduled leg

| Column | Type | Key | Description |
|---|---|---|---|
| `flight_id` | INT IDENTITY | PK | Surrogate key |
| `flight_date` | DATE | UK | Local departure date |
| `carrier_iata` | CHAR(2) | FK, UK | → carrier |
| `flight_no` | SMALLINT | UK | Numeric flight number |
| `dep_airport`, `arr_airport` | CHAR(3) | FK, UK | → airport |
| `transport_mode` | VARCHAR(7) | CHECK | `AIR` / `SURFACE` |
| `aircraft_type`, `aircraft_subtype` | VARCHAR(4) | | GENACFT / INPACFT |
| `capacity_tons` | DECIMAL(6,1) | | **NULL when missing** |
| `capacity_missing` | BIT | | 1 = AIR flight published with 0 t |
| `distance_km` | DECIMAL(9,2) | | |
| `atk` | DECIMAL(12,1) | | Available tonne-km (NULL when capacity is missing) |
| `dep_time_local`, `arr_time_local` | TIME(0) | | |
| `arr_day_offset` | TINYINT | | 0 = same day |
| `elapsed_min` | INT | | Block time in minutes |
| `stops` | TINYINT | | |

### `clean.route` (5 762 rows), one row per offered itinerary

| Column | Type | Key | Description |
|---|---|---|---|
| `route_id` | INT IDENTITY | PK | |
| `routing_bundle`, `origin`, `destination` | | UK | The real business key |
| `segment_count` | TINYINT | | 1…4 |
| `surface_segments` | TINYINT | | Truck legs (after the DQ-12 correction) |
| `first_departure_utc`, `last_arrival_utc` | DATETIME2(0) | | |
| `transit_hours` | computed | | Door-to-door hours |

### `clean.route_segment` (13 813 rows), one row per leg of a route

| Column | Type | Key | Description |
|---|---|---|---|
| `route_id`, `segment_number` | INT, TINYINT | PK | `route_id` → route |
| `flight_number_raw` | VARCHAR(10) | | As delivered (`TP087`) |
| `carrier_iata` | CHAR(2) | FK | |
| `flight_no` | SMALLINT | | `87` |
| `flight_suffix` | CHAR(1) | | `D` in `TP5000D` |
| `transport_mode_raw` | VARCHAR(7) | | `AIR` / `ROAD` as delivered |
| `transport_mode` | VARCHAR(7) | CHECK | Corrected `AIR` / `SURFACE` |
| `seg_origin`, `seg_destination` | CHAR(3) | FK | |
| `departure_utc`, `arrival_utc` | DATETIME2(0) | | |
| `duration_min` | computed | | |

---

## ANALYSIS layer

### `analysis.segment_match` (2 536 rows), one row per distinct flight instance used in routes

| Column | Description |
|---|---|
| `instance_id` | PK |
| `carrier_iata`, `flight_no`, `flight_suffix`, `transport_mode`, `seg_origin`, `seg_destination`, `departure_utc` | The flight instance (unique) |
| `used_in_segments` | How many route segments use it |
| `flight_id` | → `clean.flight_schedule` (NULL = not found) |
| `utc_offset_min` | Local schedule time − UTC routing time |
| `match_status` | `1 Matched` … `8 Not in schedule at all` |

### `analysis.connection` (8 051 rows), one row per pair of consecutive segments

`route_id`, `from_segment`, `hub`, `inbound_flight`, `outbound_flight`, `inbound_mode`, `outbound_mode`, `layover_min`, `connection_type` (*Transfer* / *Same flight (stop-over)*), `layover_band`.

### `analysis.v_route_verification` (view)

Per route: `matched_segments`, `fully_verified` (1 = every segment found in the schedule).
