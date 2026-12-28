# 📑 Analysis report

← back to [README](../README.md)

**Project:** Can the cargo routes we sell actually be flown?
**Data:** cargo.one Data Analyst work sample: Flight Schedule Extract + Routing Bundles (summer 2021)
**Tools:** Microsoft SQL Server 2022 (Docker), T-SQL, DataGrip

---

## 1. Topic and context

Air cargo is sold through **routings**: door-to-airport itineraries made of flights and trucks, e.g. *Munich → (truck) → Frankfurt → (747F) → Moscow → (747F) → Shanghai*. A booking platform such as cargo.one builds these routings from the schedules that airlines publish.

A routing is only worth something if every leg **exists**, departs **when stated**, and has **capacity**. This project checks that, using SQL only.

## 2. The database

* **Type:** relational (RDBMS), Microsoft SQL Server 2022 running in Docker, queried with T-SQL.
* **Why relational:** both sources are tables with a natural key (flight = carrier + number + date + leg), and the core question is a **join** between them.
* **Design:** three layers.
  * **RAW** `dbo.schedules`, `dbo.routings`: loaded with `BULK INSERT`, every column `NVARCHAR`, so nothing is lost or silently converted.
  * **CLEAN** `clean.*`: typed columns, primary and foreign keys, `CHECK` and `UNIQUE` constraints; 2 dimensions (carrier, airport) and 3 facts (flight_schedule, route, route_segment).
  * **ANALYSIS** `analysis.*`: results (segment_match, connection, v_route_verification).
* Diagrams: [`docs/diagrams/erd.mmd`](diagrams/erd.mmd), [`pipeline.mmd`](diagrams/pipeline.mmd).

## 3. What I looked at in the database

| Area | Questions |
|---|---|
| Structure | Which columns, which keys, which formats? Are columns what their names say? |
| Quality | Duplicates, NULLs, constant columns, wrong labels, wrong units, time zones |
| Consistency | Do the two files describe the same flights in the same way? |
| Business | Coverage of routes by the schedule, waiting time at hubs, truck effect, capacity, growth |

## 4. Problems we have

**Data problems (13, see the [data quality report](data_quality_report.md)).** The most important ones:
1. A **shifted header** (`ARRAPT` holds the departure country).
2. `ELPTIM` is **HHMM**, not minutes.
3. **1 269 A330 flights with 0 t** capacity.
4. **Incompatible flight numbers** (`TP087` vs `87`).
5. **1 027 aircraft labelled as trucks.**
6. **UTC vs local** time.
7. Trucks and 4 carriers **missing** from the schedule.

**Business problem.** Nobody knows how many of the routes offered to customers can actually be flown as sold.

## 5. Problems I solved

| Problem | Solution | Result |
|---|---|---|
| Two systems cannot be joined | Parse flight numbers, standardise vocabulary, convert types, match on ±1 day with a time-zone check | 87.2 % of air segments matched |
| Time zones unknown | **Inferred** each airport's UTC offset from the data (local − UTC) | 21 of 21 offsets correct, which validates the method |
| Trucks counted wrongly | Corrected the transport type from the carrier schedule | Routes with a truck leg: 2 971 → 2 580 |
| Capacity understated | Flagged 0 t as missing, estimated the gap under a stated assumption | +128 M ATK (+40 % of TAP) |
| Route ID unclear | New key bundle + origin + destination | 5 762 routes instead of 5 690 bundles |
| No overview | 8 reproducible scripts, one command, KPIs in `results/` | Full pipeline runs in under 10 s |

## 6. How I reached the conclusions

1. **Profiling** (`01`): row counts, date ranges, top values. This is where the first questions came up, e.g. why bundles have up to 16 rows when `segment_number` never exceeds 4 (answer: DQ-08).
2. **A hypothesis per anomaly, tested with a query** (`02`). For example, the *hypothesis* "ARRAPT is the departure country" is tested by *query* `ARRAPT <> LEFT(COUNTRY_PAIR, 2)`, which returns *0 rows*, so the hypothesis is *confirmed*.
3. **Clean model** (`03`), with a reconciliation showing that RAW and CLEAN have the same number of rows.
4. **Matching waterfall** (`04`): every flight instance gets exactly one status, so the categories add up to 100 %.
5. **Self-validation:** all 21 time-zone offsets that come out of the matching are the real ones (Lisbon +1, Frankfurt +2, Tel Aviv +3, Yekaterinburg +5, Krasnoyarsk +7, …). Flight durations match in 97.7 % of cases. If the matching logic were wrong, these numbers would be random.
6. **Comparison at the same destination** (`05`): to separate the effect of trucks from the effect of distance.

## 7. Findings

| # | Finding | Value |
|---|---|---:|
| F1 | Air segments of covered carriers found in the schedule | 87.2 % |
| F2 | Truck legs found in the schedule | 0 % |
| F3 | Routes fully verifiable (air-only 81 %, with truck 0 %) | 44.7 % |
| F4 | Matched flights whose departure time changed | 19.1 % |
| F5 | Share of transit time spent waiting | 64.7 % |
| F6 | Transfers that wait more than 24 h | 55.2 % |
| F7 | Average transit time, air-only vs with a truck leg | 43.7 h vs 74.0 h |
| F8 | Routes using a flight with missing capacity | 37.7 % |
| F9 | Growth of weekly AIR flights, W18 → W29 | +84.9 % |

## 8. Cause and effect

```
Different flight-number formats ─────────► naive join = 0 matches ─────► nothing can be validated
       (fixed by parsing)                                                 (until the data is cleaned)

A330 capacity exported as 0 t ───────────► TAP capacity −40 % ─────────► 37.7 % of routes look "full"

Truck codes missing from the schedule ───► 0 % of truck legs verifiable ► all 2 580 truck routes (45 %) unverifiable

Truck feeder (overnight) + once-a-day ───► cargo waits for next departure ► +14…42 h per route,
long-haul departure at the hub                                             65 % of time = waiting
```

*Correlation vs causation:* the truck effect is measured **per destination**, which removes distance as an explanation. Origin is still mixed in (truck routes start in smaller cities), so the +14…42 h is the effect of *"route needs a truck feeder"*, not of the truck speed itself.

## 9. Assumptions

See the table in the [README](../README.md#-7-assumptions). Assumptions A1–A3 and A7 were **tested in the data**; A4–A6 and A8 are domain assumptions; A9 is the scope limit.

## 10. Limitations

* One season (summer 2021, a recovery period after COVID-19) and three carriers only.
* The schedule extract does not contain the trucks used in routings, so truck legs cannot be validated at all.
* Capacity is *offered* capacity, not booked or flown capacity; there is no load factor.
* The A330 capacity estimate depends on assumption A5 (15 t). With the 23.6 t observed on 4 flights, the gap would be about 63 %.

## 11. Recommendations

1. Run the matching daily, and block or flag routes with unverified segments.
2. Add truck schedules to the extract, or map the truck codes.
3. Ask TAP to publish A330 belly capacity; show "on request" instead of 0 t.
4. Derive the transport type from the aircraft type in the schedule.
5. Focus on **connection timing** at LIS, FRA and SVO: waiting time is the largest part of transit time.
