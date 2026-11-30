#!/usr/bin/env bash
# Rebuild the Team 6 warehouse on an empty MySQL 8 database.
#
#   bash run.sh          create the container, load, check, query
#   bash run.sh --down   remove the container
#
# The container listens on 127.0.0.1:3306. Database team6, user root,
# password team6. A second load in the same run must match the first.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$DIR/working_snapshots.csv" ]]; then
    DATA="$DIR"
elif [[ -f "$DIR/../data/working_snapshots.csv" ]]; then
    DATA="$(cd "$DIR/../data" && pwd)"
else
    echo "Place working_*.csv in mysql/ or data/" >&2
    exit 1
fi

NAME=team6-mysql
PORT="${TEAM6_MYSQL_PORT:-3306}"

if [[ "${1:-}" == "--down" ]]; then
    docker rm -f "$NAME" >/dev/null && echo "removed $NAME"
    exit 0
fi

for f in working_snapshots.csv working_sites.csv working_annotations.csv working_text_hash.csv; do
    if [[ ! -f "$DATA/$f" ]]; then
        echo "missing $DATA/$f" >&2
        exit 1
    fi
done

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" \
    -e MYSQL_ROOT_PASSWORD=team6 \
    -e MYSQL_DATABASE=team6 \
    -v "$DATA:/import:ro" \
    -v "$DIR:/sql:ro" \
    -p "127.0.0.1:${PORT}:3306" \
    mysql:8 \
    --local-infile=1 >/dev/null

for _ in $(seq 1 90); do
    if docker exec -e MYSQL_PWD=team6 "$NAME" mysqladmin ping -uroot --silent >/dev/null 2>&1 \
        && docker exec -e MYSQL_PWD=team6 "$NAME" mysql -uroot -N -e 'SELECT 1' >/dev/null 2>&1; then
        break
    fi
    sleep 2
done
docker exec -e MYSQL_PWD=team6 "$NAME" mysql -uroot -N -e 'SELECT 1' >/dev/null

# The client runs in /import so LOAD DATA LOCAL INFILE finds the CSV files
# by their bare names, the same way a native mysql client run from the
# unzipped folder does.
mysql_exec() {
    docker exec -i -w /import -e MYSQL_PWD=team6 "$NAME" mysql -uroot --local-infile=1 --batch team6
}

run_load() {
    mysql_exec < "$DIR/schema.sql" >/dev/null
    mysql_exec < "$DIR/load.sql" >/dev/null
    mysql_exec < "$DIR/checks.sql" >/dev/null
    mysql_exec < "$DIR/queries.sql"
}

OUT="$(mktemp -d)"
run_load > "$OUT/first.txt"
run_load > "$OUT/second.txt"
if ! cmp -s "$OUT/first.txt" "$OUT/second.txt"; then
    echo "rerun produced different query results" >&2
    diff -u "$OUT/first.txt" "$OUT/second.txt" >&2 || true
    exit 1
fi
mkdir -p "$(cd "$DIR/../.." && pwd)/Data/warehouse"
cp "$OUT/first.txt" "$(cd "$DIR/../.." && pwd)/Data/warehouse/mysql_queries.txt"
rm -rf "$OUT"
echo "MySQL warehouse loaded on 127.0.0.1:${PORT}, database team6. Rerun matched."
