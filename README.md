<div align="center">

# ✈️ Can the cargo routes we sell actually be flown?

### Checking 5 762 air-cargo routings against the airlines' published flight schedule

**Data Analytics course project** · Microsoft SQL Server 2022 · T-SQL

![SQL Server](https://img.shields.io/badge/SQL%20Server-2022-CC2927?logo=microsoftsqlserver&logoColor=white)
![T-SQL](https://img.shields.io/badge/language-T--SQL-0078D4)
![Docker](https://img.shields.io/badge/runs%20in-Docker-2496ED?logo=docker&logoColor=white)
![Rows](https://img.shields.io/badge/rows%20analysed-55%20774-success)
![DQ issues](https://img.shields.io/badge/data%20quality%20issues-13%20found%20%26%20fixed-orange)

🎤 **[Presentation (20 slides)](https://claude.ai/artifact/SpCLCWAtACxdvBkEwKBV3R)** · 📑 **[Full analysis report](docs/analysis_report.md)**

[Problem](#-1-the-problem) · [Database](#-2-the-database) · [Data quality](#-3-data-quality-problems-found-and-solved) · [Method](#-4-method) · [Findings](#-5-findings) · [Cause → effect](#-6-cause-and-effect) · [Assumptions](#-7-assumptions) · [Run it](#-9-how-to-run)

</div>

---

## 📌 TL;DR

| | Finding | Number |
|---|---|---:|
| 🧹 | Data quality problems found in the two source files, documented and fixed in SQL | **13** |
| 🚚 | Segments labelled *ROAD* that are really scheduled aircraft (e.g. a Boeing 747F FRA→SVO) | **1 027** |
| ✅ | Air segments that **can** be found in the carrier's schedule | **87.2 %** |
| ❌ | Truck legs that can be found in the schedule | **0 %** |
| 🔍 | Routes that can be **fully** verified end to end | **44.7 %** |
| ⏳ | Share of door-to-door time that cargo spends **waiting** at hubs | **64.7 %** |
| 🐢 | Extra transit time when a route has a truck leg (same destination) | **+14 h … +42 h** |
| 📉 | TAP A330 flights published with **0 t** capacity, so TAP capacity is understated by about | **40 %** |

> **Conclusion in one sentence:** the air part of the network is reliable, but the data around it is not. Trucks are invisible in the schedule, wide-body capacity is missing and transport types are mislabelled, so fewer than half of the routes offered to customers can be verified.

---

## 🎯 1. The problem

[cargo.one](https://www.cargo.one) is a booking platform where freight forwarders buy air-cargo space. A **routing** is an itinerary offered to a customer, for example *Frankfurt → Lisbon → São Paulo*. It is built from flights (and trucks) that airlines publish in their **schedule**.

If a routing contains a flight that does not exist, has been retimed or has no capacity, the customer is sold something that cannot be delivered.

**Business questions**

| # | Question | Answered in |
|---|---|---|
| Q1 | What share of the segments sold to customers exists in the published schedule? | [`04_schedule_matching.sql`](sql/04_schedule_matching.sql) |
| Q2 | How long does cargo wait at transfer hubs? | [`05_connection_analysis.sql`](sql/05_connection_analysis.sql) |
| Q3 | Do truck (surface) legs make routes slower? | [`05_connection_analysis.sql`](sql/05_connection_analysis.sql) |
| Q4 | How much capacity does each carrier offer, and how big is the data gap? | [`06_capacity_network.sql`](sql/06_capacity_network.sql) |
| Q5 | How does the network develop over the 13 weeks? | [`06_capacity_network.sql`](sql/06_capacity_network.sql) |

---

## 🧱 2. The database

| | |
|---|---|
| **Type** | Relational database (RDBMS): **Microsoft SQL Server 2022**, running in Docker |
| **Language** | T-SQL |
| **Usage** | Analytical (OLAP-style): load once, clean, then query and aggregate |
| **Design** | Three layers: **RAW** (`dbo`, text as delivered) → **CLEAN** (`clean`, typed, with keys and constraints) → **ANALYSIS** (`analysis`, results) |
| **Model** | 2 dimension tables (`carrier`, `airport`) and 3 fact tables (`flight_schedule`, `route`, `route_segment`) |

### Source data

| File | Rows | Columns | Content |
|---|---:|---:|---|
| Flight Schedule Extract | 41 961 | 29 | Every flight and truck leg of **TAP (TP)**, **AirBridgeCargo (RU)** and **El Al (LY)**, 30 Apr – 29 Jul 2021: leg, aircraft, capacity (t), distance, ATK, local times |
| Routing Bundles | 13 813 | 14 | 5 762 offered routes (5 690 bundles) from Europe to Asia and the Americas, segment by segment, times in UTC, airport coordinates |

### Pipeline

```mermaid
flowchart LR
    subgraph SRC["📄 Source (CSV)"]
        A1["Flight Schedule Extract<br/>41 961 rows · 29 cols"]
        A2["Routing Bundles<br/>13 813 rows · 14 cols"]
    end
    subgraph RAW["🗄️ RAW · dbo"]
        B1["dbo.schedules<br/>all NVARCHAR"]
        B2["dbo.routings<br/>all NVARCHAR"]
    end
    subgraph CLEAN["🧹 CLEAN · clean.*"]
        C1["carrier"]
        C2["airport"]
        C3["flight_schedule"]
        C4["route"]
        C5["route_segment"]
    end
    subgraph AN["📊 ANALYSIS · analysis.*"]
        D1["segment_match"]
        D2["connection"]
        D3["v_route_verification"]
    end
    E["📈 KPIs · presentation"]

    A1 -- "00 BULK INSERT" --> B1
    A2 -- "00 BULK INSERT" --> B2
    B1 -- "01 profile · 02 DQ checks" --> CLEAN
    B2 -- "03 fix 13 issues" --> CLEAN
    CLEAN -- "04 matching" --> D1
    CLEAN -- "05 connections" --> D2
    D1 --> D3
    D1 & D2 & D3 -- "06 capacity · 07 KPIs" --> E
```

### Entity-relationship diagram (clean model)

```mermaid
erDiagram
    CARRIER ||--o{ FLIGHT_SCHEDULE : operates
    CARRIER ||--o{ ROUTE_SEGMENT   : "sold as"
    AIRPORT ||--o{ FLIGHT_SCHEDULE : "departs / arrives"
    AIRPORT ||--o{ ROUTE           : "origin / destination"
    AIRPORT ||--o{ ROUTE_SEGMENT   : "from / to"
    ROUTE   ||--|{ ROUTE_SEGMENT   : "consists of"
    FLIGHT_SCHEDULE |o--o{ SEGMENT_MATCH : "matched to"
    ROUTE_SEGMENT   }o--|| SEGMENT_MATCH : "flight instance"

    CARRIER {
        char2 carrier_iata PK
        char3 carrier_icao
        nvarchar carrier_name
        bit in_schedule
    }
    AIRPORT {
        char3 airport_code PK
        char3 city_code
        char2 country_code
        decimal latitude
        decimal longitude
        smallint utc_offset_min "inferred"
    }
    FLIGHT_SCHEDULE {
        int flight_id PK
        date flight_date
        char2 carrier_iata FK
        smallint flight_no
        char3 dep_airport FK
        char3 arr_airport FK
        varchar transport_mode "AIR | SURFACE"
        varchar aircraft_type
        decimal capacity_tons "NULL = missing"
        bit capacity_missing
        decimal distance_km
        decimal atk
        time dep_time_local
        time arr_time_local
        tinyint arr_day_offset
        int elapsed_min
    }
    ROUTE {
        int route_id PK
        varchar routing_bundle "UK with O+D"
        char3 origin FK
        char3 destination FK
        tinyint segment_count
        tinyint surface_segments
        datetime2 first_departure_utc
        datetime2 last_arrival_utc
        decimal transit_hours "computed"
    }
    ROUTE_SEGMENT {
        int route_id PK
        tinyint segment_number PK
        varchar flight_number_raw
        char2 carrier_iata FK
        smallint flight_no
        char1 flight_suffix
        varchar transport_mode_raw
        varchar transport_mode "corrected"
        char3 seg_origin FK
        char3 seg_destination FK
        datetime2 departure_utc
        datetime2 arrival_utc
    }
    SEGMENT_MATCH {
        int instance_id PK
        int flight_id FK
        int utc_offset_min
        varchar match_status
        int used_in_segments
    }
```

Full column list: [`docs/data_dictionary.md`](docs/data_dictionary.md) · Diagram sources: [`docs/diagrams/`](docs/diagrams)

---

## 🧹 3. Data quality: problems found and solved

Every check in [`02_data_quality_checks.sql`](sql/02_data_quality_checks.sql) returns the number of affected rows, and every fix is in [`03_clean_model.sql`](sql/03_clean_model.sql). Full report: [`docs/data_quality_report.md`](docs/data_quality_report.md).

| ID | Problem | Rows | Why it matters | Fix |
|---|---|---:|---|---|
| DQ-01 | Column `GENACFT` appears **twice** in the header | 41 961 | Import fails or the column is ambiguous | Imported as `GENACFT_2`, proven identical, dropped |
| DQ-02 | **Shifted header**: `ARRAPT` actually holds the *departure country* | 41 961 | Country codes would be read as airports | Columns re-mapped by content |
| DQ-03 | Redundant or constant columns (`FILE_DATE`, `FLTNO`, `DEPAPT`, `FLIGHT_COUNT`…) | 41 961 | Noise, and a risk of using the wrong copy | Dropped from the clean model |
| DQ-04 | Everything is text; dates are `dd/mm/yyyy`, times are `HHMM` integers (`700` = 07:00) | 41 961 | No date arithmetic possible | `DATE`, `TIME`, `DECIMAL` types |
| DQ-05 | `ELPTIM` looks like minutes but is **HHMM** (`1000` = 10 h, not 1 000 min) | 40 934 | Durations overstated by up to 67 % | Converted to minutes; the minute part is never ≥ 60, which proves the format |
| DQ-06 | `ARRDAY` is NULL for same-day arrivals | 19 671 | NULL here means 0, not unknown | NULL → 0 |
| DQ-07 | **AIR flights with 0 t capacity**: 1 269 of the 1 272 are TAP A330 wide-bodies | 1 272 | Capacity and ATK understated | Set to NULL with a `capacity_missing` flag |
| DQ-08 | `routing_bundle` is **not** a route ID: one bundle can hold several origins | 39 bundles | Wrong route counts | New key: bundle + origin + destination |
| DQ-09 | Flight numbers formatted differently: `TP087` and `TP5000D` vs `TP` + `87` | 2 636 | A naive join finds **nothing** | Split into carrier, number and suffix |
| DQ-10 | Different words for trucks: `ROAD` (routings) vs `SURFACE` (schedule) | 3 781 | Modes cannot be compared | Standardised to `SURFACE` |
| DQ-11 | Time zones: routings are in **UTC**, the schedule is in **local** time | all | Wrong dates around midnight | Match on ±1 day plus the inferred UTC offset |
| DQ-12 | **1 027 "ROAD" segments are scheduled aircraft** (e.g. RU518 FRA→SVO, a 747F) | 1 027 | Truck share overstated (2 971 → 2 580 routes) | Corrected from the carrier schedule; raw label kept |
| DQ-13 | Coverage gaps: 4 carriers missing, routes after 29 Jul, trucks absent | 495 + trucks | Part of the network cannot be checked | Flagged and reported as separate categories |

---

## 🔬 4. Method

```mermaid
flowchart TD
    S["Route segment<br/>e.g. TP087 LIS→GRU 15-May 22:35 UTC"] --> Q1{"Carrier in<br/>schedule extract?"}
    Q1 -- no --> R3["3 · Carrier not in schedule"]
    Q1 -- yes --> Q2{"Same carrier + number + leg<br/>on UTC date ±1 day, with<br/>offset −12 h…+14 h?"}
    Q2 -- yes --> Q3{"Offset = airport's<br/>usual UTC offset?"}
    Q3 -- yes --> R1["1 · Matched ✅"]
    Q3 -- no --> R2["2 · Matched, time changed ⚠️"]
    Q2 -- no --> Q4{"Date inside<br/>30 Apr – 29 Jul?"}
    Q4 -- no --> R4["4 · Outside window"]
    Q4 -- yes --> Q5{"Letter suffix?<br/>TP5000D"}
    Q5 -- yes --> R5["5 · Truck code"]
    Q5 -- no --> Q6{"Number + leg exists<br/>on another date?"}
    Q6 -- yes --> R6["6 · Not on this date"]
    Q6 -- no --> Q7{"Leg exists under<br/>another number?"}
    Q7 -- yes --> R7["7 · Other flight no."]
    Q7 -- no --> R8["8 · Not in schedule ❌"]
```

1. **Profile** the raw data (`01`) and **test** every assumption with a query (`02`).
2. **Clean and model** the data into typed tables with primary and foreign keys and CHECK constraints (`03`). A reconciliation query shows that no row was lost.
3. **Match** each of the 2 536 distinct flight instances to the schedule (`04`). The difference between the *local schedule time* and the *UTC routing time* reveals each airport's time zone. All **21 of 21** inferred offsets are the real summer-2021 time zones (LIS +1 h, FRA +2 h, TLV +3 h, SVX +5 h, KJA +7 h …), which **validates the method**.
4. **Connections** (`05`): layover = next departure − previous arrival. Consecutive segments with the same flight number are one aircraft making a stop, not a transfer.
5. **Capacity** (`06`) and **KPIs** (`07`).

---

## 📊 5. Findings

### Q1 · Only 44.7 % of routes can be fully verified

```mermaid
pie showData
    title Flight instances used in routes vs. schedule (n = 2 536)
    "Matched" : 1184
    "Matched, time changed" : 279
    "Carrier not in schedule" : 212
    "Truck code (suffix)" : 180
    "Leg under other flight no." : 252
    "Flight not on this date" : 78
    "Outside window" : 14
    "Not in schedule at all" : 337
```

| Carrier · mode | Flight instances | Found in schedule |
|---|---:|---:|
| TAP · AIR | 737 | **90.5 %** |
| AirBridgeCargo · AIR | 821 | **83.6 %** |
| El Al · AIR | 119 | **92.4 %** |
| AirBridgeCargo · truck | 467 | **0 %** |
| TAP · truck | 180 | **0 %** |

* **Air-only** routes: **81 %** fully verifiable. Routes with **any truck leg: 0 %**. The schedule extract does contain 20 632 trucks, but under other numbers and on other legs than the ones used in routings.
* **19.1 %** of matched flights depart at a **different time** than published (median change 2 h 40 min; 28 % moved by more than 6 h), so schedule changes were not passed on to the routings.
* Matched flight durations equal the schedule's elapsed time in **97.7 %** of cases, so the routings are generated from schedule data.

### Q2 · Cargo spends two thirds of its journey waiting

| Hub | Transfers | Median wait | Waits > 24 h |
|---|---:|---:|---:|
| LIS Lisbon | 2 586 | 30.0 h | 63.5 % |
| SVO Moscow | 2 520 | 23.2 h | 48.8 % |
| FRA Frankfurt | 1 063 | 27.2 h | 60.2 % |
| LGG Liège | 289 | 34.7 h | 64.0 % |
| AMS Amsterdam | 270 | 19.9 h | 43.0 % |

Average route: **20.2 h moving and 37.0 h waiting, so 64.7 % of transit time is spent on the ground.**

### Q3 · Truck legs add 14 to 42 hours

```mermaid
xychart-beta
    title "Average transit time (hours): air-only vs. with truck leg"
    x-axis [GRU, PVG, HKG, NRT, GIG, PEK, ORD, ICN]
    y-axis "hours" 0 --> 90
    bar [54.8, 37.9, 37.2, 35.0, 48.3, 35.8, 45.5, 35.1]
    bar [73.3, 77.7, 71.6, 65.9, 71.0, 77.4, 59.6, 66.7]
```

*First bar = air-only, second bar = with a truck leg. Compared per destination, so the destination itself does not explain the gap.*

### Q4 · Capacity: a 40 % blind spot at TAP

| Carrier · mode | Flights | Capacity (t) | ATK (million) |
|---|---:|---:|---:|
| AirBridgeCargo · AIR (747F freighters) | 2 282 | 304 288 | **1 321.9** |
| El Al · AIR | 3 492 | 111 094 | 617.4 |
| TAP · AIR | 15 555 | 173 227 | 322.1 |
| AirBridgeCargo · truck | 20 150 | 201 500 | 141.9 |

* 1 269 TAP **A330** flights (long-haul from Lisbon to Brazil, Africa and the Americas) are published with **0 t**.
* With a conservative **15 t belly capacity** per A330, the missing capacity is about **128 M ATK, i.e. +40 % on top of TAP's reported ATK**.
* **37.7 % of all offered routes** use at least one of these "0 t" flights.

### Q5 · The network grows fast (summer 2021 recovery)

```mermaid
xychart-beta
    title "Weekly AIR flights in the schedule (ISO weeks 18-29, 2021)"
    x-axis [W18, W19, W20, W21, W22, W23, W24, W25, W26, W27, W28, W29]
    y-axis "AIR flights" 0 --> 2400
    bar [1169, 1161, 1210, 1201, 1506, 1558, 1647, 1756, 2037, 2152, 2092, 2161]
```

Weekly air flights grew **+84.9 %** from early May to late July, but ATK grew only **+26 %**. The growth comes mainly from short-haul TAP flights (703 → 1 375 a week) and El Al doubling its flights.

---

## 🔗 6. Cause and effect

| Cause | → | Effect | Evidence |
|---|---|---|---|
| Different flight-number formats in the two systems | → | A naive join matches **0** segments | DQ-09, `04` |
| Wide-body capacity exported as 0 t | → | TAP capacity understated by about 40 %; 37.7 % of routes look "full" | DQ-07, R6.3/R6.4 |
| Trucks booked under codes that are not in the schedule | → | **0 %** of truck legs and truck routes can be verified | R4.2, R4.3 |
| The truck feeder runs overnight, then cargo waits for the next long-haul departure | → | **+14 … +42 h** per route to the same destination | R5.5 |
| Long-haul flights leave a hub about once a day or less (LIS→GRU 7.5 a week, SVO→PVG 5 a week) | → | 55 % of transfers wait > 24 h; 65 % of transit time is waiting | R5.1–R5.3 |
| Schedule changes not passed on to routings | → | 19 % of matched flights retimed | R4.1 |

> ⚠️ The transit-time effects are **correlations** controlled for destination, not a controlled experiment. Truck routes also start from smaller origins (MUC, HAM, ZRH), which is part of the mechanism.

---

## 🧠 7. Assumptions

| # | Assumption | Validated? |
|---|---|---|
| A1 | Schedule times are **local**, routing times are **UTC** | ✅ the inferred offsets match the real time zones |
| A2 | `ELPTIM` is HHMM, not minutes | ✅ the minute part is never ≥ 60; durations match in 97.7 % of cases |
| A3 | A match = same carrier + number + leg, UTC date ±1 day, plausible offset | ✅ one offset per airport explains 81 % of the matches |
| A4 | 0 t on an AIR flight means missing data, not "no capacity" | ⚠️ domain knowledge: A330s carry cargo in the belly |
| A5 | A330 belly capacity ≈ 15 t (used only for the impact estimate) | ⚠️ conservative; the 4 A330s with data average 23.6 t |
| A6 | When the routing says ROAD but the carrier's schedule says AIR, the schedule is right | ⚠️ the schedule is the carrier's own data and lists the aircraft type |
| A7 | The same flight number on consecutive segments is a stop-over, not a transfer | ✅ e.g. RU757 SVO→KJA→PVG |
| A8 | A connection under 2 h is "tight" (a typical cargo minimum connection time) | ⚠️ industry rule of thumb |
| A9 | The results describe **summer 2021** (post-COVID ramp-up) and these 3 carriers only | — scope limit |

---

## 💡 8. Recommendations

1. **Validate before selling.** Run the matching query daily, and block or flag routes with segments in categories 6–8.
2. **Get the truck schedules** into the extract, or map truck codes like `TP5000D`. Today half of the network cannot be verified.
3. **Fix capacity at the source.** Ask TAP to publish A330 belly capacity; until then show "capacity on request" instead of 0 t.
4. **Fix the transport-type label.** Derive it from the schedule's aircraft type, not from the routing engine.
5. **Improve connections, not flights.** Waiting is 65 % of transit time, so timing truck arrivals to meet long-haul departures at LIS, FRA and SVO saves the most hours.

---

## 🚀 9. How to run

**Requirements:** Docker with a SQL Server 2022 container (`mcr.microsoft.com/mssql/server:2022-latest`) named `sqlserver`, and the two CSV files in `data/` (they are not in the repo).

```bash
# 1. start SQL Server (once)
docker run -e "ACCEPT_EULA=Y" -e "MSSQL_SA_PASSWORD=<your password>" \
  -p 1433:1433 --name sqlserver -d mcr.microsoft.com/mssql/server:2022-latest

# 2. put the CSV files into data/, then run the whole pipeline
./scripts/run_all.sh
```

The script runs `sql/00` → `sql/07` in order and writes each script's output to [`results/`](results). You can also open the scripts in **DataGrip** or **Azure Data Studio** and run them one by one.

---

## 📁 10. Repository structure

```
cargo-one-analysis/
├── README.md                       ← you are here
├── sql/
│   ├── 00_setup_raw_tables.sql     create DB, load CSV (RAW layer)
│   ├── 01_data_overview.sql        profiling
│   ├── 02_data_quality_checks.sql  data quality checks → 13 issues
│   ├── 03_clean_model.sql          typed CLEAN model + fixes + reconciliation
│   ├── 04_schedule_matching.sql    Q1: routes vs schedule
│   ├── 05_connection_analysis.sql  Q2, Q3: waiting time, truck effect
│   ├── 06_capacity_network.sql     Q4, Q5: capacity, ATK, growth
│   └── 07_kpi_summary.sql          headline KPIs
├── results/                        output of every script (+ kpi_summary.csv)
├── docs/
│   ├── data_dictionary.md
│   ├── data_quality_report.md
│   ├── analysis_report.md          full write-up
│   └── diagrams/                   Mermaid sources + SVG
├── scripts/run_all.sh              one-command pipeline
└── data/                           raw CSV files (git-ignored)
```

---

<div align="center">
<sub>Data: cargo.one Data Analyst work sample (TAP, AirBridgeCargo and El Al schedules, Apr–Aug 2021). The raw data is not included in this repository.</sub>
</div>
