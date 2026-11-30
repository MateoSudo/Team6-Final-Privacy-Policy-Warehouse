"""Menu demo for the Milestone 2 MySQL warehouse in team6-mysql.

The Linux counterpart of demo_sample.ps1, without the local-model choice. It
only reads the warehouse. Load it first with bash Code/mysql/run.sh.

The sample orders the snapshots by MD5(snapshot_id:seed), the same draw the
PowerShell menu uses, so one seed returns the same rows in both. The default
seed is 7435, the seed normalize_text.py uses for the hand-check sample. The
sample is not an input to the load.

Usage:
  python3 Code/demo_sample.py
  python3 Code/demo_sample.py --seed 901420650 --n 5
  python3 Code/demo_sample.py --show dimensions
  python3 Code/demo_sample.py --show all --no-pause
"""

import argparse
import csv
import re
import subprocess
import sys
from pathlib import Path

CONTAINER = "team6-mysql"
QUERIES = Path(__file__).resolve().parent / "mysql" / "queries.sql"
DEFAULT_SEED = 7435
DEFAULT_N = 5

SAMPLE = """
SELECT f.snapshot_id,
       s.domain,
       s.site_id,
       d.full_date,
       d.half_phase,
       IFNULL((
           SELECT GROUP_CONCAT(c.category_name ORDER BY c.category_name SEPARATOR ', ')
           FROM bridge_site_category b
           JOIN dim_category c ON c.category_key = b.category_key
           WHERE b.site_key = f.site_key
       ), '') AS categories,
       f.policy_length,
       f.text_changed,
       f.substantive_change,
       f.cross_domain_redirect,
       f.annotated,
       IFNULL(CAST(f.alexa_rank AS CHAR), 'null') AS alexa_rank
FROM fact_policy_snapshot f
JOIN dim_site s ON s.site_key = f.site_key
JOIN dim_date d ON d.date_key = f.date_key
ORDER BY MD5(CONCAT(f.snapshot_id, ':', {seed}))
LIMIT {n}
"""

KEYS = """
SELECT 'dim_date' AS dimension, 'date_key' AS surrogate_key, 'full_date' AS natural_key,
       (SELECT date_key FROM dim_date WHERE full_date IS NULL) AS unknown_key,
       (SELECT COUNT(*) FROM dim_date) AS row_count, 'Type 0' AS scd, 'yes' AS conformed
UNION ALL
SELECT 'dim_site', 'site_key', 'site_id',
       (SELECT site_key FROM dim_site WHERE domain = 'Unknown'),
       (SELECT COUNT(*) FROM dim_site), 'Type 2 file_type; domain attr', 'yes'
UNION ALL
SELECT 'dim_category', 'category_key', 'category_name',
       (SELECT category_key FROM dim_category WHERE category_name = 'Unknown'),
       (SELECT COUNT(*) FROM dim_category), 'Type 1', 'no'
UNION ALL
SELECT 'dim_ease', 'ease_key', 'ease_code',
       (SELECT ease_key FROM dim_ease WHERE ease_code = 'UNKNOWN'),
       (SELECT COUNT(*) FROM dim_ease), 'Type 0', 'no'
UNION ALL
SELECT 'dim_parameter', 'parameter_key', 'parameter_name',
       (SELECT parameter_key FROM dim_parameter WHERE parameter_name = 'Unknown'),
       (SELECT COUNT(*) FROM dim_parameter), 'Type 0', 'no'
UNION ALL
SELECT 'dim_group', 'group_key', 'group_code',
       (SELECT group_key FROM dim_group WHERE group_code = 'UNKNOWN'),
       (SELECT COUNT(*) FROM dim_group), 'Type 0', 'no'
"""

CALENDAR = """
SELECT 'dim_date calendar' AS source, MIN(full_date) AS first_day,
       MAX(full_date) AS last_day, COUNT(*) AS days
FROM dim_date
WHERE date_key <> -1
UNION ALL
SELECT 'capture dates in fact_policy_snapshot', MIN(d.full_date),
       MAX(d.full_date), COUNT(DISTINCT f.date_key)
FROM fact_policy_snapshot f
JOIN dim_date d ON d.date_key = f.date_key
"""

TYPE2 = """
SELECT site_key, site_id, domain, file_type, effective_date, end_date, is_current
FROM dim_site
WHERE domain = 'healthscout.com'
ORDER BY effective_date
"""

CUBES = [
    ("Snapshot cube", [("date", 5), ("site", 1), ("category", 1), ("ease", 1)]),
    ("Annotation cube", [("date", 5), ("site", 1), ("parameter", 2), ("group", 1)]),
]


def mysql(sql, table=False):
    fmt = "--table" if table else "--batch"
    result = subprocess.run(
        ["docker", "exec", "-i", "-e", "MYSQL_PWD=team6", CONTAINER,
         "mysql", "-uroot", "--raw", fmt, "team6"],
        input=sql,
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        err = (result.stderr or result.stdout).strip()
        raise SystemExit(err or f"{CONTAINER} did not answer")
    return result.stdout


def rows(sql):
    lines = [line for line in mysql(sql).splitlines() if line]
    return list(csv.DictReader(lines, delimiter="\t", quoting=csv.QUOTE_NONE))


class Pager:
    def __init__(self, interactive):
        self.interactive = interactive

    def wait(self, prompt):
        if not self.interactive:
            return
        try:
            input(f"{prompt} ")
        except EOFError:
            raise SystemExit(0)


def check_warehouse():
    names = subprocess.run(["docker", "ps", "--format", "{{.Names}}"],
                           check=False, capture_output=True, text=True)
    if names.returncode != 0:
        raise SystemExit("docker is not available")
    if CONTAINER not in names.stdout.split():
        raise SystemExit(f"{CONTAINER} is not running. Load it with: bash Code/mysql/run.sh")
    unknown = rows("SELECT COUNT(*) AS n FROM dim_date WHERE date_key = -1")
    if not unknown or unknown[0]["n"] != "1":
        raise SystemExit(f"{CONTAINER} was loaded by an older build, with the Unknown member "
                         "at key 0. Reload it with: bash Code/mysql/run.sh")


def show_sample(seed, n, pager):
    sample = rows(SAMPLE.format(seed=seed, n=n))
    if not sample:
        print("the sample query returned no rows")
        return
    print()
    print(f"seed {seed}: {len(sample)} snapshots from {CONTAINER}")
    print("grain: one row per privacy-policy snapshot for a site")
    for i, row in enumerate(sample, start=1):
        print()
        print(f"[{i}/{len(sample)}] {row['domain']}  snapshot {row['snapshot_id']}")
        print(f"  site {row['site_id']}")
        print(f"  {row['full_date']}  phase {row['half_phase']}")
        print(f"  categories: {row['categories']}")
        print(f"  length {row['policy_length']}   raw change {row['text_changed']}   "
              f"substantive {row['substantive_change']}")
        print(f"  redirect {row['cross_domain_redirect']}   annotated {row['annotated']}")
        print(f"  alexa rank {row['alexa_rank']}")
        if i < len(sample):
            pager.wait("enter for the next row, or Ctrl-C to stop")


def show_dimensions(pager):
    print()
    print("Surrogate keys, natural keys, and the Unknown member")
    print(mysql(KEYS, table=True), end="")
    print("Row counts include the Unknown row. A failed lookup maps to key -1.")
    print()
    pager.wait("enter for the date dimension")

    print()
    print("dim_date is generated from the calendar, not from the capture dates")
    print(mysql(CALENDAR, table=True), end="")
    print()
    pager.wait("enter for the hierarchies and cuboids")

    print()
    print("Date: day, month, quarter, half, year. Quarters nest inside half-years (A/B).")
    print("Parameter: parameter, family. The rest have one level.")
    print("Cuboids = product of (levels + 1). The +1 is the all level.")
    print("year_month, year_quarter, and year_half are year-qualified members.")
    for name, levels in CUBES:
        total = 1
        for _, n in levels:
            total *= n + 1
        terms = " x ".join(f"{dim} {n + 1}" for dim, n in levels)
        print(f"  {name}: {terms} = {total} cuboids")
    print()
    pager.wait("enter for the SCD strategy")

    print()
    print("SCD strategy")
    print("  Type 2  dim_site.file_type: keep the old row, add a new one, is_current marks the open version")
    print("  Type 1  category membership and domain (attribute); site_id is the natural key")
    print("  Type 0  date, ease, parameter, group: fixed codes and calendar, generated once")
    print()
    print("Substantive change: normalized-text SHA-1 differs from the site's previous capture")
    print("(NFKC, markup stripped, lowercased, punctuation to spaces). Not a raw edit count.")
    print("Formatting-only = text_changed - substantive_change (66 of 1,090).")
    print()
    print("Type 2 worked example: healthscout.com changes from html to pdf")
    print(mysql(TYPE2, table=True), end="")
    print()


def business_questions():
    text = QUERIES.read_text()
    items = []
    for part in re.split(r"(?m)^-- Business question ", text)[1:]:
        lines = part.splitlines()
        title = [lines[0].strip()]
        sql = []
        started = past_olap = False
        for line in lines[1:]:
            comment = re.match(r"^\s*--\s*(.*)$", line)
            if not started and comment:
                c = comment.group(1).strip()
                if past_olap or c.startswith("OLAP operation:") or c == "This is the live query.":
                    past_olap = True
                else:
                    title.append(c)
                continue
            if comment:
                continue
            if not started and not line.strip():
                continue
            started = True
            sql.append(line)
        name = re.sub(r"^\d+:\s*", "", " ".join(title))
        if "live query" in part:
            name += " (live query)"
        items.append((name, "\n".join(sql).strip()))
    return items


def show_question(item):
    name, sql = item
    print()
    print(name)
    print()
    print(mysql(sql, table=True), end="")
    print()


def questions_menu(pager):
    items = business_questions()
    while True:
        print()
        print("Business questions")
        for i, (name, _) in enumerate(items, start=1):
            print(f"{i}  {name}")
        print("b  Back")
        choice = input("choice ").strip()
        if choice in ("b", "q"):
            return
        if not choice.isdigit() or not 1 <= int(choice) <= len(items):
            print("choose a question number or b")
            continue
        show_question(items[int(choice) - 1])
        pager.wait("enter to return to the questions")


def menu(seed, n, pager):
    print(f"Milestone 2 warehouse on {CONTAINER}. Seed {seed}.")
    while True:
        print()
        print("1  Sample snapshots")
        print("2  Dimensions, keys, and SCD")
        print("3  Business questions")
        print("q  Quit")
        try:
            choice = input("choice ").strip()
        except EOFError:
            return
        if choice == "1":
            show_sample(seed, n, pager)
        elif choice == "2":
            show_dimensions(pager)
            pager.wait("enter to return to the menu")
        elif choice == "3":
            questions_menu(pager)
        elif choice == "q":
            return
        else:
            print("choose 1, 2, 3, or q")


def main():
    parser = argparse.ArgumentParser(description="Menu demo for the Milestone 2 MySQL warehouse.")
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED, help=f"integer seed (default {DEFAULT_SEED})")
    parser.add_argument("--n", type=int, default=DEFAULT_N, help=f"rows to sample, 1 to 100 (default {DEFAULT_N})")
    parser.add_argument("--show", choices=["sample", "dimensions", "questions", "all"],
                        help="print one screen and exit instead of opening the menu")
    parser.add_argument("--no-pause", action="store_true", help="print every screen without waiting")
    args = parser.parse_args()
    if not 1 <= args.n <= 100:
        raise SystemExit("--n must be between 1 and 100")

    check_warehouse()
    pager = Pager(not args.no_pause and sys.stdin.isatty())
    if args.show is None:
        menu(args.seed, args.n, pager)
        return
    if args.show in ("sample", "all"):
        show_sample(args.seed, args.n, pager)
    if args.show in ("dimensions", "all"):
        show_dimensions(pager)
    if args.show in ("questions", "all"):
        for item in business_questions():
            show_question(item)


if __name__ == "__main__":
    main()
