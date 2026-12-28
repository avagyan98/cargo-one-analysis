#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Runs the whole pipeline (sql/00 → sql/07) against the SQL Server container
# and saves every script's output to results/.
#
#   ./scripts/run_all.sh                 # container "sqlserver"
#   CONTAINER=my_mssql ./scripts/run_all.sh
#
# The sa password is read INSIDE the container from MSSQL_SA_PASSWORD,
# so it never appears in this repo or in your shell history.
# ---------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "$0")/.."

CONTAINER="${CONTAINER:-sqlserver}"
SQLCMD=/opt/mssql-tools18/bin/sqlcmd

run_sql () {   # $1 = sql file, $2 = output file
  docker cp "$1" "$CONTAINER:/tmp/run.sql" >/dev/null
  docker exec "$CONTAINER" bash -c \
    "$SQLCMD -S localhost -U sa -P \"\$MSSQL_SA_PASSWORD\" -C -W -s '|' -b -i /tmp/run.sql" > "$2"
}

echo "▶ copying CSV files into the container"
docker cp "data/Data Analyst Interview _ Flight Schedule Extract.csv" "$CONTAINER:/tmp/schedules.csv" >/dev/null
docker cp "data/Data Analyst Interview _ Routing Bundles.csv"         "$CONTAINER:/tmp/routings.csv"  >/dev/null

mkdir -p results
for f in sql/0*.sql; do
  name=$(basename "$f" .sql)
  echo "▶ $name"
  run_sql "$f" "results/$name.txt"
done

# KPI table as CSV as well
docker cp sql/07_kpi_summary.sql "$CONTAINER:/tmp/run.sql" >/dev/null
docker exec "$CONTAINER" bash -c \
  "$SQLCMD -S localhost -U sa -P \"\$MSSQL_SA_PASSWORD\" -C -W -s ',' -h -1 -i /tmp/run.sql" \
  | grep -v '^Changed database' | sed '/^$/d' | { echo "kpi_group,kpi,value,unit"; cat; } > results/kpi_summary.csv

echo "✔ done — see results/"
