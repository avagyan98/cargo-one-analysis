# 🧹 Data quality report

← back to [README](../README.md) · checks: [`02_data_quality_checks.sql`](../sql/02_data_quality_checks.sql) · fixes: [`03_clean_model.sql`](../sql/03_clean_model.sql) · raw output: [`results/02_data_quality_checks.txt`](../results/02_data_quality_checks.txt)

**Approach:** each check is a query that returns *the number of rows affected*. Some checks are written so that **0 proves a hypothesis** (e.g. "ARRAPT differs from the departure country: 0", which proves the column is mislabelled). 26 checks led to **13 documented issues** (IDs `DQ-xx`); checks named `OK-xx` passed and are kept as evidence.

---

## Schedule file (`dbo.schedules`, 41 961 rows)

### DQ-01 · Duplicate column name
The CSV header contains `GENACFT` twice (positions 9 and 28). SQL Server cannot hold two columns with the same name, so the second one was imported as `GENACFT_2`.
**Check:** rows where the two copies differ → **0**, so they are identical. **Fix:** keep one copy.

### DQ-02 · Shifted header (mislabelled columns)
The header says `DEPAPT, DEPCITY, ARRAPT, ARRCITY, ARRCTRY`, but a sample row reads `CDG, PAR, FR, LPL, GB`. The value under **`ARRAPT` is the departure country** (`FR`), not an airport.
**Check:** `ARRAPT <> ARRIVAL_AIRPORT` → 41 961 (100 %); `ARRAPT <> LEFT(COUNTRY_PAIR, 2)` → **0**.
**Fix:** `ARRAPT` is used as the departure country when building `clean.airport`.

### DQ-03 · Redundant and constant columns
`FILE_DATE = FLIGHT_DATE`, `FLTNO = OPERATING_FLTNO` and `DEPAPT = DEPARTURE_AIRPORT` in every row; `FLIGHT_COUNT` is always 1; `FLTSUFFX` is always empty. **Fix:** not carried into the clean model.

### DQ-04 · Wrong data types
Every value is text. Dates are `dd/mm/yyyy` (style 103), and times are HHMM integers without leading zeros (`1` = 00:01, `700` = 07:00).
**Check:** values that do not convert → 0. **Fix:** `CONVERT(date, …, 103)`, `TIMEFROMPARTS(hhmm / 100, hhmm % 100, …)`, `DECIMAL`.

### DQ-05 · Elapsed time is HHMM, not minutes ⚠️
`ELPTIM = 1000` for TP87 LIS→GRU, whose routing duration is 10 h 00 min. Read as minutes it would be 16.7 h, overstated by 67 %.
**Check:** the minute part (`ELPTIM % 100`) is never ≥ 60 → **0**, so it is HHMM. 40 934 rows (97.6 %) would be misread.
**Fix:** `elapsed_min = (ELPTIM / 100) * 60 + ELPTIM % 100`. After the fix, 97.7 % of matched flights have exactly the routing's duration.

### DQ-06 · NULL day offset
`ARRDAY` is NULL in 19 671 rows, all of them same-day arrivals. **Fix:** NULL → 0.

### DQ-07 · Missing capacity on wide-body aircraft ⚠️
1 272 AIR flights have `TONS = 0`; **1 269 of them are TAP A330s**, the long-haul aircraft that carries the most belly cargo. Treating them as 0 t understates capacity.
**Fix:** `capacity_tons = NULL`, `capacity_missing = 1`, `atk = NULL`. Trucks of type `BUS` (482, also 0 t) are left at 0, because a bus carries no cargo.

---

## Routing file (`dbo.routings`, 13 813 rows)

### DQ-08 · `routing_bundle` is not a route ID
39 bundles contain more than one origin and destination pair (e.g. bundle `3a2e3c8c4748` = MUC, ZRH, CDG and BRU feeding the same FRA→SVO→KJA→PVG flights). Counting by bundle alone gives wrong route numbers and makes "duplicates" appear.
**Check:** `(bundle, origin, destination, segment_number)` duplicates → **0**. **Fix:** new table `clean.route` with that key → 5 762 routes.

### DQ-09 · Flight-number format
Routings use `TP087` (zero padding, 1 893 rows) and `TP5000D` (letter suffix, 743 rows); the schedule uses carrier `TP` and number `87` with no suffix. Joining the raw strings matches **nothing**.
**Fix:** split into `carrier_iata`, `flight_no` (SMALLINT) and `flight_suffix`.

### DQ-10 · Different vocabulary
`ROAD` (3 781 rows) in routings and `SURFACE` in the schedule. **Fix:** standardised to `SURFACE`.

### DQ-11 · Time zones
Routing times are text with a ` UTC` suffix; schedule times are local. A 23:35 departure in Lisbon is 22:35 UTC, which can be a different date from the local one.
**Fix:** parse to `DATETIME2`, match within ±1 day, and choose the candidate whose difference is a real time-zone offset. All 21 offsets inferred this way are correct (e.g. LIS +1, LHR +1, FRA +2, TLV +3, SVO +3, SVX +5, KJA +7).

### DQ-12 · Wrong transport type ⚠️
**1 027 segments labelled `ROAD` are flights that the carrier's schedule lists as AIR**, with the same number and the same leg. Example: RU518 FRA→SVO (a Boeing 747 freighter, 2 000 km) appears 149 times as "ROAD". There is no clear pattern by segment position or by the previous segment's type.
**Fix:** `transport_mode` is corrected from the schedule, and `transport_mode_raw` keeps the original. The number of routes with a real truck leg drops from 2 971 to 2 580.

### DQ-13 · Coverage gaps
* 474 segments by **carriers missing from the schedule** (TR, QJ, P3, WD).
* 21 segments **depart after 29 Jul 2021**, the last day of the schedule.
* **No truck code used in routings** can be found in the schedule's 20 632 trucks.

**Fix:** these cannot be fixed in SQL. They are flagged as separate categories in the matching, so they are not counted as "wrong routes".

---

## Checks that passed (kept as evidence)

| Check | Result |
|---|---|
| Duplicate flights in the schedule | 0 |
| ATK ≠ TONS × DISTANCE | 0 |
| Arrival before departure in routings | 0 |
| Broken chains (segment *n* does not end where *n + 1* starts) | 0 |
| Last segment does not end at the route destination | 0 |
| Gaps in segment numbering | 0 |
| Rows lost between RAW and CLEAN | 0 |
